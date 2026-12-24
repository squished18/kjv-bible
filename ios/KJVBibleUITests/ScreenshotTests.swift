import UIKit
import XCTest

/// Takes the App Store screenshots. Run by `ios/screenshots.sh`, which sets SCREENSHOTS_DIR.
///
/// Each test starts the app at a chosen chapter and theme by passing preference values as launch
/// arguments (`-last_book 42` overrides the stored `last_book` for that launch), so the screenshots
/// don't depend on, or change, where the simulator's copy of the app was left.
final class ScreenshotTests: XCTestCase {
    private var outDir: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let dir = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"] ?? NSTemporaryDirectory()
        outDir = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    // Book numbers count from 0: Genesis 0, Psalms 18, John 42, 1 Corinthians 45.

    func test1Reader() {
        let app = launch(book: 42, chapter: 1)
        snap("1-reader", app)
    }

    func test2Audio() {
        let app = launch(book: 42, chapter: 3)
        app.buttons["Search"].tap()
        app.typeText("john 3:16")
        let goTo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Go to John 3:16'")).firstMatch
        XCTAssertTrue(goTo.waitForExistence(timeout: 10))
        goTo.tap()
        sleep(3) // the jump highlight fades after 1.8 s
        let verse = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'For God so loved the world'")).firstMatch
        XCTAssertTrue(verse.waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard should close after Go to")
        XCTAssertTrue(verse.isHittable, "verse 16 should be on screen after Go to, at \(verse.frame)")
        verse.tap()
        app.buttons["Play from verse 16"].tap()
        // The first play downloads the book's audio from GitHub.
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 300))
        sleep(3)
        snap("2-audio", app)
        app.buttons["Stop"].tap()
    }

    func test3Dark() {
        let app = launch(book: 18, chapter: 23, theme: "DARK")
        snap("3-dark", app)
    }

    func test4Search() {
        let app = launch(book: 42, chapter: 13)
        app.buttons["Search"].tap()
        app.typeText("eternal life\n")
        let header = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'verses'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        snap("4-search", app)
    }

    func test5Books() {
        let app = launch(book: 0, chapter: 1)
        app.buttons["Choose book and chapter"].tap()
        snap("5-books", app)
    }

    func test6Settings() {
        let app = launch(book: 45, chapter: 13, theme: "SEPIA")
        app.buttons["Reading settings"].tap()
        snap("6-settings", app)
    }

    private func launch(book: Int, chapter: Int, theme: String = "LIGHT") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-last_book", "\(book)", "-last_chapter", "\(chapter)",
                               "-theme", theme, "-font_size", "19", "-voice", "af_bella"]
        app.launch()
        // The Bible text loads in the background; the reader's title button appears once it has.
        XCTAssertTrue(app.buttons["Choose book and chapter"].waitForExistence(timeout: 30))
        return app
    }

    private func snap(_ name: String, _ app: XCUIApplication) {
        sleep(2) // let animations and scrolling settle
        let shot = XCUIScreen.main.screenshot()
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let file = outDir.appendingPathComponent("\(device)-\(name).png")
        XCTAssertNoThrow(try shot.pngRepresentation.write(to: file))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
