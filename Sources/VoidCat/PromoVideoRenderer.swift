#if DEBUG
import AppKit
import AVFoundation
import SwiftUI
import VoidCatCore

/// Programmatic 60fps X-Mobile (`1080×1920`, 9:16) promo video renderer powered by VoidCat's
/// real vector cat engines (`VoidCatArtist`, `VoidCatFullBodyArtist`, `OrbitLayout`, `VoidCatStylePreview`)
/// and synchronized DSP audio + Foley SFX, piped directly to `ffmpeg` with zero temp frame bloat.
@MainActor
enum PromoVideoRenderer {
    enum PromoLanguage: String {
        case en
        case zh
    }

    static let logicalWidth: CGFloat = 540
    static let logicalHeight: CGFloat = 960
    static let renderScale: CGFloat = 2.0 // 540×960 @2x = 1080×1920 exact X-Mobile 9:16
    static let fps: Int = 60
    static let totalDuration: Double = 32.0
    static var totalFrames: Int { Int(totalDuration * Double(fps)) } // 1920 frames

    // MARK: - Entry Point

    static func run(outputDirPath: String, arguments: [String]) throws {
        let outDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        if let ugIdx = arguments.firstIndex(of: "--update-gif") {
            var gifPaths: [String] = []
            var cursor = ugIdx + 1
            while cursor < arguments.count && !arguments[cursor].hasPrefix("--") && gifPaths.count < 2 {
                gifPaths.append(arguments[cursor])
                cursor += 1
            }
            try runGIFUpdatePromo(
                outputDir: outDir,
                gifPaths: gifPaths,
                keyframesOnly: arguments.contains("--keyframes")
            )
            return
        }

        let keyframesOnly = arguments.contains("--keyframes")
        let langs: [PromoLanguage]
        if let idx = arguments.firstIndex(of: "--lang"), idx + 1 < arguments.count,
           let parsed = PromoLanguage(rawValue: arguments[idx + 1].lowercased()) {
            langs = [parsed]
        } else {
            langs = [.en, .zh]
        }

        let assets = PromoAssets.build()
        defer { assets.cleanup() }

        if keyframesOnly {
            let lang = langs.first ?? .zh
            let times: [(String, Double)] = [
                ("kf_01_hook_pounce", 1.55),
                ("kf_02_hook_swallow", 3.45),
                ("kf_03_burp_six", 8.20),
                ("kf_04_orbit_multiselect", 13.60),
                ("kf_05_batch_drag_pile", 15.10),
                ("kf_06a_pull_grab", 16.28),
                ("kf_06b_pull_mid", 16.75),
                ("kf_06c_pull_clear", 17.18),
                ("kf_06d_scruff_dizzy", 18.60),
                ("kf_07_freefall", 20.12),
                ("kf_08_pet_sleep", 24.60),
                ("kf_09_dual_skins", 27.30),
                ("kf_10_outro", 30.80),
            ]
            for (name, t) in times {
                let state = PromoDirector.evaluate(time: t, lang: lang, assets: assets)
                try renderKeyframePNG(state: state, to: outDir.appendingPathComponent("\(name).png"))
            }
            print("Rendered \(times.count) promo keyframes to \(outDir.path)")
            return
        }

        // Synthesize shared frame-accurate 48kHz stereo WAV soundtrack + VoidCat Foley SFX
        let wavURL = outDir.appendingPathComponent("promo_audio_tmp.wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try PromoAudioBuilder.writeWAV(to: wavURL, duration: totalDuration)

        for lang in langs {
            let suffix = lang == .en ? "EN" : "ZH"
            let mp4URL = outDir.appendingPathComponent("VoidCat-X-Mobile-\(suffix).mp4")
            print("==> Rendering \(mp4URL.lastPathComponent) (\(totalFrames) frames @ \(fps)fps, 1080×1920)...")
            try renderMP4(lang: lang, assets: assets, audioURL: wavURL, to: mp4URL)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: mp4URL.path)[.size] as? Int) ?? 0
            let mb = String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
            print("==> Done: \(mp4URL.path) (\(mb))")
        }
    }

    // MARK: - Keyframe & Direct-Piped FFmpeg Video Encoding

    private static func renderKeyframePNG(state: PromoFrameState, to url: URL) throws {
        let renderer = ImageRenderer(content: PromoStageView(state: state))
        renderer.scale = renderScale
        guard let cg = renderer.cgImage else {
            throw NSError(domain: "VoidCatPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render keyframe"])
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatPromo", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
    }

    private static func renderMP4(
        lang: PromoLanguage,
        assets: PromoAssets,
        audioURL: URL,
        to outputURL: URL
    ) throws {
        let ffmpegPath = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/ffmpeg"

        let pxW = Int(logicalWidth * renderScale)
        let pxH = Int(logicalHeight * renderScale)
        let bytesPerRow = pxW * 4
        let frameByteCount = bytesPerRow * pxH

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-y",
            "-loglevel", "error",
            "-f", "rawvideo",
            "-vcodec", "rawvideo",
            "-pix_fmt", "rgba",
            "-s", "\(pxW)x\(pxH)",
            "-r", "\(fps)",
            "-i", "-",
            "-i", audioURL.path,
            "-c:v", "libx264",
            "-preset", "medium",
            "-profile:v", "high",
            "-level", "4.2",
            "-crf", "17",
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            "-b:a", "192k",
            "-ar", "48000",
            "-shortest",
            "-movflags", "+faststart",
            outputURL.path
        ]

        let stdinPipe = Pipe()
        process.standardInput = stdinPipe
        try process.run()

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var rawBuffer = Data(count: frameByteCount)
        let fh = stdinPipe.fileHandleForWriting

        for frameIdx in 0..<totalFrames {
            let t = Double(frameIdx) / Double(fps)
            autoreleasepool {
                let state = PromoDirector.evaluate(time: t, lang: lang, assets: assets)
                let renderer = ImageRenderer(content: PromoStageView(state: state))
                renderer.scale = renderScale
                if let cg = renderer.cgImage {
                    rawBuffer.withUnsafeMutableBytes { ptr in
                        guard let base = ptr.baseAddress,
                              let ctx = CGContext(
                                data: base,
                                width: pxW,
                                height: pxH,
                                bitsPerComponent: 8,
                                bytesPerRow: bytesPerRow,
                                space: colorSpace,
                                bitmapInfo: bitmapInfo
                              ) else { return }
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
                    }
                }
                fh.write(rawBuffer)
            }
            if frameIdx > 0 && frameIdx % 300 == 0 {
                let pct = Int((Double(frameIdx) / Double(totalFrames)) * 100)
                print("    progress: \(pct)% (\(frameIdx)/\(totalFrames))")
            }
        }

        try? fh.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(
                domain: "VoidCatPromo",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited with status \(process.terminationStatus)"]
            )
        }
    }
}

// MARK: - Sample Assets for Realistic Miniatures

private struct PromoAssets {
    let tempDir: URL
    let folderIcon: NSImage
    let pdfIcon: NSImage
    let photoCard: NSImage
    let gifCard: NSImage
    let menuBlackIcon: NSImage
    let menuOrangeIcon: NSImage

    @MainActor
    static func build() -> PromoAssets {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatPromoAssets-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let folderURL = dir.appendingPathComponent("Assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let pdfURL = dir.appendingPathComponent("LaunchPlan.pdf")
        try? Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let folderIcon = NSWorkspace.shared.icon(forFile: folderURL.path)
        let pdfIcon = NSWorkspace.shared.icon(forFile: pdfURL.path)

        return PromoAssets(
            tempDir: dir,
            folderIcon: folderIcon,
            pdfIcon: pdfIcon,
            photoCard: makePhotoThumbnail(),
            gifCard: makeGIFThumbnail(),
            menuBlackIcon: MenuBarController.snapshotMenuBarIcon(style: .classicBlack),
            menuOrangeIcon: MenuBarController.snapshotMenuBarIcon(style: .orangeTabby)
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private static func makePhotoThumbnail() -> NSImage {
        let size = NSSize(width: 240, height: 170)
        return NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [
                NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.96, alpha: 1),
                NSColor(calibratedRed: 0.56, green: 0.28, blue: 0.92, alpha: 1),
                NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.36, alpha: 1)
            ])?.draw(in: rect, angle: -32)
            NSColor.white.withAlphaComponent(0.92).setFill()
            NSBezierPath(ovalIn: NSRect(x: 162, y: 102, width: 42, height: 42)).fill()
            // Stylized twilight mountain silhouette
            let mtn = NSBezierPath()
            mtn.move(to: NSPoint(x: 0, y: 0))
            mtn.line(to: NSPoint(x: 0, y: 66))
            mtn.line(to: NSPoint(x: 74, y: 112))
            mtn.line(to: NSPoint(x: 146, y: 60))
            mtn.line(to: NSPoint(x: 204, y: 88))
            mtn.line(to: NSPoint(x: 240, y: 52))
            mtn.line(to: NSPoint(x: 240, y: 0))
            mtn.close()
            NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.22, alpha: 0.65).setFill()
            mtn.fill()
            return true
        }
    }

    private static func makeGIFThumbnail() -> NSImage {
        let size = NSSize(width: 220, height: 168)
        return NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [
                NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.66, alpha: 1),
                NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.95, alpha: 1)
            ])?.draw(in: rect, angle: 35)
            // Sparkling motion rings + GIF badge
            NSColor.white.withAlphaComponent(0.24).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: 56, y: 34, width: 108, height: 108))
            ring.lineWidth = 4
            ring.stroke()
            let badge = NSBezierPath(roundedRect: NSRect(x: 72, y: 64, width: 76, height: 40), xRadius: 12, yRadius: 12)
            NSColor.black.withAlphaComponent(0.55).setFill()
            badge.fill()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            ("GIF" as NSString).draw(
                in: NSRect(x: 72, y: 71, width: 76, height: 26),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .heavy),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: style
                ]
            )
            return true
        }
    }
}

// MARK: - Director State Model

private struct PromoDraggedToken {
    enum Kind { case photo, pdf, folder, url, note, gif, pile3 }
    let kind: Kind
    let position: CGPoint // In stage local coords (472×524)
    let scale: CGFloat
    let opacity: Double
}

private struct PromoFrameState {
    let time: Double
    let lang: PromoVideoRenderer.PromoLanguage
    let assets: PromoAssets

    // Scene metadata
    let sceneIndex: Int        // 0..6
    let sceneProgress: Double  // 0..1
    let headline: String
    let accentWord: String?
    let subtitle: String
    let stageAlpha: Double
    let stageZoom: CGFloat
    let stageFocusOffset: CGSize
    let backdropHueShift: Double

    // Desktop bar
    let itemCount: Int
    let menuBarStyle: VoidCatStyle

    // Main cat (left edge docked OR full-body carried/falling)
    let mainCatVisible: Bool
    let mainCatPose: VoidCatPose
    let mainCatCarried: Bool
    let mainCatAnchor: CGPoint // Inside stage (472×524), used when carried/free-falling
    let mainCatAlpha: Double
    let showHeadBadge: Bool

    // Optional right-edge cat (Scene 6 dual skins!)
    let rightCatVisible: Bool
    let rightCatPose: VoidCatPose

    // Orbit shelf (Scene 3)
    let orbitReveal: Double
    let selectedSlots: Set<Int>
    let draggedOutSlots: Set<Int>
    let showCommandBadge: Bool
    let showDragSelectedPill: Bool
    let showDropTargetZone: Bool
    let dropTargetHighlighted: Bool

    // Virtual cursor & dragged items
    let cursorVisible: Bool
    let cursorPos: CGPoint
    let cursorClicking: Bool
    let clickRipple: Double // 0..1 expanding ring
    let draggedToken: PromoDraggedToken?

    // Special overlays
    let purrSparkles: Double // 0..1
    let featureChips: [String]
    let chipsReveal: Double
    let outroProgress: Double // 0..1 for Scene 7
}

// MARK: - Procedural Scene Director (Millisecond-Accurate 32s Storyboard)

private enum PromoDirector {
    static let stageW: CGFloat = 472
    static let stageH: CGFloat = 524
    static let catCenterY: CGFloat = 278

