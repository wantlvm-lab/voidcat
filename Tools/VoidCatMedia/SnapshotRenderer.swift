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
        if CommandLine.arguments.contains("--fullbody-preview") {
            try renderFullBodyPreview(to: outputDir)
            return
        }
        if CommandLine.arguments.contains("--scruff-preview") {
            try renderScruffPreview(to: outputDir)
            return
        }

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

        // Multi-select preview (⌘+Click on 3 items) + real stacked batch drag previews
        for idx in [0, 2, 4] where idx < store.items.count {
            store.toggleSelection(id: store.items[idx].id)
        }
        try renderSnapshot(
            store: store,
            label: "14 Multi-Select (⌘+Click 3 items)",
            panelSize: EdgeShelfRootView.expandedPanelSize(for: store.items.count),
            to: outputDir.appendingPathComponent("14_multi_select.png")
        )
        try renderBatchDragPreviewStrip(
            items: Array(store.items.prefix(5)),
            to: outputDir.appendingPathComponent("15_batch_drag_preview.png")
        )
        store.clearSelection()

        // Compact closed state with duplicate-file toast (verifies zero top/side clipping in 200×228 panel)
        store.isShelfOpen = false
        store.toastMessage = L10n.t(.movedToTop, language: .zhHans)
        try renderSnapshot(
            store: store,
            label: "16 Compact Toast (Unclipped)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("16_compact_toast.png")
        )
        store.toastMessage = nil
        store.isShelfOpen = true

        // Orange tabby: same live view, switched through the persisted setting.
        store.setCatStyle(.orangeTabby)
        store.isShelfOpen = true
        try renderSnapshot(
            store: store,
            label: "11 Orange Tabby Open (6 items)",
            panelSize: EdgeShelfRootView.expandedPanelSize(for: store.items.count),
            to: outputDir.appendingPathComponent("11_orange_open.png")
        )

        // The snapshot stage simulates a right-hand screen edge; use it so the tucked body is clipped as on screen.
        let closedOriginalSide = store.settings.edgeSide
        store.settings.edgeSide = .right
        store.isShelfOpen = false
        try renderSnapshot(
            store: store,
            label: "12 Orange Tabby Closed (6 items)",
            panelSize: CGSize(width: EdgeShelfRootView.compactPanelWidth, height: EdgeShelfRootView.compactPanelHeight),
            to: outputDir.appendingPathComponent("12_orange_closed.png")
        )
        store.settings.edgeSide = closedOriginalSide

        let originalSide = store.settings.edgeSide
        store.settings.edgeSide = .right
        store.isShelfOpen = true
        let removedForThree = Array(store.items.prefix(3))
        store.items.removeFirst(min(3, store.items.count))
        try renderSnapshot(
            store: store,
            label: "13 Orange Tabby Right (3 items)",
            panelSize: EdgeShelfRootView.expandedPanelSize(for: store.items.count),
            to: outputDir.appendingPathComponent("13_orange_right_three.png")
        )
        store.items.insert(contentsOf: removedForThree, at: 0)
        store.settings.edgeSide = originalSide
        store.setCatStyle(.classicBlack)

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

        try renderOrangePoses(to: outputDir.appendingPathComponent("14_orange_poses.png"))
        try renderOrangeGrowth(to: outputDir.appendingPathComponent("15_orange_growth.png"))
        try renderMenuBarIcons(to: outputDir.appendingPathComponent("16_menu_bar_icons.png"))

        // 7. Settings window content in Simplified Chinese and English, to verify layout.
        try renderClassicPaws(to: outputDir.appendingPathComponent("17_black_paws.png"))
        try renderSettings(language: .zhHans, to: outputDir.appendingPathComponent("07_settings_zh.png"))
        try renderSettings(language: .en, to: outputDir.appendingPathComponent("08_settings_en.png"))
        try renderSettings(language: .de, to: outputDir.appendingPathComponent("09_settings_de.png"))
        try renderSettings(language: .ar, to: outputDir.appendingPathComponent("10_settings_ar.png"))
        try renderWelcome(language: .zhHans, to: outputDir.appendingPathComponent("17_welcome_zh.png"))
        try renderWelcome(language: .en, to: outputDir.appendingPathComponent("18_welcome_en.png"))
        try renderEmptyDodgeSheet(to: outputDir.appendingPathComponent("19_empty_dodge_sheet.png"))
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



    private static func renderClassicPaws(to url: URL) throws {
        var samples: [(String, VoidCatPose, Bool, Bool)] = []
        for n in 0...6 {
            samples.append(("\(n) items · relaxed", VoidCatPose(emerge: 0.85, pawReach: 0.85, belly: Double(n) / 6, eyeWide: 0.85), false, false))
        }
        for n in 0...6 {
            samples.append(("\(n) items · grab", VoidCatPose(emerge: 0.76, pawReach: 1, effort: 1, pawAimY: -0.15, belly: Double(n) / 6, headTilt: -8.5, headShiftX: -7, eyeWide: 0.9), true, true))
        }
        samples.append(("Near", VoidCatPose(emerge: 0.24, pawReach: 0.24, eyeWide: 0.55), true, false))
        samples.append(("Mid", VoidCatPose(emerge: 0.50, pawReach: 0.50, eyeWide: 0.8), false, true))
        samples.append(("Spit out", VoidCatPose(emerge: 1, pawReach: 0.85, belly: 0.5, eyeWide: 1, mouthOpen: 0.72), true, false))
        samples.append(("Transition", VoidCatPose(emerge: 0.85, pawReach: 0.9, effort: 0.33, belly: 0.5, eyeWide: 0.85), false, true))
        samples.append(("Grab upward", VoidCatPose(emerge: 0.76, pawReach: 1, effort: 1, pawAimY: -1, belly: 1, headTilt: -8.5, headShiftX: -7), true, false))
        samples.append(("Grab downward", VoidCatPose(emerge: 0.76, pawReach: 1, effort: 1, pawAimY: 1, belly: 0.3), false, true))
        samples.append(("Thumbnail", VoidCatPose(emerge: 1, pawReach: 0.65, belly: 0.25, eyeWide: 0.85), true, false))

        let columns = 7
        let rows = (samples.count + columns - 1) / columns
        let grid = VStack(spacing: 10) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(0..<columns, id: \.self) { col in
                        let index = row * columns + col
                        if index < samples.count {
                            let sample = samples[index]
                            VStack(spacing: 5) {
                                Text(sample.0)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.black)
                                ZStack {
                                    sample.3 ? Color(red: 0.09, green: 0.10, blue: 0.12) : Color(red: 0.91, green: 0.93, blue: 0.96)
                                    if index == samples.count - 1 {
                                        VoidCatStylePreview(style: .classicBlack)
                                    } else {
                                        Canvas { ctx, size in
                                            VoidCatArtist.draw(pose: sample.1, in: &ctx, size: size)
                                        }
                                        .scaleEffect(x: sample.2 ? 1 : -1, y: 1)
                                        .shadow(color: Color.white.opacity(0.55), radius: 0.9)
                                    }
                                }
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 2
        guard let cg = renderer.cgImage else {
            throw NSError(domain: "VoidCatSnapshot", code: 17)
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 17)
        }
        try data.write(to: url)
    }

    private static func orangePose(_ make: (inout VoidCatPose) -> Void) -> VoidCatPose {
        var pose = VoidCatPose()
        pose.catStyle = .orangeTabby
        make(&pose)
        return pose
    }

    private static func renderOrangePoses(to url: URL) throws {
        let samples: [(String, VoidCatPose)] = [
            ("Idle peek", orangePose { $0.emerge = 0.24 }),
            ("Inhale", orangePose { $0.emerge = 0.62; $0.mouthOpen = 1; $0.eyeWide = 1; $0.suctionPhase = 0.3; $0.belly = 0.3 }),
            ("Spit out", orangePose { $0.emerge = 1; $0.mouthOpen = 0.72; $0.eyeWide = 1; $0.pawReach = 0.85; $0.belly = 0.5 }),
            ("Burp (6)", orangePose { $0.emerge = 0.62; $0.belly = 1.15; $0.burpProgress = 0.48; $0.eyeWide = 0.42; $0.purr = 0.92; $0.mouthOpen = 0.42 }),
            ("Digest", orangePose { $0.emerge = 0.56; $0.purr = 1; $0.headTilt = 5; $0.belly = 0.08 }),
            ("Far grab (6)", orangePose { $0.emerge = 0.76; $0.pawReach = 1; $0.effort = 1; $0.pawAimY = -0.15; $0.belly = 1; $0.eyeWide = 0.7 }),
            ("Blink", orangePose { $0.emerge = 0.65; $0.blink = 1; $0.belly = 0.2 }),
            ("Relaxed reach", orangePose { $0.emerge = 0.65; $0.pawReach = 0.85; $0.eyeWide = 0.85; $0.pupilX = -0.5; $0.belly = 0.5 }),
        ]
        try renderOrangeGrid(samples, columns: 4, to: url)
    }

    private static func renderOrangeGrowth(to url: URL) throws {
        let samples: [(String, VoidCatPose)] = (0...6).filter { $0 % 2 == 0 || $0 == 3 }.map { n in
            ("\(n) items", orangePose {
                $0.emerge = 0.85
                $0.belly = Double(n) / 6.0
                $0.pawReach = 0.85
                $0.eyeWide = 0.85
                $0.pupilX = -0.4
            })
        }
        try renderOrangeGrid(samples, columns: samples.count, to: url)
    }

    private static func renderOrangeGrid(_ samples: [(String, VoidCatPose)], columns: Int, to url: URL) throws {
        let rows = (samples.count + columns - 1) / columns
        let grid = VStack(spacing: 12) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(0..<columns, id: \.self) { col in
                        let index = row * columns + col
                        if index < samples.count {
                            let sample = samples[index]
                            VStack(spacing: 6) {
                                Text(sample.0)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.black.opacity(0.78))
                                ZStack(alignment: .topLeading) {
                                    VStack(spacing: 0) {
                                        Color(red: 0.92, green: 0.93, blue: 0.95)
                                        Color(red: 0.12, green: 0.13, blue: 0.16)
                                    }
                                    Canvas { ctx, size in
                                        VoidCatArtist.draw(pose: sample.1, in: &ctx, size: size)
                                    }
                                    .shadow(color: OrangeTabby.cream.opacity(0.55), radius: 0.9)
                                    if sample.1.belly > 0.1 {
                                        let pos = VoidCatArtist.headTopBadgePosition(
                                            pose: sample.1,
                                            size: CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight),
                                            edgeSide: .right
                                        )
                                        Text("\(max(1, Int((sample.1.belly * 6).rounded())))")
                                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                            .foregroundColor(OrangeTabby.cream)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule()
                                                    .fill(OrangeTabby.ink)
                                                    .overlay(Capsule().stroke(OrangeTabby.cream, lineWidth: 1.3))
                                            )
                                            .position(pos)
                                    }
                                }
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.96, green: 0.95, blue: 0.93))

        let renderer = ImageRenderer(content: grid)
        renderer.scale = 2
        guard let cg = renderer.cgImage else {
            throw NSError(domain: "VoidCatSnapshot", code: 11, userInfo: [NSLocalizedDescriptionKey: "Failed to render orange tabby poses"])
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 12, userInfo: [NSLocalizedDescriptionKey: "Failed to encode orange tabby poses"])
        }
        try data.write(to: url)
    }

    private static func renderBatchDragPreviewStrip(items: [VoidItem], to url: URL) throws {
        let previews = items.map { item -> (String, NSImage, NSSize) in
            let (img, sz) = DraggableHostingContainer<EmptyView>.makeBatchDragPreview(for: item)
            return (item.title, img, sz)
        }
        let view = VStack(alignment: .leading, spacing: 14) {
            Text("Batch Drag Preview (Per-Item Thumbnails + Pile Stack)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.primary)

            HStack(spacing: 24) {
                // Individual item previews
                HStack(spacing: 12) {
                    ForEach(Array(previews.enumerated()), id: \.offset) { _, entry in
                        VStack(spacing: 5) {
                            Image(nsImage: entry.1)
                                .resizable()
                                .frame(width: entry.2.width, height: entry.2.height)
                                .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                            Text(entry.0)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .frame(width: 72)
                        }
                    }
                }

                Divider().frame(height: 80)

                // Simulated macOS pile stack with red count badge
                ZStack(alignment: .topLeading) {
                    ForEach(Array(previews.prefix(4).enumerated().reversed()), id: \.offset) { idx, entry in
                        Image(nsImage: entry.1)
                            .resizable()
                            .frame(width: entry.2.width, height: entry.2.height)
                            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                            .offset(x: CGFloat(idx) * 5, y: -CGFloat(idx) * 4)
                    }
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 48, y: 46)
                }
                .frame(width: 96, height: 84)
            }
        }
        .padding(18)
        .background(Color(red: 0.14, green: 0.15, blue: 0.18))
        .environment(\.colorScheme, .dark)
        try writeView(view, to: url)
    }

    private static func renderMenuBarIcons(to url: URL) throws {
        let size = NSSize(width: 240, height: 100)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor(white: 0.94, alpha: 1).setFill()
            NSRect(x: 0, y: 50, width: 240, height: 50).fill()
            NSColor(white: 0.12, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 240, height: 50).fill()

            let orange = MenuBarController.snapshotMenuBarIcon(style: .orangeTabby)
            let classic = MenuBarController.snapshotMenuBarIcon(style: .classicBlack)
            for y in [CGFloat(7), CGFloat(57)] {
                orange.draw(in: NSRect(x: 30, y: y, width: 36, height: 36))
                orange.draw(in: NSRect(x: 85, y: y + 9, width: 18, height: 18))
                let renderer = ImageRenderer(content: VoidCatStylePreview(style: .orangeTabby, size: CGSize(width: 36, height: 36)))
                renderer.scale = 2
                renderer.nsImage?.draw(in: NSRect(x: 125, y: y, width: 36, height: 36))
                if y > 50 {
                    classic.draw(in: NSRect(x: 185, y: y, width: 36, height: 36))
                } else {
                    let tinted = NSImage(size: classic.size, flipped: false) { rect in
                        classic.draw(in: rect)
                        NSColor.white.set()
                        rect.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: 185, y: y, width: 36, height: 36))
                }
            }
            return true
        }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 16, userInfo: [NSLocalizedDescriptionKey: "Failed to render menu bar icons"])
        }
        try png.write(to: url)
    }

    private static func renderSettings(language: VoidLanguage, to url: URL) throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatSettingsSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }
        let store = VoidStore(persistence: VoidPersistence(baseDirectory: tempBase))
        store.settings.language = language
        if language == .de {
            store.settings.catStyle = .orangeTabby
        }
        // Grouped Form is AppKit-backed, so ImageRenderer draws it blank. Host it in a real
        // (offscreen) window and capture the view hierarchy instead.
        let hosting = NSHostingView(rootView: SettingsView(store: store, launchModel: LaunchAtLoginModel()))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 540, height: 745),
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

    private static func renderWelcome(language: VoidLanguage, to url: URL) throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatWelcomeSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }
        let store = VoidStore(persistence: VoidPersistence(baseDirectory: tempBase))
        store.settings.language = language
        let view = WelcomeView(store: store, onGetStarted: {})
            .environment(\.colorScheme, .dark)
        try writeView(view, to: url)
    }

    private static func renderEmptyDodgeSheet(to url: URL) throws {
        let rows: [(String, VoidCatStyle, VoidEdgeSide)] = [
            ("Black · Right", .classicBlack, .right),
            ("Orange · Right", .orangeTabby, .right),
            ("Black · Left", .classicBlack, .left),
            ("Orange · Left", .orangeTabby, .left),
        ]
        let states: [(String, VoidCatPose)] = [
            ("Normal / Far (0.36+paw)", VoidCatPose(emerge: 0.36, pawReach: 0.74, eyeWide: 0.62, earPerk: 0.05, pupilX: -0.35)),
            ("Close Dodge (Solid)", VoidCatPose(emerge: VoidCatInteractionGeometry.emptyRestingEmerge, pawReach: 0.0, eyeWide: 0.48, earPerk: -0.14, pupilX: -0.15, emptyDodge: 1.0)),
            ("Drag Awake (0.62)", VoidCatPose(emerge: 0.62, pawReach: 0.0, eyeWide: 1.0, earPerk: 0.30, mouthOpen: 1.0, pupilX: -1.0, suctionPhase: 0.3)),
        ]
        let sheet = VStack(alignment: .leading, spacing: 12) {
            Text("Empty-Pocket Solid Close-Range Tuck (Light + Dark + Simulated Scrollbar & Button)")
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.16))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    Text(row.0)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundColor(Color(white: 0.22))
                        .frame(width: 96, alignment: .leading)
                    ForEach(Array(states.enumerated()), id: \.offset) { _, st in
                        var p = st.1
                        p.catStyle = row.1
                        let isLeft = row.2 == .left
                        let isOrange = row.1 == .orangeTabby
                        return VStack(spacing: 4) {
                            Text(st.0)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(Color(white: 0.25))
                            ZStack(alignment: isLeft ? .leading : .trailing) {
                                VStack(spacing: 0) {
                                    Color(red: 0.93, green: 0.94, blue: 0.96)
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                }
                                // Simulated edge UI (scrollbar + text lines + close button) to verify visibility & pass-through clarity.
                                VStack(alignment: isLeft ? .leading : .trailing, spacing: 12) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.blue.opacity(0.65))
                                        .frame(width: 44, height: 14)
                                        .padding(isLeft ? .leading : .trailing, 18)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.orange.opacity(0.75))
                                        .frame(width: 30, height: 14)
                                        .padding(isLeft ? .leading : .trailing, 22)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.green.opacity(0.70))
                                        .frame(width: 52, height: 14)
                                        .padding(isLeft ? .leading : .trailing, 18)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeft ? .leading : .trailing)

                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.gray.opacity(0.65))
                                    .frame(width: 6, height: 68)
                                    .padding(isLeft ? .leading : .trailing, 4)

                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: p, in: &ctx, size: size)
                                }
                                .scaleEffect(x: isLeft ? -1 : 1, y: 1)
                                .shadow(color: isOrange ? OrangeTabby.cream.opacity(0.45) : Color.white.opacity(0.48), radius: 1.0)
                                .shadow(color: Color.black.opacity(0.18), radius: 3.2, y: 1.8)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)

                                if p.emptyDodge > 0.5 {
                                    VStack {
                                        HStack {
                                            if !isLeft { Spacer() }
                                            EmptyDodgeOptionHintPill(
                                                text: L10n.t(.emptyDodgeOptionHint, language: .zhHans),
                                                catStyle: row.1
                                            )
                                            if isLeft { Spacer() }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.top, 4)
                                        Spacer()
                                    }
                                }

                                Rectangle()
                                    .fill(Color.red.opacity(0.5))
                                    .frame(width: 2)
                            }
                            .frame(width: CatPointerTracker.slotWidth + 6, height: CatPointerTracker.slotHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.96, green: 0.96, blue: 0.98))
        try writeView(sheet, to: url)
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

    private static func renderFullBodyPreview(to outputDir: URL) throws {
        // Sheet 1: Continuous progression from Docked Peek → Unclipped Horizontal → Pull 35% → Pull 70% → Lifted → Swinging
        let progression = FullBodyProgressionSheet()
        try writeView(
            progression,
            to: outputDir.appendingPathComponent("fullbody_01_progression.png")
        )

        // Sheet 2: Belly growth (0 / 3 / 6 items) in both horizontal full body & scruff-lifted,
        // across both skins on Light + Dark split backdrops, plus mirrored Left-edge check.
        let bellySheet = FullBodyBellyAndContrastSheet()
        try writeView(
            bellySheet,
            to: outputDir.appendingPathComponent("fullbody_02_belly_and_contrast.png")
        )

        // Sheet 3: Fine-grained continuous distance sweep (0.24 → 0.34 → 0.42 → 0.50 → 0.62 → 0.76 → 1.0)
        // verifying the near bezel-gripping arm transitions smoothly from hidden → clean forearm → gripping paw.
        let distanceSweep = DistanceGripSweepSheet()
        try writeView(
            distanceSweep,
            to: outputDir.appendingPathComponent("fullbody_03_distance_sweep.png")
        )

        // Sheet 4: Always-out reaching & playful mouse-snatching showcase across both skins.
        let mousePlay = MousePlayShowcaseSheet()
        try writeView(
            mousePlay,
            to: outputDir.appendingPathComponent("fullbody_04_mouse_play.png")
        )

        // Sheet 5: Mid-air vertical free-fall & side-edge re-emergence showcase across both skins.
        let freeFall = FreeFallReemergeSheet()
        try writeView(
            freeFall,
            to: outputDir.appendingPathComponent("fullbody_05_freefall_reemerge.png")
        )

        // Sheet 6: Classic Black VoidCat eating (inhale + gulp sparkle) & burp VFX contrast on light/dark/split backdrops.
        let blackVFX = BlackCatVFXSheet()
        try writeView(
            blackVFX,
            to: outputDir.appendingPathComponent("fullbody_06_black_vfx.png")
        )

        // Sheet 7: Shake-to-Dizzy expression + orbiting stars VFX (both skins, light/dark/split, lifted & docked)
        // + smooth cross-side mid-air turnaround preview.
        let dizzySheet = DizzyAndTurnaroundSheet()
        try writeView(
            dizzySheet,
            to: outputDir.appendingPathComponent("fullbody_07_dizzy.png")
        )

        // Sheet 8: Idle cursor sleep lifecycle (Drowsy → Deep Sleep Zzz on Pure Light / Pure Dark / Split → Wake-up).
        let sleepSheet = SleepAndWakeSheet()
        try writeView(
            sleepSheet,
            to: outputDir.appendingPathComponent("fullbody_08_sleep.png")
        )
    }

    private static func writeView<V: View>(_ view: V, to url: URL, scale: CGFloat = 2.0) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let cg = renderer.cgImage else {
            throw NSError(domain: "VoidCatSnapshot", code: 21, userInfo: [NSLocalizedDescriptionKey: "Failed to render \(url.lastPathComponent)"])
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatSnapshot", code: 22, userInfo: [NSLocalizedDescriptionKey: "Failed to encode \(url.lastPathComponent)"])
        }
        try data.write(to: url, options: .atomic)
    }

    private static func renderScruffPreview(to outputDir: URL) throws {
        // Render BOTH the unified progression/belly sheets AND individual scruff cards from the single unified model.
        try renderFullBodyPreview(to: outputDir)
        let samples: [(String, VoidCatStyle, Double, Double, Double, Bool)] = [
            ("black-slim", .classicBlack, 0, 1.0, 0, false),
            ("black-full", .classicBlack, 1.0, 1.0, 0, false),
            ("orange-slim", .orangeTabby, 0, 1.0, 0, false),
            ("orange-full", .orangeTabby, 1.0, 1.0, 0, false),
            ("black-swing-right", .classicBlack, 0.2, 1.0, -15, false),
            ("orange-swing-left", .orangeTabby, 1.0, 1.0, 15, true),
            ("orange-pull-half", .orangeTabby, 0.35, 0.50, 0, false),
            ("black-pull-half", .classicBlack, 0.35, 0.50, 0, true),
        ]
        for (name, style, belly, carry, swing, mirrorLeft) in samples {
            var pose = VoidCatPose()
            pose.catStyle = style
            pose.belly = belly
            pose.carry = carry
            pose.carrySwing = swing
            pose.eyeWide = carry > 0.7 ? 0.45 : 0.65
            pose.pupilX = -0.35
            let view = ScruffPreviewCard(pose: pose, title: name, mirrorLeft: mirrorLeft)
            try writeView(view, to: outputDir.appendingPathComponent("scruff-\(name).png"))
        }
    }

}


