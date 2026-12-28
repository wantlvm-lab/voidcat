#if DEBUG
import AppKit
import SwiftUI
import VoidCatCore

/// Programmatic high-craft animated GIF pack generator starring Classic Black VoidCat.
/// Invoked via `VoidCat --render-gifs <outputDir>` to export 6 seamless looping 512×512 reaction GIFs
/// encoded with ffmpeg's adaptive 256-color `palettegen` + `paletteuse` pipeline.
@MainActor
enum CatGIFPackRenderer {
    static let logicalSize: CGFloat = 256
    static let renderScale: CGFloat = 2.0 // 256×256 @2x = crisp 512×512 GIFs
    static let fps: Int = 25

    enum Preset: String, CaseIterable {
        case pounceGrab = "01_voidcat_pounce_grab"
        case nomBurp = "02_voidcat_nom_burp"
        case purrHappy = "03_voidcat_purr_happy"
        case scruffDizzy = "04_voidcat_scruff_dizzy"
        case sleepZzz = "05_voidcat_sleep_zzz"
        case startledFall = "06_voidcat_startled_fall"
        case farStrain = "07_voidcat_far_strain"

        var duration: Double {
            switch self {
            case .pounceGrab: return 2.4
            case .nomBurp: return 3.2
            case .purrHappy: return 2.4
            case .scruffDizzy: return 2.4
            case .sleepZzz: return 3.2
            case .startledFall: return 2.0
            case .farStrain: return 2.8
            }
        }
    }

    static func run(outputDirPath: String, filter: String? = nil) throws {
        let outDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let selected: [Preset]
        if let filter, !filter.isEmpty {
            let matches = Preset.allCases.filter {
                $0.rawValue.localizedCaseInsensitiveContains(filter)
            }
            selected = matches.isEmpty ? Preset.allCases : matches
        } else {
            selected = Preset.allCases
        }

        for preset in selected {
            let gifURL = outDir.appendingPathComponent("\(preset.rawValue).gif")
            print("==> Rendering \(gifURL.lastPathComponent) (\(Int(preset.duration * Double(fps))) frames @ \(fps)fps, 512×512)...")
            try renderPreset(preset, to: gifURL)
            // Also export a clean mid-action preview PNG into a hidden/preview subfolder? No, keep outputDir super tidy!
            let bytes = (try? FileManager.default.attributesOfItem(atPath: gifURL.path)[.size] as? Int) ?? 0
            let kb = String(format: "%.0f KB", Double(bytes) / 1024.0)
            print("==> Done: \(gifURL.path) (\(kb))")
        }
    }

    private static func renderPreset(_ preset: Preset, to outputURL: URL) throws {
        let ffmpegPath = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/ffmpeg"

        let px = Int(logicalSize * renderScale)
        let bytesPerRow = px * 4
        let frameByteCount = bytesPerRow * px
        let totalFrames = max(1, Int((preset.duration * Double(fps)).rounded()))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-y",
            "-loglevel", "error",
            "-f", "rawvideo",
            "-vcodec", "rawvideo",
            "-pix_fmt", "rgba",
            "-s", "\(px)x\(px)",
            "-r", "\(fps)",
            "-i", "-",
            "-vf", "split[s0][s1];[s0]palettegen=max_colors=256:stats_mode=full[p];[s1][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle",
            "-loop", "0",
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
            let phase = Double(frameIdx) / Double(totalFrames) // exact periodic [0, 1)
            let t = phase * preset.duration
            autoreleasepool {
                let view = CatGIFPresetView(preset: preset, phase: phase, time: t)
                let renderer = ImageRenderer(content: view)
                renderer.scale = renderScale
                if let cg = renderer.cgImage {
                    rawBuffer.withUnsafeMutableBytes { ptr in
                        guard let base = ptr.baseAddress,
                              let ctx = CGContext(
                                data: base,
                                width: px,
                                height: px,
                                bitsPerComponent: 8,
                                bytesPerRow: bytesPerRow,
                                space: colorSpace,
                                bitmapInfo: bitmapInfo
                              ) else { return }
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: px, height: px))
                    }
                }
                fh.write(rawBuffer)
            }
        }

        try? fh.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(
                domain: "VoidCatGIFPack",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited with status \(process.terminationStatus)"]
            )
        }
    }
}

