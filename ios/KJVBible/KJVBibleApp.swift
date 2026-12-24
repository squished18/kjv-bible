import SwiftUI

@main
struct KJVBibleApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        @Bindable var model = model
        let palette = Palette.forMode(model.themeMode, system: systemScheme)
        Group {
            if let bible = model.bible {
                NavigationStack(path: $model.path) {
                    ReaderView(bible: bible)
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .books: BookListView(bible: bible)
                            case .chapters(let book): ChapterGridView(bible: bible, book: book)
                            case .verses(let book, let chapter): VerseGridView(bible: bible, book: book, chapter: chapter)
                            case .search: SearchView(bible: bible)
                            case .bookmarks: BookmarksView(bible: bible)
                            }
                        }
                }
            } else if let error = model.loadError {
                ContentUnavailableView("Couldn't load the Bible text", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.background)
            }
        }
        .environment(\.palette, palette)
        .tint(palette.primary)
        // Sepia is a light theme; System follows the phone.
        .preferredColorScheme(model.themeMode == .system ? nil : (palette.isDark ? .dark : .light))
    }
}
