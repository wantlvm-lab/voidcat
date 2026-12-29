import AppKit
import SwiftUI
import VoidCatCore

/// Programmatic 60fps 9:16 (`1080×1920`) promo video showcasing VoidCat v1.0.3–v1.0.4
/// real features & optimizations: solid close-range empty-pocket tuck + click-through,
/// minimal translucent `⌥` keycap, Option override, instant drag-wake, 12-language toggle,
/// lean 2.2 MB universal bundle, multi-monitor seam fix, power-pause & lazy drag pasteboard.
@MainActor
enum UpdateV104PromoRenderer {
    static let logicalWidth: CGFloat = 540
    static let logicalHeight: CGFloat = 960
    static let renderScale: CGFloat = 2.0 // 540×960 @2x = 1080×1920 exact 9:16
    static let fps: Int = 60
    static let totalDuration: Double = 24.0
    static var totalFrames: Int { Int(totalDuration * Double(fps)) } // 1440 frames

    static let stageW: CGFloat = 472
    static let stageH: CGFloat = 524

    static func run(outputDirPath: String, arguments: [String]) throws {
        let outDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let assets = V104PromoAssets.build()
        let keyframesOnly = arguments.contains("--keyframes")

        if keyframesOnly {
            let kfDir = outDir.appendingPathComponent("v104_keyframes", isDirectory: true)
            try FileManager.default.createDirectory(at: kfDir, withIntermediateDirectories: true)
            let samples: [(String, Double)] = [
                ("k1_01_normal_far", 0.70),
                ("k1_02_close_dodge_solid", 2.45),
                ("k1_03_click_through", 3.66),
                ("k2_01_orange_tucked", 5.85),
                ("k2_02_option_drag_cat", 7.15),
                ("k2_03_drag_awake_mouth", 9.25),
                ("k2_04_swallowed_badge1", 10.45),
                ("k3_01_settings_toggle_on", 11.95),
                ("k3_02_settings_toggle_off", 13.30),
                ("k4_01_optimizations", 18.20),
                ("k5_01_outro", 22.30),
            ]
            for (name, t) in samples {
                let state = V104PromoDirector.evaluate(time: t, assets: assets)
                try writePNG(state: state, to: kfDir.appendingPathComponent("\(name).png"))
            }
            print("Rendered \(samples.count) v1.0.4 promo keyframes to \(kfDir.path)")
            return
        }

        let wavURL = outDir.appendingPathComponent("v104_promo_audio_tmp.wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try V104AudioBuilder.writeWAV(to: wavURL, duration: totalDuration)

        let mp4URL = outDir.appendingPathComponent("VoidCat-v1.0.4-Update-ZH.mp4")
        print("==> Rendering \(mp4URL.lastPathComponent) (\(totalFrames) frames @ \(fps)fps, 1080×1920)...")
        try renderMP4(assets: assets, audioURL: wavURL, to: mp4URL)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: mp4URL.path)[.size] as? Int) ?? 0
        let mb = String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
        print("==> Done: \(mp4URL.path) (\(mb))")
    }

    private static func writePNG(state: V104FrameState, to url: URL) throws {
        let renderer = ImageRenderer(content: V104PromoStageView(state: state))
        renderer.scale = renderScale
        guard let cg = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VoidCatV104Promo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render \(url.lastPathComponent)"])
        }
        try data.write(to: url, options: .atomic)
    }

    private static func renderMP4(assets: V104PromoAssets, audioURL: URL, to outputURL: URL) throws {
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
                let state = V104PromoDirector.evaluate(time: t, assets: assets)
                let renderer = ImageRenderer(content: V104PromoStageView(state: state))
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
                let pct = Int((Double(frameIdx) / Double(totalFrames)) * 100)
                print("    progress: \(pct)% (\(frameIdx)/\(totalFrames))")
            }
        }

        try? fh.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(
                domain: "VoidCatV104Promo",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited with status \(process.terminationStatus)"]
            )
        }
    }
}

// MARK: - Assets

private struct V104PromoAssets {
    let menuBlackIcon: NSImage
    let menuOrangeIcon: NSImage
    let photoThumb: NSImage

    @MainActor
    static func build() -> V104PromoAssets {
        V104PromoAssets(
            menuBlackIcon: MenuBarController.snapshotMenuBarIcon(style: .classicBlack),
            menuOrangeIcon: MenuBarController.snapshotMenuBarIcon(style: .orangeTabby),
            photoThumb: makeSamplePhoto()
        )
    }

    private static func makeSamplePhoto() -> NSImage {
        let size = NSSize(width: 240, height: 170)
        return NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [
                NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.96, alpha: 1),
                NSColor(calibratedRed: 0.56, green: 0.28, blue: 0.92, alpha: 1),
                NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.36, alpha: 1)
            ])?.draw(in: rect, angle: -32)
            NSColor.white.withAlphaComponent(0.92).setFill()
            NSBezierPath(ovalIn: NSRect(x: 162, y: 102, width: 42, height: 42)).fill()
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
}

// MARK: - Frame State & Director

private struct V104FrameState {
    let time: Double
    let assets: V104PromoAssets
    let sceneIndex: Int        // 0..4
    let sceneProgress: Double  // 0..1
    let badgeText: String
    let headline: String
    let subtitle: String
    let backdropShift: Double

    // Scene 1: Black cat left-edge solid dodge + click-through
    let s1Pose: VoidCatPose
    let s1OptionBadgeAlpha: Double
    let s1OrangeButtonLit: Bool
    let s1GreenButtonLit: Bool
    let s1StatusPill: String?
    let s1StatusAlpha: Double
    let s1CursorPos: CGPoint
    let s1CursorPressing: Bool
    let s1ClickRipple: Double
    let s1ModeChip: String

    // Scene 2: Orange cat right-edge Option override + drag-wake swallow
    let s2Pose: VoidCatPose
    let s2CatY: CGFloat
    let s2OptionBadgeAlpha: Double
    let s2KeycapPressed: Bool
    let s2KeycapAlpha: Double
    let s2ItemCount: Int
    let s2ShowHeadBadge: Bool
    let s2DragPhotoPos: CGPoint
    let s2DragPhotoScale: CGFloat
    let s2DragPhotoAlpha: Double
    let s2CursorPos: CGPoint
    let s2CursorPressing: Bool
    let s2StatusPill: String?
    let s2StatusAlpha: Double

