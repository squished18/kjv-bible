import SwiftUI

/// One chapter: heading, verses, and Previous / Next at the end.
struct ChapterView: View {
    let bible: Bible
    let chapter: ChapterID
    @Binding var selected: Set<VerseRef>
    /// Whether the reader is on screen; a jump waits until it is.
    let active: Bool
    let onPrev: (() -> Void)?
    let onNext: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var highlight: Int?
    /// Verse rows currently laid out on screen (LazyVStack creates them as they scroll into view).
    @State private var visibleRows = Set<Int>()
    @State private var lastPlaying: Int?

    private var verses: [String] { bible.verses(chapter.book, chapter.chapter) }

    private var playingVerse: Int? {
        guard let p = model.audio.nowPlaying, p.chapterID == chapter else { return nil }
        return p.verse
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id(marker(0))
                            heading
                        }
                        .id(0)
                        ForEach(Array(verses.enumerated()), id: \.offset) { i, text in
                            let ref = VerseRef(book: chapter.book, chapter: chapter.chapter, verse: i + 1)
                            VStack(spacing: 0) {
                                Color.clear.frame(height: 0).id(marker(i + 1))
                                VerseRow(
                                    number: i + 1, text: text, fontSize: model.fontSize,
                                    isSelected: selected.contains(ref),
                                    isBookmarked: model.bookmarks.contains(ref),
                                    isHighlighted: highlight == i + 1,
                                    isNowPlaying: playingVerse == i + 1
                                )
                            }
                            .id(i + 1)
                            .onTapGesture {
                                if selected.contains(ref) { selected.remove(ref) } else { selected.insert(ref) }
                            }
                            .onAppear { visibleRows.insert(i + 1) }
                            .onDisappear { visibleRows.remove(i + 1) }
                        }
                        footer
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .background(palette.background)
                .onAppear { handleJump(proxy, geo) }
                .onChange(of: model.jumpTarget) { _, _ in handleJump(proxy, geo) }
                .onChange(of: active) { _, isActive in if isActive { handleJump(proxy, geo) } }
                .onChange(of: playingVerse) { _, playing in
                    // Keep the verse being read in view, but only while the reader is following it: if
                    // they have scrolled away from the previous verse, leave them where they are.
                    if let playing {
                        let following = lastPlaying == nil || visibleRows.contains(lastPlaying!)
                        let nearBottom = !visibleRows.contains(playing + 1) && playing < verses.count
                        if following && (!visibleRows.contains(playing) || nearBottom) {
                            withAnimation { proxy.scrollTo(playing, anchor: UnitPoint(x: 0.5, y: 0.15)) }
                        }
                    }
                    lastPlaying = playing
                }
                .task(id: highlight) {
                    guard highlight != nil else { return }
                    try? await Task.sleep(for: .seconds(1.8))
                    withAnimation { highlight = nil }
                }
            }
        }
    }

    /// The id of a zero-height view at the top of row `n` (0 is the heading, n is verse n).
    private func marker(_ n: Int) -> Int { -(n + 1) }

    private func handleJump(_ proxy: ScrollViewProxy, _ geo: GeometryProxy) {
        guard active, let jump = model.jumpTarget, jump.chapterID == chapter else { return }
        // Wait for the screen that sent us here (search, the picker…) to finish closing: a scroll
        // made during that animation is lost.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard model.jumpTarget == jump else { return }
            // Verse 1 keeps the heading in view.
            let row = jump.verse > 1 ? jump.verse : 0
            // The chapter scrolls under the navigation bar, and anchor .top would leave the row
            // behind it. So first bring the row into the layout, then line up the top of the row
            // with the bottom of the bar.
            proxy.scrollTo(row, anchor: .top)
            DispatchQueue.main.async {
                let inset = geo.safeAreaInsets
                let height = geo.size.height + inset.top + inset.bottom
                let y = min(0.5, (inset.top + 4) / max(height, 1))
                proxy.scrollTo(marker(row), anchor: UnitPoint(x: 0.5, y: y))
                if jump.verse > 0 { highlight = jump.verse }
                model.consumeJump()
            }
        }
    }

    private var heading: some View {
        VStack(spacing: 4) {
            if chapter.chapter == 1 {
                Text(bible.books[chapter.book].name.uppercased())
                    .font(scriptureFont(17))
                    .tracking(3)
                    .foregroundStyle(palette.primary)
                    .multilineTextAlignment(.center)
            }
            Text(bible.books[chapter.book].name == "Psalms" ? "Psalm \(chapter.chapter)" : "Chapter \(chapter.chapter)")
                .font(scriptureFont(26))
                .foregroundStyle(palette.onBackground)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        HStack {
            if let onPrev {
                Button(action: onPrev) { Label("Previous", systemImage: "chevron.left") }
            }
            Spacer()
            if let onNext {
                Button(action: onNext) {
                    HStack(spacing: 4) { Text("Next"); Image(systemName: "chevron.right") }
                }
            }
        }
        .padding(.top, 24)
        .padding(.bottom, 32)
    }
}

struct VerseRow: View {
    let number: Int
    let text: String
    let fontSize: Double
    let isSelected: Bool
    let isBookmarked: Bool
    let isHighlighted: Bool
    let isNowPlaying: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Text(attributed)
            .font(scriptureFont(fontSize))
            .lineSpacing(fontSize * 0.45)
            .foregroundStyle(isSelected ? palette.onPrimaryContainer : palette.onBackground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .leading) {
                // A bar down the left edge marks the verse being read aloud.
                if isNowPlaying {
                    UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8)
                        .fill(palette.primary)
                        .frame(width: 4)
                }
            }
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.35), value: background)
    }

    private var background: Color {
        if isSelected { return palette.primaryContainer }
        if isHighlighted || isNowPlaying { return palette.secondaryContainer }
        if isBookmarked { return palette.secondaryContainer.opacity(0.55) }
        return .clear
    }

    private var attributed: AttributedString {
        var num = AttributedString(isBookmarked ? "★\(number) " : "\(number) ")
        num.font = scriptureFont(fontSize * 0.62, weight: .bold)
        num.foregroundColor = palette.primary
        num.baselineOffset = fontSize * 0.35
        return num + withItalics(text, size: fontSize)
    }
}

/// `text` with [bracketed] translator-supplied words in italics, without the brackets.
func withItalics(_ text: String, size: Double) -> AttributedString {
    var out = AttributedString()
    var depth = 0
    var chunk = ""
    func flush() {
        guard !chunk.isEmpty else { return }
        var part = AttributedString(chunk)
        if depth > 0 { part.font = scriptureFont(size).italic() }
        out += part
        chunk = ""
    }
    for ch in text {
        if ch == "[" || ch == "]" {
            flush()
            depth = ch == "[" ? depth + 1 : max(0, depth - 1)
        } else {
            chunk.append(ch)
        }
    }
    flush()
    return out
}
