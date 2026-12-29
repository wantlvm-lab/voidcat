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

    func testVoidSettingsDefaults() {
        let settings = VoidSettings()
        XCTAssertEqual(settings.edgeSide, .left)
        XCTAssertEqual(settings.autoCatchScreenshots, false)
        XCTAssertEqual(settings.soundEnabled, true)
        XCTAssertEqual(settings.verticalRatio, 0.42)
        XCTAssertEqual(settings.autoCollapse, true)
        XCTAssertEqual(settings.language, .system)
        XCTAssertEqual(settings.hasCompletedOnboarding, false)
        XCTAssertEqual(settings.autoDodgeWhenEmpty, true)
    }

    func testVoidSettingsLegacyJSONFallsBackToDefaults() throws {
        let legacy = Data(#"{"edgeSide":"right","soundEnabled":false,"globalHotKeysEnabled":true}"#.utf8)
        let decoded = try JSONDecoder().decode(VoidSettings.self, from: legacy)
        XCTAssertEqual(decoded.edgeSide, .right)
        XCTAssertEqual(decoded.soundEnabled, false)
        XCTAssertEqual(decoded.verticalRatio, 0.42)
        XCTAssertEqual(decoded.autoCatchScreenshots, false)
        XCTAssertEqual(decoded.autoCollapse, true)
        XCTAssertEqual(decoded.language, .system)
        XCTAssertEqual(decoded.hasCompletedOnboarding, true)
        XCTAssertEqual(decoded.autoDodgeWhenEmpty, true)

        let unknown = Data(#"{"language":"xx-future"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(VoidSettings.self, from: unknown).language, .system)
    }

    func testVoidLanguageCodableRoundTrip() throws {
        XCTAssertEqual(VoidLanguage.allCases.count, 13)
        for language in VoidLanguage.allCases {
            let data = try JSONEncoder().encode(language)
            let decoded = try JSONDecoder().decode(VoidLanguage.self, from: data)
            XCTAssertEqual(decoded, language)
        }
        var settings = VoidSettings()
        settings.language = .ja
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(VoidSettings.self, from: data).language, .ja)
    }

    func testSystemLanguageResolution() {
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-CN"]), .zhHans)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-SG"]), .zhHans)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-Hant-TW"]), .zhHant)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-TW"]), .zhHant)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["zh-HK"]), .zhHant)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["ja-JP"]), .ja)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["pt-BR"]), .pt)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["ar-SA"]), .ar)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["nl-NL", "ko-KR"]), .ko)
        XCTAssertEqual(VoidLanguage.system.resolved(preferredLanguages: ["nl-NL"]), .en)
        XCTAssertEqual(VoidLanguage.fr.resolved(preferredLanguages: ["ja-JP"]), .fr)
    }

    func testCatStyleDefaultsAndPersistence() throws {
        XCTAssertEqual(VoidSettings().catStyle, .classicBlack)
        let legacy = Data(#"{"edgeSide":"right","language":"ja"}"#.utf8)
        let decoded = try JSONDecoder().decode(VoidSettings.self, from: legacy)
        XCTAssertEqual(decoded.catStyle, .classicBlack)
        XCTAssertEqual(decoded.edgeSide, .right)
        XCTAssertEqual(decoded.language, .ja)

        for style in VoidCatStyle.allCases {
            let data = try JSONEncoder().encode(style)
            XCTAssertEqual(try JSONDecoder().decode(VoidCatStyle.self, from: data), style)
            var settings = VoidSettings()
            settings.catStyle = style
            let saved = try JSONEncoder().encode(settings)
            XCTAssertEqual(try JSONDecoder().decode(VoidSettings.self, from: saved).catStyle, style)
        }

        let unknown = Data(#"{"catStyle":"future-cat","soundEnabled":false}"#.utf8)
        let fallback = try JSONDecoder().decode(VoidSettings.self, from: unknown)
        XCTAssertEqual(fallback.catStyle, .classicBlack)
        XCTAssertEqual(fallback.soundEnabled, false)
    }

    func testPettingBodyAndMirrorGeometry() {
        let sides: [VoidEdgeSide] = [.right, .left]
        let emerges: [Double] = [0.24, 0.62, 1.0]

        func runStroke(
            around center: CGPoint,
            axisX: CGFloat,
            axisY: CGFloat,
            cycles: Int,
            geo: VoidCatInteractionGeometry,
            dragging: Bool = false
        ) -> Bool {
            var detector = VoidCatPettingDetector()
            var time = 0.0
            var triggered = false
            for _ in 0..<cycles {
                for dir in [CGFloat(1), CGFloat(-1)] {
                    for i in 1...6 {
                        let t = CGFloat(i) / 6.0
                        let offset = dir * (2 * t - 1)
                        let p = CGPoint(x: center.x + axisX * offset, y: center.y + axisY * offset)
                        time += 1.0 / 60.0
                        if detector.observe(
                            panelPoint: p,
                            time: time,
                            insideCat: geo.containsPettingBody(p),
                            dragging: dragging
                        ) {
                            triggered = true
                        }
                    }
                }
            }
            return triggered
        }

        for side in sides {
            for emerge in emerges {
                let geo = VoidCatInteractionGeometry(
                    panelSize: CGSize(width: 200, height: 188),
                    edgeSide: side,
                    emerge: emerge
                )
                let head = geo.panelPoint(geo.head)
                XCTAssertTrue(geo.containsPettingHead(head))
                XCTAssertTrue(runStroke(around: head, axisX: 0, axisY: 8, cycles: 3, geo: geo))
                XCTAssertTrue(runStroke(around: head, axisX: 10, axisY: 0, cycles: 3, geo: geo))
                XCTAssertFalse(runStroke(around: head, axisX: 0, axisY: 8, cycles: 4, geo: geo, dragging: true))

                let belly = CGPoint(x: side == .left ? 8 : geo.panelSize.width - 8, y: geo.head.y + 46)
                XCTAssertTrue(geo.containsPettingBody(belly))
                XCTAssertTrue(runStroke(around: belly, axisX: 0, axisY: 10, cycles: 4, geo: geo))

                let blank = geo.panelPoint(CGPoint(x: geo.head.x + 78, y: geo.head.y + 8))
                XCTAssertFalse(geo.containsPettingBody(blank))
                XCTAssertFalse(runStroke(around: blank, axisX: 0, axisY: 12, cycles: 4, geo: geo))
            }

            // Expanded panel vertical remapping
            let expanded = VoidCatInteractionGeometry(
                panelSize: CGSize(width: 386, height: 432),
                edgeSide: side,
                emerge: 0.5
            )
            let expandedHead = expanded.panelPoint(expanded.head)
            XCTAssertTrue(runStroke(around: expandedHead, axisX: 0, axisY: 8, cycles: 3, geo: expanded))
            let expandedBelly = CGPoint(x: side == .left ? 8 : expanded.panelSize.width - 8, y: expanded.head.y + 40)
            XCTAssertTrue(runStroke(around: expandedBelly, axisX: 0, axisY: 10, cycles: 4, geo: expanded))
        }
    }

    func testInteractionGeometryMirrorAndDropZone() {
        for scale in [0.75, 1.0, 1.5] {
            for emerge in [0.24, 0.62, 1.0] {
                for count in [0, 3, 6] {
                    let size = CGSize(width: 600 * scale, height: 432 * scale)
                    let left = VoidCatInteractionGeometry(
                        panelSize: size, edgeSide: .left, emerge: emerge, belly: Double(count) / 6, scale: scale
                    )
                    let right = VoidCatInteractionGeometry(
                        panelSize: size, edgeSide: .right, emerge: emerge, belly: Double(count) / 6, scale: scale
                    )
                    let h = left.head
                    let front = Double(h.x) + 158 * 0.245 * scale
                    for geo in [left, right] {
                        XCTAssertTrue(geo.containsDrop(geo.panelPoint(geo.head)))
                        XCTAssertTrue(geo.containsDrop(geo.panelPoint(geo.mouth)))
                        XCTAssertTrue(geo.containsDrop(geo.panelPoint(CGPoint(x: front + 10 * scale, y: Double(h.y) + 6 * scale))))
                        XCTAssertFalse(geo.containsDrop(geo.panelPoint(CGPoint(x: front + 22 * scale, y: Double(h.y) + 6 * scale))))
                        XCTAssertTrue(geo.containsCat(geo.panelPoint(geo.head)))
                        XCTAssertFalse(geo.containsCat(CGPoint(x: size.width / 2, y: 2)))
                    }
                    // High overhead swat paw & under-belly tail hit-test mirror symmetrically
                    for swatArc in [-1.1, 0.0, 1.0] {
                        for x in stride(from: 0.0, through: 220.0 * scale, by: 20 * scale) {
                            for dy in stride(from: -60.0, through: 100.0, by: 20 * scale) {
                                let p = CGPoint(x: x, y: Double(h.y) + dy * scale)
                                XCTAssertEqual(left.containsDrop(left.panelPoint(p)), right.containsDrop(right.panelPoint(p)))
                                XCTAssertEqual(
                                    left.containsCat(left.panelPoint(p), pawReach: 0.85, pawAimY: -0.3, pawSwatArc: swatArc),
                                    right.containsCat(right.panelPoint(p), pawReach: 0.85, pawAimY: -0.3, pawSwatArc: swatArc)
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertNil(VoidCatInteractionGeometry.thumbnailSize(for: .zero))
        XCTAssertEqual(
            VoidCatInteractionGeometry.thumbnailSize(for: CGSize(width: 20, height: 10)),
            CGSize(width: 20, height: 10)
        )
    }

    func testGIFDetectionAndSources() {
        XCTAssertTrue(VoidGIF.isGIF(Data("GIF89a1234567".utf8)))
        XCTAssertTrue(VoidGIF.isGIF(Data("GIF87a1234567".utf8)))
        XCTAssertFalse(VoidGIF.isGIF(Data("GIF89a1234".utf8)))
        XCTAssertFalse(VoidGIF.isGIF(Data("not a gif data".utf8)))
        let remote = URL(string: "https://example.com/cat.GIF?size=large")!
        XCTAssertEqual(VoidGIF.source(for: remote.absoluteString), .remote(remote))
        let tweet = URL(string: "https://video.twimg.com/tweet_video/ABC123.mp4?tag=12")!
        XCTAssertEqual(
            VoidGIF.source(fromHTML: "<video loop><source src=\"\(tweet.absoluteString)\"></video>"),
            .remote(tweet)
        )
        XCTAssertNil(VoidGIF.source(for: "https://x.com/user/status/123"))
        XCTAssertNil(VoidGIF.source(for: "https://video.twimg.com/ext_tw_video/ABC.mp4"))
    }

    func testPruneOrphanedStorageFilesRespectsReferencesAndGracePeriod() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatOrphanTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistence = VoidPersistence(baseDirectory: tempDir)
        let referenced = try persistence.saveStorageFile(data: Data("GIF89a1234567".utf8), fileExtension: "gif")
        let freshOrphan = try persistence.saveStorageFile(data: Data("GIF89a1234567".utf8), fileExtension: "gif")
        let staleOrphan = try persistence.saveStorageFile(data: Data("GIF89a1234567".utf8), fileExtension: "gif")

        let past = Date().addingTimeInterval(-600)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: referenced.path)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: staleOrphan.path)

        persistence.pruneOrphanedStorageFiles(
            referencedPaths: [referenced.path],
            olderThan: 120,
            now: Date()
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: referenced.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshOrphan.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleOrphan.path))
    }

    func testShelfLogicMissingFilesAndFiltering() {
        let validFile = VoidItem(kind: .file, title: "plan.pdf", filePath: "/existing/plan.pdf")
        let missingFile = VoidItem(kind: .file, title: "gone.pdf", filePath: "/missing/gone.pdf")
        let missingImage = VoidItem(kind: .image, title: "gone.png", filePath: "/missing/gone.png")
        let note = VoidItem(kind: .text, title: "Note", textContent: "hello")
        let link = VoidItem(kind: .url, title: "GitHub", urlString: "https://github.com/wantlvm-lab/voidcat")

        let exists: (String) -> Bool = { $0.hasPrefix("/existing/") }
        let items = [validFile, missingFile, missingImage, note, link]

        XCTAssertFalse(VoidShelfLogic.isMissingFile(validFile, fileExists: exists))
        XCTAssertTrue(VoidShelfLogic.isMissingFile(missingFile, fileExists: exists))
        XCTAssertTrue(VoidShelfLogic.isMissingFile(missingImage, fileExists: exists))
        XCTAssertFalse(VoidShelfLogic.isMissingFile(note, fileExists: exists))
        XCTAssertFalse(VoidShelfLogic.isMissingFile(link, fileExists: exists))

        XCTAssertEqual(VoidShelfLogic.missingItemIDs(in: items, fileExists: exists), [missingFile.id, missingImage.id])
        XCTAssertEqual(
            VoidShelfLogic.draggableItems(from: items, fileExists: exists).map(\.id),
            [validFile.id, note.id, link.id]
        )
    }

    func testShelfLogicPromoteExistingFileDeduplicatesAndPreservesPin() {
        let first = VoidItem(kind: .file, title: "a.txt", filePath: "/tmp/a.txt", isPinned: false)
        let second = VoidItem(kind: .file, title: "b.txt", filePath: "/tmp/b.txt", isPinned: true)
        let third = VoidItem(kind: .text, title: "Note", textContent: "hi")
        var items = [first, second, third]

        XCTAssertTrue(VoidShelfLogic.promoteExistingFilePath("/tmp/b.txt", in: &items))
        XCTAssertEqual(items.map(\.id), [second.id, first.id, third.id])
        XCTAssertTrue(items[0].isPinned)

        // Already at front: still returns true without duplicating
        XCTAssertTrue(VoidShelfLogic.promoteExistingFilePath("/tmp/b.txt", in: &items))
        XCTAssertEqual(items.count, 3)

        // Non-existent path returns false
        XCTAssertFalse(VoidShelfLogic.promoteExistingFilePath("/tmp/c.txt", in: &items))
    }

    func testShelfLogicMultiSelectAndDragPayloadOrder() {
        let a = VoidItem(kind: .file, title: "a.png", filePath: "/ok/a.png")
        let b = VoidItem(kind: .file, title: "b.pdf", filePath: "/ok/b.pdf")
        let missing = VoidItem(kind: .file, title: "gone.pdf", filePath: "/gone/x.pdf")
        let c = VoidItem(kind: .text, title: "Note", textContent: "memo")
        let d = VoidItem(kind: .url, title: "Link", urlString: "https://example.com")
        let items = [a, b, missing, c, d]
        let exists: (String) -> Bool = { $0.hasPrefix("/ok/") }

        var selected: Set<UUID> = []
        VoidShelfLogic.toggleSelection(id: UUID(), in: &selected, items: items)
        XCTAssertTrue(selected.isEmpty)

        VoidShelfLogic.toggleSelection(id: a.id, in: &selected, items: items)
        VoidShelfLogic.toggleSelection(id: missing.id, in: &selected, items: items)
        VoidShelfLogic.toggleSelection(id: c.id, in: &selected, items: items)
        XCTAssertEqual(VoidShelfLogic.selectedItems(in: items, selectedIDs: selected).map(\.id), [a.id, missing.id, c.id])

        // Grabbing selected item `c` puts `c` first on top of the drag pile and skips missing files
        let batchPayload = VoidShelfLogic.dragPayload(grabbed: c, selectedIDs: selected, items: items, fileExists: exists)
        XCTAssertEqual(batchPayload.map(\.id), [c.id, a.id])

        // Grabbing unselected item `d` drags only `d`
        let singlePayload = VoidShelfLogic.dragPayload(grabbed: d, selectedIDs: selected, items: items, fileExists: exists)
        XCTAssertEqual(singlePayload.map(\.id), [d.id])

        // Grabbing a missing file produces an empty drag payload
        XCTAssertTrue(VoidShelfLogic.dragPayload(grabbed: missing, selectedIDs: selected, items: items, fileExists: exists).isEmpty)

        // Toggling `c` off leaves only `a` valid
        VoidShelfLogic.toggleSelection(id: c.id, in: &selected, items: items)
        XCTAssertEqual(VoidShelfLogic.dragPayload(grabbed: a, selectedIDs: selected, items: items, fileExists: exists).map(\.id), [a.id])
    }

    func testPowerPauseLogic() {
        XCTAssertFalse(VoidShelfLogic.isPowerPaused(panelHidden: false, systemSleeping: false, displaySleeping: false, sessionLocked: false))
        XCTAssertTrue(VoidShelfLogic.isPowerPaused(panelHidden: true, systemSleeping: false, displaySleeping: false, sessionLocked: false))
        XCTAssertTrue(VoidShelfLogic.isPowerPaused(panelHidden: false, systemSleeping: true, displaySleeping: false, sessionLocked: false))
        XCTAssertTrue(VoidShelfLogic.isPowerPaused(panelHidden: false, systemSleeping: false, displaySleeping: true, sessionLocked: false))
        XCTAssertTrue(VoidShelfLogic.isPowerPaused(panelHidden: false, systemSleeping: false, displaySleeping: false, sessionLocked: true))
    }

    func testShelfLogicLocalGIFCopyRule() {
        // Ordinary user local GIFs stay referenced in place (moveable in Finder, deduplicatable)
        XCTAssertFalse(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/Users/tester/Desktop/cat.gif")))
        XCTAssertFalse(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/Users/tester/Downloads/meme.GIF")))

        // Ephemeral / browser-temp / app-container / extensionless GIFs copy into Storage/ for safety
        XCTAssertTrue(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/tmp/dragged.gif")))
        XCTAssertTrue(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/private/var/folders/ab/cd/T/preview.gif")))
        XCTAssertTrue(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/Users/tester/Library/Caches/com.apple.Safari/img.gif")))
        XCTAssertTrue(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/Users/tester/Library/Containers/com.tencent.qq/Data/a.gif")))
        XCTAssertTrue(VoidShelfLogic.shouldCopyLocalGIFToStorage(URL(fileURLWithPath: "/Users/tester/Desktop/noext")))
    }

    @MainActor
    func testSecurityScopedBookmarkRoundTripRenameAndRelease() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatBookmarkTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("sample.txt")
        try "voidcat bookmark".write(to: fileURL, atomically: true, encoding: .utf8)

        let bookmark = try XCTUnwrap(VoidBookmark.makeBookmark(for: fileURL))
        let item = VoidItem(kind: .file, title: "sample.txt", filePath: fileURL.path, bookmarkData: bookmark)

        // Codable round-trip preserves bookmarkData, and legacy JSON without bookmarkData decodes cleanly
        let encoded = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(VoidItem.self, from: encoded)
        XCTAssertEqual(decoded.bookmarkData, bookmark)

        let legacyItemJSON = Data(#"{"id":"00000000-0000-0000-0000-000000000001","kind":"file","title":"old.txt","filePath":"/tmp/old.txt","isPinned":false,"createdAt":0}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(VoidItem.self, from: legacyItemJSON)
        XCTAssertNil(legacyDecoded.bookmarkData)

        // Registry activates and balances security-scoped access cleanly
        let registry = SecurityScopedAccessRegistry()
        let firstResolved = try XCTUnwrap(registry.activateItem(id: item.id, bookmarkData: bookmark))
        XCTAssertEqual(firstResolved.url.standardizedFileURL.path, fileURL.standardizedFileURL.path)
        XCTAssertEqual(registry.activeItemCount, 1)

        // Renaming the file on disk: security-scoped bookmark still tracks the renamed file!
        let renamedURL = tempDir.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: fileURL, to: renamedURL)
        let movedResolved = try XCTUnwrap(registry.activateItem(id: item.id, bookmarkData: bookmark))
        XCTAssertEqual(movedResolved.url.standardizedFileURL.path, renamedURL.standardizedFileURL.path)
        XCTAssertEqual(registry.activeItemCount, 1)

        registry.releaseItem(id: item.id)
        XCTAssertEqual(registry.activeItemCount, 0)

        // Directory bookmark for sandboxed screenshot watching
        let dirBookmark = try XCTUnwrap(VoidBookmark.makeBookmark(for: tempDir))
        let resolvedDir = try XCTUnwrap(registry.activateScreenshotDirectory(bookmarkData: dirBookmark))
        XCTAssertEqual(resolvedDir.url.standardizedFileURL.path, tempDir.standardizedFileURL.path)
        XCTAssertNotNil(registry.screenshotDirectoryURL)

        var settings = VoidSettings()
        settings.screenshotDirectoryBookmark = dirBookmark
        let settingsData = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(VoidSettings.self, from: settingsData).screenshotDirectoryBookmark, dirBookmark)

        registry.releaseAll()
        XCTAssertNil(registry.screenshotDirectoryURL)

        // Deleting the target causes resolveBookmark to fail gracefully without crashing
        try FileManager.default.removeItem(at: renamedURL)
        XCTAssertNil(VoidBookmark.resolveBookmark(bookmark))
    }

    func testTwitterGIFThumbnailMapsToDirectMP4() {
        let thumbJPG = URL(string: "https://pbs.twimg.com/tweet_video_thumb/FeU5fh1XkA0vDAE.jpg")!
        let thumbQuery = URL(string: "https://pbs.twimg.com/tweet_video_thumb/FeU5fh1XkA0vDAE?format=jpg&name=small")!
        let expected = URL(string: "https://video.twimg.com/tweet_video/FeU5fh1XkA0vDAE.mp4")!

        XCTAssertTrue(VoidGIF.isTwitterGIF(thumbJPG))
        XCTAssertTrue(VoidGIF.isRemoteGIF(thumbJPG))
        XCTAssertEqual(VoidGIF.twitterGIFVideoURL(from: thumbJPG), expected)
        XCTAssertEqual(VoidGIF.twitterGIFVideoURL(from: thumbQuery), expected)
        XCTAssertEqual(VoidGIF.source(for: thumbJPG.absoluteString), .remote(expected))
        XCTAssertEqual(
            VoidGIF.source(fromHTML: #"<img src="https://pbs.twimg.com/tweet_video_thumb/FeU5fh1XkA0vDAE.jpg?format=jpg&amp;name=small">"#),
            .remote(expected)
        )
        XCTAssertEqual(
            VoidGIF.source(fromHTML: #"<video loop muted poster="https://pbs.twimg.com/tweet_video_thumb/FeU5fh1XkA0vDAE.jpg"></video>"#),
            .remote(expected)
        )

        // Regular X photos & regular video thumbnails are NOT treated as GIFs
        XCTAssertFalse(VoidGIF.isTwitterGIF(URL(string: "https://pbs.twimg.com/media/Abc123.jpg")!))
        XCTAssertFalse(VoidGIF.isTwitterGIF(URL(string: "https://pbs.twimg.com/amplify_video_thumb/123/img/abc.jpg")!))
        XCTAssertFalse(VoidGIF.isTwitterGIF(URL(string: "https://video.twimg.com/amplify_video/123/vid/1280x720/abc.mp4")!))
    }

    func testPreferredDisplayIDPersistenceAndLegacyFallback() throws {
        var settings = VoidSettings()
        XCTAssertNil(settings.preferredDisplayID)
        settings.preferredDisplayID = 69734208

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(VoidSettings.self, from: encoded)
        XCTAssertEqual(decoded.preferredDisplayID, 69734208)

        let legacyJSON = #"{"edgeSide":"right","soundEnabled":true}"#.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(VoidSettings.self, from: legacyJSON)
        XCTAssertEqual(legacyDecoded.edgeSide, .right)
        XCTAssertNil(legacyDecoded.preferredDisplayID)
    }

    func testEmptyDodgeClickThroughRulesAndSettingsRoundTrip() throws {
        var settings = VoidSettings()
        XCTAssertTrue(settings.autoDodgeWhenEmpty)
        settings.autoDodgeWhenEmpty = false
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(VoidSettings.self, from: encoded)
        XCTAssertFalse(decoded.autoDodgeWhenEmpty)

        // Default empty idle cat passes ordinary clicks through
        XCTAssertTrue(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true,
            itemCount: 0,
            shelfOpen: false,
            externalDragActive: false,
            optionKeyHeld: false,
            carryActive: false,
            isVerticalDragging: false,
            isFreeFalling: false,
            holdEdgeHidden: false,
            isInternalDrag: false,
            capturedMousePress: false,
            isTransientActionActive: false
        ))

        // Disabled toggle, non-empty shelf, open shelf, external drag, ⌥ Option, or active gestures capture normally
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: false, itemCount: 0, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 1, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: true, externalDragActive: false,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: false, externalDragActive: true,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: true, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: false, carryActive: true, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: true, isTransientActionActive: false
        ))
        XCTAssertFalse(VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: true, itemCount: 0, shelfOpen: false, externalDragActive: false,
            optionKeyHeld: false, carryActive: false, isVerticalDragging: false, isFreeFalling: false,
            holdEdgeHidden: false, isInternalDrag: false, capturedMousePress: false, isTransientActionActive: true
        ))
    }

    func testEmptyDodgeZoneMirrorSymmetryAndInvariance() {
        XCTAssertEqual(VoidCatInteractionGeometry.emptyDodgeOpacity, 1.0)
        let size = CGSize(width: 200, height: 228)
        let leftDodging = VoidCatInteractionGeometry(panelSize: size, edgeSide: .left, emerge: 0.9)
        let leftRest = VoidCatInteractionGeometry(panelSize: size, edgeSide: .left, emerge: VoidCatInteractionGeometry.emptyDodgeTriggerEmerge)
        let rightRest = VoidCatInteractionGeometry(panelSize: size, edgeSide: .right, emerge: VoidCatInteractionGeometry.emptyDodgeTriggerEmerge)

        let headPanel = leftRest.panelPoint(leftRest.head)
        XCTAssertTrue(leftRest.containsEmptyDodgeZone(headPanel))
        XCTAssertTrue(leftDodging.containsEmptyDodgeZone(headPanel))
        XCTAssertTrue(rightRest.containsEmptyDodgeZone(rightRest.panelPoint(rightRest.head)))
        // Close resting paw area triggers tuck; further out on the desktop keeps normal outstretched reach
        XCTAssertTrue(leftRest.containsEmptyDodgeZone(CGPoint(x: 100, y: leftRest.head.y + 30)))
        XCTAssertFalse(leftRest.containsEmptyDodgeZone(CGPoint(x: 150, y: leftRest.head.y + 20)))
        XCTAssertFalse(rightRest.containsEmptyDodgeZone(CGPoint(x: size.width - 150, y: rightRest.head.y + 20)))
        XCTAssertFalse(leftRest.containsEmptyDodgeZone(CGPoint(x: size.width - 10, y: 10)))
        XCTAssertFalse(rightRest.containsEmptyDodgeZone(CGPoint(x: 10, y: 10)))

        // Drop zone stays accessible from the resting empty head even before expanding
        XCTAssertTrue(leftRest.containsDrop(leftRest.panelPoint(leftRest.mouth)))
        XCTAssertTrue(rightRest.containsDrop(rightRest.panelPoint(rightRest.mouth)))

        for x in stride(from: 0.0, through: Double(size.width), by: 10) {
            for y in stride(from: 0.0, through: Double(size.height), by: 12) {
                let p = CGPoint(x: x, y: y)
                XCTAssertEqual(
                    leftRest.containsEmptyDodgeZone(leftRest.panelPoint(p)),
                    rightRest.containsEmptyDodgeZone(rightRest.panelPoint(p))
                )
            }
        }
    }
}