    private static func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(max(v, lo), hi)
    }

    private static func smooth(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = clamp((x - edge0) / max(0.0001, edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    private static func easeOutBack(_ t: Double) -> Double {
        let c1 = 1.70158
        let c3 = c1 + 1
        let x = clamp(t) - 1
        return 1 + c3 * x * x * x + c1 * x * x
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func lerpPt(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let s = CGFloat(clamp(t))
        return CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s)
    }

    @MainActor
    static func evaluate(
        time t: Double,
        lang: PromoVideoRenderer.PromoLanguage,
        assets: PromoAssets
    ) -> PromoFrameState {
        let isZH = lang == .zh
        // Default values
        var sceneIndex = 0
        var sceneProgress = 0.0
        var headline = ""
        var accentWord: String? = nil
        var subtitle = ""
        var stageAlpha = 1.0
        var stageZoom: CGFloat = 1.0
        var stageFocus = CGSize.zero
        var backdropShift = 0.0

        var itemCount = 0
        var menuBarStyle: VoidCatStyle = .classicBlack

        var mainCatVisible = true
        var pose = VoidCatPose()
        pose.catStyle = .classicBlack
        pose.emerge = 0.42
        pose.pawReach = 0.76
        pose.eyeWide = 0.78
        pose.tailSway = sin(t * 2.4) * 8.5
        pose.breath = sin(t * 2.0) * 1.1
        pose.vortexAngle = t * 180.0
        // VoidCatFullBody & VoidCatArtist expect strainPhase in exact 1.0x real seconds (same as VoidCatRigController.clock)
        pose.strainPhase = t
        pose.suctionPhase = (t * 1.4).truncatingRemainder(dividingBy: 1.0)

        var mainCatCarried = false
        var mainCatAnchor = CGPoint(x: 110, y: catCenterY)
        var mainCatAlpha = 1.0
        var showHeadBadge = true

        var rightCatVisible = false
        var rightPose = VoidCatPose()
        rightPose.catStyle = .orangeTabby

        var orbitReveal = 0.0
        var selectedSlots: Set<Int> = []
        var draggedOutSlots: Set<Int> = []
        var showCommandBadge = false
        var showDragSelectedPill = false
        var showDropTargetZone = false
        var dropTargetHighlighted = false

        var cursorVisible = true
        var cursorPos = CGPoint(x: 310, y: 260)
        var cursorClicking = false
        var clickRipple = 0.0
        var draggedToken: PromoDraggedToken? = nil

        var purrSparkles = 0.0
        var featureChips: [String] = []
        var chipsReveal = 0.0
        var outroProgress = 0.0

        // ============================================================
        // SCENE 1 (0.0 – 4.5s): Hook — Mouse Hunt Pounce + First Swallow
        // ============================================================
        if t < 4.5 {
            sceneIndex = 0
            sceneProgress = t / 4.5
            headline = isZH ? "把一只猫，\n养在 Mac 屏幕边缘" : "Meet VoidCat.\nYour Mac Edge Cat."
            accentWord = isZH ? "屏幕边缘" : "VoidCat."
            subtitle = isZH ? "拖给它一口吞下 · 点一下随时取走" : "Drag to swallow · Click to pull anything back"
            backdropShift = 0.0

            if t < 2.1 {
                // Playful cursor tease + VoidCat ambush pounce!
                let p = t / 2.1
                let cx = 240.0 - 52.0 * sin(p * .pi) + 22.0 * cos(p * 4.5)
                let cy = 248.0 - 24.0 * sin(p * 3.1)
                cursorPos = CGPoint(x: cx, y: cy)

                let pounce = smooth(1.05, 1.48, t) * (1.0 - smooth(1.65, 2.05, t))
                let crouch = smooth(0.45, 1.0, t) * (1.0 - smooth(1.05, 1.35, t))
                pose.emerge = 0.42 + 0.24 * pounce
                pose.pawReach = 0.78 + 0.14 * pounce
                pose.pawSwat = -0.28 * crouch + 1.28 * pounce
                pose.pawSwatArc = 0.28 * pounce - 0.18 * crouch
                pose.pawOpen = pounce
                pose.swatVFX = smooth(1.22, 1.45, t) * (1.0 - smooth(1.55, 1.85, t))
                pose.stalkWiggle = 0.0
                pose.tailHunting = 0.0
                pose.playfulness = 1.0
                pose.eyeWide = 0.85 + 0.15 * pounce
                pose.pupilX = -0.72
                pose.headTilt = 5 * crouch - 8 * pounce
                // Smooth, playful cat-tail arc (zero high-frequency buzzing/jitter)
                pose.tailSway = sin(t * 3.2) * 10.5 + sin(t * 1.7) * 3.0
                stageZoom = 1.0 + CGFloat(0.08 * smooth(0.0, 2.0, t))
                stageFocus = .zero
            } else {
                // Drag photo straight into VoidCat's open mouth!
                let dragT = smooth(2.15, 3.65, t)
                let startPt = CGPoint(x: 375, y: 210)
                let mouthPt = CGPoint(x: 112, y: 274)
                cursorPos = lerpPt(startPt, mouthPt, dragT)
                cursorClicking = t >= 2.15 && t < 3.72

                let approach = smooth(2.45, 3.30, t) * (1.0 - smooth(3.68, 3.92, t))
                let gulp = smooth(3.68, 3.88, t) * (1.0 - smooth(3.98, 4.35, t))
                pose.emerge = 0.48 + 0.26 * approach
                pose.mouthOpen = approach
                pose.suctionPhase = (t * 1.5).truncatingRemainder(dividingBy: 1.0)
                pose.eyeWide = 0.8 + 0.2 * approach
                pose.pupilX = -0.55
                pose.squashX = 1.0 + 0.14 * gulp
                pose.squashY = 1.0 - 0.11 * gulp
                pose.gulpProgress = gulp
                pose.belly = t >= 3.72 ? 0.18 * smooth(3.72, 4.10, t) : 0.0
                itemCount = t >= 3.72 ? 1 : 0

                if t < 3.85 {
                    let shrink = 1.0 - 0.82 * smooth(3.45, 3.82, t)
                    let tokenPos = lerpPt(cursorPos, CGPoint(x: 102, y: 276), smooth(3.45, 3.82, t))
                    draggedToken = PromoDraggedToken(
                        kind: .photo,
                        position: tokenPos,
                        scale: CGFloat(shrink),
                        opacity: 1.0 - smooth(3.72, 3.85, t)
                    )
                }
                stageZoom = 1.08 + CGFloat(0.06 * approach)
                stageFocus = .zero
            }
        }
        // ============================================================
        // SCENE 2 (4.5 – 9.5s): Rapid Swallow to 6 + Full Belly Burp!
        // ============================================================
        else if t < 9.5 {
            let st = t - 4.5 // 0..5.0
            sceneIndex = 1
            sceneProgress = st / 5.0
            headline = isZH ? "文件、动图、文字\n越吃肚子越圆" : "Swallow Anything.\nGets Fuller As It Eats."
            accentWord = isZH ? "肚子越圆" : "Swallow Anything."
            subtitle = isZH ? "普通本地文件原位引用 · 真 GIF 动画不丢失" : "Files · Photos · Animated GIFs · Links · Notes"
            backdropShift = 0.16

            // 5 rapid feeds from st=0.0..3.0 (items 2, 3, 4, 5, 6), then happy BURP st=3.05..4.95!
            let feedKinds: [PromoDraggedToken.Kind] = [.pdf, .folder, .url, .note, .gif]
            let feedWindow = 0.58
            if st < 2.95 {
                let idx = min(4, Int(st / feedWindow))
                let local = (st - Double(idx) * feedWindow) / feedWindow // 0..1
                let startPts: [CGPoint] = [
                    CGPoint(x: 380, y: 185),
                    CGPoint(x: 390, y: 315),
                    CGPoint(x: 370, y: 230),
                    CGPoint(x: 385, y: 340),
                    CGPoint(x: 375, y: 195),
                ]
                let mouthPt = CGPoint(x: 112, y: 274)
                let moveT = smooth(0.05, 0.72, local)
                cursorPos = lerpPt(startPts[idx], mouthPt, moveT)
                cursorClicking = local < 0.76

                let openT = smooth(0.18, 0.55, local) * (1.0 - smooth(0.75, 0.96, local))
                let gulpPulse = smooth(0.72, 0.86, local) * (1.0 - smooth(0.88, 1.0, local))
                let eatenCount = 1 + idx + (local >= 0.76 ? 1 : 0)
                itemCount = eatenCount
                let bellyBase = Double(1 + idx) / 6.0
                let bellyNext = Double(min(6, 2 + idx)) / 6.0
                pose.belly = lerp(bellyBase, bellyNext, smooth(0.72, 0.96, local))
                pose.emerge = 0.56 + 0.18 * openT
                pose.mouthOpen = openT
                pose.suctionPhase = (t * 1.8).truncatingRemainder(dividingBy: 1.0)
                pose.squashX = 1.0 + 0.12 * gulpPulse
                pose.squashY = 1.0 - 0.09 * gulpPulse
                pose.gulpProgress = gulpPulse
                pose.eyeWide = 0.88
                pose.pupilX = -0.58

                if local < 0.82 {
                    let shrink = 1.0 - 0.78 * smooth(0.58, 0.80, local)
                    draggedToken = PromoDraggedToken(
                        kind: feedKinds[idx],
                        position: cursorPos,
                        scale: CGFloat(shrink),
                        opacity: 1.0 - smooth(0.72, 0.82, local)
                    )
                }
                stageZoom = 1.04
                stageFocus = .zero
            } else {
                // Happy full-belly BURP with void-violet bubbles!
                itemCount = 6
                let bp = clamp((st - 2.98) / 1.85)
                let burpEnv = sin(bp * .pi)
                pose.belly = 1.0 + 0.15 * sin(bp * .pi * 2.0) * (1.0 - bp * 0.4)
                pose.emerge = 0.64
                pose.pawReach = 0.40 * (1.0 - burpEnv)
                pose.burpProgress = bp
                pose.mouthOpen = 0.46 * smooth(0.10, 0.35, bp) * (1.0 - smooth(0.72, 0.96, bp))
                pose.purr = 0.92 * burpEnv
                pose.eyeWide = 0.45
                pose.headTilt = -7.0 * burpEnv
                let burpSquash = 0.09 * sin(bp * .pi * 3.0)
                pose.squashX = 1.0 + burpSquash
                pose.squashY = 1.0 - burpSquash * 0.8
                cursorPos = lerpPt(CGPoint(x: 165, y: 278), CGPoint(x: 295, y: 320), smooth(2.98, 3.6, st))
                stageZoom = 1.04 + CGFloat(0.14 * burpEnv)
                stageFocus = .zero
            }
        }
        // ============================================================
        // SCENE 3 (9.5 – 16.0s): Orbit Fan-Out + ⌘+Click Multi-Select Batch Drag
        // ============================================================
        else if t < 16.0 {
            let st = t - 9.5 // 0..6.5
            sceneIndex = 2
            sceneProgress = st / 6.5
            headline = isZH ? "无框半圆实物浮出\n⌘ + 点击 多选打包拖走" : "Frameless Orbit.\n⌘ + Click to Batch Drag."
            accentWord = isZH ? "⌘ + 点击" : "⌘ + Click"
            subtitle = isZH ? "支持原生堆叠拖出 · Quick Look · 离线 OCR" : "Real stacked previews · Drop into any Mac app"
            backdropShift = 0.34
            itemCount = 6
            showHeadBadge = false

            // Orbit item screen centers inside stage (matches PromoOrbitOverlay)
            let catPt = CGPoint(x: 118, y: catCenterY)
            let slotCenters = (0..<6).map { slot -> CGPoint in
                let p = OrbitLayout.point(slot: slot, visibleCount: 6, catCenter: catPt, isRight: false)
                return CGPoint(x: p.x + 12, y: p.y)
            }

            if st < 0.75 {
                // Move cursor onto cat & click to open!
                cursorPos = lerpPt(CGPoint(x: 260, y: 310), CGPoint(x: 92, y: 268), smooth(0.0, 0.45, st))
                cursorClicking = st >= 0.45 && st < 0.62
                clickRipple = st >= 0.45 ? clamp((st - 0.45) / 0.30) : 0
                orbitReveal = smooth(0.52, 0.95, st)
                pose.emerge = lerp(0.55, 0.96, smooth(0.48, 0.85, st))
                pose.mouthOpen = 0.72 * smooth(0.48, 0.68, st)
                pose.belly = 1.0
                pose.pawReach = 0.84
            } else if st < 4.35 {
                // Orbit open; hold ⌘ and click slots 0 (Folder), 2 (Photo), 4 (GitHub Link)!
                orbitReveal = smooth(0.52, 1.05, st)
                pose.emerge = 0.96
                pose.belly = 0.85
                pose.pawReach = 0.84
                pose.mouthOpen = 0.68 * (1.0 - smooth(0.85, 1.35, st))
                pose.eyeWide = 0.88
                pose.pupilX = -0.35
                showCommandBadge = st >= 1.25

                if st < 2.0 {
                    cursorPos = lerpPt(CGPoint(x: 92, y: 268), slotCenters[0], smooth(0.95, 1.65, st))
                    cursorClicking = st >= 1.68 && st < 1.86
                    clickRipple = st >= 1.68 ? clamp((st - 1.68) / 0.30) : 0
                    if st >= 1.72 { selectedSlots.insert(0) }
                } else if st < 3.05 {
                    selectedSlots.insert(0)
                    cursorPos = lerpPt(slotCenters[0], slotCenters[2], smooth(2.0, 2.68, st))
                    cursorClicking = st >= 2.70 && st < 2.88
                    clickRipple = st >= 2.70 ? clamp((st - 2.70) / 0.30) : 0
                    if st >= 2.74 { selectedSlots.insert(2) }
                } else {
                    selectedSlots.insert(0)
                    selectedSlots.insert(2)
                    cursorPos = lerpPt(slotCenters[2], slotCenters[4], smooth(3.05, 3.72, st))
                    cursorClicking = st >= 3.74 && st < 3.92
                    clickRipple = st >= 3.74 ? clamp((st - 3.74) / 0.30) : 0
                    if st >= 3.78 { selectedSlots.insert(4) }
                }
                showDragSelectedPill = !selectedSlots.isEmpty
                stageZoom = 1.02
            } else {
                // Grab selected item 2 (Photo) and drag ALL 3 selected items as a real stacked pile into drop zone!
                orbitReveal = 1.0 - smooth(5.95, 6.40, st)
                selectedSlots = [0, 2, 4]
                showDragSelectedPill = true
                showDropTargetZone = true

                let dragT = smooth(4.55, 5.75, st)
                let startPt = slotCenters[2]
                let destPt = CGPoint(x: 382, y: 390)
                cursorPos = lerpPt(slotCenters[4], startPt, smooth(4.35, 4.55, st))
                if st >= 4.55 {
                    cursorPos = lerpPt(startPt, destPt, dragT)
                    cursorClicking = st < 5.82
                    draggedOutSlots = st >= 5.82 ? [0, 2, 4] : []
                    dropTargetHighlighted = dragT > 0.65 && st < 5.95
                    if st < 5.92 {
                        let scale = 1.0 - 0.35 * smooth(5.75, 5.92, st)
                        draggedToken = PromoDraggedToken(
                            kind: .pile3,
                            position: cursorPos,
                            scale: CGFloat(scale),
                            opacity: 1.0 - smooth(5.80, 5.92, st)
                        )
                    }
                    if st >= 5.82 {
                        itemCount = 3
                    }
                }
                let closeRelax = smooth(5.95, 6.45, st)
                pose.emerge = lerp(0.96, 0.52, closeRelax)
                pose.belly = st >= 5.82 ? 0.50 : 0.85
                pose.pawReach = lerp(0.84, 0.78, closeRelax)
                pose.pupilX = -0.45
                pose.pupilY = 0.25 * (1.0 - closeRelax)
                stageZoom = lerp(1.02, 1.0, closeRelax)
            }
        }
        // ============================================================
        // SCENE 4 (16.0 – 21.5s): Pull Straight Out From Left Edge + Shake-to-Dizzy + Free-Fall!
        // ============================================================
        else if t < 21.5 {
            let st = t - 16.0 // 0..5.5
            sceneIndex = 3
            sceneProgress = st / 5.5
            headline = isZH ? "一把揪出来晃晕\n松手还会自由落体" : "Pull It Out. Shake It.\nDrop It In Mid-Air."
            accentWord = isZH ? "自由落体" : "Shake It."
            subtitle = isZH ? "统一全身物理骨架 · 多显示器跨屏无缝停靠" : "Full-body physics · Multi-monitor seamless dock"
            backdropShift = 0.56
            itemCount = 3
            showHeadBadge = false

            // Exact docked scruff coordinate in stage space (472×524, 1.22x left-edge scale)
            // matching EdgePanelController.beginUnifiedDrag for a 0.0pt jump pull-out from the left bezel!
            var dockedBasePose = VoidCatPose()
            dockedBasePose.emerge = 0.52
            dockedBasePose.belly = 0.50
            dockedBasePose.carry = 0.0
            let slotHead = VoidCatArtist.dockedHeadPoint(pose: dockedBasePose)
            let skel0 = VoidCatBodySkeleton.build(pose: dockedBasePose)
            let slotScruff = CGPoint(
                x: slotHead.x + (skel0.scruff.x - skel0.headCenter.x),
                y: slotHead.y + (skel0.scruff.y - skel0.headCenter.y)
            )
            let catScale: CGFloat = 1.22
            let dockedStageScruff = CGPoint(
                x: (CatPointerTracker.slotWidth - slotScruff.x) * catScale,
                y: catCenterY + (slotScruff.y - CatPointerTracker.slotHeight / 2.0) * catScale
            )
            let grabStart = CGPoint(x: dockedStageScruff.x - 4, y: dockedStageScruff.y + 2)
            let liftedCenter = CGPoint(x: 245, y: 162)

            if st < 0.32 {
                // Cursor glides straight to the docked cat's scruff on the left bezel and pinches down!
                mainCatCarried = true
                mainCatAnchor = dockedStageScruff
                let approachT = smooth(0.0, 0.24, st)
                cursorPos = lerpPt(CGPoint(x: 215, y: 295), grabStart, approachT)
                cursorClicking = st >= 0.25
                clickRipple = st >= 0.25 ? clamp((st - 0.25) / 0.26) : 0

                pose.carry = 0.0
                pose.emerge = 0.52
                pose.pawReach = 0.78
                pose.belly = 0.50
                pose.eyeWide = 0.80
                pose.pupilX = -0.35
                pose.facingScaleX = -1.0
            } else if st < 1.55 {
                // Continuous real-physics pull straight out from behind the left screen edge (x = 0)!
                let pullT = smooth(0.32, 1.55, st)
                mainCatCarried = true
                cursorClicking = true
                clickRipple = clamp((st - 0.25) / 0.26)

                // Slight natural upward lift arc as the user yanks the cat out of the left side
                let baseCursor = lerpPt(grabStart, liftedCenter, pullT)
                let liftArc = CGFloat(-18.0 * sin(pullT * .pi))
                cursorPos = CGPoint(x: baseCursor.x, y: baseCursor.y + liftArc)

                // Mirror EdgePanelController.updateUnifiedDrag: ramp carry 0 → 1 over horizontal pull out from edge
                let pullDeltaX = max(0.0, Double(cursorPos.x - grabStart.x))
                let carryT = clamp((pullDeltaX - 6.0) / 132.0)
                let smoothCarry = carryT * carryT * (3.0 - 2.0 * carryT)
                let offsetKeep = CGFloat(1.0 - smoothCarry)
                let grabOffsetX = grabStart.x - dockedStageScruff.x
                let grabOffsetY = grabStart.y - dockedStageScruff.y
                mainCatAnchor = CGPoint(
                    x: cursorPos.x - grabOffsetX * offsetKeep,
                    y: cursorPos.y - grabOffsetY * offsetKeep
                )

                // Rightward pull velocity causes hanging cat body & tail to lag LEFT (negative canonical swing)
                let pullVelEnv = sin(pullT * .pi)
                let pullLag = -16.0 * pullVelEnv * smoothCarry

                pose.carry = carryT
                pose.emerge = 0.52
                pose.pawReach = 0.78
                pose.belly = 0.50
                pose.carrySwing = pullLag
                pose.spineSwing = pullLag * 0.95
                pose.hipSwing = pullLag * 1.38
                pose.frontPawSwing = pullLag * 1.25
                pose.hindLegSwing = pullLag * 1.62
                pose.tailSwing = pullLag * 2.15
                pose.scruffStretch = 0.055 * pullVelEnv * smoothCarry
                pose.eyeWide = lerp(0.80, 0.54, smoothCarry)
                pose.pupilX = lerp(-0.35, -0.10, smoothCarry)
                pose.facingScaleX = -1.0
            } else if st < 3.55 {
                // Brisk left-right shaking -> staggered multi-spring whip + @_@ DIZZY SPIRALS + ORBITING STARS!
                let shakeT = st - 1.55 // 0..2.0
                let shakeEnv = smooth(0.0, 0.20, shakeT) * (1.0 - smooth(1.55, 1.95, shakeT))
                let freq = 14.0
                let dx = sin(shakeT * freq) * 62.0 * shakeEnv
                let dy = cos(shakeT * freq * 0.5) * 9.0 * shakeEnv
                let scruffPt = CGPoint(x: liftedCenter.x + CGFloat(dx), y: liftedCenter.y + CGFloat(dy))
                mainCatCarried = true
                mainCatAnchor = scruffPt
                cursorPos = scruffPt
                cursorClicking = true

                let dizzyAmt = smooth(0.48, 0.98, shakeT)
                pose.carry = 1.0
                pose.belly = 0.50
                pose.carrySwing = -cos(shakeT * freq - 0.15) * 24.0 * shakeEnv
                pose.spineSwing = -cos(shakeT * freq - 0.15) * 22.0 * shakeEnv
                pose.hipSwing = -cos(shakeT * freq - 0.35) * 32.0 * shakeEnv
                pose.frontPawSwing = -cos(shakeT * freq - 0.22) * 28.0 * shakeEnv
                pose.hindLegSwing = -cos(shakeT * freq - 0.48) * 38.0 * shakeEnv
                pose.tailSwing = -cos(shakeT * freq - 0.65) * 48.0 * shakeEnv
                pose.dizzy = dizzyAmt
                pose.vortexAngle = t * 180.0
                pose.strainPhase = t
                pose.eyeWide = 0.65
                pose.facingScaleX = -1.0
                stageZoom = 1.0
            } else if st < 4.58 {
                // Release in mid-air -> vertical gravity FREE-FALL off the bottom!
                let ft = st - 3.55 // 0..1.03
                cursorPos = liftedCenter
                cursorClicking = false
                mainCatCarried = true
                let dropY = Double(liftedCenter.y) + 490.0 * ft * ft
                mainCatAnchor = CGPoint(x: liftedCenter.x, y: CGFloat(dropY))
                mainCatAlpha = 1.0 - smooth(0.82, 1.00, ft)
                pose.carry = 1.0
                pose.belly = 0.50
                pose.freeFall = clamp(ft * 2.2)
                pose.dizzy = 1.0 - smooth(0.0, 0.35, ft)
                pose.vortexAngle = t * 180.0
                pose.strainPhase = t
                pose.eyeWide = 1.0
                pose.mouthOpen = 0.56
                pose.pupilX = 0.0
                pose.pupilY = 0.95
                pose.facingScaleX = -1.0
            } else {
                // Cheeky re-emergence from left screen edge!
                let rt = st - 4.58 // 0..0.92
                let pop = easeOutBack(clamp(rt / 0.52))
                mainCatCarried = false
                cursorPos = CGPoint(x: 280, y: 210)
                pose.emerge = 0.48 * pop
                pose.edgeHide = 1.0 - smooth(0.0, 0.34, rt)
                pose.pawReach = 0.72 * smooth(0.18, 0.56, rt)
                pose.belly = 0.50
                pose.eyeWide = 0.92
                pose.earPerk = 0.6 * sin(clamp(rt / 0.52) * .pi)
                pose.pupilX = -0.35
                showHeadBadge = rt > 0.36
            }
        }
        // ============================================================
        // SCENE 5 (21.5 – 25.5s): Petting Purr + Idle Zzz Sleep Mode
        // ============================================================
        else if t < 25.5 {
            let st = t - 21.5 // 0..4.0
            sceneIndex = 4
            sceneProgress = st / 4.0
            headline = isZH ? "摸摸就呼噜微笑\n静止自动入睡省电" : "Pet For Purrs.\nNaps When Idle."
            accentWord = isZH ? "入睡省电" : "Naps When Idle."
            subtitle = isZH ? "深睡自动降频 20fps · 息屏锁屏 0 耗电" : "Drops to 20fps in nap · 0fps when locked"
            backdropShift = 0.72
            itemCount = 3

            if st < 2.05 {
                // Smoothly glide cursor onto cat head, then gentle back-and-forth petting strokes -> blissful smile!
                let stroke = sin(max(0, st - 0.22) * 10.5)
                let petTarget = CGPoint(x: 84 + CGFloat(stroke * 18.0), y: 244 + CGFloat(cos(max(0, st - 0.22) * 5.2) * 6.0))
                cursorPos = lerpPt(CGPoint(x: 280, y: 210), petTarget, smooth(0.0, 0.24, st))
                let purrAmt = smooth(0.32, 0.80, st) * (1.0 - smooth(1.75, 2.05, st))
                pose.emerge = lerp(0.48, 0.58, smooth(0.0, 0.35, st))
                pose.pawReach = lerp(0.72, 0.60, smooth(0.0, 0.35, st))
                pose.belly = 0.50
                pose.purr = purrAmt
                pose.headTilt = 6.5 * purrAmt + 2.5 * stroke * purrAmt
                pose.tailSway = sin(t * 4.5) * 14.0
                purrSparkles = purrAmt
                stageZoom = CGFloat(lerp(1.0, 1.08, smooth(0.0, 0.35, st)))
                stageFocus = .zero
            } else {
                // Cursor parks away -> drowsy -> curled deep sleep with floating Z z z!
                let napT = st - 2.05 // 0..1.95
                cursorPos = lerpPt(CGPoint(x: 92, y: 252), CGPoint(x: 370, y: 380), smooth(0.0, 0.45, napT))
                let drowsy = smooth(0.25, 0.75, napT)
                let sleep = smooth(0.60, 1.25, napT)
                pose.emerge = lerp(0.56, 0.46, sleep)
                pose.pawReach = lerp(0.60, 0.0, drowsy)
                pose.belly = 0.52
                pose.drowsy = drowsy
                pose.sleep = sleep
                pose.suctionPhase = (t * 0.9).truncatingRemainder(dividingBy: 1.0)
                pose.breath = sin(t * 1.4) * 2.2
                pose.tailSway = sin(t * 1.1) * 3.0
                stageZoom = 1.08 + CGFloat(0.08 * sleep)
                stageFocus = .zero
            }
        }
        // ============================================================
        // SCENE 6 (25.5 – 29.0s): Dual Skins (Classic Black + Orange Tabby) & Features
        // ============================================================
        else if t < 29.0 {
            let st = t - 25.5 // 0..3.5
            sceneIndex = 5
            sceneProgress = st / 3.5
            headline = isZH ? "经典黑猫，\n还是暖橘条纹猫？" : "Classic Black\nor Orange Tabby."
            accentWord = isZH ? "暖橘条纹猫" : "Orange Tabby."
            subtitle = isZH ? "12 种语言 · 离线 OCR · 原生 Quick Look" : "12 Languages · Offline OCR · Native Quick Look"
            backdropShift = 0.86
            itemCount = 2
            menuBarStyle = st >= 1.5 ? .orangeTabby : .classicBlack
            showHeadBadge = false

            // Both cats peek from opposite edges playing with the cursor in the center!
            let wave = sin(st * 3.8)
            cursorPos = CGPoint(x: 236 + CGFloat(wave * 48.0), y: 248 + CGFloat(cos(st * 2.6) * 24.0))

            let leftBat = smooth(0.4, 0.8, st) * (1.0 - smooth(1.2, 1.6, st))
            pose.catStyle = .classicBlack
            pose.emerge = 0.62
            pose.pawReach = 0.84
            pose.pawSwat = 0.75 * leftBat
            pose.pawOpen = leftBat
            pose.swatVFX = leftBat * 0.8
            pose.belly = 0.35
            pose.eyeWide = 0.88
            pose.pupilX = -0.65
            pose.headTilt = -5 * leftBat
            pose.tailSway = sin(t * 3.0) * 10.0

            rightCatVisible = true
            let rightBat = smooth(1.4, 1.85, st) * (1.0 - smooth(2.25, 2.7, st))
            rightPose.catStyle = .orangeTabby
            rightPose.emerge = 0.62 * smooth(0.0, 0.45, st)
            rightPose.pawReach = 0.84
            rightPose.pawSwat = 0.82 * rightBat
            rightPose.pawOpen = rightBat
            rightPose.swatVFX = rightBat * 0.85
            rightPose.belly = 0.35
            rightPose.eyeWide = 0.88
            rightPose.pupilX = -0.65
            rightPose.headTilt = -6 * rightBat
            rightPose.strainPhase = t
            rightPose.tailSway = cos(t * 3.0) * 10.0

            featureChips = isZH
                ? ["原生快速预览", "离线 Vision OCR", "真 GIF 保真", "12 种语言"]
                : ["Quick Look", "Offline OCR", "True GIFs", "12 Languages"]
            chipsReveal = smooth(0.35, 1.05, st)
        }
        // ============================================================
        // SCENE 7 (29.0 – 32.0s): Apple-Style Brand Outro
        // ============================================================
        else {
            let st = t - 29.0 // 0..3.0
            sceneIndex = 6
            sceneProgress = st / 3.0
            headline = "VoidCat"
            accentWord = nil
            subtitle = isZH ? "养在 Mac 屏幕边缘的次元暂存猫" : "Your playful pocket on the Mac screen edge."
            backdropShift = 1.0
            mainCatVisible = false
            cursorVisible = false
            stageAlpha = 1.0 - smooth(0.0, 0.35, st)
            outroProgress = smooth(0.10, 0.85, st)
        }

        return PromoFrameState(
            time: t,
            lang: lang,
            assets: assets,
            sceneIndex: sceneIndex,
            sceneProgress: sceneProgress,
            headline: headline,
            accentWord: accentWord,
            subtitle: subtitle,
            stageAlpha: stageAlpha,
            stageZoom: stageZoom,
            stageFocusOffset: stageFocus,
            backdropHueShift: backdropShift,
            itemCount: itemCount,
            menuBarStyle: menuBarStyle,
            mainCatVisible: mainCatVisible,
            mainCatPose: pose,
            mainCatCarried: mainCatCarried,
            mainCatAnchor: mainCatAnchor,
            mainCatAlpha: mainCatAlpha,
            showHeadBadge: showHeadBadge,
            rightCatVisible: rightCatVisible,
            rightCatPose: rightPose,
            orbitReveal: orbitReveal,
            selectedSlots: selectedSlots,
            draggedOutSlots: draggedOutSlots,
            showCommandBadge: showCommandBadge,
            showDragSelectedPill: showDragSelectedPill,
            showDropTargetZone: showDropTargetZone,
            dropTargetHighlighted: dropTargetHighlighted,
            cursorVisible: cursorVisible,
            cursorPos: cursorPos,
            cursorClicking: cursorClicking,
            clickRipple: clickRipple,
            draggedToken: draggedToken,
            purrSparkles: purrSparkles,
            featureChips: featureChips,
            chipsReveal: chipsReveal,
            outroProgress: outroProgress
        )
    }
}

// MARK: - 9:16 X-Mobile Compositor View (540×960 @2x = 1080×1920)

private struct PromoStageView: View {
    let state: PromoFrameState

    var body: some View {
        ZStack {
            // Cinematic dark aurora backdrop (subtle color drift across chapters)
            LinearGradient(
                colors: [
                    Color(red: 0.055 + 0.025 * state.backdropHueShift, green: 0.075, blue: 0.145),
                    Color(red: 0.095, green: 0.105 + 0.025 * sin(state.backdropHueShift * .pi), blue: 0.210),
                    Color(red: 0.050, green: 0.065, blue: 0.125)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Soft ambient top/bottom nebula glows
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(red: 0.34, green: 0.42, blue: 0.96).opacity(0.28), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 240
                    )
                )
                .frame(width: 480, height: 480)
                .offset(x: -90, y: -250)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(red: 0.85, green: 0.48, blue: 0.24).opacity(state.sceneIndex == 5 ? 0.24 : 0.12), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 230
                    )
                )
                .frame(width: 460, height: 460)
                .offset(x: 130, y: 240)

            if state.sceneIndex < 6 {
                VStack(spacing: 0) {
                    // Safe top spacing for X mobile header / Dynamic Island
                    Spacer().frame(height: 112)

                    // Punchy kinetic headline block
                    headlineBlock
                        .frame(height: 112)
                        .padding(.horizontal, 28)

                    Spacer().frame(height: 14)

                    // Hero framed macOS desktop stage
                    mockMacScreenStage
                        .frame(width: PromoDirector.stageW, height: PromoDirector.stageH)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.09)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.2
                                )
                        )
                        .shadow(color: Color.black.opacity(0.48), radius: 28, y: 14)
                        .opacity(state.stageAlpha)

                    Spacer().frame(height: 22)

                    // Subtle bottom progress dots (safely above X mobile caption area)
                    chapterProgressBar

                    Spacer()
                }
            } else {
                outroCard
            }
        }
        .frame(width: PromoVideoRenderer.logicalWidth, height: PromoVideoRenderer.logicalHeight)
    }

    // MARK: - Top Kinetic Headline

    private var headlineBlock: some View {
        let enterT = min(1.0, state.sceneProgress / 0.14)
        let exitT = state.sceneProgress > 0.90 ? (1.0 - (state.sceneProgress - 0.90) / 0.10) : 1.0
        let alpha = enterT * exitT
        let slideY = CGFloat((1.0 - enterT) * 14.0)

        return VStack(spacing: 8) {
            Text(state.headline)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .minimumScaleFactor(0.84)

            Text(state.subtitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.74))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .offset(y: slideY)
        .opacity(alpha)
    }

    // MARK: - Hero Mock macOS Desktop Stage (472×524)

    private var mockMacScreenStage: some View {
        ZStack(alignment: .topLeading) {
            // Dreamy macOS wallpaper (light-to-twilight split so BOTH black & orange skins pop!)
            LinearGradient(
                colors: [
                    Color(red: 0.91, green: 0.93, blue: 0.97),
                    Color(red: 0.84, green: 0.88, blue: 0.95),
                    Color(red: 0.17, green: 0.20, blue: 0.30),
                    Color(red: 0.10, green: 0.12, blue: 0.19)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Subtle wallpaper horizon glow
            Ellipse()
                .fill(Color(red: 0.52, green: 0.56, blue: 0.96).opacity(0.20))
                .frame(width: 440, height: 150)
                .blur(radius: 36)
                .offset(x: 16, y: 210)

            // Subtle decorative macOS background window on the right so desktop feels alive
            if state.sceneIndex <= 2 {
                mockBackgroundWindow
                    .offset(x: 205, y: 68)
                    .opacity(state.sceneIndex == 2 ? 0.55 : 0.88)
            }

            // Drop receiver card in Scene 3 batch drag
            if state.showDropTargetZone {
                dropReceiverCard
                    .position(x: 378, y: 392)
            }

            // Simulated macOS Menu Bar at top of stage
            mockMenuBar

            // Scene 3: Orbiting physical miniatures + Drag Selected pill
            if state.orbitReveal > 0.01 {
                promoOrbitLayer
            }

            // Left-edge Main VoidCat (docked OR full-body pulled-out/carried/falling)
            if state.mainCatVisible {
                if state.mainCatCarried {
                    Canvas { ctx, _ in
                        // Match the docked left-edge cat's exact 1.22x scale and horizontal mirror (facing RIGHT)
                        // so grabbing at the bezel pulls the real full body seamlessly out from behind x = 0!
                        let catScale: CGFloat = 1.22
                        var renderPose = state.mainCatPose
                        renderPose.flipGlyphsX = true
                        let rawCarry = CGFloat(min(max(renderPose.carry, 0), 1))
                        let carryS = rawCarry * rawCarry * (3.0 - 2.0 * rawCarry)
                        let headRelX = (-34.0 + 20.0 * carryS)
                            + CGFloat(renderPose.headShiftX) * 0.85 * (1.0 - carryS * 0.7)
                            - (2.0 + 14.0 * carryS)
                        let bezelFromHead = state.mainCatAnchor.x / catScale - headRelX

                        var g = ctx
                        g.translateBy(x: state.mainCatAnchor.x, y: state.mainCatAnchor.y)
                        g.scaleBy(x: -catScale, y: catScale)
                        VoidCatFullBodyArtist.draw(
                            pose: renderPose,
                            in: &g,
                            anchor: .zero,
                            alignToScruff: true,
                            showDockedRestLimb: true,
                            bezelFromHead: bezelFromHead
                        )
                    }
                    .frame(width: PromoDirector.stageW, height: PromoDirector.stageH)
                    .shadow(color: Color.white.opacity(0.55), radius: 1.0)
                    .shadow(color: Color.black.opacity(0.24), radius: 6, y: 4)
                    .opacity(state.mainCatAlpha)
                } else {
                    ZStack(alignment: .topLeading) {
                        let renderPose: VoidCatPose = {
                            var p = state.mainCatPose
                            p.flipGlyphsX = true
                            return p
                        }()
                        Canvas { ctx, size in
                            VoidCatArtist.draw(pose: renderPose, in: &ctx, size: size)
                        }
                        .scaleEffect(x: -1, y: 1)
                        .shadow(color: Color.white.opacity(0.60), radius: 1.0)
                        .shadow(color: Color.white.opacity(0.24), radius: 2.5)
                        .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)

                        if state.showHeadBadge && state.itemCount > 0 {
                            let badgePos = VoidCatArtist.headTopBadgePosition(
                                pose: state.mainCatPose,
                                size: CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight),
                                edgeSide: .left
                            )
                            Text("\(state.itemCount)")
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(Color.black.opacity(0.92))
                                        .overlay(Capsule().stroke(Color.white.opacity(0.95), lineWidth: 1.3))
                                )
                                .position(x: badgePos.x, y: badgePos.y)
                        }
                    }
                    .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                    .scaleEffect(1.22, anchor: .leading)
                    .position(x: 98, y: PromoDirector.catCenterY)
                }
            }

            // Scene 6: Right-edge Orange Tabby counterpart!
            if state.rightCatVisible {
                Canvas { ctx, size in
                    VoidCatArtist.draw(pose: state.rightCatPose, in: &ctx, size: size)
                }
                .shadow(color: OrangeTabby.cream.opacity(0.55), radius: 1.0)
                .shadow(color: Color.black.opacity(0.20), radius: 4, y: 2)
                .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                .scaleEffect(1.22, anchor: .trailing)
                .position(x: PromoDirector.stageW - 98, y: PromoDirector.catCenterY)
            }

            // Scene 5: Purr heart/music shimmer sparkles above smiling cat
            if state.purrSparkles > 0.05 {
                purrSparklesLayer
            }

            // Scene 6: Crisp feature capability chips
            if !state.featureChips.isEmpty && state.chipsReveal > 0.01 {
                featureChipsLayer
            }

            // Active dragged item / stacked batch pile
            if let token = state.draggedToken, token.opacity > 0.01 {
                draggedTokenView(token)
                    .scaleEffect(token.scale)
                    .opacity(token.opacity)
                    .position(token.position)
            }

            // Virtual macOS Cursor + click ripple + ⌘ badge
            if state.cursorVisible {
                cursorLayer
            }
        }
        .scaleEffect(state.stageZoom, anchor: UnitPoint(x: 0.0, y: 0.52))
        .offset(state.stageFocusOffset)
    }

    private var purrSparklesLayer: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let phase = (state.time * 1.4 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0)
                let xPos: CGFloat = 112 + CGFloat(i - 1) * 26 + CGFloat(sin(phase * .pi * 2) * 6)
                let yPos: CGFloat = 196 - CGFloat(phase * 38)
                Image(systemName: i == 1 ? "heart.fill" : "sparkles")
                    .font(.system(size: i == 1 ? 13 : 12, weight: .bold))
                    .foregroundStyle(i == 1 ? Color(red: 0.98, green: 0.45, blue: 0.56) : Color(red: 1.0, green: 0.84, blue: 0.36))
                    .position(x: xPos, y: yPos)
                    .opacity(state.purrSparkles * sin(phase * .pi))
            }
        }
    }

    private var featureChipsLayer: some View {
        HStack(spacing: 8) {
            ForEach(0..<state.featureChips.count, id: \.self) { idx in
                let title = state.featureChips[idx]
                let yOff = CGFloat((1.0 - state.chipsReveal) * (10.0 + Double(idx) * 4.0))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.62))
                            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                    )
                    .offset(y: yOff)
                    .opacity(state.chipsReveal)
            }
        }
        .position(x: PromoDirector.stageW / 2, y: 454)
    }

    private var cursorLayer: some View {
        ZStack {
            if state.clickRipple > 0.01 && state.clickRipple < 0.99 {
                let d = 14 + CGFloat(state.clickRipple * 34)
                Circle()
                    .stroke(Color.accentColor.opacity(1.0 - state.clickRipple), lineWidth: 2.2)
                    .frame(width: d, height: d)
                    .position(state.cursorPos)
            }
            if state.showCommandBadge {
                Text("⌘")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.55), lineWidth: 1))
                    )
                    .shadow(color: Color.black.opacity(0.32), radius: 4, y: 2)
                    .position(x: state.cursorPos.x + 22, y: state.cursorPos.y + 18)
            }
            MacCursorArrow(pressing: state.cursorClicking)
                .position(x: state.cursorPos.x + 6, y: state.cursorPos.y + 9)
        }
    }

    // MARK: - Mock macOS Chrome

    private var mockMenuBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("Finder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("File")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Text("Edit")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Spacer()
            // Live VoidCat Menu Bar Status Item!
            HStack(spacing: 3) {
                Image(nsImage: state.menuBarStyle == .orangeTabby ? state.assets.menuOrangeIcon : state.assets.menuBlackIcon)
                    .resizable()
                    .frame(width: 14, height: 14)
                if state.itemCount > 0 {
                    Text("\(state.itemCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.black.opacity(0.82))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.06)))

            Image(systemName: "wifi")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.black.opacity(0.70))
            Text("21:40")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .frame(width: PromoDirector.stageW, height: 28)
        .background(Color.white.opacity(0.74))
    }

    private var mockBackgroundWindow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1.0, green: 0.38, blue: 0.35)).frame(width: 9, height: 9)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.22)).frame(width: 9, height: 9)
                Circle().fill(Color(red: 0.18, green: 0.78, blue: 0.35)).frame(width: 9, height: 9)
                Spacer()
            }
            .padding(.bottom, 4)

            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.08)).frame(width: 140, height: 12)
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.05)).frame(width: 200, height: 10)
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.05)).frame(width: 175, height: 10)
            Spacer()
        }
        .padding(14)
        .frame(width: 245, height: 185)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.72))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.black.opacity(0.08), lineWidth: 0.8))
        )
        .shadow(color: Color.black.opacity(0.10), radius: 12, y: 6)
    }

    private var dropReceiverCard: some View {
        let label = state.lang == .zh ? "松手接收 3 个文件" : "Drop 3 items here"
        return VStack(spacing: 6) {
            Image(systemName: state.dropTargetHighlighted ? "checkmark.circle.fill" : "folder.badge.plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(state.dropTargetHighlighted ? Color.accentColor : Color.white.opacity(0.82))
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.90))
        }
        .frame(width: 146, height: 84)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(state.dropTargetHighlighted ? Color.accentColor.opacity(0.24) : Color.black.opacity(0.42))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            state.dropTargetHighlighted ? Color.accentColor : Color.white.opacity(0.32),
                            style: StrokeStyle(lineWidth: 1.6, dash: [6, 4])
                        )
                )
        )
    }

    // MARK: - Scene 3 Orbit Layer

    private var promoOrbitLayer: some View {
        let catPt = CGPoint(x: 118, y: PromoDirector.catCenterY)
        let mouthPt = CGPoint(x: 110, y: PromoDirector.catCenterY - 4)
        let r = state.orbitReveal

        return ZStack(alignment: .topLeading) {
            ForEach(0..<6, id: \.self) { slot in
                let targetRaw = OrbitLayout.point(slot: slot, visibleCount: 6, catCenter: catPt, isRight: false)
                let target = CGPoint(x: targetRaw.x + 12, y: targetRaw.y)
                let pos = CGPoint(
                    x: mouthPt.x + (target.x - mouthPt.x) * CGFloat(r),
                    y: mouthPt.y + (target.y - mouthPt.y) * CGFloat(r)
                )
                let isSelected = state.selectedSlots.contains(slot)
                let isGone = state.draggedOutSlots.contains(slot)
                let scale = CGFloat(0.12 + 0.88 * r) * (isGone ? 0.4 : 1.0)

                orbitCardView(slot: slot)
                    .background {
                        if isSelected && slot <= 1 {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.18))
                                .padding(-3)
                        }
                    }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: 2.6)
                                .padding(slot <= 1 ? -3 : -1)
                                .shadow(color: Color.accentColor.opacity(0.45), radius: 6)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: 19, height: 19)
                                .background(Circle().fill(Color.accentColor))
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                                .offset(x: -6, y: -6)
                        }
                    }
                    .rotationEffect(.degrees(OrbitLayout.tilt(slot: slot) * r))
                    .scaleEffect(scale)
                    .opacity(isGone ? 0 : r)
                    .position(pos)
                    .zIndex(isSelected ? 20 + Double(6 - slot) : Double(6 - slot))
            }

            // Action pills beneath the cat
            let pillTitle = state.showDragSelectedPill
                ? (state.lang == .zh ? "拖出已选 (\(state.selectedSlots.count))" : "Drag Selected (\(state.selectedSlots.count))")
                : (state.lang == .zh ? "拖出全部 (6)" : "Drag All (6)")

            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 11, weight: .semibold))
                    Text(pillTitle)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.accentColor.opacity(0.90))
                        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.8))
                )
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            }
            .scaleEffect(CGFloat(0.7 + 0.3 * r))
            .opacity(r)
            .position(x: 92, y: PromoDirector.catCenterY + 124)
        }
    }

    @ViewBuilder
    private func orbitCardView(slot: Int) -> some View {
        switch slot {
        case 0:
            VStack(spacing: 2) {
                Image(nsImage: state.assets.folderIcon).resizable().frame(width: 54, height: 54)
                Text(state.lang == .zh ? "素材文件夹" : "Assets")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.75), radius: 2)
            }
        case 1:
            VStack(spacing: 2) {
                Image(nsImage: state.assets.pdfIcon).resizable().frame(width: 54, height: 54)
                Text(state.lang == .zh ? "发射计划.pdf" : "Launch.pdf")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.75), radius: 2)
            }
        case 2:
            Image(nsImage: state.assets.photoCard)
                .resizable()
                .frame(width: 88, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.35), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        case 3:
            Text(state.lang == .zh ? "随手记一条便签\n拖出来直接发给同事…" : "Quick note snippet\nReady to drop anywhere…")
                .font(.system(size: 9.5))
                .foregroundStyle(Color(white: 0.16))
                .padding(7)
                .frame(width: 86, height: 68, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.985, green: 0.978, blue: 0.955)))
                .shadow(color: .black.opacity(0.26), radius: 8, y: 3)
        case 4:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "globe").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
                    Text("github.com")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color(white: 0.12))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Text("/wantlvm-lab/voidcat").font(.system(size: 9)).foregroundStyle(Color(white: 0.42)).lineLimit(1)
            }
            .padding(8)
            .frame(width: 98, height: 56, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color(red: 0.97, green: 0.975, blue: 0.99)))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        default:
            Image(nsImage: state.assets.gifCard)
                .resizable()
                .frame(width: 84, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.35), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        }
    }

    @ViewBuilder
    private func draggedTokenView(_ token: PromoDraggedToken) -> some View {
        switch token.kind {
        case .photo:
            Image(nsImage: state.assets.photoCard)
                .resizable()
                .frame(width: 68, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.85), lineWidth: 1.4))
                .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
        case .pdf:
            Image(nsImage: state.assets.pdfIcon).resizable().frame(width: 56, height: 56)
                .shadow(color: .black.opacity(0.30), radius: 6, y: 3)
        case .folder:
            Image(nsImage: state.assets.folderIcon).resizable().frame(width: 58, height: 58)
                .shadow(color: .black.opacity(0.30), radius: 6, y: 3)
        case .url:
            orbitCardView(slot: 4).scaleEffect(0.75)
        case .note:
            orbitCardView(slot: 3).scaleEffect(0.75)
        case .gif:
            Image(nsImage: state.assets.gifCard)
                .resizable()
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.85), lineWidth: 1.4))
                .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
        case .pile3:
            ZStack(alignment: .bottomTrailing) {
                orbitCardView(slot: 4).scaleEffect(0.68).offset(x: 10, y: -8)
                Image(nsImage: state.assets.folderIcon).resizable().frame(width: 52, height: 52).offset(x: 5, y: -4)
                Image(nsImage: state.assets.photoCard)
                    .resizable()
                    .frame(width: 66, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.9), lineWidth: 1.4))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                Text("3")
                    .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.red))
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.2))
                    .offset(x: 9, y: 9)
            }
        }
    }

    // MARK: - Progress Bar & Outro

    private var chapterProgressBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<6, id: \.self) { idx in
                Capsule()
                    .fill(idx == state.sceneIndex ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                    .frame(width: idx == state.sceneIndex ? 24 : 7, height: 5)
            }
        }
    }

    private var outroCard: some View {
        let p = state.outroProgress
        let isZH = state.lang == .zh
        return VStack(spacing: 22) {
            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.87, green: 0.89, blue: 0.95)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                VoidCatStylePreview(style: .classicBlack, size: CGSize(width: 122, height: 112))
            }
            .frame(width: 136, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .shadow(color: Color(red: 0.35, green: 0.45, blue: 1.0).opacity(0.35), radius: 24, y: 10)
            .scaleEffect(CGFloat(0.72 + 0.28 * p))

            VStack(spacing: 10) {
                Text("VoidCat")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text(state.subtitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.80))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            HStack(spacing: 8) {
                ForEach(
                    isZH
                        ? ["macOS 13+", "原生零依赖", "Apple Silicon & Intel"]
                        : ["macOS 13+", "Zero Dependencies", "Universal Binary"],
                    id: \.self
                ) { badge in
                    Text(badge)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.12))
                                .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                        )
                }
            }
        }
        .opacity(p)
        .offset(y: CGFloat((1.0 - p) * 20.0))
    }
}