    // Scene 3: Settings toggle + 12 languages
    let s3ToggleOn: Bool
    let s3ToggleKnob: CGFloat // 0 = off, 1 = on
    let s3LangIndex: Int
    let s3MiniPose: VoidCatPose
    let s3CursorPos: CGPoint
    let s3CursorPressing: Bool
    let s3ClickRipple: Double

    // Scene 4: Performance & size optimizations bento
    let s4CardReveals: [Double] // 4 cards
    let s4StripReveal: Double
    let s4DMGCountMB: Double    // counts 3.0 -> 2.2

    // Scene 5: Outro
    let s5Progress: Double
}

@MainActor
private enum V104PromoDirector {
    static let stageW = UpdateV104PromoRenderer.stageW
    static let stageH = UpdateV104PromoRenderer.stageH

    private static func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(max(v, lo), hi)
    }

    private static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = clamp((x - e0) / max(0.0001, e1 - e0))
        return t * t * (3 - 2 * t)
    }

    private static func easeOutBack(_ t: Double) -> Double {
        let c1 = 1.70158
        let c3 = c1 + 1
        let x = clamp(t) - 1
        return 1 + c3 * x * x * x + c1 * x * x
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * clamp(t)
    }

    private static func lerpPt(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let s = CGFloat(clamp(t))
        return CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s)
    }

    static func evaluate(time t: Double, assets: V104PromoAssets) -> V104FrameState {
        let sceneIndex: Int
        let sceneProgress: Double
        let badgeText: String
        let headline: String
        let subtitle: String

        if t < 5.4 {
            sceneIndex = 0
            sceneProgress = t / 5.4
            badgeText = "v1.0.4 新功能"
            headline = "空仓靠近，自动缩回"
            subtitle = "100% 实色不透明，不挡滚动条且点击直穿"
        } else if t < 11.2 {
            sceneIndex = 1
            sceneProgress = (t - 5.4) / 5.8
            badgeText = "v1.0.4 交互"
            headline = "按住 ⌥ 挪猫，拖物秒醒"
            subtitle = "想交互按住 ⌥ Option；拖文件靠近立刻迎吞"
        } else if t < 15.4 {
            sceneIndex = 2
            sceneProgress = (t - 11.2) / 4.2
            badgeText = "v1.0.4 设置"
            headline = "随时开关，12 语言同步"
            subtitle = "默认开启 · 兼容旧配置 · 含 RTL 阿拉伯语"
        } else if t < 20.4 {
            sceneIndex = 3
            sceneProgress = (t - 15.4) / 5.0
            badgeText = "v1.0.3 – v1.0.4 优化"
            headline = "更轻、更稳、更省电"
            subtitle = "正式包彻底解耦调试代码，通用版仅 2.2 MB"
        } else {
            sceneIndex = 4
            sceneProgress = clamp((t - 20.4) / 3.6)
            badgeText = "v1.0.4"
            headline = "VoidCat v1.0.4"
            subtitle = "时刻陪在屏幕边，安静又不打扰"
        }

        // --- Scene 1: Black cat left-edge, outstretched -> close dodge solid + click-through ---
        let s1Tuck = smooth(1.70, 2.15, t)
        let s1OutMove = smooth(4.55, 5.05, t)
        let s1Dodge = t < 4.6 ? s1Tuck : s1Tuck * (1.0 - smooth(4.80, 5.25, t))

        var s1Pose = VoidCatPose()
        s1Pose.catStyle = .classicBlack
        s1Pose.emerge = lerp(0.36, VoidCatInteractionGeometry.emptyRestingEmerge, s1Dodge)
        s1Pose.pawReach = lerp(0.74, 0.0, s1Dodge)
        s1Pose.eyeWide = lerp(0.62, 0.48, s1Dodge)
        s1Pose.earPerk = lerp(0.06, -0.14, s1Dodge)
        s1Pose.emptyDodge = s1Dodge
        s1Pose.pupilX = lerp(-0.35, -0.12, s1Dodge)
        s1Pose.pupilY = sin(t * 2.1) * 0.06
        s1Pose.breath = sin(t * 2.0)

        let s1OptionAlpha = smooth(1.92, 2.18, t) * (1.0 - smooth(4.80, 5.15, t))

        // Cursor path: far right -> orange button (click 2.95s) -> green button (click 3.60s) -> move away
        let pFar = CGPoint(x: 345, y: 185)
        let pOrangeBtn = CGPoint(x: 90, y: 287)
        let pGreenBtn = CGPoint(x: 90, y: 327)
        let s1Cursor: CGPoint
        if t < 1.35 {
            s1Cursor = CGPoint(x: pFar.x + CGFloat(sin(t * 2.4) * 14), y: pFar.y + CGFloat(cos(t * 1.9) * 10))
        } else if t < 2.25 {
            s1Cursor = lerpPt(pFar, pOrangeBtn, smooth(1.35, 2.15, t))
        } else if t < 3.25 {
            s1Cursor = pOrangeBtn
        } else if t < 3.55 {
            s1Cursor = lerpPt(pOrangeBtn, pGreenBtn, smooth(3.25, 3.52, t))
        } else if t < 4.55 {
            s1Cursor = pGreenBtn
        } else {
            s1Cursor = lerpPt(pGreenBtn, CGPoint(x: 325, y: 215), s1OutMove)
        }
        let s1Click1 = t >= 2.95 && t <= 3.12
        let s1Click2 = t >= 3.60 && t <= 3.77
        let s1Ripple: Double
        if t >= 2.95 && t < 3.45 {
            s1Ripple = (t - 2.95) / 0.50
        } else if t >= 3.60 && t < 4.10 {
            s1Ripple = (t - 3.60) / 0.50
        } else {
            s1Ripple = 0
        }
        let s1StatusAlpha = smooth(2.85, 3.10, t) * (1.0 - smooth(4.90, 5.30, t))
        let s1ModeChip = s1Dodge > 0.35 ? "近距离：实色缩回 + 穿透" : "鼠标远离：保持探头伸爪"

        // --- Scene 2: Orange tabby right-edge, Option hold drag + file drag-wake swallow ---
        let s2Local = t - 5.4
        let s2HoldOpt = s2Local >= 0.60 && s2Local <= 2.35
        let s2OptRelease = smooth(2.35, 2.65, s2Local)
        let s2DragEnter = smooth(2.85, 4.10, s2Local)
        let s2Swallowed = s2Local >= 4.25
        let s2GulpProgress = s2Swallowed ? clamp((s2Local - 4.25) / 0.45) : 0.0

        var s2Dodge = 1.0
        if s2Local >= 0.60 && s2Local <= 2.35 {
            s2Dodge = 1.0 - smooth(0.60, 0.88, s2Local)
        } else if s2Local > 2.35 && s2Local < 2.85 {
            s2Dodge = s2OptRelease
        } else if s2Local >= 2.85 {
            s2Dodge = 1.0 - smooth(2.85, 3.18, s2Local)
        }

        var s2Pose = VoidCatPose()
        s2Pose.catStyle = .orangeTabby
        s2Pose.emptyDodge = s2Dodge
        let s2ApproachMouth = smooth(3.15, 3.65, s2Local) * (1.0 - smooth(4.15, 4.30, s2Local))
        let s2Inhale = s2Local >= 3.15 && !s2Swallowed
        s2Pose.emerge = s2Inhale
            ? lerp(0.36, 0.62, smooth(3.00, 3.45, s2Local))
            : (s2Swallowed ? 0.56 : lerp(0.36, VoidCatInteractionGeometry.emptyRestingEmerge, s2Dodge))
        s2Pose.pawReach = (s2Inhale || s2Swallowed) ? 0.0 : lerp(0.65, 0.0, s2Dodge)
        s2Pose.mouthOpen = s2ApproachMouth
        s2Pose.eyeWide = (s2Inhale || s2Swallowed) ? 0.96 : lerp(0.64, 0.48, s2Dodge)
        s2Pose.earPerk = s2Inhale ? 0.28 : lerp(0.08, -0.14, s2Dodge)
        s2Pose.belly = s2Swallowed ? lerp(0.0, 0.36, smooth(4.25, 4.55, s2Local)) : 0.0
        s2Pose.gulpProgress = s2GulpProgress
        s2Pose.suctionPhase = (s2Local * 1.8).truncatingRemainder(dividingBy: 1.0)
        s2Pose.pupilX = s2Inhale ? -0.95 : -0.35
        s2Pose.breath = sin(t * 2.1)

        // Vertical drag along right edge while holding Option (1.05s..2.15s)
        let s2CatY: CGFloat
        if s2Local < 1.05 {
            s2CatY = 266
        } else if s2Local < 1.65 {
            s2CatY = CGFloat(lerp(266, 212, smooth(1.05, 1.65, s2Local)))
        } else {
            s2CatY = CGFloat(lerp(212, 260, smooth(1.65, 2.25, s2Local)))
        }
        s2Pose.dragTilt = (s2Local >= 1.05 && s2Local <= 2.25) ? sin((s2Local - 1.05) * 5.2) * 5.0 : 0.0

        let s2OptBadgeAlpha = (1.0 - smooth(0.55, 0.72, s2Local)) + smooth(2.45, 2.65, s2Local) * (1.0 - smooth(2.85, 3.05, s2Local))
        let s2KeycapAlpha = 1.0 - smooth(2.55, 2.85, s2Local)

        let s2PhotoStart = CGPoint(x: 92, y: 266)
        let s2PhotoMouth = CGPoint(x: 344, y: 252)
        let s2PhotoPos = lerpPt(s2PhotoStart, s2PhotoMouth, s2DragEnter)
        let s2PhotoScale = s2Swallowed ? 0.05 : CGFloat(lerp(1.0, 0.52, smooth(3.60, 4.22, s2Local)))
        let s2PhotoAlpha = s2Local < 2.65 ? 0.0 : (s2Swallowed ? max(0.0, 1.0 - (s2Local - 4.25) / 0.14) : smooth(2.65, 2.88, s2Local))

        let s2Cursor: CGPoint
        if s2Local < 1.05 {
            s2Cursor = lerpPt(CGPoint(x: 378, y: 266), CGPoint(x: 416, y: 266), smooth(0.25, 0.90, s2Local))
        } else if s2Local < 2.35 {
            s2Cursor = CGPoint(x: 416, y: s2CatY)
        } else if s2Local < 2.85 {
            s2Cursor = lerpPt(CGPoint(x: 416, y: s2CatY), s2PhotoStart, smooth(2.35, 2.82, s2Local))
        } else {
            s2Cursor = lerpPt(s2PhotoStart, CGPoint(x: 318, y: 252), s2DragEnter)
        }
        let s2Pressing = (s2Local >= 1.05 && s2Local <= 2.22) || (s2Local >= 2.82 && s2Local <= 4.24)
        let s2StatusPill: String?
        let s2StatusAlpha: Double
        if s2Local >= 0.72 && s2Local < 2.55 {
            s2StatusPill = "⌥ 已按住 · 恢复实体自由拖动"
            s2StatusAlpha = smooth(0.72, 0.92, s2Local) * (1.0 - smooth(2.30, 2.55, s2Local))
        } else if s2Local >= 4.28 {
            s2StatusPill = "拖入即醒 · 丝滑接住"
            s2StatusAlpha = smooth(4.28, 4.52, s2Local)
        } else {
            s2StatusPill = nil
            s2StatusAlpha = 0
        }

        // --- Scene 3: Settings toggle + 12 languages ---
        let s3Local = t - 11.2
        let s3IsOff = s3Local >= 1.55 && s3Local < 2.85
        let s3ToggleKnob: CGFloat
        if s3Local < 1.55 {
            s3ToggleKnob = 1.0
        } else if s3Local < 2.85 {
            s3ToggleKnob = CGFloat(1.0 - smooth(1.55, 1.82, s3Local))
        } else {
            s3ToggleKnob = CGFloat(smooth(2.85, 3.12, s3Local))
        }
        let s3LangIndex = min(5, max(0, Int(s3Local / 0.68)))
        var s3MiniPose = VoidCatPose()
        s3MiniPose.catStyle = .classicBlack
        let s3MiniDodge = Double(s3ToggleKnob)
        s3MiniPose.emerge = lerp(0.36, VoidCatInteractionGeometry.emptyRestingEmerge, s3MiniDodge)
        s3MiniPose.pawReach = lerp(0.74, 0.0, s3MiniDodge)
        s3MiniPose.emptyDodge = s3MiniDodge * 0.85
        s3MiniPose.eyeWide = lerp(0.68, 0.50, s3MiniDodge)
        s3MiniPose.breath = sin(t * 2.0)

        let s3Cursor = CGPoint(x: 416, y: 118)
        let s3Press = (s3Local >= 1.50 && s3Local <= 1.66) || (s3Local >= 2.80 && s3Local <= 2.96)
        let s3Ripple: Double
        if s3Local >= 1.50 && s3Local < 2.00 {
            s3Ripple = (s3Local - 1.50) / 0.50
        } else if s3Local >= 2.80 && s3Local < 3.30 {
            s3Ripple = (s3Local - 2.80) / 0.50
        } else {
            s3Ripple = 0
        }

        // --- Scene 4: Performance & lean build bento ---
        let s4Local = t - 15.4
        let cardReveals = (0..<4).map { idx in
            clamp(easeOutBack(smooth(Double(idx) * 0.24 + 0.12, Double(idx) * 0.24 + 0.72, s4Local)))
        }
        let s4Strip = smooth(1.15, 1.75, s4Local)
        let s4DMG = lerp(3.0, 2.2, smooth(0.30, 1.35, s4Local))

        // --- Scene 5: Outro ---
        let s5Progress = smooth(20.4, 21.15, t)

        return V104FrameState(
            time: t,
            assets: assets,
            sceneIndex: sceneIndex,
            sceneProgress: sceneProgress,
            badgeText: badgeText,
            headline: headline,
            subtitle: subtitle,
            backdropShift: clamp(t / UpdateV104PromoRenderer.totalDuration),
            s1Pose: s1Pose,
            s1OptionBadgeAlpha: s1OptionAlpha,
            s1OrangeButtonLit: t >= 3.00 && t < 3.55,
            s1GreenButtonLit: t >= 3.65 && t < 4.45,
            s1StatusPill: s1StatusAlpha > 0.01 ? "点击穿透 · 100% 实色不透明" : nil,
            s1StatusAlpha: s1StatusAlpha,
            s1CursorPos: s1Cursor,
            s1CursorPressing: s1Click1 || s1Click2,
            s1ClickRipple: s1Ripple,
            s1ModeChip: s1ModeChip,
            s2Pose: s2Pose,
            s2CatY: s2CatY,
            s2OptionBadgeAlpha: s2OptBadgeAlpha,
            s2KeycapPressed: s2HoldOpt,
            s2KeycapAlpha: s2KeycapAlpha,
            s2ItemCount: s2Swallowed ? 1 : 0,
            s2ShowHeadBadge: s2Swallowed,
            s2DragPhotoPos: s2PhotoPos,
            s2DragPhotoScale: s2PhotoScale,
            s2DragPhotoAlpha: s2PhotoAlpha,
            s2CursorPos: s2Cursor,
            s2CursorPressing: s2Pressing,
            s2StatusPill: s2StatusPill,
            s2StatusAlpha: s2StatusAlpha,
            s3ToggleOn: !s3IsOff,
            s3ToggleKnob: s3ToggleKnob,
            s3LangIndex: s3LangIndex,
            s3MiniPose: s3MiniPose,
            s3CursorPos: s3Cursor,
            s3CursorPressing: s3Press,
            s3ClickRipple: s3Ripple,
            s4CardReveals: cardReveals,
            s4StripReveal: s4Strip,
            s4DMGCountMB: s4DMG,
            s5Progress: s5Progress
        )
    }
}

