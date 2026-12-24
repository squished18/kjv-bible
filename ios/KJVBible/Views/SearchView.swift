import SwiftUI
import UIKit

struct SearchView: View {
    let bible: Bible
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var searchFocused = true

    var body: some View {
        @Bindable var model = model
        let query = model.searchQuery
        let reference = bible.parseReference(query)
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)

        List {
            if let reference {
                Section {
                    Button { go(reference) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Go to \(bible.label(reference))").font(.headline)
                            if let text = bible.plainText(reference) {
                                Text(text).font(scriptureFont(15)).lineLimit(2)
                            }
                        }
                        .foregroundStyle(palette.onPrimaryContainer)
                    }
                    .listRowBackground(palette.primaryContainer)
                }
            }
            if query.trimmingCharacters(in: .whitespaces).count >= 2 && !model.searching {
                let n = model.searchResults.count
                Section {
                    ForEach(model.searchResults) { hit in
                        Button { go(hit.ref) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bible.label(hit.ref)).font(.subheadline.weight(.semibold)).foregroundStyle(palette.primary)
                                Text(highlighted(hit.text, words)).font(scriptureFont(17)).foregroundStyle(palette.onBackground)
                            }
                        }
                        .listRowBackground(palette.background)
                    }
                } header: {
                    Text(n == 0 ? (reference == nil ? "No verses found" : "")
                         : n == 1 ? "1 verse" : n >= 1000 ? "First 1,000 verses" : "\(n.formatted()) verses")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.background)
        .overlay { if model.searching { ProgressView() } }
        .searchable(text: $model.searchQuery, isPresented: $searchFocused,
                    placement: .navigationBarDrawer(displayMode: .always), prompt: "Search words or a reference")
        .onSubmit(of: .search) { if let reference { go(reference) } }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Back to the reader at `ref`, closing the keyboard so it doesn't cover the verse.
    private func go(_ ref: VerseRef) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.goTo(ref)
    }

    private func highlighted(_ text: String, _ words: [String]) -> AttributedString {
        var out = AttributedString(text)
        let lower = text.lowercased()
        for w in words where !w.isEmpty {
            var start = lower.startIndex
            while let r = lower.range(of: w, range: start..<lower.endIndex) {
                // lowercased() keeps the same characters for this text, so offsets line up.
                let lo = lower.distance(from: lower.startIndex, to: r.lowerBound)
                let len = lower.distance(from: r.lowerBound, to: r.upperBound)
                let a = out.index(out.startIndex, offsetByCharacters: lo)
                let b = out.index(a, offsetByCharacters: len)
                out[a..<b].backgroundColor = palette.secondaryContainer
                out[a..<b].font = scriptureFont(17, weight: .semibold)
                start = r.upperBound
            }
        }
        return out
    }
}

struct BookmarksView: View {
    let bible: Bible
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let marks = model.bookmarks.sorted(by: <)
        Group {
            if marks.isEmpty {
                ContentUnavailableView("No bookmarks yet", systemImage: "star",
                                       description: Text("Tap a verse while reading, then tap the star."))
            } else {
                List {
                    ForEach(marks) { ref in
                        Button { model.goTo(ref) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bible.label(ref)).font(.subheadline.weight(.semibold)).foregroundStyle(palette.primary)
                                Text(bible.plainText(ref) ?? "").font(scriptureFont(17)).foregroundStyle(palette.onBackground)
                            }
                        }
                        .listRowBackground(palette.background)
                    }
                    .onDelete { offsets in offsets.map { marks[$0] }.forEach(model.removeBookmark) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .toolbar { EditButton() }
            }
        }
        .background(palette.background)
        .navigationTitle("Bookmarks")
        .navigationBarTitleDisplayMode(.inline)
    }
}