/// Crisp vector macOS pointer arrow.
private struct MacCursorArrow: View {
    let pressing: Bool

    var body: some View {
        Canvas { ctx, _ in
            var p = Path()
            p.move(to: CGPoint(x: 2, y: 1))
            p.addLine(to: CGPoint(x: 2, y: 20))
            p.addLine(to: CGPoint(x: 6.8, y: 15.6))
            p.addLine(to: CGPoint(x: 10.2, y: 22.4))
            p.addLine(to: CGPoint(x: 12.8, y: 21.1))
            p.addLine(to: CGPoint(x: 9.5, y: 14.3))
            p.addLine(to: CGPoint(x: 15.2, y: 14.0))
            p.closeSubpath()

            ctx.fill(p, with: .color(.black))
            ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(width: 20, height: 26)
        .scaleEffect(pressing ? 0.90 : 1.0)
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
    }
}

// MARK: - Frame-Locked 48kHz Stereo Soundtrack + VoidCat Foley Synthesizer

private enum PromoAudioBuilder {
    static let sampleRate = 48_000.0

    static func writeWAV(to url: URL, duration: Double) throws {
        let totalSamples = Int(duration * sampleRate)
        var left = [Double](repeating: 0, count: totalSamples)
        var right = [Double](repeating: 0, count: totalSamples)

        // 1. Warm minimalist 116 BPM indie synth groove (C-major9 -> A-minor9 -> F-major9 -> G6)
        let bpm = 116.0
        let beatDur = 60.0 / bpm
        let chords: [[Double]] = [
            [261.63, 329.63, 392.00, 493.88, 587.33], // Cmaj9
            [220.00, 261.63, 329.63, 392.00, 493.88], // Am9
            [174.61, 220.00, 261.63, 329.63, 392.00], // Fmaj9
            [196.00, 246.94, 293.66, 329.63, 392.00], // G6
        ]

        var beat = 0
        while Double(beat) * beatDur < duration - 0.8 {
            let t0 = Double(beat) * beatDur
            let bar = (beat / 4) % chords.count
            let beatInBar = beat % 4
            let chord = chords[bar]
            // Duck gently during Scene 5 nap & fade smoothly at outro
            let napDuck = (t0 >= 23.4 && t0 < 25.5) ? 0.48 : 1.0
            let outroFade = t0 > 29.0 ? max(0.0, 1.0 - (t0 - 29.0) / 2.8) : 1.0
            let musicGain = 0.22 * napDuck * outroFade

            // Soft kick on beats 0 & 2
            if beatInBar == 0 || beatInBar == 2 {
                mixKick(t0: t0, gain: 0.24 * napDuck * outroFade, left: &left, right: &right)
            }
            // Crisp gentle Rhodes pluck arpeggio on eighth notes
            let noteIdx = (beat + bar) % chord.count
            let pan = (noteIdx % 2 == 0) ? -0.25 : 0.25
            mixPluck(t0: t0, freq: chord[noteIdx], dur: beatDur * 0.9, gain: musicGain, pan: pan, left: &left, right: &right)
            if beatInBar == 0 {
                // Warm bass root
                mixPluck(t0: t0, freq: chord[0] * 0.5, dur: beatDur * 2.2, gain: musicGain * 0.95, pan: 0, left: &left, right: &right)
            }
            let halfT = t0 + beatDur * 0.5
            if halfT < duration - 0.8 {
                let hiNote = chord[(noteIdx + 2) % chord.count] * 2.0
                mixPluck(t0: halfT, freq: hiNote, dur: beatDur * 0.45, gain: musicGain * 0.45, pan: -pan, left: &left, right: &right)
            }
            beat += 1
        }

        // 2. Frame-accurate VoidCat Foley SFX matching every visual moment!
        // Scene 1: paw swish (1.28s) + first swallow (3.70s)
        mixSwish(t0: 1.28, gain: 0.22, left: &left, right: &right)
        mixSwallow(t0: 3.70, pitch: 1.0, left: &left, right: &right)

        // Scene 2: 5 rapid swallows + happy bubbly burp (7.55s)
        for i in 0..<5 {
            mixSwallow(t0: 4.5 + Double(i) * 0.58 + 0.44, pitch: 1.0 + Double(i) * 0.06, left: &left, right: &right)
        }
        mixBurp(t0: 7.58, left: &left, right: &right)

        // Scene 3: spit open (10.00s) + 3 tactile ⌘+click ticks + pile drag whoosh
        mixSpit(t0: 10.00, left: &left, right: &right)
        mixClick(t0: 11.20, pitch: 1.0, left: &left, right: &right)
        mixClick(t0: 12.22, pitch: 1.12, left: &left, right: &right)
        mixClick(t0: 13.26, pitch: 1.25, left: &left, right: &right)
        mixSwish(t0: 14.35, gain: 0.20, left: &left, right: &right)
        mixSpit(t0: 15.32, left: &left, right: &right)

        // Scene 4: grab click (16.26s) + pull-out swish (16.58s) + dizzy swirl (18.05s) + free-fall whistle (19.55s) + re-emerge pop (20.62s)
        mixClick(t0: 16.26, pitch: 0.92, left: &left, right: &right)
        mixSwish(t0: 16.58, gain: 0.20, left: &left, right: &right)
        mixDizzy(t0: 18.05, left: &left, right: &right)
        mixFall(t0: 19.55, left: &left, right: &right)
        mixSpit(t0: 20.62, left: &left, right: &right)

        // Scene 5: warm petting purr (21.85s)
        mixPurr(t0: 21.85, left: &left, right: &right)

        // Scene 6: playful dual swishes
        mixSwish(t0: 26.05, gain: 0.16, left: &left, right: &right)
        mixSwish(t0: 27.05, gain: 0.16, left: &left, right: &right)

        // Scene 7: warm final resolving Cmaj9 chime (29.25s)
        for (i, f) in [523.25, 659.25, 783.99, 1046.50].enumerated() {
            mixPluck(t0: 29.22 + Double(i) * 0.06, freq: f, dur: 2.0, gain: 0.16, pan: Double(i - 1) * 0.2, left: &left, right: &right)
        }

        // Write 16-bit PCM Stereo WAV
        var pcm = Data(capacity: 44 + totalSamples * 4)
        let dataSize = UInt32(totalSamples * 4)
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
        }
        pcm.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36) + dataSize)
        pcm.append(contentsOf: "WAVE".utf8)
        pcm.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(UInt16(2)) // stereo
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(sampleRate * 4))
        appendLE(UInt16(4))
        appendLE(UInt16(16))
        pcm.append(contentsOf: "data".utf8)
        appendLE(dataSize)

        for i in 0..<totalSamples {
            let l = Int16(max(-1.0, min(1.0, tanh(left[i] * 1.15))) * 32767.0)
            let r = Int16(max(-1.0, min(1.0, tanh(right[i] * 1.15))) * 32767.0)
            appendLE(l)
            appendLE(r)
        }
        try pcm.write(to: url, options: .atomic)
    }

    private static func mixKick(t0: Double, gain: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.14 * sampleRate)
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let t = Double(i) / sampleRate
            let freq = 135.0 * exp(-t * 28.0) + 46.0
            let env = exp(-t * 20.0) * min(1.0, t / 0.003)
            let s = sin(2.0 * .pi * freq * t) * env * gain
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixPluck(t0: Double, freq: Double, dur: Double, gain: Double, pan: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(dur * sampleRate)
        let gl = gain * (0.5 - pan * 0.35)
        let gr = gain * (0.5 + pan * 0.35)
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let t = Double(i) / sampleRate
            let env = min(1.0, t / 0.008) * exp(-t * (3.6 / max(0.25, dur)))
            let s = (sin(2.0 * .pi * freq * t) + 0.25 * sin(2.0 * .pi * freq * 2.0 * t) * exp(-t * 8.0)) * env
            left[idx] += s * gl
            right[idx] += s * gr
        }
    }

    private static func mixSwallow(t0: Double, pitch: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.14 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let freq = (520.0 - 330.0 * p) * pitch
            phase += 2.0 * .pi * freq / sampleRate
            let env = sin(p * .pi) * exp(-p * 2.2)
            let s = sin(phase) * env * 0.34
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixSpit(t0: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.11 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let freq = 300.0 + 520.0 * p * p
            phase += 2.0 * .pi * freq / sampleRate
            let env = sin(p * .pi) * (1.0 - p * 0.4)
            let s = sin(phase) * env * 0.28
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixClick(t0: Double, pitch: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.055 * sampleRate)
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let t = Double(i) / sampleRate
            let env = min(1.0, t / 0.002) * exp(-t * 58.0)
            let s = sin(2.0 * .pi * 920.0 * pitch * t) * env * 0.26
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixBurp(t0: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.32 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let t = Double(i) / sampleRate
            let freq = (160.0 + 75.0 * sin(p * .pi)) + sin(2.0 * .pi * 24.0 * t) * 14.0
            phase += 2.0 * .pi * freq / sampleRate
            let env = sin(p * .pi) * (0.7 + 0.3 * sin(2.0 * .pi * 16.0 * t))
            let s = (sin(phase) * 0.72 + sin(phase * 2.0) * 0.24) * env * 0.30
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixDizzy(t0: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.45 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let t = Double(i) / sampleRate
            let freq = 620.0 + 185.0 * sin(2.0 * .pi * 8.5 * t) - 110.0 * p
            phase += 2.0 * .pi * freq / sampleRate
            let env = sin(p * .pi)
            let s = sin(phase) * env * 0.24
            left[idx] += s * (0.5 + 0.3 * sin(t * 14))
            right[idx] += s * (0.5 - 0.3 * sin(t * 14))
        }
    }

    private static func mixFall(t0: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.38 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let freq = 860.0 * pow(0.24, p)
            phase += 2.0 * .pi * freq / sampleRate
            let env = min(1.0, p * 8.0) * (1.0 - p)
            let s = sin(phase) * env * 0.26
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixPurr(t0: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.95 * sampleRate)
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let t = Double(i) / sampleRate
            let env = sin(p * .pi)
            let mod = 0.55 + 0.45 * sin(2.0 * .pi * 24.0 * t)
            let s = (sin(2.0 * .pi * 82.0 * t) * 0.65 + sin(2.0 * .pi * 164.0 * t) * 0.25) * mod * env * 0.28
            left[idx] += s
            right[idx] += s
        }
    }

    private static func mixSwish(t0: Double, gain: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.10 * sampleRate)
        var phase = 0.0
        for i in 0..<count {
            let idx = start + i
            guard idx >= 0 && idx < left.count else { continue }
            let p = Double(i) / Double(count)
            let freq = 260.0 + 480.0 * sin(p * .pi)
            phase += 2.0 * .pi * freq / sampleRate
            let env = sin(p * .pi) * (1.0 - p * 0.3)
            let s = sin(phase) * env * gain
            left[idx] += s
            right[idx] += s
        }
    }

    static func writeUpdateGIFWAV(to url: URL, duration: Double) throws {
        let totalSamples = Int(duration * sampleRate)
        var left = [Double](repeating: 0, count: totalSamples)
        var right = [Double](repeating: 0, count: totalSamples)

        // Snappy 120 BPM warm indie groove tailored to the 20.0s v1.0.1 release video
        let bpm = 120.0
        let beatDur = 60.0 / bpm
        let chords: [[Double]] = [
            [261.63, 329.63, 392.00, 493.88, 587.33], // Cmaj9
            [220.00, 261.63, 329.63, 392.00, 493.88], // Am9
            [174.61, 220.00, 261.63, 329.63, 392.00], // Fmaj9
            [196.00, 246.94, 293.66, 329.63, 392.00], // G6
        ]

        var beat = 0
        while Double(beat) * beatDur < duration - 0.6 {
            let t0 = Double(beat) * beatDur
            let bar = (beat / 4) % chords.count
            let beatInBar = beat % 4
            let chord = chords[bar]
            let outroFade = t0 > 17.0 ? max(0.0, 1.0 - (t0 - 17.0) / 2.4) : 1.0
            let musicGain = 0.21 * outroFade

            if beatInBar == 0 || beatInBar == 2 {
                mixKick(t0: t0, gain: 0.23 * outroFade, left: &left, right: &right)
            }
            let noteIdx = (beat + bar) % chord.count
            let pan = (noteIdx % 2 == 0) ? -0.24 : 0.24
            mixPluck(t0: t0, freq: chord[noteIdx], dur: beatDur * 0.88, gain: musicGain, pan: pan, left: &left, right: &right)
            if beatInBar == 0 {
                mixPluck(t0: t0, freq: chord[0] * 0.5, dur: beatDur * 2.1, gain: musicGain * 0.92, pan: 0, left: &left, right: &right)
            }
            let halfT = t0 + beatDur * 0.5
            if halfT < duration - 0.6 {
                let hiNote = chord[(noteIdx + 2) % chord.count] * 2.0
                mixPluck(t0: halfT, freq: hiNote, dur: beatDur * 0.44, gain: musicGain * 0.44, pan: -pan, left: &left, right: &right)
            }
            beat += 1
        }

        // Exact frame-locked Foley SFX for the 4 v1.0.1 scenes
        // Scene 1: grab GIF #1 (1.78s), swallow (3.92s) + bright save ping
        mixClick(t0: 1.78, pitch: 1.0, left: &left, right: &right)
        mixSwish(t0: 2.20, gain: 0.14, left: &left, right: &right)
        mixSwallow(t0: 3.92, pitch: 1.02, left: &left, right: &right)
        mixPluck(t0: 4.18, freq: 783.99, dur: 0.45, gain: 0.14, pan: -0.15, left: &left, right: &right)

        // Scene 2: grab GIF #2 (7.78s), swallow (9.72s) + higher save ping
        mixClick(t0: 7.78, pitch: 1.08, left: &left, right: &right)
        mixSwish(t0: 8.15, gain: 0.14, left: &left, right: &right)
        mixSwallow(t0: 9.72, pitch: 1.12, left: &left, right: &right)
        mixPluck(t0: 9.96, freq: 880.00, dur: 0.45, gain: 0.14, pan: -0.15, left: &left, right: &right)

        // Scene 3: click VoidCat (11.55s) + spit open (11.64s) + drag GIF #2 out (14.35s) + drop success (15.86s)
        mixClick(t0: 11.55, pitch: 1.0, left: &left, right: &right)
        mixSpit(t0: 11.64, left: &left, right: &right)
        mixClick(t0: 14.35, pitch: 1.12, left: &left, right: &right)
        mixSwish(t0: 14.55, gain: 0.18, left: &left, right: &right)
        mixPluck(t0: 15.86, freq: 659.25, dur: 0.55, gain: 0.16, pan: 0.2, left: &left, right: &right)
        mixPluck(t0: 15.94, freq: 1046.50, dur: 0.65, gain: 0.16, pan: 0.2, left: &left, right: &right)

        // Scene 4: warm resolving Cmaj9 brand chime (17.22s)
        for (i, f) in [523.25, 659.25, 783.99, 1046.50].enumerated() {
            mixPluck(t0: 17.22 + Double(i) * 0.06, freq: f, dur: 2.0, gain: 0.16, pan: Double(i - 1) * 0.2, left: &left, right: &right)
        }

        // Write 16-bit PCM Stereo WAV
        var pcm = Data(capacity: 44 + totalSamples * 4)
        let dataSize = UInt32(totalSamples * 4)
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
        }
        pcm.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36) + dataSize)
        pcm.append(contentsOf: "WAVE".utf8)
        pcm.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(UInt16(2))
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(sampleRate * 4))
        appendLE(UInt16(4))
        appendLE(UInt16(16))
        pcm.append(contentsOf: "data".utf8)
        appendLE(dataSize)

        for i in 0..<totalSamples {
            let l = Int16(max(-1.0, min(1.0, tanh(left[i] * 1.15))) * 32767.0)
            let r = Int16(max(-1.0, min(1.0, tanh(right[i] * 1.15))) * 32767.0)
            appendLE(l)
            appendLE(r)
        }
        try pcm.write(to: url, options: .atomic)
    }
}