// MARK: - SwiftUI Views (1080×1920 9:16)

private struct V104PromoStageView: View {
    let state: V104FrameState

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.055 + 0.025 * state.backdropShift, green: 0.072, blue: 0.145),
                    Color(red: 0.095, green: 0.105 + 0.028 * sin(state.backdropShift * .pi), blue: 0.215),
                    Color(red: 0.048, green: 0.062, blue: 0.125)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.42, green: 0.44, blue: 0.98).opacity(0.28), .clear], center: .center, startRadius: 10, endRadius: 240))
                .frame(width: 480, height: 480)
                .offset(x: -100, y: -250)

            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.20, green: 0.78, blue: 0.66).opacity(0.18), .clear], center: .center, startRadius: 10, endRadius: 230))
                .frame(width: 460, height: 460)
                .offset(x: 135, y: 245)

            if state.sceneIndex < 4 {
                VStack(spacing: 0) {
                    Spacer().frame(height: 98)

                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(state.badgeText)
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .tracking(0.6)
                    }
                    .foregroundStyle(Color(red: 0.64, green: 0.92, blue: 1.0))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .overlay(Capsule().stroke(Color(red: 0.56, green: 0.88, blue: 1.0).opacity(0.38), lineWidth: 0.9))
                    )

                    Spacer().frame(height: 10)

                    headlineBlock
                        .frame(height: 94)
                        .padding(.horizontal, 24)

                    Spacer().frame(height: 12)

                    activeStageCard
                        .frame(width: V104PromoDirector.stageW, height: V104PromoDirector.stageH)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.10)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.2
                                )
                        )
                        .shadow(color: Color.black.opacity(0.48), radius: 28, y: 14)

                    Spacer().frame(height: 20)

                    // 4-chapter progress bar
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { idx in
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
        .frame(width: UpdateV104PromoRenderer.logicalWidth, height: UpdateV104PromoRenderer.logicalHeight)
    }

    private var headlineBlock: some View {
        let enterT = min(1.0, state.sceneProgress / 0.14)
        let exitT = state.sceneProgress > 0.93 ? (1.0 - (state.sceneProgress - 0.93) / 0.07) : 1.0
        return VStack(spacing: 7) {
            Text(state.headline)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.82)
                .lineLimit(1)

            Text(state.subtitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .offset(y: CGFloat((1.0 - enterT) * 12.0))
        .opacity(enterT * exitT)
    }

    @ViewBuilder
    private var activeStageCard: some View {
        switch state.sceneIndex {
        case 0: scene1DodgeStage
        case 1: scene2OptionAndDragStage
        case 2: scene3SettingsStage
        default: scene4OptimizationsStage
        }
    }

    // MARK: Scene 1 — Empty close-range solid dodge + minimal translucent `⌥` + click-through

    private var scene1DodgeStage: some View {
        ZStack(alignment: .topLeading) {
            // Light top (216pt) / dark bottom split so all 3 interactive edge buttons sit cleanly on the dark pane
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(red: 0.92, green: 0.94, blue: 0.97), Color(red: 0.86, green: 0.89, blue: 0.94)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 196)
                LinearGradient(colors: [Color(red: 0.11, green: 0.12, blue: 0.16), Color(red: 0.07, green: 0.08, blue: 0.12)], startPoint: .top, endPoint: .bottom)
            }

            // Mock macOS editor edge UI with clickable buttons & scrollbar right on the left edge
            VStack(alignment: .leading, spacing: 14) {
                Text("文档 · 工作区")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))

                // Mock lines + interactive buttons positioned directly behind VoidCat's reach!
                VStack(alignment: .leading, spacing: 14) {
                    edgeButton(color: Color(red: 0.25, green: 0.56, blue: 0.98), title: "标签页", lit: false, dark: true)
                    edgeButton(color: Color(red: 0.96, green: 0.58, blue: 0.22), title: "保存", lit: state.s1OrangeButtonLit, dark: true)
                    edgeButton(color: Color(red: 0.20, green: 0.78, blue: 0.44), title: "发送", lit: state.s1GreenButtonLit, dark: true)
                }

                // Decorative code/note lines so viewer feels real workspace context
                VStack(alignment: .leading, spacing: 10) {
                    ForEach([260.0, 210.0, 240.0, 180.0], id: \.self) { w in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white.opacity(0.11))
                            .frame(width: w, height: 10)
                    }
                }
                .padding(.top, 12)
            }
            .padding(.top, 206)
            .padding(.leading, 56)

            // Simulated slim macOS scrollbar tucked flush on the left edge
            RoundedRectangle(cornerRadius: 3.5)
                .fill(Color.gray.opacity(0.55))
                .frame(width: 6, height: 96)
                .offset(x: 6, y: 230)

            // Top menu bar
            mockMenuBar(style: .classicBlack, count: 0)

            // Mode indicator pill in top-right corner of the desktop stage
            Text(state.s1ModeChip)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.74))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.86)))
                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                .padding(.top, 44)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 16)

            // Real VoidCat vector cat (left edge)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    VoidCatArtist.draw(pose: state.s1Pose, in: &ctx, size: size)
                }
                .scaleEffect(x: -1, y: 1)
                .shadow(color: Color.white.opacity(0.48), radius: 1.0)
                .shadow(color: Color.black.opacity(0.18), radius: 3.2, y: 1.8)
            }
            .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
            .scaleEffect(1.22, anchor: .leading)
            .position(x: 98, y: 274)

            // Real minimal translucent `⌥` keycap positioned right above the peeking ear!
            if state.s1OptionBadgeAlpha > 0.01 {
                EmptyDodgeOptionHintPill(catStyle: .classicBlack)
                    .scaleEffect(1.16)
                    .opacity(state.s1OptionBadgeAlpha)
                    .position(x: 20, y: 178)
            }

            // Status confirmation pill
            if let text = state.s1StatusPill, state.s1StatusAlpha > 0.01 {
                statusBadge(text)
                    .position(x: V104PromoDirector.stageW / 2, y: 472)
                    .opacity(state.s1StatusAlpha)
            }

            // Cursor + click-through ripple
            V104CursorOverlay(pos: state.s1CursorPos, pressing: state.s1CursorPressing, ripple: state.s1ClickRipple)
        }
    }

    private func edgeButton(color: Color, title: String, lit: Bool, dark: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(lit ? 0.96 : 0.78))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(lit ? 0.95 : 0.18), lineWidth: lit ? 2.0 : 0.8)
                    )
            )
            .shadow(color: lit ? color.opacity(0.65) : .clear, radius: lit ? 10 : 0)
            .scaleEffect(lit ? 1.08 : 1.0)

            if lit {
                Text("已点击 ✓")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.62))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                    .frame(width: 150, height: 9)
            }
        }
    }

    // MARK: Scene 2 — Orange tabby right-edge, Option override + instant drag-wake swallow

    private var scene2OptionAndDragStage: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [
                    Color(red: 0.93, green: 0.92, blue: 0.90),
                    Color(red: 0.88, green: 0.86, blue: 0.83),
                    Color(red: 0.15, green: 0.16, blue: 0.21)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            mockMenuBar(style: .orangeTabby, count: state.s2ItemCount)

            // Decorative desktop file card waiting to be dragged into the cat
            if state.s2DragPhotoAlpha < 0.05 && state.s2ItemCount == 0 {
                VStack(spacing: 5) {
                    Image(nsImage: state.assets.photoThumb)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 82, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("风景截图.png")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.70))
                }
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.74)))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .position(x: 92, y: 266)
            }

            // Orange Tabby right edge (real VoidCatArtist!)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    VoidCatArtist.draw(pose: state.s2Pose, in: &ctx, size: size)
                }
                .shadow(color: OrangeTabby.cream.opacity(0.48), radius: 1.0)
                .shadow(color: Color.black.opacity(0.18), radius: 3.2, y: 1.8)

                if state.s2ShowHeadBadge && state.s2ItemCount > 0 {
                    let pos = VoidCatArtist.headTopBadgePosition(
                        pose: state.s2Pose,
                        size: CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight),
                        edgeSide: .right
                    )
                    Text("\(state.s2ItemCount)")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(OrangeTabby.cream)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(OrangeTabby.ink)
                                .overlay(Capsule().stroke(OrangeTabby.cream, lineWidth: 1.3))
                        )
                        .position(x: pos.x, y: pos.y)
                }
            }
            .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
            .scaleEffect(1.22, anchor: .trailing)
            .position(x: V104PromoDirector.stageW - 98, y: state.s2CatY)

            // Minimal translucent `⌥` badge above right-edge peeking orange ear
            if state.s2OptionBadgeAlpha > 0.01 {
                EmptyDodgeOptionHintPill(catStyle: .orangeTabby)
                    .scaleEffect(1.16)
                    .opacity(state.s2OptionBadgeAlpha)
                    .position(x: V104PromoDirector.stageW - 20, y: state.s2CatY - 96)
            }

            // Actively dragged photo preview
            if state.s2DragPhotoAlpha > 0.01 {
                Image(nsImage: state.assets.photoThumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 88, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white, lineWidth: 1.6))
                    .shadow(color: .black.opacity(0.32), radius: 10, y: 4)
                    .scaleEffect(state.s2DragPhotoScale)
                    .opacity(state.s2DragPhotoAlpha)
                    .position(state.s2DragPhotoPos)
            }

            // Tactile macOS `⌥ Option` physical keycap indicator at bottom during Scene 2 part 1
            if state.s2KeycapAlpha > 0.01 {
                HStack(spacing: 8) {
                    Text("⌥")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Option")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .foregroundStyle(state.s2KeycapPressed ? Color.white : Color.black.opacity(0.80))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(state.s2KeycapPressed ? Color.accentColor : Color.white.opacity(0.92))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.black.opacity(0.14), lineWidth: 1))
                )
                .shadow(color: .black.opacity(state.s2KeycapPressed ? 0.14 : 0.28), radius: state.s2KeycapPressed ? 3 : 8, y: state.s2KeycapPressed ? 1 : 4)
                .scaleEffect(state.s2KeycapPressed ? 0.94 : 1.0)
                .position(x: V104PromoDirector.stageW / 2, y: 422)
                .opacity(state.s2KeycapAlpha)
            }

            if let text = state.s2StatusPill, state.s2StatusAlpha > 0.01 {
                statusBadge(text)
                    .position(x: V104PromoDirector.stageW / 2, y: 472)
                    .opacity(state.s2StatusAlpha)
            }

            V104CursorOverlay(pos: state.s2CursorPos, pressing: state.s2CursorPressing, ripple: 0)
        }
    }

    // MARK: Scene 3 — Real Settings Toggle + 12 Languages

    private var scene3SettingsStage: some View {
        let langChips = ["简体中文", "繁體中文", "English", "日本語", "한국어", "العربية (RTL)"]
        return ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(red: 0.94, green: 0.95, blue: 0.97), Color(red: 0.87, green: 0.89, blue: 0.94)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 16) {
                // Window title chrome
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 1.0, green: 0.38, blue: 0.35)).frame(width: 9, height: 9)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.22)).frame(width: 9, height: 9)
                    Circle().fill(Color(red: 0.18, green: 0.78, blue: 0.35)).frame(width: 9, height: 9)
                    Spacer()
                    Text("VoidCat 设置 · 行为")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.66))
                    Spacer()
                    Spacer().frame(width: 34)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)

                // Grouped macOS toggle row mirroring SettingsWindowController
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("空仓时靠近自动缩回并穿透")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.88))
                            Text("平时探头伸爪；靠近时实色缩回并穿透点击，按住 ⌥ 可交互，拖入文件自动唤醒。")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.black.opacity(0.54))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        // Crisp custom macOS switch
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color(red: 0.20, green: 0.48, blue: 0.98).opacity(Double(0.18 + 0.82 * state.s3ToggleKnob)))
                                .overlay(Capsule().fill(Color.gray.opacity(Double(0.32 * (1.0 - state.s3ToggleKnob)))))
                                .frame(width: 44, height: 26)
                            Circle()
                                .fill(Color.white)
                                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                                .frame(width: 22, height: 22)
                                .offset(x: 2 + 18 * state.s3ToggleKnob)
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(state.s3ToggleOn ? Color.accentColor.opacity(0.55) : Color.black.opacity(0.08), lineWidth: state.s3ToggleOn ? 1.8 : 1.0)
                            )
                    )
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 4)

                    // Live preview box showing cat responding to toggle ON/OFF
                    ZStack(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.14, blue: 0.19), Color(red: 0.09, green: 0.10, blue: 0.14)], startPoint: .top, endPoint: .bottom))
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(state.s3ToggleOn ? "已开启：近距离实色缩回" : "已关闭：保持旧版常态")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(state.s3ToggleOn ? Color(red: 0.36, green: 0.94, blue: 0.62) : Color.white.opacity(0.82))
                                Text(state.s3ToggleOn ? "点击穿透 · 按住 ⌥ 互动" : "普通点击照常展开提示")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.62))
                            }
                            .padding(.leading, 18)
                            Spacer()
                        }
                        Canvas { ctx, size in
                            VoidCatArtist.draw(pose: state.s3MiniPose, in: &ctx, size: size)
                        }
                        .shadow(color: Color.white.opacity(0.45), radius: 0.9)
                        .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
                        .scaleEffect(0.76, anchor: .trailing)
                    }
                    .frame(height: 152)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // 12-language chip grid
                    VStack(alignment: .leading, spacing: 8) {
                        Text("同步补齐 12 种语言（+ 跟随系统）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.black.opacity(0.55))

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(Array(langChips.enumerated()), id: \.offset) { idx, label in
                                let active = idx == state.s3LangIndex
                                Text(label)
                                    .font(.system(size: 11.5, weight: active ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(active ? Color.white : Color.black.opacity(0.74))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(active ? Color(red: 0.20, green: 0.48, blue: 0.98) : Color.white)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(active ? Color.clear : Color.black.opacity(0.08), lineWidth: 1)
                                    )
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)

                Spacer()
            }

            V104CursorOverlay(pos: state.s3CursorPos, pressing: state.s3CursorPressing, ripple: state.s3ClickRipple)
        }
    }

    // MARK: Scene 4 — Lean 2.2 MB Build, Multi-Monitor, Power Pause & Lazy Drag

    private var scene4OptimizationsStage: some View {
        let cards: [(String, String, String, String, Color)] = [
            (
                "externaldrive.fill.badge.minus",
                String(format: "%.1f MB", state.s4DMGCountMB),
                "正式包零调试残留",
                "媒体工具迁出 · 原 3.0 → 2.2 MB",
                Color(red: 0.32, green: 0.88, blue: 0.62)
            ),
            (
                "display.2",
                "跨屏无缝",
                "修复多屏接缝拖猫",
                "自由跨屏并持久化停靠显示器",
                Color(red: 0.40, green: 0.68, blue: 1.0)
            ),
            (
                "bolt.slash.fill",
                "息屏零唤醒",
                "全状态省电暂停",
                "隐藏 / 锁屏 / 息屏动图与监听全停",
                Color(red: 1.0, green: 0.72, blue: 0.30)
            ),
            (
                "hand.draw.fill",
                "懒加载拖出",
                "告别主线程卡顿",
                "批量直写 fileURL · PNG 字节直落盘",
                Color(red: 0.72, green: 0.54, blue: 1.0)
            )
        ]

        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.10, blue: 0.17), Color(red: 0.05, green: 0.07, blue: 0.13)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.62))
                    Text("v1.0.3 – v1.0.4 底层升级一览")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.88))
                }
                .padding(.top, 26)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { idx, c in
                        let r = state.s4CardReveals[idx]
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: c.0)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(c.4)
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.4.opacity(0.16)))
                                Spacer()
                            }
                            Text(c.1)
                                .font(.system(size: 23, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.2)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                Text(c.3)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.white.opacity(0.62))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 184, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(c.4.opacity(0.32), lineWidth: 1.0))
                        )
                        .scaleEffect(CGFloat(0.86 + 0.14 * r))
                        .opacity(r)
                    }
                }
                .padding(.horizontal, 18)

                // Bottom micro-optimization strip
                HStack(spacing: 6) {
                    ForEach(["30MB 流式动图", "异步 JPEG 导出", "自动多语言 OCR", "RTL 镜像"], id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 9.8, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.08)).overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.8)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .opacity(state.s4StripReveal)
                .offset(y: CGFloat((1.0 - state.s4StripReveal) * 10.0))

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.62))
                    Text("25/25 单元测试 · 84,302 项几何与动图断言通过")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.74))
                }
                .opacity(state.s4StripReveal)

                Spacer()
            }
        }
    }

    // MARK: Scene 5 — Outro

    private var outroCard: some View {
        let p = state.s5Progress
        return VStack(spacing: 22) {
            HStack(spacing: 16) {
                appTile(style: .classicBlack)
                appTile(style: .orangeTabby)
            }
            .scaleEffect(CGFloat(0.76 + 0.24 * p))

            VStack(spacing: 10) {
                Text("VoidCat v1.0.4")
                    .font(.system(size: 42, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text("时刻陪在屏幕边，安静又不打扰")
                    .font(.system(size: 17.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.84))
            }

            HStack(spacing: 8) {
                ForEach(["macOS 13+ Universal", "2.2 MB DMG", "GitHub 免费下载"], id: \.self) { badge in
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
                .foregroundStyle(Color(red: 0.62, green: 0.86, blue: 1.0).opacity(0.90))
                .padding(.top, 4)
        }
        .opacity(p)
        .offset(y: CGFloat((1.0 - p) * 20.0))
    }

    private func appTile(style: VoidCatStyle) -> some View {
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.86, green: 0.88, blue: 0.94)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VoidCatStylePreview(style: style, size: CGSize(width: 98, height: 90))
        }
        .frame(width: 112, height: 106)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: (style == .orangeTabby ? Color.orange : Color(red: 0.35, green: 0.45, blue: 1.0)).opacity(0.32), radius: 22, y: 10)
    }

    private func statusBadge(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(red: 0.30, green: 0.94, blue: 0.58))
            Text(text)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.84))
                .overlay(Capsule().stroke(Color(red: 0.30, green: 0.94, blue: 0.58).opacity(0.55), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }

    private func mockMenuBar(style: VoidCatStyle, count: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("Finder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
            Text("文件")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Text("编辑")
                .font(.system(size: 11))
                .foregroundStyle(Color.black.opacity(0.55))
            Spacer()
            HStack(spacing: 3) {
                Image(nsImage: style == .orangeTabby ? state.assets.menuOrangeIcon : state.assets.menuBlackIcon)
                    .resizable()
                    .frame(width: 14, height: 14)
                if count > 0 {
                    Text("\(count)")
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
            Text("12:08")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .frame(width: V104PromoDirector.stageW, height: 28)
        .background(Color.white.opacity(0.80))
    }
}

private struct V104CursorOverlay: View {
    let pos: CGPoint
    let pressing: Bool
    let ripple: Double

    var body: some View {
        ZStack {
            if ripple > 0.01 && ripple < 0.99 {
                let d = 14 + CGFloat(ripple * 38)
                Circle()
                    .stroke(Color(red: 0.36, green: 0.94, blue: 0.62).opacity(1.0 - ripple), lineWidth: 2.2)
                    .frame(width: d, height: d)
                    .position(pos)
            }
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0))
                p.addLine(to: CGPoint(x: 0, y: 18))
                p.addLine(to: CGPoint(x: 4.8, y: 13.8))
                p.addLine(to: CGPoint(x: 8.6, y: 20.4))
                p.addLine(to: CGPoint(x: 11.4, y: 19.0))
                p.addLine(to: CGPoint(x: 7.7, y: 12.6))
                p.addLine(to: CGPoint(x: 13.4, y: 12.6))
                p.closeSubpath()
            }
            .fill(Color.black)
            .overlay(
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: 0, y: 18))
                    p.addLine(to: CGPoint(x: 4.8, y: 13.8))
                    p.addLine(to: CGPoint(x: 8.6, y: 20.4))
                    p.addLine(to: CGPoint(x: 11.4, y: 19.0))
                    p.addLine(to: CGPoint(x: 7.7, y: 12.6))
                    p.addLine(to: CGPoint(x: 13.4, y: 12.6))
                    p.closeSubpath()
                }
                .stroke(Color.white, lineWidth: 1.35)
            )
            .scaleEffect(pressing ? 0.88 : 1.0, anchor: .topLeading)
            .shadow(color: .black.opacity(0.32), radius: 2.5, y: 1.2)
            .frame(width: 14, height: 21)
            .position(x: pos.x + 7, y: pos.y + 10)
        }
    }
}