// MARK: - Seamless Periodic Black Cat Sticker Views (256×256 @2x = 512×512)

private struct CatGIFPresetView: View {
    let preset: CatGIFPackRenderer.Preset
    let phase: Double // exact periodic 0..<1
    let time: Double

    private var tau: Double { phase * 2.0 * .pi }

    private func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(max(v, lo), hi)
    }

    private func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let u = clamp((x - e0) / max(0.0001, e1 - e0))
        return u * u * (3 - 2 * u)
    }

    private func bell(_ start: Double, _ peak: Double, _ end: Double, _ x: Double) -> Double {
        if x < start || x > end { return 0 }
        if x < peak { return smooth(start, peak, x) }
        return 1.0 - smooth(peak, end, x)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            backdrop
            content
        }
        .frame(width: CatGIFPackRenderer.logicalSize, height: CatGIFPackRenderer.logicalSize)
        .clipped()
    }

    @ViewBuilder
    private var backdrop: some View {
        switch preset {
        case .pounceGrab:
            LinearGradient(
                colors: [Color(red: 0.94, green: 0.95, blue: 0.99), Color(red: 0.84, green: 0.87, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.56, green: 0.45, blue: 0.98).opacity(0.22), .clear], center: .center, startRadius: 6, endRadius: 120))
                .frame(width: 220, height: 220)
                .position(x: 190, y: 90)

        case .nomBurp:
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.94, blue: 0.99), Color(red: 0.87, green: 0.84, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.65, green: 0.36, blue: 0.96).opacity(0.20), .clear], center: .center, startRadius: 8, endRadius: 130))
                .frame(width: 240, height: 240)
                .position(x: 165, y: 125)

        case .purrHappy:
            LinearGradient(
                colors: [Color(red: 0.99, green: 0.94, blue: 0.95), Color(red: 0.95, green: 0.88, blue: 0.93)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.99, green: 0.52, blue: 0.65).opacity(0.20), .clear], center: .center, startRadius: 8, endRadius: 120))
                .frame(width: 220, height: 220)
                .position(x: 140, y: 80)

        case .scruffDizzy:
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.16, blue: 0.28), Color(red: 0.08, green: 0.09, blue: 0.17)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.50, green: 0.44, blue: 0.98).opacity(0.30), .clear], center: .center, startRadius: 8, endRadius: 130))
                .frame(width: 240, height: 240)
                .position(x: 128, y: 108)

        case .sleepZzz:
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.10, blue: 0.21), Color(red: 0.04, green: 0.05, blue: 0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
            // Soft moonlit halo & delicate crescent moon in upper-right sky
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.99, green: 0.92, blue: 0.64).opacity(0.18), .clear], center: .center, startRadius: 4, endRadius: 56))
                .frame(width: 112, height: 112)
                .position(x: 208, y: 50)
            Image(systemName: "moon.fill")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Color(red: 1.0, green: 0.94, blue: 0.74).opacity(0.92))
                .rotationEffect(.degrees(-14 + sin(tau) * 3.0))
                .position(x: 208, y: 50)
            // Soft twinkling night stars & 4-point sparkles (periodic!)
            ForEach(0..<6, id: \.self) { i in
                let pts: [(CGFloat, CGFloat, CGFloat)] = [
                    (164, 42, 9.0), (228, 92, 7.5), (144, 26, 2.2),
                    (198, 134, 8.0), (232, 182, 2.2), (176, 206, 2.5)
                ]
                let twinkle = 0.40 + 0.60 * (0.5 + 0.5 * sin(tau + Double(i) * 1.15))
                if pts[i].2 > 4.0 {
                    Image(systemName: "sparkle")
                        .font(.system(size: pts[i].2, weight: .semibold))
                        .foregroundStyle(Color(red: 0.95, green: 0.96, blue: 1.0).opacity(twinkle * 0.88))
                        .position(x: pts[i].0, y: pts[i].1)
                } else {
                    Circle()
                        .fill(Color(red: 0.90, green: 0.93, blue: 1.0).opacity(twinkle * 0.82))
                        .frame(width: pts[i].2 * 2, height: pts[i].2 * 2)
                        .position(x: pts[i].0, y: pts[i].1)
                }
            }

        case .startledFall:
            LinearGradient(
                colors: [Color(red: 0.18, green: 0.24, blue: 0.44), Color(red: 0.08, green: 0.10, blue: 0.20)],
                startPoint: .top,
                endPoint: .bottom
            )
            // Comic rushing upward speed-lines (exact seamless loop!)
            Canvas { ctx, size in
                let xs: [CGFloat] = [22, 46, 72, 194, 218, 240]
                for (i, x) in xs.enumerated() {
                    let offset = (phase * 3.0 + Double(i) * 0.29).truncatingRemainder(dividingBy: 1.0)
                    let yBottom = size.height + 60 - CGFloat(offset) * (size.height + 120)
                    let len: CGFloat = 46 + CGFloat((i % 3) * 18)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: yBottom))
                    line.addLine(to: CGPoint(x: x, y: yBottom - len))
                    ctx.stroke(
                        line,
                        with: .color(Color.white.opacity(0.24)),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )
                }
            }

        case .farStrain:
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.95, blue: 0.99), Color(red: 0.86, green: 0.89, blue: 0.98)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Warm comic effort glow behind VoidCat contrasting with cool far-edge right side
            Circle()
                .fill(RadialGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.46).opacity(0.24), .clear], center: .center, startRadius: 8, endRadius: 118))
                .frame(width: 230, height: 230)
                .position(x: 92, y: 128)
            // Subtle right screen-edge bezel hint so "opposite edge cursor" reads instantly
            Rectangle()
                .fill(Color(red: 0.44, green: 0.48, blue: 0.68).opacity(0.16))
                .frame(width: 4, height: CatGIFPackRenderer.logicalSize)
                .position(x: CatGIFPackRenderer.logicalSize - 2, y: CatGIFPackRenderer.logicalSize / 2)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch preset {
        case .pounceGrab:
            pounceGrabScene
        case .nomBurp:
            nomBurpScene
        case .purrHappy:
            purrHappyScene
        case .scruffDizzy:
            scruffDizzyScene
        case .sleepZzz:
            sleepZzzScene
        case .startledFall:
            startledFallScene
        case .farStrain:
            farStrainScene
        }
    }

    // MARK: - 1. Peek & Playful Pounce Grab

    private var pounceGrabScene: some View {
        let pounce = bell(0.26, 0.46, 0.72, phase)
        let crouch = bell(0.08, 0.22, 0.36, phase)
        var pose = baseDockedPose()
        pose.emerge = 0.46 + 0.26 * pounce - 0.04 * crouch
        pose.pawReach = 0.78 + 0.16 * pounce
        pose.pawSwat = -0.24 * crouch + 1.18 * pounce
        pose.pawSwatArc = 0.26 * pounce - 0.16 * crouch
        pose.pawOpen = pounce
        pose.swatVFX = bell(0.36, 0.46, 0.62, phase)
        pose.playfulness = 0.9
        pose.eyeWide = 0.85 + 0.15 * pounce
        pose.pupilX = -0.72
        pose.pupilY = -0.10 * sin(tau)
        pose.headTilt = 4.5 * crouch - 7.5 * pounce
        pose.tailSway = sin(tau * 2.0) * 10.0

        // Teasing cursor hovering right near VoidCat's reach, dodging playfully as the paw lunges
        let targetX: CGFloat = 190 + CGFloat(sin(tau) * 14.0 + 14.0 * pounce)
        let targetY: CGFloat = 160 - CGFloat(cos(tau * 2.0) * 12.0 + 12.0 * pounce)

        return ZStack(alignment: .topLeading) {
            dockedBlackCat(pose: pose, scale: 1.16, centerY: 136)

            // Cute macOS cursor teasing VoidCat
            ZStack {
                Circle()
                    .fill(Color(red: 0.56, green: 0.45, blue: 0.98).opacity(0.24 * pounce))
                    .frame(width: 34, height: 34)
                GIFCursorArrow()
            }
            .position(x: targetX, y: targetY)
        }
    }

    // MARK: - 2. Nom Nom Swallow & Full-Belly Burp

    private var nomBurpScene: some View {
        let inhale = bell(0.06, 0.20, 0.34, phase)
        let gulp = bell(0.32, 0.38, 0.48, phase)
        let burpT = (phase >= 0.46 && phase <= 0.94) ? (phase - 0.46) / 0.48 : 0.0
        let burpEnv = sin(burpT * .pi)

        var pose = baseDockedPose()
        pose.emerge = 0.50 + 0.22 * inhale + 0.08 * burpEnv
        pose.pawReach = 0.72 * (1.0 - max(inhale * 0.6, burpEnv))
        pose.mouthOpen = max(inhale, 0.46 * smooth(0.08, 0.32, burpT) * (1.0 - smooth(0.72, 0.96, burpT)))
        pose.suctionPhase = (phase * 3.0).truncatingRemainder(dividingBy: 1.0)
        pose.vortexAngle = phase * 720.0
        pose.gulpProgress = gulp
        pose.burpProgress = burpT
        pose.purr = 0.92 * burpEnv
        pose.belly = 0.15 + 0.85 * smooth(0.32, 0.44, phase) * (1.0 - smooth(0.88, 0.99, phase))
            + 0.14 * sin(burpT * .pi * 2.0) * burpEnv
        pose.eyeWide = 0.85 + 0.15 * inhale - 0.35 * burpEnv
        pose.pupilX = -0.58
        pose.headTilt = -6.5 * burpEnv + 4.0 * inhale
        let sq = 0.14 * gulp + 0.07 * sin(burpT * .pi * 3.0) * burpEnv
        pose.squashX = 1.0 + sq
        pose.squashY = 1.0 - sq * 0.85
        pose.tailSway = sin(tau * 2.0) * 10.0

        // Floating golden star snack flying straight into VoidCat's mouth!
        let snackVisible = phase >= 0.04 && phase <= 0.35
        let snackT = smooth(0.06, 0.33, phase)
        let snackX: CGFloat = 224 + (116 - 224) * CGFloat(snackT)
        let snackY: CGFloat = 104 + (142 - 104) * CGFloat(snackT) - CGFloat(sin(snackT * .pi) * 20.0)
        let snackScale: CGFloat = CGFloat(1.0 - 0.76 * smooth(0.22, 0.34, phase))

        return ZStack(alignment: .topLeading) {
            dockedBlackCat(pose: pose, scale: 1.12, centerY: 138)

            if snackVisible {
                Image(systemName: "fish.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.76, blue: 0.30), Color(red: 0.98, green: 0.46, blue: 0.36)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: Color.orange.opacity(0.32), radius: 3, y: 1)
                    .rotationEffect(.degrees(180.0 - snackT * 36.0))
                    .scaleEffect(snackScale)
                    .opacity(1.0 - smooth(0.30, 0.35, phase))
                    .position(x: snackX, y: snackY)
            }
        }
    }

    // MARK: - 3. Petting Purr & Happy Hearts

    private var purrHappyScene: some View {
        var pose = baseDockedPose()
        pose.emerge = 0.62 + 0.03 * sin(tau)
        pose.pawReach = 0.62
        pose.belly = 0.32
        pose.purr = 1.0
        pose.headTilt = 6.5 + 3.8 * sin(tau * 2.0)
        pose.breath = sin(tau) * 1.6
        pose.tailSway = sin(tau * 2.0) * 14.0

        return ZStack(alignment: .topLeading) {
            dockedBlackCat(pose: pose, scale: 1.22, centerY: 142)

            // Floating hearts & sparkles (exact periodic loop!)
            ForEach(0..<5, id: \.self) { i in
                let p = (phase + Double(i) * 0.20).truncatingRemainder(dividingBy: 1.0)
                let baseX: [CGFloat] = [96, 152, 202, 126, 182]
                let baseY: [CGFloat] = [104, 120, 146, 94, 110]
                let x = baseX[i] + CGFloat(sin(p * 2.0 * .pi) * 8.0)
                let y = baseY[i] - CGFloat(p * 68.0)
                let isHeart = i % 2 == 0
                Image(systemName: isHeart ? "heart.fill" : "sparkle")
                    .font(.system(size: isHeart ? 15 : 13, weight: .bold))
                    .foregroundStyle(
                        isHeart
                            ? Color(red: 0.97, green: 0.40, blue: 0.56)
                            : Color(red: 1.0, green: 0.78, blue: 0.24)
                    )
                    .scaleEffect(CGFloat(0.65 + 0.45 * sin(p * .pi)))
                    .opacity(sin(p * .pi))
                    .position(x: x, y: y)
            }
        }
    }

    // MARK: - 4. Scruff-Lifted Shake-to-Dizzy (@_@ + Orbiting Stars)

    private var scruffDizzyScene: some View {
        let swayX = sin(tau * 2.0) * 16.0
        let swayY = cos(tau * 4.0) * 3.0
        let anchor = CGPoint(x: 118 + CGFloat(swayX), y: 52 + CGFloat(swayY))

        var pose = VoidCatPose()
        pose.catStyle = .classicBlack
        pose.carry = 1.0
        pose.belly = 0.42
        pose.dizzy = 1.0
        pose.eyeWide = 0.85
        pose.flipGlyphsX = true
        // Exact periodic `strainPhase` for seamless spiral & orbiting star wrap!
        // `drawDizzyVFX` uses `strainPhase * 3.6` (stars) and `strainPhase * 6.4` (spirals):
        // Over 2.4s, use exact 2π-aligned angle scale so dizzy stars wrap cleanly.
        pose.strainPhase = phase * (2.0 * .pi / 3.6) * 2.0
        pose.vortexAngle = phase * 360.0
        pose.carrySwing = -cos(tau * 2.0 - 0.15) * 20.0
        pose.spineSwing = -cos(tau * 2.0 - 0.15) * 18.0
        pose.hipSwing = -cos(tau * 2.0 - 0.35) * 24.0
        pose.frontPawSwing = -cos(tau * 2.0 - 0.22) * 24.0
        pose.hindLegSwing = -cos(tau * 2.0 - 0.48) * 30.0
        pose.tailSwing = -cos(tau * 2.0 - 0.65) * 38.0

        return Canvas { ctx, _ in
            let scale: CGFloat = 0.72
            var g = ctx
            g.translateBy(x: anchor.x, y: anchor.y)
            g.scaleBy(x: -scale, y: scale)
            VoidCatFullBodyArtist.draw(
                pose: pose,
                in: &g,
                anchor: .zero,
                alignToScruff: true,
                showDockedRestLimb: true,
                bezelFromHead: nil
            )
        }
        .shadow(color: Color.white.opacity(0.45), radius: 1.0)
        .shadow(color: Color.black.opacity(0.32), radius: 8, y: 5)
    }

    // MARK: - 5. Cozy Idle Nap (◡ ◡ + Floating Z z z)

    private var sleepZzzScene: some View {
        var pose = baseDockedPose()
        pose.emerge = 0.44
        pose.pawReach = 0.0
        pose.belly = 0.38
        pose.drowsy = 1.0
        pose.sleep = 1.0
        pose.eyeWide = 0.0
        pose.headTilt = 7.5 + sin(tau) * 1.8
        pose.breath = sin(tau) * 2.0
        pose.tailSway = sin(tau) * 3.0
        // `drawSleepVFX` uses `cycleBase = pose.strainPhase * 0.36`, wrapping modulo 1.0:
        // Setting `strainPhase = phase / 0.36` produces an EXACT seamless 1-cycle Zzz float!
        pose.strainPhase = phase / 0.36

        return dockedBlackCat(pose: pose, scale: 1.20, centerY: 144)
    }

    // MARK: - 6. Startled Mid-Air Free-Fall (Flailing Pink Paws!)

    private var startledFallScene: some View {
        let bobY = sin(tau * 2.0) * 5.0
        let bobX = cos(tau) * 4.0
        let anchor = CGPoint(x: 120 + CGFloat(bobX), y: 58 + CGFloat(bobY))

        var pose = VoidCatPose()
        pose.catStyle = .classicBlack
        pose.carry = 1.0
        pose.freeFall = 1.0
        pose.belly = 0.35
        pose.eyeWide = 1.0
        pose.mouthOpen = 0.56
        pose.pupilX = 0.0
        pose.pupilY = 0.95
        pose.flipGlyphsX = true
        // `fallFlutter = sin(strainPhase * 24.0)`: choose exact integer multiple of 2π for seamless flail!
        pose.strainPhase = phase * (2.0 * .pi / 24.0) * 6.0
        let flail = sin(tau * 6.0)
        pose.carrySwing = flail * 4.5
        pose.spineSwing = flail * 5.0
        pose.hipSwing = -flail * 6.5
        pose.frontPawSwing = flail * 12.0
        pose.hindLegSwing = -flail * 10.5
        pose.tailSwing = flail * 14.0
        pose.scruffStretch = 0.06

        return Canvas { ctx, _ in
            let scale: CGFloat = 0.72
            var g = ctx
            g.translateBy(x: anchor.x, y: anchor.y)
            g.scaleBy(x: -scale, y: scale)
            VoidCatFullBodyArtist.draw(
                pose: pose,
                in: &g,
                anchor: .zero,
                alignToScruff: true,
                showDockedRestLimb: true,
                bezelFromHead: nil
            )
        }
        .shadow(color: Color.white.opacity(0.45), radius: 1.0)
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 5)
    }

    // MARK: - 7. Max-Effort Far-Edge Strain (Desperate Distant-Cursor Reach!)

    private var farStrainScene: some View {
        // Two desperate straining heaves per seamless 2.8s loop ("hnnng... ALMOST got it!!")
        let heave1 = bell(0.06, 0.28, 0.50, phase)
        let heave2 = bell(0.50, 0.72, 0.96, phase)
        let surge = max(heave1, heave2)

        var pose = baseDockedPose()
        pose.emerge = 0.72 + 0.19 * surge
        pose.pawReach = 0.94 + 0.06 * surge
        pose.effort = 0.74 + 0.26 * surge
        pose.pawOpen = 1.0
        pose.pawSwat = 0.24 * surge
        pose.pawWristCurl = -0.18 * sin(tau * 4.0) * (0.45 + 0.55 * surge)
        pose.eyeWide = 0.86
        pose.pupilX = -0.96
        pose.pupilY = 0.04 * sin(tau * 2.0)
        pose.headTilt = -3.5 - 4.2 * surge
        pose.tailSway = sin(tau * 4.0) * 14.0
        // `grabWave` uses `strainPhase * 5.2` and head X-tremble uses `strainPhase * 26.0` (exact 5× ratio!).
        pose.strainPhase = phase * (2.0 * .pi / 5.2) * 2.0

        // Unbothered cursor chilling just out of reach on the far-right screen edge!
        let cursorX: CGFloat = 224 + CGFloat(sin(tau) * 4.5 + 3.5 * surge)
        let cursorY: CGFloat = 158 + CGFloat(cos(tau * 2.0) * 5.0)

        // Comic sweat-drop sliding beside the outer temple on each straining heave
        let sweatPhase = (phase * 2.0).truncatingRemainder(dividingBy: 1.0)
        let sweatAlpha = sin(sweatPhase * .pi)
        let sweatX: CGFloat = 50 + CGFloat(surge * 8.0)
        let sweatY: CGFloat = 78 + CGFloat(sweatPhase * 16.0)

        return ZStack(alignment: .topLeading) {
            dockedBlackCat(pose: pose, scale: 1.08, centerY: 138)

            // Comic blue sweat drop ("using 100% of my cat brain!")
            Image(systemName: "drop.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(red: 0.45, green: 0.84, blue: 1.0), Color(red: 0.22, green: 0.58, blue: 0.98)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.white.opacity(0.85), radius: 1.5)
                .scaleEffect(CGFloat(0.75 + 0.30 * sweatAlpha))
                .opacity(sweatAlpha * 0.95)
                .position(x: sweatX, y: sweatY)

            // Comic strain tremble arcs hugging right beside the outstretched pink paw tip
            Canvas { ctx, _ in
                let alpha = 0.28 + 0.68 * surge
                let baseX: CGFloat = 153 + CGFloat(surge * 14.0)
                let baseY: CGFloat = 166
                let jitter = CGFloat(sin(tau * 10.0) * 1.4 * surge)
                for idx in 0..<2 {
                    let dx = CGFloat(idx) * 5.5
                    let dy = CGFloat(idx) * 2.0
                    var arc = Path()
                    arc.move(to: CGPoint(x: baseX + dx + jitter, y: baseY - 11 + dy))
                    arc.addQuadCurve(
                        to: CGPoint(x: baseX + dx + jitter, y: baseY + 11 - dy),
                        control: CGPoint(x: baseX + dx + 6.0 + jitter, y: baseY)
                    )
                    ctx.stroke(
                        arc,
                        with: .color(Color(red: 0.96, green: 0.44, blue: 0.36).opacity(alpha * (idx == 0 ? 0.92 : 0.62))),
                        style: StrokeStyle(lineWidth: idx == 0 ? 2.0 : 1.5, lineCap: .round)
                    )
                }
            }

            // Distant cursor teasingly parked right at the opposite edge
            GIFCursorArrow()
                .position(x: cursorX, y: cursorY)
        }
    }

    // MARK: - Shared Helpers

    private func baseDockedPose() -> VoidCatPose {
        var p = VoidCatPose()
        p.catStyle = .classicBlack
        p.emerge = 0.50
        p.pawReach = 0.76
        p.eyeWide = 0.85
        p.breath = sin(tau) * 1.2
        p.tailSway = sin(tau) * 8.0
        p.strainPhase = time
        p.flipGlyphsX = true
        return p
    }

    private func dockedBlackCat(pose: VoidCatPose, scale: CGFloat, centerY: CGFloat) -> some View {
        Canvas { ctx, size in
            VoidCatArtist.draw(pose: pose, in: &ctx, size: size)
        }
        .scaleEffect(x: -1, y: 1)
        .shadow(color: Color.white.opacity(0.62), radius: 1.0)
        .shadow(color: Color.white.opacity(0.24), radius: 2.5)
        .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)
        .frame(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
        .scaleEffect(scale, anchor: .leading)
        .position(x: CatPointerTracker.slotWidth / 2.0, y: centerY)
    }
}

private struct GIFCursorArrow: View {
    var body: some View {
        Canvas { ctx, _ in
            var p = Path()
            p.move(to: CGPoint(x: 2, y: 1))
            p.addLine(to: CGPoint(x: 2, y: 19))
            p.addLine(to: CGPoint(x: 6.5, y: 14.8))
            p.addLine(to: CGPoint(x: 9.8, y: 21.4))
            p.addLine(to: CGPoint(x: 12.2, y: 20.1))
            p.addLine(to: CGPoint(x: 9.0, y: 13.6))
            p.addLine(to: CGPoint(x: 14.5, y: 13.3))
            p.closeSubpath()
            ctx.fill(p, with: .color(.black))
            ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        }
        .frame(width: 18, height: 24)
        .shadow(color: .black.opacity(0.32), radius: 2.5, y: 1)
    }
}
#endif