// MARK: - v1.0.1 English X-GIF Update Video Renderer (`--update-gif <gif1> <gif2>`)

private struct PromoGIFClip {
    struct Frame {
        let image: NSImage
        let endTime: Double
    }
    let frames: [Frame]
    let totalDuration: Double
    let aspectSize: CGSize
    let frameCount: Int

    static func load(path: String?, fallback: NSImage) -> PromoGIFClip {
        if let path, FileManager.default.fileExists(atPath: path),
           let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) {
            let count = CGImageSourceGetCount(src)
            var frames: [Frame] = []
            frames.reserveCapacity(count)
            var acc = 0.0
            var aspect = CGSize(width: 480, height: 320)
            for i in 0..<count {
                guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
                if frames.isEmpty {
                    aspect = CGSize(width: cg.width, height: cg.height)
                }
                let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let rawDelay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
                    ?? 0.1
                let delay = max(0.02, rawDelay)
                acc += delay
                let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                frames.append(Frame(image: nsImg, endTime: acc))
            }
            if !frames.isEmpty && acc > 0 {
                return PromoGIFClip(frames: frames, totalDuration: acc, aspectSize: aspect, frameCount: frames.count)
            }
        }
        return PromoGIFClip(
            frames: [Frame(image: fallback, endTime: 1.0)],
            totalDuration: 1.0,
            aspectSize: fallback.size,
            frameCount: 1
        )
    }

    func image(at time: Double) -> NSImage {
        guard frames.count > 1, totalDuration > 0 else { return frames[0].image }
        let wrapped = time.truncatingRemainder(dividingBy: totalDuration)
        let t = wrapped < 0 ? wrapped + totalDuration : wrapped
        for f in frames where t < f.endTime {
            return f.image
        }
        return frames.last!.image
    }
}