private struct FullBodyCardSpec {
    let title: String
    let pose: VoidCatPose
    let anchor: CGPoint
    let alignToScruff: Bool
    /// When non-nil, clips the cat at x <= screenEdgeX to simulate the right screen bezel.
    let screenEdgeX: CGFloat?
    /// Optional unclipped dashed screen-edge reference line (for full-body horizontal inspection).
    var guideEdgeX: CGFloat? = nil
    let showDockedRestLimb: Bool
    let mirrorLeft: Bool
    let splitBackdrop: Bool
}

private struct FullBodyCardView: View {
    let spec: FullBodyCardSpec
    var cardSize: CGSize = CGSize(width: 288, height: 356)

    var body: some View {
        let orange = spec.pose.catStyle == .orangeTabby
        VStack(spacing: 6) {
            Text(spec.title)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundColor(Color(white: 0.18))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.92)))

            ZStack(alignment: .topLeading) {
                if spec.splitBackdrop {
                    VStack(spacing: 0) {
                        Color(red: 0.91, green: 0.93, blue: 0.96)
                        Color(red: 0.11, green: 0.12, blue: 0.15)
                    }
                } else {
                    Color(red: 0.93, green: 0.94, blue: 0.96)
                }

                Canvas { context, size in
                    var ctx = context
                    if let edgeX = spec.screenEdgeX {
                        ctx.clip(to: Path(CGRect(x: 0, y: 0, width: edgeX, height: size.height)))
                    }
                    let refEdgeX = spec.screenEdgeX ?? spec.guideEdgeX
                    let bezelOffset: CGFloat? = refEdgeX.map { edgeX in
                        spec.alignToScruff ? 74 : (edgeX - spec.anchor.x)
                    }
                    VoidCatFullBodyArtist.draw(
                        pose: spec.pose,
                        in: &ctx,
                        anchor: spec.anchor,
                        alignToScruff: spec.alignToScruff,
                        showDockedRestLimb: spec.showDockedRestLimb,
                        bezelFromHead: bezelOffset
                    )
                }
                .scaleEffect(x: spec.mirrorLeft ? -1 : 1, y: 1)
                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                .shadow(color: orange ? OrangeTabby.cream.opacity(0.16) : Color.white.opacity(0.24), radius: 2.2)
                .shadow(color: Color.black.opacity(0.16), radius: 3.5, y: 2)

                if let edgeX = spec.screenEdgeX ?? spec.guideEdgeX {
                    let drawnX = spec.mirrorLeft ? (cardSize.width - edgeX) : edgeX
                    let isClipping = spec.screenEdgeX != nil
                    Path { p in
                        p.move(to: CGPoint(x: drawnX, y: 0))
                        p.addLine(to: CGPoint(x: drawnX, y: cardSize.height))
                    }
                    .stroke(
                        isClipping ? Color.red.opacity(0.45) : Color.red.opacity(0.24),
                        style: StrokeStyle(lineWidth: isClipping ? 1.5 : 1.1, dash: [5, 4])
                    )
                }
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.black.opacity(0.12), lineWidth: 1)
            )
        }
    }
}

