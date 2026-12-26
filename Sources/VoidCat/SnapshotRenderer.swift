import AppKit
import SwiftUI
import VoidCatCore

/// Headless macOS SwiftUI ImageRenderer snapshot utility invoked via `VoidCat --render-snapshots <dir>`.
/// Renders 4 states of EdgeShelfRootView at 2x scale onto a split Light + Dark macOS backdrop
/// so CI visually verifies VoidCat visibility, positioning, and layout in every state.
@MainActor
enum SnapshotRenderer {
    static func renderAll(to outputDirPath: String) throws {
        let outputDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let persistence = VoidPersistence(baseDirectory: tempBase)
        let store = VoidStore(persistence: persistence)
        store.settings.soundEnabled = false

        CatPointerTracker.headless = true

        // 1. Idle & Empty: peeking cat tucked at the right edge
        store.isShelfOpen = false
        store.isDragTargeted = false
        store.isSwallowingPulse = false
        try renderSnapshot(
            store: store,
            label: "01 Idle Empty (Right Edge)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("01_idle_empty.png")
        )

        // 2. Swallowing first item: leans out, vortex mouth
        store.swallowText("Hello VoidCat! Swallowing first clipboard item.")
        store.isDragTargeted = true
        try renderSnapshot(
            store: store,
            label: "02 Swallowing (1st Item)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("02_swallowing.png")
        )

        // 3. Open with items: zero-UI orbiting miniatures around the cat
        store.isDragTargeted = false
        store.isSwallowingPulse = false
        if let url = URL(string: "https://github.com/wantlvm-lab/voidcat") {
            store.swallowURL(url)
        }
        store.swallowText("第三张：一张小便签\n环绕在猫身边的\n是内容本身，\n没有工具栏和卡片框。")
        let sampleDir = tempBase.appendingPathComponent("samples", isDirectory: true)
        try? FileManager.default.createDirectory(at: sampleDir, withIntermediateDirectories: true)
        let shotURL = sampleDir.appendingPathComponent("截屏 2026-12-27.png")
        if let png = SnapshotRenderer.sampleScreenshotPNG() {
            try? png.write(to: shotURL)
            store.swallowFiles([shotURL])
        }
        let docURL = sampleDir.appendingPathComponent("发射计划.pdf")
        try? Data("%PDF-1.4 sample".utf8).write(to: docURL)
        store.swallowFiles([docURL])
        let folderURL = sampleDir.appendingPathComponent("素材文件夹", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        store.swallowFiles([folderURL])
        store.isSwallowingPulse = false
        store.isShelfOpen = true
        try renderSnapshot(
            store: store,
            label: "03 Open (Orbiting Miniatures)",
            panelSize: EdgeShelfRootView.expandedPanelSize(for: store.items.count),
            to: outputDir.appendingPathComponent("03_open_with_items.png")
        )

        // 4. Open while empty: ONLY a delicate frameless "空" floating above the cat's ears
        for id in store.items.map(\.id) {
            store.removeItem(id: id)
        }
        store.isSwallowingPulse = false
        assert(!store.isShelfOpen, "Shelf must auto-collapse when last item is deleted")
        store.isShelfOpen = true
        try renderSnapshot(
            store: store,
            label: "04 Open Empty (Floating 空)",
            panelSize: EdgeShelfRootView.expandedPanelSize(for: store.items.count),
            to: outputDir.appendingPathComponent("04_open_empty_pill.png")
        )

        // 5. Distance poses comparison strip: Idle / Near / Far / Open
        try renderDistanceStrip(to: outputDir.appendingPathComponent("05_distance_poses.png"))
        try renderBellyAndBurpStrip(to: outputDir.appendingPathComponent("06_belly_and_burp.png"))

        // 7. Settings window content in Simplified Chinese and English, to verify layout.
        try renderSettings(language: .zhHans, to: outputDir.appendingPathComponent("07_settings_zh.png"))
        try renderSettings(language: .en, to: outputDir.appendingPathComponent("08_settings_en.png"))
        try renderSettings(language: .de, to: outputDir.appendingPathComponent("09_settings_de.png"))
        try renderSettings(language: .ar, to: outputDir.appendingPathComponent("10_settings_ar.png"))
    }

    private static func renderBellyAndBurpStrip(to url: URL) throws {
        let samples: [(String, VoidCatPose)] = [
            ("0 items (Slim)", VoidCatPose(emerge: 0.65, belly: 0.0, eyeWide: 0.85, pupilX: -0.5)),
            ("3 items (Plump)", VoidCatPose(emerge: 0.65, belly: 0.50, eyeWide: 0.85, pupilX: -0.5)),
            ("6+ Plump + Grab", VoidCatPose(emerge: 0.72, pawReach: 0.92, effort: 0.90, belly: 1.0, eyeWide: 0.90, pupilX: -0.5)),
            ("Full Burp!", VoidCatPose(emerge: 0.68, burpProgress: 0.48, belly: 1.15, eyeWide: 0.60, purr: 0.92, mouthOpen: 0.42, pupilX: -0.3)),
        ]
        let strip = HStack(spacing: 14) {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, item in
                VStack(spacing: 8) {
                    Text(item.0)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(white: 0.20))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.92)))
                    ZStack(alignment: .leading) {
                        VStack(spacing: 0) {
                            Color(red: 0.89, green: 0.92, blue: 0.96)
                            Color(red: 0.14, green: 0.15, blue: 0.18)
                        }
                        Canvas { context, size in
                            VoidCatArtist.draw(pose: item.1, in: &context, size: size)
                        }
                        .scaleEffect(x: -1, y: 1)
                        .shadow(color: Color.white.opacity(0.55), radius: 0.9, x: 0, y: 0)
                        .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                    }
                    .frame(width: CatPointerTracker.slotWidth + 10, height: CatPointerTracker.slotHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
                }
            }
        }
        .padding(18)
        .background(Color(red: 0.95, green: 0.96, blue: 0.98))

        let renderer = ImageRenderer(content: strip)
        renderer.scale = 2.0
        guard let cg = renderer.cgImage else {
            throw NSError(domain: "VoidCatSnapshot", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to render belly strip"])
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode belly strip"])
        }
        try data.write(to: url)
    }

    private static func renderDistanceStrip(to url: URL) throws {
        let states: [(String, VoidCatPose)] = [
            ("Near (0.24)", VoidCatPose(emerge: 0.24, pawReach: 0.0, effort: 0.0, headTilt: -2.0, eyeWide: 0.55, earPerk: 0.6, pupilX: -0.15, pupilY: 0.0)),
            ("Mid (0.50)", VoidCatPose(emerge: 0.50, pawReach: 0.50, effort: 0.0, headTilt: -5.5, headShiftX: -4.0, eyeWide: 0.80, earPerk: 0.55, pupilX: -0.85, pupilY: -0.1)),
            ("Far Grab!", VoidCatPose(emerge: 0.76, pawReach: 1.0, effort: 1.0, pawAimY: -0.15, headTilt: -8.5, headShiftX: -7.0, eyeWide: 0.90, earPerk: 0.35, pupilX: -1.0, pupilY: -0.15)),
            ("Open (1.0)", VoidCatPose(emerge: 1.0, pawReach: 0.85, effort: 0.0, eyeWide: 1.0, earPerk: 0.35, pupilX: -0.65, pupilY: 0.05))
        ]
        let strip = HStack(spacing: 16) {
            ForEach(0..<states.count, id: \.self) { idx in
                let (title, pose) = states[idx]
                VStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.black.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.92)))
                    ZStack(alignment: .leading) {
                        VStack(spacing: 0) {
                            Color(red: 0.90, green: 0.92, blue: 0.96)
                            Color(red: 0.11, green: 0.12, blue: 0.15)
                        }
                        Canvas { ctx, size in
                            VoidCatArtist.draw(pose: pose, in: &ctx, size: size)
                        }
                        .scaleEffect(x: -1, y: 1)
                        .shadow(color: Color.white.opacity(0.55), radius: 0.9)
                        .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                    }
                    .frame(width: CatPointerTracker.slotWidth + 10, height: CatPointerTracker.slotHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.15), lineWidth: 1))
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.95, green: 0.96, blue: 0.98))

        let renderer = ImageRenderer(content: strip)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 2)
        }
        try png.write(to: url)
    }



    private static func renderSettings(language: VoidLanguage, to url: URL) throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatSettingsSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }
        let store = VoidStore(persistence: VoidPersistence(baseDirectory: tempBase))
        store.settings.language = language
        // Grouped Form is AppKit-backed, so ImageRenderer draws it blank. Host it in a real
        // (offscreen) window and capture the view hierarchy instead.
        let hosting = NSHostingView(rootView: SettingsView(store: store, launchModel: LaunchAtLoginModel()))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(domain: "VoidCatSnapshot", code: 7, userInfo: [NSLocalizedDescriptionKey: "Failed to render settings"])
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to encode settings"])
        }
        try data.write(to: url)
    }

    /// A small colourful sample "screenshot" so the image miniature shows real pixels.
    private static func sampleScreenshotPNG() -> Data? {
        let size = NSSize(width: 320, height: 220)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(colors: [
            NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.95, alpha: 1),
            NSColor(calibratedRed: 0.55, green: 0.30, blue: 0.90, alpha: 1),
            NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.35, alpha: 1),
        ])?.draw(in: NSRect(origin: .zero, size: size), angle: -35)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: 225, y: 135, width: 52, height: 52)).fill()
        NSColor(calibratedWhite: 0.1, alpha: 0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 26, width: 180, height: 18), xRadius: 6, yRadius: 6).fill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 54, width: 120, height: 14), xRadius: 6, yRadius: 6).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func renderSnapshot(
        store: VoidStore,
        label: String,
        panelSize: CGSize,
        to fileURL: URL
    ) throws {
        let view = SnapshotStageView(store: store, label: label, panelSize: panelSize)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0

        guard let cgImage = renderer.cgImage else {
            throw NSError(
                domain: "VoidCat.SnapshotRenderer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to render CGImage for \(label)"]
            )
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "VoidCat.SnapshotRenderer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(label)"]
            )
        }
        try pngData.write(to: fileURL, options: .atomic)
    }
}

private struct SnapshotStageView: View {
    @ObservedObject var store: VoidStore
    let label: String
    let panelSize: CGSize

    var body: some View {
        let stageWidth = max(panelSize.width + 48, 360)
        let stageHeight = panelSize.height + 56

        ZStack(alignment: .trailing) {
            // Split Light (top) + Dark (bottom) macOS desktop backdrop to verify contrast on both
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(red: 0.94, green: 0.95, blue: 0.97), Color(red: 0.87, green: 0.89, blue: 0.93)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.11, blue: 0.14), Color(red: 0.05, green: 0.06, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            // Label badge in top-left
            VStack {
                HStack {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.black.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.85)))
                        .padding(10)
                    Spacer()
                }
                Spacer()
            }

            // Simulated screen right edge + EdgeShelfRootView flush against it
            EdgeShelfRootView(
                store: store,
                onVerticalDrag: { _ in },
                onVerticalDragEnded: {}
            )
            .frame(width: panelSize.width, height: panelSize.height)
            .overlay(
                Rectangle()
                    .fill(Color.red.opacity(0.35))
                    .frame(width: 2),
                alignment: .trailing
            )
        }
        .frame(width: stageWidth, height: stageHeight)
    }


}