private struct GIFUpdateFrameState {
    let time: Double
    let gif1: PromoGIFClip
    let gif2: PromoGIFClip
    let menuBlackIcon: NSImage

    let sceneIndex: Int // 0..3
    let sceneProgress: Double
    let headline: String
    let subtitle: String
    let stageAlpha: Double
    let stageZoom: CGFloat
    let backdropShift: Double

    let itemCount: Int
    let catPose: VoidCatPose
    let showHeadBadge: Bool

    // Mock X browser card on the right
    let xBrowserOpacity: Double
    let xFeedScrollY: CGFloat // 0 = Post #1 centered, 1 = Post #2 centered
    let xPost1Dimmed: Double
    let xPost2Dimmed: Double

    // Status pill toast near VoidCat
    let savedPillText: String?
    let savedPillOpacity: Double

    // Scene 3: Orbit + Drop Target
    let orbitReveal: Double
    let slot1Hidden: Bool // GIF #2 dragged out of orbit
    let showDropTarget: Bool
    let dropTargetHighlighted: Bool
    let dropTargetReceivedGIF2: Bool

    // Dragged live animated GIF token
    let draggedGIFIndex: Int? // 1 or 2
    let draggedPosition: CGPoint
    let draggedScale: CGFloat
    let draggedOpacity: Double