private struct FullBodyProgressionSheet: View {
    private func rowSpecs(style: VoidCatStyle) -> [FullBodyCardSpec] {
        let edgeX: CGFloat = 246
        func makePose(_ config: (inout VoidCatPose) -> Void) -> VoidCatPose {
            var p = VoidCatPose()
            p.catStyle = style
            p.belly = 0.25
            p.eyeWide = 0.72
            p.pupilX = -0.35
            config(&p)
            return p
        }
        return [
            FullBodyCardSpec(
                title: "1. 停靠常态探头 (0%)",
                pose: makePose { $0.emerge = 0.35; $0.carry = 0; $0.pawReach = 0 },
                anchor: CGPoint(x: edgeX - 58, y: 146),
                alignToScruff: false,
                screenEdgeX: edgeX,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: true
            ),
            FullBodyCardSpec(
                title: "2. 停靠展开伸爪 (同体未裁切)",
                pose: makePose { $0.emerge = 0.85; $0.carry = 0; $0.pawReach = 0.85; $0.eyeWide = 0.85 },
                anchor: CGPoint(x: 82, y: 144),
                alignToScruff: false,
                screenEdgeX: nil,
                guideEdgeX: 164,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "3. 拖出 35%",
                pose: makePose { $0.emerge = 0.80; $0.carry = 0.35; $0.eyeWide = 0.65 },
                anchor: CGPoint(x: edgeX - 96, y: 124),
                alignToScruff: true,
                screenEdgeX: edgeX,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "4. 拖出 70%",
                pose: makePose { $0.emerge = 0.60; $0.carry = 0.70; $0.eyeWide = 0.55 },
                anchor: CGPoint(x: edgeX - 116, y: 88),
                alignToScruff: true,
                screenEdgeX: edgeX,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "5. 后颈拎起 (100%)",
                pose: makePose { $0.carry = 1.0; $0.eyeWide = 0.45 },
                anchor: CGPoint(x: 150, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: true
            ),
            FullBodyCardSpec(
                title: "6. 拎起惯性摆动",
                pose: makePose { $0.carry = 1.0; $0.carrySwing = -15; $0.eyeWide = 0.50 },
                anchor: CGPoint(x: 144, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("VoidCat 统一全身猫模型 — 连续姿态演变（同一骨架，无交叉淡化）")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.classicBlack, VoidCatStyle.orangeTabby], id: \.self) { style in
                HStack(spacing: 12) {
                    ForEach(Array(rowSpecs(style: style).enumerated()), id: \.offset) { _, spec in
                        FullBodyCardView(spec: spec)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
    }
}

private struct FullBodyBellyAndContrastSheet: View {
    private func rowSpecs(style: VoidCatStyle) -> [FullBodyCardSpec] {
        func makePose(carry: Double, belly: Double, mirror: Bool = false) -> VoidCatPose {
            var p = VoidCatPose()
            p.catStyle = style
            p.carry = carry
            p.belly = belly
            p.emerge = carry < 0.5 ? 0.85 : 0.4
            p.pawReach = carry < 0.5 ? 0.78 : 0
            p.eyeWide = carry < 0.5 ? 0.82 : 0.48
            p.pupilX = -0.35
            return p
        }
        return [
            FullBodyCardSpec(
                title: "全身水平 · 0件(瘦)",
                pose: makePose(carry: 0, belly: 0.0),
                anchor: CGPoint(x: 82, y: 142),
                alignToScruff: false,
                screenEdgeX: nil,
                guideEdgeX: 164,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "全身水平 · 6件(圆肚)",
                pose: makePose(carry: 0, belly: 1.0),
                anchor: CGPoint(x: 82, y: 136),
                alignToScruff: false,
                screenEdgeX: nil,
                guideEdgeX: 164,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "拎起 · 0件(瘦)",
                pose: makePose(carry: 1.0, belly: 0.0),
                anchor: CGPoint(x: 150, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "拎起 · 3件(微胖)",
                pose: makePose(carry: 1.0, belly: 0.5),
                anchor: CGPoint(x: 150, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: false
            ),
            FullBodyCardSpec(
                title: "拎起 · 6件(最圆)",
                pose: makePose(carry: 1.0, belly: 1.0),
                anchor: CGPoint(x: 156, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: false,
                splitBackdrop: true
            ),
            FullBodyCardSpec(
                title: "左边缘镜像 · 拎起",
                pose: makePose(carry: 1.0, belly: 0.6, mirror: true),
                anchor: CGPoint(x: 152, y: 74),
                alignToScruff: true,
                screenEdgeX: nil,
                showDockedRestLimb: true,
                mirrorLeft: true,
                splitBackdrop: true
            ),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("VoidCat 统一全身猫模型 — 肚子胖瘦(0/3/6件)、双皮肤、明暗背景与左右镜像检查")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.classicBlack, VoidCatStyle.orangeTabby], id: \.self) { style in
                HStack(spacing: 12) {
                    ForEach(Array(rowSpecs(style: style).enumerated()), id: \.offset) { _, spec in
                        FullBodyCardView(spec: spec)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
    }
}

private struct DistanceGripSweepSheet: View {
    private let stops: [(String, Double, Double, Double)] = [
        ("极近 0.24", 0.24, 0.00, 0.0),
        ("近 0.36", 0.36, 0.22, 0.0),
        ("不近不远 0.42", 0.42, 0.35, 0.0),
        ("中近 0.50", 0.50, 0.50, 0.0),
        ("中远 0.62", 0.62, 0.74, 0.0),
        ("最远 0.76", 0.76, 1.00, 1.0),
        ("展开 1.00", 1.00, 0.85, 0.0),
    ]

    private func pose(style: VoidCatStyle, emerge: Double, reach: Double, effort: Double) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.emerge = emerge
        p.pawReach = reach
        p.effort = effort
        p.eyeWide = emerge > 0.4 ? 0.82 : 0.55
        p.pupilX = emerge > 0.35 ? -0.65 : -0.15
        p.belly = 0.25
        return p
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VoidCat 连续距离过渡检查（极近消失 → 不近不远仅露手臂 → 中远露爪抓边）")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.orangeTabby, VoidCatStyle.classicBlack], id: \.self) { style in
                let orange = style == .orangeTabby
                HStack(spacing: 10) {
                    ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                        let p = pose(style: style, emerge: stop.1, reach: stop.2, effort: stop.3)
                        VStack(spacing: 5) {
                            Text(stop.0)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.18))
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) {
                                    Color(red: 0.92, green: 0.94, blue: 0.97)
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                }
                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: p, in: &ctx, size: size)
                                }
                                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            }
                            .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.black.opacity(0.14), lineWidth: 1)
                            )
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
    }
}

private struct MousePlayShowcaseSheet: View {
    private func samples(style: VoidCatStyle) -> [(String, VoidCatPose)] {
        func make(_ config: (inout VoidCatPose) -> Void) -> VoidCatPose {
            var p = VoidCatPose()
            p.catStyle = style
            p.belly = 0.25
            p.eyeWide = 0.86
            p.pupilX = -0.65
            config(&p)
            return p
        }
        return [
            ("常态探头+露尾", make { $0.emerge = 0.38; $0.pawReach = 0.74; $0.eyeWide = 0.74; $0.tailSway = 8 }),
            ("伏击蓄力摇尾", make { $0.emerge = 0.42; $0.pawReach = 0.78; $0.pawSwat = -0.30; $0.pawWristCurl = 0.45; $0.stalkWiggle = 0.9; $0.tailHunting = 1.0; $0.eyeWide = 1.0; $0.playfulness = 1.0; $0.headTilt = 5 }),
            ("飞扑抢鼠标!", make { $0.emerge = 0.62; $0.pawReach = 0.84; $0.pawSwat = 1.30; $0.pawSwatArc = 0.35; $0.pawWristCurl = -0.5; $0.pawOpen = 1.0; $0.swatVFX = 1.0; $0.tailHunting = 0.9; $0.playfulness = 1.0; $0.headTilt = -9; $0.headShiftX = -5 }),
            ("高举爪准备拍", make { $0.emerge = 0.50; $0.pawReach = 0.80; $0.pawSwat = -0.05; $0.pawSwatArc = -1.22; $0.pawWristCurl = -0.72; $0.pawOpen = 0.92; $0.playfulness = 1.0; $0.headTilt = -10; $0.pupilY = -0.7 }),
            ("猛拍压鼠标!", make { $0.emerge = 0.60; $0.pawReach = 0.84; $0.pawSwat = 1.08; $0.pawSwatArc = 0.98; $0.pawOpen = 1.0; $0.swatVFX = 1.0; $0.playfulness = 1.0; $0.headTilt = 5; $0.pupilY = 0.75 }),
            ("歪头试探轻戳", make { $0.emerge = 0.50; $0.pawReach = 0.78; $0.pawSwat = 0.68; $0.pawSwatArc = 0.25; $0.pawWristCurl = 0.32; $0.pawOpen = 0.55; $0.playfulness = 1.0; $0.headTilt = 11 }),
            ("划弧勾回窝", make { $0.emerge = 0.54; $0.pawReach = 0.80; $0.pawSwat = -0.46; $0.pawSwatArc = 0.40; $0.pawWristCurl = 1.05; $0.playfulness = 1.0; $0.headTilt = -4; $0.tailSway = -12 }),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VoidCat 丰富抓鼠标动作库（露尾待机 → 伏击摇尾 → 飞扑挥爪 → 高举猛拍 → 歪头轻戳 → 划弧勾回）")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.orangeTabby, VoidCatStyle.classicBlack], id: \.self) { style in
                let orange = style == .orangeTabby
                HStack(spacing: 10) {
                    ForEach(Array(samples(style: style).enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 5) {
                            Text(item.0)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.18))
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) {
                                    Color(red: 0.92, green: 0.94, blue: 0.97)
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                }
                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: item.1, in: &ctx, size: size)
                                }
                                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            }
                            .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.black.opacity(0.14), lineWidth: 1)
                            )
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
    }
}

