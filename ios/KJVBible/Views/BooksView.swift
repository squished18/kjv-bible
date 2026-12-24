import SwiftUI

/// Book → chapter → verse picker. Each step is its own screen, so Back steps back one level.
struct BookListView: View {
    let bible: Bible
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section("Old Testament") { rows(bible.books.prefix(oldTestamentCount)) }
                Section("New Testament") { rows(bible.books.dropFirst(oldTestamentCount)) }
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(max(0, model.position.book - 2), anchor: .top) }
        }
        .navigationTitle("Books")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(palette.background)
    }

    private func rows(_ books: ArraySlice<Book>) -> some View {
        ForEach(books) { book in
            let current = book.index == model.position.book
            Button {
                // Books with one chapter (Obadiah, Philemon, 2 & 3 John, Jude) go straight to verses.
                model.path.append(book.chapters.count == 1 ? .verses(book: book.index, chapter: 1) : .chapters(book: book.index))
            } label: {
                HStack {
                    Text(book.name)
                        .font(scriptureFont(18, weight: current ? .bold : .regular))
                        .foregroundStyle(current ? palette.primary : palette.onBackground)
                    Spacer()
                    Text(book.chapters.count == 1 ? "1 chapter" : "\(book.chapters.count) chapters")
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(palette.background)
            .id(book.index)
        }
    }
}

struct ChapterGridView: View {
    let bible: Bible
    let book: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        NumberGrid(label: "Choose a chapter", count: bible.books[book].chapters.count,
                   current: model.position.book == book ? model.position.chapter : -1) { c in
            model.path.append(.verses(book: book, chapter: c))
        }
        .navigationTitle(bible.books[book].name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct VerseGridView: View {
    let bible: Bible
    let book: Int
    let chapter: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        NumberGrid(label: "Choose a verse", count: bible.verses(book, chapter).count, current: -1) { v in
            model.goTo(VerseRef(book: book, chapter: chapter, verse: v))
        }
        .navigationTitle(bible.label(ChapterID(book: book, chapter: chapter)))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NumberGrid: View {
    let label: String
    let count: Int
    let current: Int
    let onPick: (Int) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.onSurfaceVariant)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 10)], spacing: 10) {
                    ForEach(1...max(1, count), id: \.self) { n in
                        let isCurrent = n == current
                        Button { onPick(n) } label: {
                            Text("\(n)")
                                .font(.title3)
                                .frame(maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fit)
                                .background(isCurrent ? palette.primary : palette.surfaceVariant,
                                            in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(isCurrent ? palette.onPrimary : palette.onSurfaceVariant)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(palette.background)
    }
}