    // Virtual cursor
    let cursorVisible: Bool
    let cursorPos: CGPoint
    let cursorClicking: Bool
    let clickRipple: Double

    let outroProgress: Double
}

private enum GIFUpdateDirector {
    static let duration: Double = 20.0
    static let stageW: CGFloat = 472
    static let stageH: CGFloat = 524
    static let catCenterY: CGFloat = 278

    // Orbit slot centers cleanly clear of VoidCat's ears & outstretched paw!
    static let slot0Center = CGPoint(x: 244, y: 176) // GIF #1 (16:9 wide-eyed cat)
    static let slot1Center = CGPoint(x: 244, y: 348) // GIF #2 (4:3 MacBook kitten)
    static let dropZoneCenter = CGPoint(x: 386, y: 266)

    private static func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(max(v, lo), hi)
    }

    private static func smooth(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = clamp((x - edge0) / max(0.0001, edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func lerpPt(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let s = CGFloat(clamp(t))
        return CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s)
    }

    @MainActor
    static func evaluate(
        time t: Double,
        gif1: PromoGIFClip,
        gif2: PromoGIFClip,
        menuBlackIcon: NSImage
    ) -> GIFUpdateFrameState {
        var sceneIndex = 0
        var sceneProgress = 0.0
        var headline = ""
        var subtitle = ""
        var stageAlpha = 1.0
        var stageZoom: CGFloat = 1.0
        var backdropShift = 0.0

        var itemCount = 0
        var pose = VoidCatPose()
        pose.catStyle = .classicBlack
        pose.emerge = 0.44
        pose.pawReach = 0.76
        pose.eyeWide = 0.82
        pose.tailSway = sin(t * 2.6) * 9.0
        pose.breath = sin(t * 2.0) * 1.1
        pose.vortexAngle = t * 180.0
        pose.strainPhase = t
        pose.suctionPhase = (t * 1.4).truncatingRemainder(dividingBy: 1.0)
        var showHeadBadge = true

        var xBrowserOpacity = 1.0
        var xFeedScrollY: CGFloat = 0.0
        var xPost1Dimmed = 0.0
        var xPost2Dimmed = 0.0

        var savedPillText: String? = nil
        var savedPillOpacity = 0.0

        var orbitReveal = 0.0
        var slot1Hidden = false
        var showDropTarget = false
        var dropTargetHighlighted = false
        var dropTargetReceivedGIF2 = false

        var draggedGIFIndex: Int? = nil
        var draggedPosition = CGPoint.zero
        var draggedScale: CGFloat = 1.0
        var draggedOpacity = 0.0

        var cursorVisible = true
        var cursorPos = CGPoint(x: 340, y: 245)
        var cursorClicking = false
        var clickRipple = 0.0
        var outroProgress = 0.0

        let postMediaCenter = CGPoint(x: 318, y: 242)
        let mouthPt = CGPoint(x: 110, y: 274)

        // ============================================================
        // SCENE 1 (0.0 – 6.2s): Drag Real X GIF #1 Straight Off X!
        // ============================================================
        if t < 6.2 {
            sceneIndex = 0
            sceneProgress = t / 6.2
            headline = "Drag GIFs Straight Off X."
            subtitle = "No more static images — saves the real looping .gif"
            backdropShift = 0.0

            if t < 1.75 {
                // Cursor glides over GIF #1 looping live on X
                cursorPos = lerpPt(CGPoint(x: 410, y: 360), postMediaCenter, smooth(0.35, 1.45, t))
                pose.emerge = 0.42
                pose.pupilX = -0.62
                pose.pupilY = -0.06
            } else if t < 4.05 {
                // Press & drag GIF #1 straight off the X post into VoidCat's open mouth!
                let dragT = smooth(1.88, 3.85, t)
                cursorPos = lerpPt(postMediaCenter, mouthPt, dragT)
                cursorClicking = t >= 1.78 && t < 3.92
                clickRipple = clamp((t - 1.78) / 0.28)
                xPost1Dimmed = 0.42 * smooth(1.82, 2.20, t)

                let approach = smooth(2.35, 3.45, t) * (1.0 - smooth(3.88, 4.05, t))
                let gulp = smooth(3.88, 4.05, t)
                pose.emerge = 0.44 + 0.30 * approach
                pose.mouthOpen = approach
                pose.eyeWide = 0.85 + 0.15 * approach
                pose.pupilX = -0.65
                pose.squashX = 1.0 + 0.14 * gulp
                pose.squashY = 1.0 - 0.11 * gulp
                pose.gulpProgress = gulp
                pose.belly = t >= 3.92 ? 0.22 * smooth(3.92, 4.05, t) : 0.0
                itemCount = t >= 3.92 ? 1 : 0

                if t < 3.98 {
                    draggedGIFIndex = 1
                    let shrink = 1.0 - 0.72 * smooth(3.50, 3.95, t)
                    draggedPosition = lerpPt(cursorPos, CGPoint(x: 98, y: 276), smooth(3.55, 3.95, t))
                    draggedScale = CGFloat(shrink)
                    draggedOpacity = 1.0 - smooth(3.85, 3.98, t)
                }
                stageZoom = 1.0
            } else {
                // Swallow celebration + glowing "Saved as .gif (11 frames)" pill + scroll feed to Post #2!
                itemCount = 1
                let postGulp = smooth(4.05, 4.45, t)
                pose.emerge = lerp(0.56, 0.46, postGulp)
                pose.belly = 0.22
                pose.squashX = 1.0 + 0.14 * (1.0 - postGulp)
                pose.squashY = 1.0 - 0.11 * (1.0 - postGulp)
                pose.gulpProgress = 1.0 - postGulp
                pose.purr = smooth(4.05, 4.35, t) * (1.0 - smooth(5.10, 5.65, t)) * 0.85
                pose.pupilX = -0.45

                savedPillText = "Saved true .gif · \(gif1.frameCount) frames"
                savedPillOpacity = smooth(4.08, 4.32, t) * (1.0 - smooth(5.55, 5.95, t))

                let scrollT = smooth(5.20, 6.15, t)
                xFeedScrollY = CGFloat(scrollT)
                cursorPos = lerpPt(mouthPt, CGPoint(x: 345, y: 280), smooth(4.15, 5.45, t))
            }
        }
        // ============================================================
        // SCENE 2 (6.2 – 11.2s): Drag Real X GIF #2 (MacBook Kitten!)
        // ============================================================
        else if t < 11.2 {
            let st = t - 6.2 // 0..5.0
            sceneIndex = 1
            sceneProgress = st / 5.0
            headline = "Works on Every X GIF."
            subtitle = "Chrome · Safari · Arc · Edge — zero extensions"
            backdropShift = 0.28
            xFeedScrollY = 1.0

            if st < 1.55 {
                // Let the scheming MacBook kitten GIF loop live for a clear beat!
                itemCount = 1
                pose.belly = 0.22
                pose.emerge = 0.46
                pose.pupilX = -0.60
                cursorPos = lerpPt(CGPoint(x: 345, y: 280), postMediaCenter, smooth(0.45, 1.35, st))
            } else if st < 3.65 {
                // Drag GIF #2 directly off X into VoidCat's mouth!
                let dragT = smooth(1.65, 3.45, st)
                cursorPos = lerpPt(postMediaCenter, mouthPt, dragT)
                cursorClicking = st >= 1.58 && st < 3.52
                clickRipple = clamp((st - 1.58) / 0.28)
                xPost2Dimmed = 0.42 * smooth(1.62, 1.98, st)

                let approach = smooth(2.05, 3.10, st) * (1.0 - smooth(3.48, 3.65, st))
                let gulp = smooth(3.48, 3.65, st)
                pose.emerge = 0.46 + 0.30 * approach
                pose.mouthOpen = approach
                pose.eyeWide = 0.86 + 0.14 * approach
                pose.pupilX = -0.65
                pose.squashX = 1.0 + 0.14 * gulp
                pose.squashY = 1.0 - 0.11 * gulp
                pose.gulpProgress = gulp
                pose.belly = lerp(0.22, 0.42, smooth(3.50, 3.65, st))
                itemCount = st >= 3.52 ? 2 : 1

                if st < 3.58 {
                    draggedGIFIndex = 2
                    let shrink = 1.0 - 0.72 * smooth(3.15, 3.55, st)
                    draggedPosition = lerpPt(cursorPos, CGPoint(x: 98, y: 276), smooth(3.20, 3.55, st))
                    draggedScale = CGFloat(shrink)
                    draggedOpacity = 1.0 - smooth(3.45, 3.58, st)
                }
                stageZoom = 1.0
            } else {
                // Happy gulp + "Looping .gif saved" pill + fade X browser out for Scene 3!
                itemCount = 2
                let postGulp = smooth(3.65, 4.05, st)
                pose.emerge = lerp(0.56, 0.48, postGulp)
                pose.belly = 0.42
                pose.squashX = 1.0 + 0.14 * (1.0 - postGulp)
                pose.squashY = 1.0 - 0.11 * (1.0 - postGulp)
                pose.gulpProgress = 1.0 - postGulp
                pose.purr = smooth(3.65, 3.95, st) * (1.0 - smooth(4.55, 4.95, st)) * 0.85
                pose.pupilX = -0.42

                savedPillText = "True looping .gif · \(gif2.frameCount) frames"
                savedPillOpacity = smooth(3.68, 3.92, st) * (1.0 - smooth(4.60, 4.95, st))
                xBrowserOpacity = 1.0 - smooth(4.55, 5.0, st)
                cursorPos = lerpPt(mouthPt, CGPoint(x: 175, y: 275), smooth(3.75, 4.65, st))
            }
        }
        // ============================================================
        // SCENE 3 (11.2 – 17.0s): Open Orbit (Both Live GIFs!) + Drag Out Real .gif!
        // ============================================================
        else if t < 17.0 {
            let st = t - 11.2 // 0..5.8
            sceneIndex = 2
            sceneProgress = st / 5.8
            headline = "Always Animated.\nDrag Out Anywhere."
            subtitle = "Both GIFs play live in VoidCat & drop as real .gif files"
            backdropShift = 0.62
            xBrowserOpacity = 0.0
            showHeadBadge = false
            showDropTarget = st >= 1.2

            if st < 0.85 {
                // Click VoidCat to pop open the orbit shelf!
                itemCount = 2
                cursorPos = lerpPt(CGPoint(x: 175, y: 275), CGPoint(x: 84, y: 266), smooth(0.0, 0.32, st))
                cursorClicking = st >= 0.35 && st < 0.52
                clickRipple = st >= 0.35 ? clamp((st - 0.35) / 0.28) : 0
                orbitReveal = smooth(0.42, 0.85, st)
                pose.emerge = lerp(0.48, 0.74, smooth(0.38, 0.78, st))
                pose.mouthOpen = 0.75 * smooth(0.38, 0.60, st) * (1.0 - smooth(0.68, 0.85, st))
                pose.belly = 0.42
                pose.pawReach = 0.84
            } else if st < 3.15 {
                // Let BOTH real GIFs play live for 2.3 full seconds in VoidCat's orbit!
                itemCount = 2
                orbitReveal = 1.0
                pose.emerge = 0.74
                pose.belly = 0.34
                pose.pawReach = 0.84
                pose.eyeWide = 0.90
                pose.pupilX = -0.45
                cursorPos = lerpPt(CGPoint(x: 84, y: 266), slot1Center, smooth(1.95, 2.95, st))
            } else {
                // Grab GIF #2 (MacBook kitten) off the orbit and drop it into the target app card!
                let dragT = smooth(3.22, 4.65, st)
                cursorPos = lerpPt(slot1Center, dropZoneCenter, dragT)
                cursorClicking = st >= 3.15 && st < 4.68
                clickRipple = st >= 3.15 && st < 3.55 ? clamp((st - 3.15) / 0.28) : 0

                let dropped = st >= 4.68
                slot1Hidden = st >= 3.22
                dropTargetHighlighted = dragT > 0.68 && !dropped
                dropTargetReceivedGIF2 = dropped
                itemCount = dropped ? 1 : 2
                orbitReveal = 1.0 - smooth(5.15, 5.65, st)

                if st >= 3.22 && !dropped {
                    draggedGIFIndex = 2
                    draggedPosition = cursorPos
                    draggedScale = 0.92
                    draggedOpacity = 1.0
                }
                let closeT = smooth(5.15, 5.65, st)
                pose.emerge = lerp(0.74, 0.46, closeT)
                pose.belly = dropped ? 0.22 : 0.34
                pose.pawReach = lerp(0.84, 0.76, closeT)
                pose.pupilX = -0.55
                pose.pupilY = 0.12 * (1.0 - closeT)
            }
        }
        // ============================================================
        // SCENE 4 (17.0 – 20.0s): Crisp Apple-Style v1.0.1 Release Outro
        // ============================================================
        else {
            let st = t - 17.0 // 0..3.0
            sceneIndex = 3
            sceneProgress = st / 3.0
            headline = "VoidCat v1.0.1"
            subtitle = "Drag GIFs straight off X.\nSaved as real looping .gif files."
            backdropShift = 1.0
            xBrowserOpacity = 0.0
            cursorVisible = false
            stageAlpha = 1.0 - smooth(0.0, 0.32, st)
            outroProgress = smooth(0.08, 0.78, st)
        }

        return GIFUpdateFrameState(
            time: t,
            gif1: gif1,
            gif2: gif2,
            menuBlackIcon: menuBlackIcon,
            sceneIndex: sceneIndex,
            sceneProgress: sceneProgress,
            headline: headline,
            subtitle: subtitle,
            stageAlpha: stageAlpha,
            stageZoom: stageZoom,
            backdropShift: backdropShift,
            itemCount: itemCount,
            catPose: pose,
            showHeadBadge: showHeadBadge,
            xBrowserOpacity: xBrowserOpacity,
            xFeedScrollY: xFeedScrollY,
            xPost1Dimmed: xPost1Dimmed,
            xPost2Dimmed: xPost2Dimmed,
            savedPillText: savedPillText,
            savedPillOpacity: savedPillOpacity,
            orbitReveal: orbitReveal,
            slot1Hidden: slot1Hidden,
            showDropTarget: showDropTarget,
            dropTargetHighlighted: dropTargetHighlighted,
            dropTargetReceivedGIF2: dropTargetReceivedGIF2,
            draggedGIFIndex: draggedGIFIndex,
            draggedPosition: draggedPosition,
            draggedScale: draggedScale,
            draggedOpacity: draggedOpacity,
            cursorVisible: cursorVisible,
            cursorPos: cursorPos,
            cursorClicking: cursorClicking,
            clickRipple: clickRipple,
            outroProgress: outroProgress
        )
    }
}

private struct GIFUpdateStageView: View {
    let state: GIFUpdateFrameState

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.055 + 0.025 * state.backdropShift, green: 0.075, blue: 0.145),
                    Color(red: 0.095, green: 0.105 + 0.025 * sin(state.backdropShift * .pi), blue: 0.215),
                    Color(red: 0.050, green: 0.065, blue: 0.125)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(red: 0.34, green: 0.46, blue: 0.98).opacity(0.28), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 240
                    )
                )
                .frame(width: 480, height: 480)
                .offset(x: -90, y: -250)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(red: 0.18, green: 0.78, blue: 0.62).opacity(0.18), .clear],
                        center: .center,
                        startRadius: 10,
                        endRadius: 230
                    )
                )
                .frame(width: 460, height: 460)
                .offset(x: 130, y: 240)

            if state.sceneIndex < 3 {
                VStack(spacing: 0) {
                    Spacer().frame(height: 98)

                    // Release badge pill
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("NEW IN v1.0.1")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .tracking(0.8)
                    }
                    .foregroundStyle(Color(red: 0.62, green: 0.92, blue: 1.0))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .overlay(Capsule().stroke(Color(red: 0.55, green: 0.88, blue: 1.0).opacity(0.38), lineWidth: 0.9))
                    )

                    Spacer().frame(height: 10)

                    headlineBlock
                        .frame(height: 96)
                        .padding(.horizontal, 26)

                    Spacer().frame(height: 12)

                    mockDesktopStage
                        .frame(width: GIFUpdateDirector.stageW, height: GIFUpdateDirector.stageH)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.09)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.2
                                )
                        )
                        .shadow(color: Color.black.opacity(0.48), radius: 28, y: 14)
                        .opacity(state.stageAlpha)

                    Spacer().frame(height: 20)

                    // 3-chapter progress dots
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { idx in
                            Capsule()
                                .fill(idx == state.sceneIndex ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                                .frame(width: idx == state.sceneIndex ? 24 : 7, height: 5)
                        }
                    }

                    Spacer()
                }
            } else {
                outroCard
            }
        }
        .frame(width: PromoVideoRenderer.logicalWidth, height: PromoVideoRenderer.logicalHeight)
    }

    private var headlineBlock: some View {
        let enterT = min(1.0, state.sceneProgress / 0.14)
        let exitT = state.sceneProgress > 0.92 ? (1.0 - (state.sceneProgress - 0.92) / 0.08) : 1.0
        let alpha = enterT * exitT
        let slideY = CGFloat((1.0 - enterT) * 12.0)

        return VStack(spacing: 7) {
            Text(state.headline)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .minimumScaleFactor(0.84)

            Text(state.subtitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .offset(y: slideY)
        .opacity(alpha)
    }

    private var mockDesktopStage: some View {
        ZStack(alignment: .topLeading) {
            // Light-to-twilight split wallpaper
            LinearGradient(
                colors: [
                    Color(red: 0.91, green: 0.93, blue: 0.97),
                    Color(red: 0.84, green: 0.88, blue: 0.95),
                    Color(red: 0.17, green: 0.20, blue: 0.30),
                    Color(red: 0.10, green: 0.12, blue: 0.19)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Mock X (x.com) dark-mode browser window on the right
            if state.xBrowserOpacity > 0.01 {
                mockXBrowserWindow
                    .offset(x: 164, y: 52)
                    .opacity(state.xBrowserOpacity)
            }

            // Scene 3: Drop receiver card for dragging real .gif out
            if state.showDropTarget {
                dropGIFReceiverCard
                    .position(GIFUpdateDirector.dropZoneCenter)
            }

            // Simulated macOS Menu Bar
            mockMenuBar

            // Scene 3: Frameless Orbit Shelf with BOTH live animated GIFs!
            if state.orbitReveal > 0.01 {
                orbitGIFLayer
            }

            // Left-edge Single-Paw VoidCat (100% real VoidCatArtist!)
            dockedCatLayer

            // Glowing confirmation pill ("Saved true .gif · 11 frames")
            if let text = state.savedPillText, state.savedPillOpacity > 0.01 {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.28, green: 0.92, blue: 0.56))
                    Text(text)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.84))
                        .overlay(Capsule().stroke(Color(red: 0.28, green: 0.92, blue: 0.56).opacity(0.55), lineWidth: 1))
                )
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                .position(x: GIFUpdateDirector.stageW / 2, y: 478 + CGFloat((1.0 - state.savedPillOpacity) * 8.0))
                .opacity(state.savedPillOpacity)
            }

            // Actively dragged LIVE animated GIF preview!
            if let gifIdx = state.draggedGIFIndex, state.draggedOpacity > 0.01 {
                draggedLiveGIFView(index: gifIdx)
                    .scaleEffect(state.draggedScale)
                    .opacity(state.draggedOpacity)
                    .position(state.draggedPosition)
            }

            // Virtual macOS cursor
            if state.cursorVisible {
                cursorOverlay
            }
        }
        .scaleEffect(state.stageZoom, anchor: UnitPoint(x: 0.0, y: 0.52))
    }

    private var dockedCatLayer: some View {
        let renderPose: VoidCatPose = {
            var p = state.catPose
            p.flipGlyphsX = true
            return p
        }()
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                VoidCatArtist.draw(pose: renderPose, in: &ctx, size: size)
            }
            .scaleEffect(x: -1, y: 1)
            .shadow(color: Color.white.opacity(0.60), radius: 1.0)
            .shadow(color: Color.white.opacity(0.24), radius: 2.5)
            .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)

            if state.showHeadBadge && state.itemCount > 0 {
                let badgePos = VoidCatArtist.headTopBadgePosition(
                    pose: state.catPose,
                    size: CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight),
                    edgeSide: .left
                )
                Text("\(state.itemCount)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.92))
                            .overlay(Capsule().stroke(Color.white.opacity(0.95), lineWidth: 1.3))
                    )
                    .position(x: badgePos.x, y: badgePos.y)
            }
        }
        .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
        .scaleEffect(1.22, anchor: .leading)
        .position(x: 98, y: GIFUpdateDirector.catCenterY)
    }

    private var mockXBrowserWindow: some View {
        VStack(spacing: 0) {
            // Sleek dark browser chrome
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1.0, green: 0.38, blue: 0.35)).frame(width: 8.5, height: 8.5)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.22)).frame(width: 8.5, height: 8.5)
                Circle().fill(Color(red: 0.18, green: 0.78, blue: 0.35)).frame(width: 8.5, height: 8.5)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color.white.opacity(0.48))
                    Text("x.com/home")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.80))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                Spacer()
                Text("𝕏")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color(red: 0.08, green: 0.09, blue: 0.12))

            Divider().overlay(Color.white.opacity(0.09))

            // Scrollable X Feed viewport showing Post #1 (GIF #1) scrolling smoothly to Post #2 (GIF #2)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    xPostCard(
                        avatarColor: Color(red: 0.25, green: 0.56, blue: 0.98),
                        avatarEmoji: "🐱",
                        name: "Daily Cats",
                        handle: "@dailycats · 2m",
                        bodyText: "When you finally drag a GIF off X and it actually moves",
                        gif: state.gif1,
                        mediaWidth: 262,
                        mediaHeight: 148,
                        dimmed: state.xPost1Dimmed,
                        likes: "14.2K"
                    )
                    .frame(height: 316, alignment: .top)

                    Divider().overlay(Color.white.opacity(0.10))

                    xPostCard(
                        avatarColor: Color(red: 0.94, green: 0.54, blue: 0.22),
                        avatarEmoji: "💻",
                        name: "Mac Kittens",
                        handle: "@mackittens · Just now",
                        bodyText: "Me collecting every reaction GIF on the timeline",
                        gif: state.gif2,
                        mediaWidth: 232,
                        mediaHeight: 180,
                        dimmed: state.xPost2Dimmed,
                        likes: "28.9K"
                    )
                    .frame(height: 328, alignment: .top)
                }
                .offset(y: -state.xFeedScrollY * 316.0)
            }
            .frame(width: 292, height: 356, alignment: .top)
            .clipped()
            .background(Color(red: 0.04, green: 0.045, blue: 0.06))
        }
        .frame(width: 292, height: 390)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.42), radius: 18, y: 10)
    }

    private func xPostCard(
        avatarColor: Color,
        avatarEmoji: String,
        name: String,
        handle: String,
        bodyText: String,
        gif: PromoGIFClip,
        mediaWidth: CGFloat,
        mediaHeight: CGFloat,
        dimmed: Double,
        likes: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(avatarColor)
                    .frame(width: 28, height: 28)
                    .overlay(Text(avatarEmoji).font(.system(size: 14)))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(name)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.12, green: 0.62, blue: 0.98))
                    }
                    Text(handle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.48))
                }
                Spacer()
            }

            Text(bodyText)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(2)

            // LIVE Animated GIF inside X post + authentic bottom-left "GIF" pill!
            ZStack(alignment: .bottomLeading) {
                Image(nsImage: gif.image(at: state.time))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: mediaWidth, height: mediaHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
                    .opacity(1.0 - dimmed)

                Text("GIF")
                    .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(0.76)))
                    .padding(7)
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 24) {
                Label("312", systemImage: "bubble.right")
                Label("1.8K", systemImage: "arrow.2.squarepath")
                Label(likes, systemImage: "heart")
                Spacer()
                Image(systemName: "bookmark")
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.42))
            .padding(.top, 2)
        }
        .padding(14)
    }

    private var orbitGIFLayer: some View {
        let mouthPt = CGPoint(x: 110, y: GIFUpdateDirector.catCenterY - 4)
        let r = state.orbitReveal
        let p0 = CGPoint(
            x: mouthPt.x + (GIFUpdateDirector.slot0Center.x - mouthPt.x) * CGFloat(r),
            y: mouthPt.y + (GIFUpdateDirector.slot0Center.y - mouthPt.y) * CGFloat(r)
        )
        let p1 = CGPoint(
            x: mouthPt.x + (GIFUpdateDirector.slot1Center.x - mouthPt.x) * CGFloat(r),
            y: mouthPt.y + (GIFUpdateDirector.slot1Center.y - mouthPt.y) * CGFloat(r)
        )
        let scale = CGFloat(0.14 + 0.86 * r)

        return ZStack(alignment: .topLeading) {
            // Slot 0: Real Live GIF #1 (wide-eyed cat)
            orbitGIFCard(clip: state.gif1, width: 122, height: 72)
                .rotationEffect(.degrees(-4.0 * r))
                .scaleEffect(scale)
                .opacity(r)
                .position(p0)

            // Slot 1: Real Live GIF #2 (MacBook kitten)
            if !state.slot1Hidden {
                orbitGIFCard(clip: state.gif2, width: 114, height: 88)
                    .rotationEffect(.degrees(3.5 * r))
                    .scaleEffect(scale)
                    .opacity(r)
                    .position(p1)
            }
        }
    }

    private func orbitGIFCard(clip: PromoGIFClip, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            Image(nsImage: clip.image(at: state.time))
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.45), lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.36), radius: 10, y: 4)

            Text("GIF")
                .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.76)))
                .padding(5)
        }
    }

    private func draggedLiveGIFView(index: Int) -> some View {
        let clip = index == 1 ? state.gif1 : state.gif2
        let w: CGFloat = index == 1 ? 116 : 104
        let h: CGFloat = index == 1 ? 66 : 80
        return ZStack(alignment: .bottomLeading) {
            Image(nsImage: clip.image(at: state.time))
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.90), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.42), radius: 12, y: 6)

            Text("GIF")
                .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.black.opacity(0.80)))
                .padding(5)
        }
    }

    private var dropGIFReceiverCard: some View {
        let received = state.dropTargetReceivedGIF2
        let active = state.dropTargetHighlighted
        return VStack(spacing: 8) {
            if received {
                ZStack(alignment: .bottomLeading) {
                    Image(nsImage: state.gif2.image(at: state.time))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 112, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color(red: 0.28, green: 0.92, blue: 0.56), lineWidth: 1.6)
                        )
                    Text("GIF")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(5)
                }
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 0.28, green: 0.92, blue: 0.56))
                    Text("kitten.gif · Animated")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            } else {
                Image(systemName: active ? "arrow.down.circle.fill" : "square.and.arrow.down")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(active ? Color.accentColor : Color.white.opacity(0.78))
                Text("Drop .gif into\nFinder, Slack, X…")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(width: 146, height: 132)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(received ? Color(red: 0.08, green: 0.18, blue: 0.14).opacity(0.82) : (active ? Color.accentColor.opacity(0.24) : Color.black.opacity(0.46)))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            received ? Color(red: 0.28, green: 0.92, blue: 0.56) : (active ? Color.accentColor : Color.white.opacity(0.32)),
                            style: StrokeStyle(lineWidth: 1.6, dash: received ? [] : [6, 4])
                        )
                )
        )
    }

    private var mockMenuBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("Safari")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("File")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Text("Edit")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Spacer()
            HStack(spacing: 3) {
                Image(nsImage: state.menuBlackIcon)
                    .resizable()
                    .frame(width: 14, height: 14)
                if state.itemCount > 0 {
                    Text("\(state.itemCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.black.opacity(0.82))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.06)))

            Image(systemName: "wifi")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.black.opacity(0.70))
            Text("12:30")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .frame(width: GIFUpdateDirector.stageW, height: 28)
        .background(Color.white.opacity(0.76))
    }

    private var cursorOverlay: some View {
        ZStack {
            if state.clickRipple > 0.01 && state.clickRipple < 0.99 {
                let d = 14 + CGFloat(state.clickRipple * 34)
                Circle()
                    .stroke(Color.accentColor.opacity(1.0 - state.clickRipple), lineWidth: 2.2)
                    .frame(width: d, height: d)
                    .position(state.cursorPos)
            }
            MacCursorArrow(pressing: state.cursorClicking)
                .position(x: state.cursorPos.x + 6, y: state.cursorPos.y + 9)
        }
    }

    private var outroCard: some View {
        let p = state.outroProgress
        return VStack(spacing: 20) {
            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.87, green: 0.89, blue: 0.95)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                VoidCatStylePreview(style: .classicBlack, size: CGSize(width: 122, height: 112))
            }
            .frame(width: 136, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .shadow(color: Color(red: 0.35, green: 0.45, blue: 1.0).opacity(0.35), radius: 24, y: 10)
            .scaleEffect(CGFloat(0.72 + 0.28 * p))

            VStack(spacing: 10) {
                Text("VoidCat v1.0.1")
                    .font(.system(size: 42, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text(state.subtitle)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 36)
            }

            HStack(spacing: 8) {
                ForEach(["True Looping .gif", "macOS 13+ Universal", "Free on GitHub"], id: \.self) { badge in
                    Text(badge)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.12))
                                .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                        )
                }
            }

            Text("github.com/wantlvm-lab/voidcat")
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(red: 0.62, green: 0.86, blue: 1.0).opacity(0.88))
                .padding(.top, 4)
        }
        .opacity(p)
        .offset(y: CGFloat((1.0 - p) * 20.0))
    }
}