private struct FreeFallReemergeSheet: View {
    private func carrySamples(style: VoidCatStyle) -> [(String, VoidCatPose)] {
        var held = VoidCatPose()
        held.catStyle = style
        held.carry = 1.0
        held.belly = 0.30
        held.eyeWide = 0.45
        held.pupilX = -0.35

        var falling = VoidCatPose()
        falling.catStyle = style
        falling.carry = 1.0
        falling.freeFall = 1.0
        falling.belly = 0.30
        falling.eyeWide = 1.0
        falling.mouthOpen = 0.56
        falling.earPerk = -0.35
        falling.pupilX = 0.0
        falling.pupilY = 0.95
        falling.scruffStretch = 0.06
        falling.strainPhase = 0.40
        return [("1. 空中拎起", held), ("2. 松手垂直掉落!", falling)]
    }

    private func emergeSamples(style: VoidCatStyle) -> [(String, VoidCatPose)] {
        func make(hide: Double, emerge: Double, reach: Double) -> VoidCatPose {
            var p = VoidCatPose()
            p.catStyle = style
            p.belly = 0.30
            p.edgeHide = hide
            p.emerge = emerge
            p.pawReach = reach
            p.eyeWide = 0.80
            p.pupilX = -0.45
            return p
        }
        return [
            ("3. 侧面冒头 (40%)", make(hide: 0.34, emerge: 0.27, reach: 0.38)),
            ("4. 侧面探出 (75%)", make(hide: 0.14, emerge: 0.34, reach: 0.62)),
            ("5. 回到侧面伸爪就位", make(hide: 0.0, emerge: 0.36, reach: 0.74)),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VoidCat 空中松手垂直掉落 → 消失 → 侧面重新探出分解")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.orangeTabby, VoidCatStyle.classicBlack], id: \.self) { style in
                let orange = style == .orangeTabby
                HStack(spacing: 12) {
                    ForEach(Array(carrySamples(style: style).enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 5) {
                            Text(item.0)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.18))
                            ZStack {
                                VStack(spacing: 0) {
                                    Color(red: 0.92, green: 0.94, blue: 0.97)
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                }
                                Canvas { ctx, _ in
                                    var c = ctx
                                    VoidCatFullBodyArtist.draw(
                                        pose: item.1,
                                        in: &c,
                                        anchor: CGPoint(x: 115, y: 74),
                                        alignToScruff: true
                                    )
                                }
                                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                            }
                            .frame(width: 230, height: 290)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }

                    ForEach(Array(emergeSamples(style: style).enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 5) {
                            Text(item.0)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.18))
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) {
                                    Color(red: 0.92, green: 0.94, blue: 0.97)
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                }
                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: item.1, in: &ctx, size: size)
                                }
                                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            }
                            .frame(width: CatPointerTracker.slotWidth, height: 290)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
    }
}