// MARK: - Synchronized 48kHz Stereo Soundtrack + Foley

private enum V104AudioBuilder {
    static let sampleRate: Double = 48_000.0

    static func writeWAV(to url: URL, duration: Double) throws {
        let totalSamples = Int(duration * sampleRate)
        var left = [Double](repeating: 0, count: totalSamples)
        var right = [Double](repeating: 0, count: totalSamples)

        let bpm = 122.0
        let beatDur = 60.0 / bpm
        let chords: [[Double]] = [
            [261.63, 329.63, 392.00, 493.88, 587.33], // Cmaj9
            [220.00, 261.63, 329.63, 392.00, 493.88], // Am9
            [174.61, 220.00, 261.63, 329.63, 392.00], // Fmaj9
            [196.00, 246.94, 293.66, 329.63, 440.00], // G6(9)
        ]

        var beat = 0
        while Double(beat) * beatDur < duration - 0.5 {
            let t0 = Double(beat) * beatDur
            let bar = (beat / 4) % chords.count
            let beatInBar = beat % 4
            let chord = chords[bar]
            let fade = t0 > 20.8 ? max(0.0, 1.0 - (t0 - 20.8) / 2.6) : 1.0
            let g = 0.20 * fade

            if beatInBar == 0 || beatInBar == 2 {
                mixKick(t0: t0, gain: 0.22 * fade, left: &left, right: &right)
            }
            let noteIdx = (beat + bar) % chord.count
            let pan = (noteIdx % 2 == 0) ? -0.24 : 0.24
            mixPluck(t0: t0, freq: chord[noteIdx], dur: beatDur * 0.85, gain: g, pan: pan, left: &left, right: &right)
            if beatInBar == 0 {
                mixPluck(t0: t0, freq: chord[0] * 0.5, dur: beatDur * 2.1, gain: g * 0.90, pan: 0, left: &left, right: &right)
            }
            let half = t0 + beatDur * 0.5
            if half < duration - 0.5 {
                mixPluck(t0: half, freq: chord[(noteIdx + 2) % chord.count] * 2.0, dur: beatDur * 0.42, gain: g * 0.42, pan: -pan, left: &left, right: &right)
            }
            beat += 1
        }

        // Frame-locked Foley SFX
        // Scene 1: shy tuck (1.76s), click-through orange (2.98s) & green (3.62s)
        mixSwish(t0: 1.76, gain: 0.16, left: &left, right: &right)
        mixClick(t0: 2.98, pitch: 1.04, left: &left, right: &right)
        mixPluck(t0: 3.00, freq: 659.25, dur: 0.28, gain: 0.12, pan: -0.2, left: &left, right: &right)
        mixClick(t0: 3.62, pitch: 1.15, left: &left, right: &right)
        mixPluck(t0: 3.64, freq: 783.99, dur: 0.30, gain: 0.13, pan: -0.2, left: &left, right: &right)

        // Scene 2: Option key press (6.02s), drag release (7.75s), drag photo swish (8.55s), swallow (9.65s)
        mixClick(t0: 6.02, pitch: 0.85, left: &left, right: &right)
        mixPluck(t0: 6.10, freq: 523.25, dur: 0.28, gain: 0.13, pan: 0.2, left: &left, right: &right)
        mixSwish(t0: 8.55, gain: 0.15, left: &left, right: &right)
        mixSwallow(t0: 9.65, pitch: 1.05, left: &left, right: &right)
        mixPluck(t0: 9.90, freq: 880.00, dur: 0.48, gain: 0.14, pan: 0.18, left: &left, right: &right)

        // Scene 3: toggle off (12.75s) & toggle on (14.05s)
        mixClick(t0: 12.75, pitch: 0.92, left: &left, right: &right)
        mixClick(t0: 14.05, pitch: 1.16, left: &left, right: &right)
        mixPluck(t0: 14.08, freq: 698.46, dur: 0.26, gain: 0.12, pan: 0.1, left: &left, right: &right)

        // Scene 4: 4 bento card pops
        for i in 0..<4 {
            let ct = 15.60 + Double(i) * 0.24
            mixPluck(t0: ct, freq: [523.25, 587.33, 659.25, 783.99][i], dur: 0.30, gain: 0.14, pan: Double(i % 2 == 0 ? -0.25 : 0.25), left: &left, right: &right)
        }

        // Scene 5: warm resolving Cmaj9 chime (20.55s)
        for (i, f) in [523.25, 659.25, 783.99, 1046.50].enumerated() {
            mixPluck(t0: 20.55 + Double(i) * 0.06, freq: f, dur: 2.6, gain: 0.16, pan: Double(i - 1) * 0.2, left: &left, right: &right)
        }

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
            let l = Int16(max(-1.0, min(1.0, left[i])) * 32000.0)
            let r = Int16(max(-1.0, min(1.0, right[i])) * 32000.0)
            appendLE(l)
            appendLE(r)
        }
        try pcm.write(to: url, options: .atomic)
    }

    private static func mixKick(t0: Double, gain: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.18 * sampleRate)
        for i in 0..<count where start + i < left.count {
            let t = Double(i) / sampleRate
            let freq = 52.0 + 95.0 * exp(-t * 28.0)
            let env = exp(-t * 17.0)
            let s = sin(2.0 * .pi * freq * t) * env * gain
            left[start + i] += s
            right[start + i] += s
        }
    }

    private static func mixPluck(t0: Double, freq: Double, dur: Double, gain: Double, pan: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(dur * sampleRate)
        let lg = cos((pan + 1.0) * .pi / 4.0) * gain
        let rg = sin((pan + 1.0) * .pi / 4.0) * gain
        for i in 0..<count where start + i < left.count {
            let t = Double(i) / sampleRate
            let env = min(1.0, t / 0.008) * exp(-t * (4.2 / max(0.2, dur)))
            let s = (sin(2.0 * .pi * freq * t) + 0.25 * sin(4.0 * .pi * freq * t) * exp(-t * 9.0)) * env
            left[start + i] += s * lg
            right[start + i] += s * rg
        }
    }

    private static func mixClick(t0: Double, pitch: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.05 * sampleRate)
        for i in 0..<count where start + i < left.count {
            let t = Double(i) / sampleRate
            let s = sin(2.0 * .pi * 920.0 * pitch * t) * exp(-t * 95.0) * 0.22
            left[start + i] += s
            right[start + i] += s
        }
    }

    private static func mixSwish(t0: Double, gain: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.22 * sampleRate)
        var rng: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<count where start + i < left.count {
            let t = Double(i) / sampleRate
            rng = rng &* 6364136223846793005 &+ 1
            let n = Double(Int64(bitPattern: rng >> 33)) / Double(1 << 30) - 1.0
            let env = sin((t / 0.22) * .pi)
            let s = n * env * gain * 0.35
            left[start + i] += s
            right[start + i] += s
        }
    }

    private static func mixSwallow(t0: Double, pitch: Double, left: inout [Double], right: inout [Double]) {
        let start = Int(t0 * sampleRate)
        let count = Int(0.22 * sampleRate)
        for i in 0..<count where start + i < left.count {
            let t = Double(i) / sampleRate
            let freq = (190.0 + 360.0 * exp(-t * 14.0)) * pitch
            let env = sin((t / 0.22) * .pi) * exp(-t * 5.0)
            let s = sin(2.0 * .pi * freq * t) * env * 0.32
            left[start + i] += s
            right[start + i] += s
        }
    }
}