extension PromoVideoRenderer {
    static func runGIFUpdatePromo(
        outputDir: URL,
        gifPaths: [String],
        keyframesOnly: Bool
    ) throws {
        let assets = PromoAssets.build()
        defer { assets.cleanup() }

        let gif1 = PromoGIFClip.load(path: gifPaths.first, fallback: assets.gifCard)
        let gif2 = PromoGIFClip.load(path: gifPaths.count > 1 ? gifPaths[1] : gifPaths.first, fallback: assets.gifCard)
        let duration = GIFUpdateDirector.duration
        let frameCount = Int(duration * Double(fps)) // 1200 frames @ 60fps

        if keyframesOnly {
            let times: [(String, Double)] = [
                ("u1_01_x_feed_gif1", 1.10),
                ("u1_02_drag_gif1_mouth", 3.15),
                ("u1_03_saved_gif1_pill", 4.60),
                ("u1_04_x_feed_gif2", 7.10),
                ("u1_05_drag_gif2_mouth", 9.05),
                ("u1_06_orbit_both_gifs", 13.10),
                ("u1_07_drag_gif2_drop", 15.10),
                ("u1_08_drop_received", 16.15),
                ("u1_09_outro_v101", 18.80),
            ]
            for (name, t) in times {
                let state = GIFUpdateDirector.evaluate(
                    time: t,
                    gif1: gif1,
                    gif2: gif2,
                    menuBlackIcon: assets.menuBlackIcon
                )
                let renderer = ImageRenderer(content: GIFUpdateStageView(state: state))
                renderer.scale = renderScale
                guard let cg = renderer.cgImage,
                      let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
                    throw NSError(domain: "VoidCatPromo", code: 11, userInfo: [NSLocalizedDescriptionKey: "Failed to render update keyframe"])
                }
                try data.write(to: outputDir.appendingPathComponent("\(name).png"), options: .atomic)
            }
            print("Rendered \(times.count) v1.0.1 GIF update keyframes to \(outputDir.path)")
            return
        }