private struct BlackCatVFXSheet: View {
    private var samples: [(String, VoidCatPose)] {
        func make(_ config: (inout VoidCatPose) -> Void) -> VoidCatPose {
            var p = VoidCatPose()
            p.catStyle = .classicBlack
            config(&p)
            return p
        }
        return [
            ("吃东西 · 吸气", make { $0.emerge = 0.65; $0.mouthOpen = 1.0; $0.eyeWide = 1.0; $0.suctionPhase = 0.32; $0.belly = 0.35 }),
            ("吃东西 · 吞咽闪光", make { $0.emerge = 0.62; $0.gulpProgress = 0.45; $0.belly = 0.60; $0.eyeWide = 0.85; $0.purr = 0.1 }),
            ("吃饱 · 打嗝泡泡", make { $0.emerge = 0.68; $0.belly = 1.15; $0.burpProgress = 0.42; $0.purr = 0.92; $0.mouthOpen = 0.46; $0.eyeWide = 0.55 }),
            ("吐出内容", make { $0.emerge = 1.0; $0.pawReach = 0.85; $0.mouthOpen = 0.78; $0.eyeWide = 1.0; $0.suctionPhase = 0.68; $0.belly = 0.5 }),
        ]
    }

    private let backdrops: [(String, Color, Color)] = [
        ("纯白浅色背景", Color(red: 0.97, green: 0.97, blue: 0.98), Color(red: 0.97, green: 0.97, blue: 0.98)),
        ("深色背景", Color(red: 0.09, green: 0.10, blue: 0.13), Color(red: 0.09, green: 0.10, blue: 0.13)),
        ("明暗对半背景", Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.10, green: 0.11, blue: 0.14)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("经典黑猫（次元猫）吃东西与打嗝特效 — 纯白 / 深色 / 明暗对半全背景对比")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach(Array(backdrops.enumerated()), id: \.offset) { _, bg in
                VStack(alignment: .leading, spacing: 6) {
                    Text(bg.0)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundColor(Color(white: 0.30))
                    HStack(spacing: 12) {
                        ForEach(Array(samples.enumerated()), id: \.offset) { _, item in
                            VStack(spacing: 5) {
                                Text(item.0)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundColor(Color(white: 0.18))
                                ZStack(alignment: .leading) {
                                    VStack(spacing: 0) {
                                        bg.1
                                        bg.2
                                    }
                                    Canvas { ctx, size in
                                        VoidCatArtist.draw(pose: item.1, in: &ctx, size: size)
                                    }
                                    .scaleEffect(x: -1, y: 1)
                                    .shadow(color: Color.white.opacity(0.55), radius: 0.9)
                                    .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                                }
                                .frame(width: CatPointerTracker.slotWidth + 8, height: CatPointerTracker.slotHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.95, green: 0.96, blue: 0.97))
    }
}

private struct DizzyAndTurnaroundSheet: View {
    private func dizzyLifted(_ style: VoidCatStyle, swing: Double = 10, phase: Double = 0.42) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.carry = 1.0
        p.dizzy = 1.0
        p.carrySwing = swing
        p.spineSwing = swing * 0.95
        p.hipSwing = swing * 1.4
        p.frontPawSwing = swing * 1.3
        p.hindLegSwing = swing * 1.65
        p.tailSwing = swing * 2.2
        p.strainPhase = phase
        p.belly = 0.25
        return p
    }

    private func dizzyDocked(_ style: VoidCatStyle, phase: Double = 0.65) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.emerge = 0.48
        p.pawReach = 0.72
        p.dizzy = 1.0
        p.strainPhase = phase
        p.belly = 0.30
        return p
    }

    private let backdrops: [(String, Color, Color)] = [
        ("纯白浅色", Color(red: 0.97, green: 0.97, blue: 0.98), Color(red: 0.97, green: 0.97, blue: 0.98)),
        ("深色桌面", Color(red: 0.09, green: 0.10, blue: 0.13), Color(red: 0.09, green: 0.10, blue: 0.13)),
        ("明暗对半", Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.10, green: 0.11, blue: 0.14)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("摇晃眩晕（@_@ 蚊香眼 + ～ 眩晕嘴 + 头顶绕转星星光环）与跨侧平滑转身验证")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            // Row 1 & 2: Lifted & Docked Dizzy across both skins and Pure Light / Pure Dark / Split backdrops
            ForEach([VoidCatStyle.classicBlack, VoidCatStyle.orangeTabby], id: \.self) { style in
                let isOrange = style == .orangeTabby
                let label = isOrange ? "暖橘条纹猫 · 眩晕" : "经典黑猫 · 眩晕"
                VStack(alignment: .leading, spacing: 6) {
                    Text(label)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundColor(Color(white: 0.28))
                    HStack(spacing: 10) {
                        ForEach(Array(backdrops.enumerated()), id: \.offset) { idx, bg in
                            // Lifted full-body dizzy card
                            VStack(spacing: 4) {
                                Text("拎起摇晕 · \(bg.0)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundColor(Color(white: 0.20))
                                ZStack {
                                    VStack(spacing: 0) { bg.1; bg.2 }
                                    Canvas { context, _ in
                                        var ctx = context
                                        VoidCatFullBodyArtist.draw(
                                            pose: dizzyLifted(style, swing: idx == 1 ? -11 : 11, phase: 0.4 + Double(idx) * 0.45),
                                            in: &ctx,
                                            anchor: CGPoint(x: 100, y: 78),
                                            alignToScruff: true
                                        )
                                    }
                                    .shadow(color: isOrange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                    .shadow(color: Color.black.opacity(0.16), radius: 3.0, y: 2)
                                }
                                .frame(width: 200, height: 268)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                            }
                        }

                        // Docked lingering dizzy card (right bezel & left bezel)
                        VStack(spacing: 4) {
                            Text("贴边余晕 · 明暗对半")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.20))
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) {
                                    Color(red: 0.93, green: 0.95, blue: 0.98)
                                    Color(red: 0.10, green: 0.11, blue: 0.14)
                                }
                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: dizzyDocked(style), in: &ctx, size: size)
                                }
                                .shadow(color: isOrange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            }
                            .frame(width: 204, height: 268)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }
                }
            }

            // Row 3: Cross-Side Mid-Air Turnaround sequence (left edge → mid-turn → right edge, pivoting on scruff.x!)
            VStack(alignment: .leading, spacing: 6) {
                Text("跨侧拎运平滑转身（过屏幕中线绕后颈拎点原地转向，零瞬移、不突兀镜像跳变）")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(Color(white: 0.28))
                let turnSteps: [(String, CGFloat, Double)] = [
                    ("1. 左侧拖出（朝右）", -1.0, 8.0),
                    ("2. 过中线转向中", -0.42, 14.0),
                    ("3. 转向完成（朝左）", 0.42, -14.0),
                    ("4. 贴靠右侧（朝左）", 1.0, -6.0),
                ]
                HStack(spacing: 10) {
                    ForEach(Array(turnSteps.enumerated()), id: \.offset) { _, step in
                        VStack(spacing: 4) {
                            Text(step.0)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.20))
                            ZStack {
                                Color(red: 0.94, green: 0.95, blue: 0.97)
                                // Vertical guide showing scruff pivot stays locked at exact horizontal center (0.0pt drift!)
                                Rectangle()
                                    .fill(Color.blue.opacity(0.22))
                                    .frame(width: 1)
                                Canvas { context, _ in
                                    var ctx = context
                                    var p = VoidCatPose()
                                    p.catStyle = .orangeTabby
                                    p.carry = 1.0
                                    p.carrySwing = step.2
                                    p.spineSwing = step.2 * 0.95
                                    p.hipSwing = step.2 * 1.4
                                    p.frontPawSwing = step.2 * 1.3
                                    p.hindLegSwing = step.2 * 1.6
                                    p.tailSwing = step.2 * 2.1
                                    p.belly = 0.25
                                    VoidCatFullBodyArtist.draw(
                                        pose: p,
                                        in: &ctx,
                                        anchor: CGPoint(x: 100, y: 74),
                                        alignToScruff: true
                                    )
                                }
                                .scaleEffect(x: step.1, y: 1)
                                .shadow(color: OrangeTabby.cream.opacity(0.55), radius: 0.9)
                                .shadow(color: Color.black.opacity(0.14), radius: 3.0, y: 2)
                            }
                            .frame(width: 200, height: 245)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.95, green: 0.96, blue: 0.97))
    }
}

