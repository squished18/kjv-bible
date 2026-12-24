import SwiftUI
import UIKit

struct ReaderView: View {
    let bible: Bible
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var page: Int?
    @State private var selected = Set<VerseRef>()
    @State private var showSettings = false
    @State private var copied = false
    /// False while another screen (search, the book picker…) covers the reader.
    @State private var visible = false

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(0..<bible.chapterIndex.count, id: \.self) { p in
                    ChapterView(
                        bible: bible,
                        chapter: bible.chapterIndex[p],
                        selected: $selected,
                        active: visible,
                        onPrev: p > 0 ? { withAnimation { page = p - 1 } } : nil,
                        onNext: p < bible.chapterIndex.count - 1 ? { withAnimation { page = p + 1 } } : nil
                    )
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .background(palette.background)
        .onAppear {
            visible = true
            page = bible.page(model.position)
        }
        .onDisappear { visible = false }
        // Report swipes back to the model so the position is remembered.
        .onChange(of: page) { _, p in
            guard let p else { return }
            model.onChapterShown(bible.chapterIndex[p])
            selected = []
        }
        // Follow navigation from other screens, and playback moving to the next chapter.
        .onChange(of: model.position) { _, c in
            let target = bible.page(c)
            if page != target { page = target }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(palette.background, for: .navigationBar)
        .toolbar {
            if selected.isEmpty { readingToolbar } else { selectionToolbar }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(bible: bible) }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .presentationDetents([.medium, .large])
                .environment(\.palette, palette)
        }
        .overlay(alignment: .bottom) {
            if copied {
                Text("Copied")
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 90)
                    .transition(.opacity)
            }
        }
    }

    @ToolbarContentBuilder
    private var readingToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { model.path.append(.search) } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Search")
        }
        ToolbarItem(placement: .principal) {
            Button { model.path.append(.books) } label: {
                HStack(spacing: 4) {
                    Text(bible.label(model.position)).font(scriptureFont(19, weight: .semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.onBackground)
            }
            .accessibilityLabel("Choose book and chapter")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { model.path.append(.bookmarks) } label: { Image(systemName: "star") }
                .accessibilityLabel("Bookmarks")
            Button { showSettings = true } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("Reading settings")
        }
    }

    @ToolbarContentBuilder
    private var selectionToolbar: some ToolbarContent {
        let sorted = selected.sorted { $0.verse < $1.verse }
        let allMarked = sorted.allSatisfy { model.bookmarks.contains($0) }
        ToolbarItem(placement: .topBarLeading) {
            Button { selected = [] } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Clear selection")
        }
        ToolbarItem(placement: .principal) {
            Text("\(sorted.count) selected").font(.headline)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                if let first = sorted.first { model.playFrom(first) }
                selected = []
            } label: { Image(systemName: "play.fill") }
                .accessibilityLabel("Play from verse \(sorted.first?.verse ?? 1)")
            Button {
                model.toggleBookmarks(sorted)
                selected = []
            } label: { Image(systemName: allMarked ? "star.slash" : "star") }
                .accessibilityLabel(allMarked ? "Unmark" : "Bookmark")
            Button {
                UIPasteboard.general.string = formatPassage(bible, sorted)
                selected = []
                withAnimation { copied = true }
                Task { try? await Task.sleep(for: .seconds(1.5)); withAnimation { copied = false } }
            } label: { Image(systemName: "doc.on.doc") }
                .accessibilityLabel("Copy")
            ShareLink(item: formatPassage(bible, sorted)) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share")
        }
    }
}