        let wavURL = outputDir.appendingPathComponent("update_gif_audio_tmp.wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try PromoAudioBuilder.writeUpdateGIFWAV(to: wavURL, duration: duration)

        let mp4URL = outputDir.appendingPathComponent("VoidCat-v1.0.1-X-GIF-EN.mp4")
        print("==> Rendering \(mp4URL.lastPathComponent) (\(frameCount) frames @ \(fps)fps, 1080×1920)...")

        let ffmpegPath = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/ffmpeg"

        let pxW = Int(logicalWidth * renderScale)
        let pxH = Int(logicalHeight * renderScale)
        let bytesPerRow = pxW * 4
        let frameByteCount = bytesPerRow * pxH

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-y",
            "-loglevel", "error",
            "-f", "rawvideo",
            "-vcodec", "rawvideo",
            "-pix_fmt", "rgba",
            "-s", "\(pxW)x\(pxH)",
            "-r", "\(fps)",
            "-i", "-",
            "-i", wavURL.path,
            "-c:v", "libx264",
            "-preset", "medium",
            "-profile:v", "high",
            "-level", "4.2",
            "-crf", "17",
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            "-b:a", "192k",
            "-ar", "48000",
            "-shortest",
            "-movflags", "+faststart",
            mp4URL.path
        ]

        let stdinPipe = Pipe()
        process.standardInput = stdinPipe
        try process.run()

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var rawBuffer = Data(count: frameByteCount)
        let fh = stdinPipe.fileHandleForWriting

        for frameIdx in 0..<frameCount {
            let t = Double(frameIdx) / Double(fps)
            autoreleasepool {
                let state = GIFUpdateDirector.evaluate(
                    time: t,
                    gif1: gif1,
                    gif2: gif2,
                    menuBlackIcon: assets.menuBlackIcon
                )
                let renderer = ImageRenderer(content: GIFUpdateStageView(state: state))
                renderer.scale = renderScale
                if let cg = renderer.cgImage {
                    rawBuffer.withUnsafeMutableBytes { ptr in
                        guard let base = ptr.baseAddress,
                              let ctx = CGContext(
                                data: base,
                                width: pxW,
                                height: pxH,
                                bitsPerComponent: 8,
                                bytesPerRow: bytesPerRow,
                                space: colorSpace,
                                bitmapInfo: bitmapInfo
                              ) else { return }
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
                    }
                }
                fh.write(rawBuffer)
            }
            if frameIdx > 0 && frameIdx % 240 == 0 {
                let pct = Int((Double(frameIdx) / Double(frameCount)) * 100)
                print("    progress: \(pct)% (\(frameIdx)/\(frameCount))")
            }
        }

        try? fh.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(
                domain: "VoidCatPromo",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited with status \(process.terminationStatus)"]
            )
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: mp4URL.path)[.size] as? Int) ?? 0
        let mb = String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
        print("==> Done: \(mp4URL.path) (\(mb))")
    }
}
#endif