private struct SleepAndWakeSheet: View {
    private func drowsyPose(_ style: VoidCatStyle) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.emerge = 0.30
        p.pawReach = 0.38
        p.drowsy = 0.85
        p.eyeWide = 0.20
        p.headTilt = 5.5
        p.belly = 0.25
        return p
    }

    private func sleepPose(_ style: VoidCatStyle, phase: Double = 0.72) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.emerge = 0.24
        p.pawReach = 0.0
        p.drowsy = 1.0
        p.sleep = 1.0
        p.eyeWide = 0.0
        p.earPerk = -0.14
        p.headTilt = 7.5
        p.headShiftY = 3.2
        p.strainPhase = phase
        p.belly = 0.30
        return p
    }

    private func wakePose(_ style: VoidCatStyle) -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = style
        p.emerge = 0.42
        p.pawReach = 0.78
        p.eyeWide = 1.0
        p.earPerk = 0.32
        p.pupilX = -0.75
        p.belly = 0.25
        return p
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("鼠标静止自动入睡（18s 犯困眯眼 → 25s 蜷起呼呼大睡 + 飘浮 Zzz + 20fps 节能 → 动鼠标立刻精神唤醒）")
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundColor(Color(white: 0.14))

            ForEach([VoidCatStyle.classicBlack, VoidCatStyle.orangeTabby], id: \.self) { style in
                let orange = style == .orangeTabby
                let cards: [(String, VoidCatPose, Color, Color)] = [
                    ("1. 犯困打盹 (18~25s)", drowsyPose(style), Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.10, green: 0.11, blue: 0.14)),
                    ("2. 深睡 Zzz · 纯白", sleepPose(style, phase: 0.72), Color(red: 0.97, green: 0.97, blue: 0.98), Color(red: 0.97, green: 0.97, blue: 0.98)),
                    ("3. 深睡 Zzz · 深色", sleepPose(style, phase: 1.45), Color(red: 0.09, green: 0.10, blue: 0.13), Color(red: 0.09, green: 0.10, blue: 0.13)),
                    ("4. 深睡 Zzz · 对半", sleepPose(style, phase: 2.15), Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.10, green: 0.11, blue: 0.14)),
                    ("5. 动鼠标立刻唤醒!", wakePose(style), Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.10, green: 0.11, blue: 0.14)),
                ]
                HStack(spacing: 10) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                        VStack(spacing: 5) {
                            Text(card.0)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(Color(white: 0.18))
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) { card.2; card.3 }
                                Canvas { ctx, size in
                                    VoidCatArtist.draw(pose: card.1, in: &ctx, size: size)
                                }
                                .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
                                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            }
                            .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(red: 0.95, green: 0.96, blue: 0.97))
    }
}

private struct ScruffPreviewCard: View {
    let pose: VoidCatPose
    let title: String
    var mirrorLeft: Bool = false

    var body: some View {
        let orange = pose.catStyle == .orangeTabby
        ZStack {
            VStack(spacing: 0) {
                Color(red: 0.92, green: 0.94, blue: 0.96)
                Color(red: 0.11, green: 0.12, blue: 0.15)
            }
            Canvas { context, size in
                var ctx = context
                VoidCatFullBodyArtist.draw(
                    pose: pose,
                    in: &ctx,
                    anchor: VoidCatCarryLayout.scruff,
                    alignToScruff: true
                )
            }
            .scaleEffect(x: mirrorLeft ? -1 : 1, y: 1)
            .shadow(color: orange ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9)
            .shadow(color: orange ? OrangeTabby.cream.opacity(0.16) : Color.white.opacity(0.24), radius: 2.2)
            .shadow(color: Color.black.opacity(0.16), radius: 3.5, y: 2)
            VStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(Color(white: 0.18))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.90)))
                    .padding(10)
                Spacer()
            }
        }
        .frame(width: VoidCatCarryLayout.canvasWidth, height: VoidCatCarryLayout.canvasHeight)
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
