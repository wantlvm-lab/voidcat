import XCTest
@testable import VoidCatCore

final class VoidCatCoreTests: XCTestCase {
    func testTextCleanerNormalizesAndTrims() {
        let raw = "  Hello\u{00A0}VoidCat\u{200B}\r\n\r\n\r\n  Second line  \r\n"
        let cleaned = TextCleaner.cleanPlainText(raw)
        XCTAssertEqual(cleaned, "Hello VoidCat\n\nSecond line")
    }

    func testTextCleanerSnippetTitleTruncation() {
        let longText = "VoidCat swallows everything you drag to the edge of your Mac screen"
        let title = TextCleaner.makeSnippetTitle(longText, maxLength: 20)
        XCTAssertEqual(title, "VoidCat swallows eve…")
    }

    func testParseWebURL() {
        XCTAssertNotNil(TextCleaner.parseWebURL("https://github.com/wantlvm-lab/voidcat"))
        XCTAssertNotNil(TextCleaner.parseWebURL("  http://example.com/test  "))
        XCTAssertNil(TextCleaner.parseWebURL("not a url"))
        XCTAssertNil(TextCleaner.parseWebURL("file:///tmp/test.png"))
        XCTAssertNil(TextCleaner.parseWebURL("https://example.com with spaces"))
    }

    func testScreenshotMatcher() {
        XCTAssertTrue(ScreenshotMatcher.isLikelyScreenshot(filename: "Screenshot 2026-12-26 at 10.30.00 PM.png"))
        XCTAssertTrue(ScreenshotMatcher.isLikelyScreenshot(filename: "Screen Shot 2026-12-26.png"))
        XCTAssertTrue(ScreenshotMatcher.isLikelyScreenshot(filename: "截屏2026-12-26 22.30.00.png"))
        XCTAssertTrue(ScreenshotMatcher.isLikelyScreenshot(filename: "屏幕快照 2026-12-26.jpg"))
        XCTAssertFalse(ScreenshotMatcher.isLikelyScreenshot(filename: ".Screenshot 2026-12-26.png"))
        XCTAssertFalse(ScreenshotMatcher.isLikelyScreenshot(filename: "notes.txt"))
        XCTAssertFalse(ScreenshotMatcher.isLikelyScreenshot(filename: "vacation_photo.png"))
    }

    func testResolveScreenshotDirectory() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        XCTAssertEqual(
            ScreenshotMatcher.resolveScreenshotDirectory(customLocation: nil, homeDirectory: home).path,
            "/Users/tester/Desktop"
        )
        XCTAssertEqual(
            ScreenshotMatcher.resolveScreenshotDirectory(customLocation: "~/Pictures/Shots", homeDirectory: home).path,
            "/Users/tester/Pictures/Shots"
        )
        XCTAssertEqual(
            ScreenshotMatcher.resolveScreenshotDirectory(customLocation: "/tmp/shots", homeDirectory: home).path,
            "/tmp/shots"
        )
    }

    func testPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistence = VoidPersistence(baseDirectory: tempDir)
        let savedFile = try persistence.saveStorageFile(data: Data("pngbytes".utf8), fileExtension: "png")
        XCTAssertTrue(persistence.isManagedStorageFile(savedFile.path))
        XCTAssertFalse(persistence.isManagedStorageFile("/tmp/external.png"))

        let items = [
            VoidItem(kind: .image, title: "Shot.png", filePath: savedFile.path, isPinned: true),
            VoidItem(kind: .url, title: "GitHub", urlString: "https://github.com/wantlvm-lab/voidcat"),
            VoidItem(kind: .text, title: "Note", textContent: "hello void")
        ]
        try persistence.saveItems(items)
        let loaded = persistence.loadItems()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded[0].title, "Shot.png")
        XCTAssertEqual(loaded[0].isPinned, true)
        XCTAssertEqual(loaded[1].subtitle, "github.com")
        XCTAssertEqual(loaded[2].subtitle, "10 chars")

        var settings = VoidSettings(edgeSide: .left, autoCatchScreenshots: false, soundEnabled: false, verticalRatio: 0.35)
        try persistence.saveSettings(settings)
        XCTAssertEqual(persistence.loadSettings(), settings)
        settings.edgeSide = .right
        XCTAssertNotEqual(persistence.loadSettings(), settings)
    }
}
