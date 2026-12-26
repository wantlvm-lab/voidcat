import SwiftUI
import VoidCatCore

enum VoidCatMascotState: Equatable {
    case idle
    case swallowing
    case spitting
}

/// Pure SwiftUI vector mascot faithfully rendering the 3 approved VoidCat states:
/// 1. Idle / Peeking: pitch-black cat peeking from edge with deadpan half-closed white eyes, whiskers & curled tail.
/// 2. Swallowing: startled wide eyes + rotating white-and-black spiral void vortex + kinetic suction lines.
/// 3. Spitting / Shelf Open: sitting silhouette with pointed ears, curled tail, innocent wide eyes & tiny 'o' mouth.
struct VoidCatMascotView: View {
    let state: VoidCatMascotState
    let edgeSide: VoidEdgeSide
    let itemCount: Int

    @State private var isBlinking = false
    @State private var earTwitch: Double = 0

    static let slotWidth: CGFloat = 116
    static let slotHeight: CGFloat = 138

    var body: some View {
        ZStack(alignment: edgeSide == .right ? .topLeading : .topTrailing) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: state != .swallowing)) { timeline in
                let angle = state == .swallowing
                    ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10.0) * 380.0
                    : 0.0

                Canvas { context, size in
                    switch state {
                    case .idle:
                        drawPeekingCat(in: &context, size: size, blink: isBlinking, earTwitch: earTwitch)
                    case .swallowing:
                        drawSwallowingCat(in: &context, size: size, vortexAngle: angle)
                    case .spitting:
                        drawSittingSpittingCat(in: &context, size: size)
                    }
                }
                .scaleEffect(x: edgeSide == .left ? -1 : 1, y: 1)
                // Crisp subtle white rim halo so pitch-black VoidCat stays 100% visible on dark wallpapers/windows
                .shadow(color: Color.white.opacity(0.82), radius: 1.4, x: 0, y: 0)
                .shadow(color: Color.white.opacity(0.45), radius: 3.0, x: 0, y: 0)
                .shadow(color: Color.black.opacity(0.18), radius: 4.0, x: 0, y: 2)
            }
            .frame(width: Self.slotWidth, height: Self.slotHeight)
            .animation(.spring(response: 0.30, dampingFraction: 0.74), value: state)

            if itemCount > 0 && state == .idle {
                Text("\(itemCount)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.92))
                            .overlay(Capsule().stroke(Color.white.opacity(0.95), lineWidth: 1.3))
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
                    .padding(.top, 10)
                    .padding(edgeSide == .right ? .leading : .trailing, 10)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: Self.slotWidth, height: Self.slotHeight)
        .fixedSize()
        .task {
            // Subtle idle blink & ear twitch loop
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_800_000_000)
                guard !Task.isCancelled else { break }
                if state == .idle {
                    withAnimation(.easeInOut(duration: 0.08)) { isBlinking = true }
                    try? await Task.sleep(nanoseconds: 130_000_000)
                    withAnimation(.easeInOut(duration: 0.08)) { isBlinking = false }

                    try? await Task.sleep(nanoseconds: 900_000_000)
                    withAnimation(.spring(response: 0.16, dampingFraction: 0.5)) { earTwitch = -3.0 }
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { earTwitch = 0.0 }
                }
            }
        }
    }

    // MARK: - State 1: Idle Peeking Cat (anchored flush to right edge; mirrored for left edge)

    private func drawPeekingCat(in ctx: inout GraphicsContext, size: CGSize, blink: Bool, earTwitch: Double) {
        let w = size.width
        let h = size.height

        // Body & neck peeking from right edge
        var body = Path()
        body.move(to: CGPoint(x: w, y: h * 0.94))
        body.addLine(to: CGPoint(x: w * 0.86, y: h * 0.94))
        body.addCurve(
            to: CGPoint(x: w * 0.74, y: h * 0.55),
            control1: CGPoint(x: w * 0.84, y: h * 0.77),
            control2: CGPoint(x: w * 0.79, y: h * 0.65)
        )
        body.addLine(to: CGPoint(x: w, y: h * 0.43))
        body.closeSubpath()
        ctx.fill(body, with: .color(.black))

        // Curled tail peeking upward on lower left
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.88, y: h * 0.88))
        tail.addCurve(
            to: CGPoint(x: w * 0.60, y: h * 0.75),
            control1: CGPoint(x: w * 0.69, y: h * 0.89),
            control2: CGPoint(x: w * 0.58, y: h * 0.84)
        )
        tail.addCurve(
            to: CGPoint(x: w * 0.69, y: h * 0.67),
            control1: CGPoint(x: w * 0.60, y: h * 0.69),
            control2: CGPoint(x: w * 0.65, y: h * 0.66)
        )
        ctx.stroke(tail, with: .color(.black), style: StrokeStyle(lineWidth: w * 0.072, lineCap: .round))

        // Head peeking out
        let headRect = CGRect(x: w * 0.36, y: h * 0.27, width: w * 0.60, height: h * 0.32)
        ctx.fill(Path(ellipseIn: headRect), with: .color(.black))

        // Left pointed ear (with subtle twitch)
        var leftEar = Path()
        leftEar.move(to: CGPoint(x: w * 0.43, y: h * 0.34))
        leftEar.addLine(to: CGPoint(x: w * 0.39 + CGFloat(earTwitch), y: h * 0.13))
        leftEar.addLine(to: CGPoint(x: w * 0.61, y: h * 0.29))
        leftEar.closeSubpath()
        ctx.fill(leftEar, with: .color(.black))

        // Right pointed ear
        var rightEar = Path()
        rightEar.move(to: CGPoint(x: w * 0.69, y: h * 0.28))
        rightEar.addLine(to: CGPoint(x: w * 0.88, y: h * 0.11))
        rightEar.addLine(to: CGPoint(x: w * 0.94, y: h * 0.35))
        rightEar.closeSubpath()
        ctx.fill(rightEar, with: .color(.black))

        // Deadpan half-closed white eyes
        if !blink {
            let leftEye = CGRect(x: w * 0.44, y: h * 0.39, width: w * 0.18, height: h * 0.092)
            let rightEye = CGRect(x: w * 0.67, y: h * 0.39, width: w * 0.18, height: h * 0.092)
            ctx.fill(Path(ellipseIn: leftEye), with: .color(.white))
            ctx.fill(Path(ellipseIn: rightEye), with: .color(.white))

            // Flat deadpan upper eyelids
            ctx.fill(Path(CGRect(x: w * 0.42, y: h * 0.365, width: w * 0.22, height: h * 0.052)), with: .color(.black))
            ctx.fill(Path(CGRect(x: w * 0.65, y: h * 0.365, width: w * 0.22, height: h * 0.052)), with: .color(.black))

            // Pupils looking slightly toward the screen
            let pW = w * 0.058
            let pH = h * 0.046
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.485, y: h * 0.418, width: pW, height: pH)), with: .color(.black))
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.715, y: h * 0.418, width: pW, height: pH)), with: .color(.black))
        } else {
            var lLine = Path()
            lLine.move(to: CGPoint(x: w * 0.46, y: h * 0.44))
            lLine.addLine(to: CGPoint(x: w * 0.60, y: h * 0.44))
            var rLine = Path()
            rLine.move(to: CGPoint(x: w * 0.69, y: h * 0.44))
            rLine.addLine(to: CGPoint(x: w * 0.83, y: h * 0.44))
            ctx.stroke(lLine, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            ctx.stroke(rLine, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }

        // Fine left whiskers
        let whiskers: [(CGPoint, CGPoint)] = [
            (CGPoint(x: w * 0.38, y: h * 0.44), CGPoint(x: w * 0.19, y: h * 0.42)),
            (CGPoint(x: w * 0.38, y: h * 0.48), CGPoint(x: w * 0.17, y: h * 0.49)),
            (CGPoint(x: w * 0.39, y: h * 0.52), CGPoint(x: w * 0.21, y: h * 0.56)),
        ]
        for (a, b) in whiskers {
            var p = Path()
            p.move(to: a)
            p.addLine(to: b)
            ctx.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }

    // MARK: - State 2: Swallowing Cat (startled eyes + rotating spiral void vortex)

    private func drawSwallowingCat(in ctx: inout GraphicsContext, size: CGSize, vortexAngle: Double) {
        let w = size.width
        let h = size.height

        // Tall black neck/body
        var body = Path()
        body.move(to: CGPoint(x: w * 0.52, y: h * 0.94))
        body.addCurve(
            to: CGPoint(x: w * 0.56, y: h * 0.48),
            control1: CGPoint(x: w * 0.52, y: h * 0.77),
            control2: CGPoint(x: w * 0.54, y: h * 0.62)
        )
        body.addLine(to: CGPoint(x: w * 0.96, y: h * 0.48))
        body.addCurve(
            to: CGPoint(x: w * 0.96, y: h * 0.94),
            control1: CGPoint(x: w * 0.98, y: h * 0.66),
            control2: CGPoint(x: w * 0.98, y: h * 0.80)
        )
        body.closeSubpath()
        ctx.fill(body, with: .color(.black))

        // Head
        let headRect = CGRect(x: w * 0.44, y: h * 0.18, width: w * 0.50, height: h * 0.36)
        ctx.fill(Path(ellipseIn: headRect), with: .color(.black))

        // Pointed ears
        var leftEar = Path()
        leftEar.move(to: CGPoint(x: w * 0.49, y: h * 0.28))
        leftEar.addLine(to: CGPoint(x: w * 0.49, y: h * 0.07))
        leftEar.addLine(to: CGPoint(x: w * 0.66, y: h * 0.21))
        leftEar.closeSubpath()
        ctx.fill(leftEar, with: .color(.black))

        var rightEar = Path()
        rightEar.move(to: CGPoint(x: w * 0.74, y: h * 0.21))
        rightEar.addLine(to: CGPoint(x: w * 0.89, y: h * 0.06))
        rightEar.addLine(to: CGPoint(x: w * 0.92, y: h * 0.29))
        rightEar.closeSubpath()
        ctx.fill(rightEar, with: .color(.black))

        // Startled wide white circular eyes
        let lEye = CGRect(x: w * 0.48, y: h * 0.28, width: w * 0.17, height: h * 0.125)
        let rEye = CGRect(x: w * 0.68, y: h * 0.28, width: w * 0.17, height: h * 0.125)
        ctx.fill(Path(ellipseIn: lEye), with: .color(.white))
        ctx.fill(Path(ellipseIn: rEye), with: .color(.white))

        // Small startled pupils looking toward the vortex
        let pSize = w * 0.055
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.515, y: h * 0.322, width: pSize, height: pSize)), with: .color(.black))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.715, y: h * 0.322, width: pSize, height: pSize)), with: .color(.black))

        // Right-side whiskers
        let rightWhiskers: [(CGPoint, CGPoint)] = [
            (CGPoint(x: w * 0.88, y: h * 0.38), CGPoint(x: w * 0.98, y: h * 0.35)),
            (CGPoint(x: w * 0.89, y: h * 0.42), CGPoint(x: w * 0.98, y: h * 0.42)),
        ]
        for (a, b) in rightWhiskers {
            var p = Path()
            p.move(to: a)
            p.addLine(to: b)
            ctx.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }

        // Rotating Spiral Void Vortex Mouth
        let center = CGPoint(x: w * 0.53, y: h * 0.55)
        let outerR = w * 0.24

        let outerCircle = CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)
        ctx.fill(Path(ellipseIn: outerCircle), with: .color(.white))
        ctx.stroke(Path(ellipseIn: outerCircle), with: .color(.black.opacity(0.28)), style: StrokeStyle(lineWidth: 1.5))

        var rotatedCtx = ctx
        rotatedCtx.translateBy(x: center.x, y: center.y)
        rotatedCtx.rotate(by: Angle(degrees: vortexAngle))

        for ring in 0..<4 {
            let frac = 1.0 - Double(ring) * 0.22
            let r = outerR * CGFloat(frac)
            var spiralArc = Path()
            spiralArc.addArc(
                center: .zero,
                radius: r,
                startAngle: .degrees(Double(ring) * 45),
                endAngle: .degrees(Double(ring) * 45 + 260),
                clockwise: false
            )
            rotatedCtx.stroke(
                spiralArc,
                with: .color(.black.opacity(0.35 + Double(ring) * 0.18)),
                style: StrokeStyle(lineWidth: max(1.8, 3.4 - CGFloat(ring) * 0.4), lineCap: .round)
            )
        }

        let coreR = outerR * 0.42
        rotatedCtx.fill(
            Path(ellipseIn: CGRect(x: -coreR, y: -coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(.black)
        )

        // Kinetic suction speed lines on the left side
        let speedLines: [(CGPoint, CGPoint)] = [
            (CGPoint(x: w * 0.08, y: h * 0.36), CGPoint(x: w * 0.25, y: h * 0.44)),
            (CGPoint(x: w * 0.04, y: h * 0.52), CGPoint(x: w * 0.21, y: h * 0.54)),
            (CGPoint(x: w * 0.09, y: h * 0.72), CGPoint(x: w * 0.26, y: h * 0.65)),
            (CGPoint(x: w * 0.22, y: h * 0.24), CGPoint(x: w * 0.34, y: h * 0.34)),
        ]
        for (a, b) in speedLines {
            var p = Path()
            p.move(to: a)
            p.addLine(to: b)
            ctx.stroke(p, with: .color(.black.opacity(0.75)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }

    // MARK: - State 3: Sitting Spitting Cat (pointed ears, curled tail, wide eyes, tiny 'o' mouth)

    private func drawSittingSpittingCat(in ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height

        // Curled upright tail on the right side
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.70, y: h * 0.86))
        tail.addCurve(
            to: CGPoint(x: w * 0.90, y: h * 0.60),
            control1: CGPoint(x: w * 0.86, y: h * 0.86),
            control2: CGPoint(x: w * 0.94, y: h * 0.74)
        )
        tail.addCurve(
            to: CGPoint(x: w * 0.82, y: h * 0.50),
            control1: CGPoint(x: w * 0.89, y: h * 0.52),
            control2: CGPoint(x: w * 0.84, y: h * 0.49)
        )
        ctx.stroke(tail, with: .color(.black), style: StrokeStyle(lineWidth: w * 0.065, lineCap: .round))

        // Sitting body silhouette
        var body = Path()
        body.move(to: CGPoint(x: w * 0.36, y: h * 0.90))
        body.addCurve(
            to: CGPoint(x: w * 0.40, y: h * 0.52),
            control1: CGPoint(x: w * 0.32, y: h * 0.76),
            control2: CGPoint(x: w * 0.35, y: h * 0.60)
        )
        body.addLine(to: CGPoint(x: w * 0.68, y: h * 0.52))
        body.addCurve(
            to: CGPoint(x: w * 0.76, y: h * 0.90),
            control1: CGPoint(x: w * 0.74, y: h * 0.64),
            control2: CGPoint(x: w * 0.78, y: h * 0.80)
        )
        body.closeSubpath()
        ctx.fill(body, with: .color(.black))

        // Cute front paws
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.34, y: h * 0.86, width: w * 0.14, height: h * 0.062)), with: .color(.black))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.48, y: h * 0.86, width: w * 0.14, height: h * 0.062)), with: .color(.black))

        // Head
        let headRect = CGRect(x: w * 0.28, y: h * 0.28, width: w * 0.46, height: h * 0.29)
        ctx.fill(Path(ellipseIn: headRect), with: .color(.black))

        // Pointed triangular ears
        var leftEar = Path()
        leftEar.move(to: CGPoint(x: w * 0.33, y: h * 0.34))
        leftEar.addLine(to: CGPoint(x: w * 0.35, y: h * 0.14))
        leftEar.addLine(to: CGPoint(x: w * 0.49, y: h * 0.30))
        leftEar.closeSubpath()
        ctx.fill(leftEar, with: .color(.black))

        var rightEar = Path()
        rightEar.move(to: CGPoint(x: w * 0.53, y: h * 0.30))
        rightEar.addLine(to: CGPoint(x: w * 0.66, y: h * 0.14))
        rightEar.addLine(to: CGPoint(x: w * 0.69, y: h * 0.34))
        rightEar.closeSubpath()
        ctx.fill(rightEar, with: .color(.black))

        // Wide innocent oval white eyes
        let lEye = CGRect(x: w * 0.33, y: h * 0.37, width: w * 0.13, height: h * 0.105)
        let rEye = CGRect(x: w * 0.51, y: h * 0.37, width: w * 0.13, height: h * 0.105)
        ctx.fill(Path(ellipseIn: lEye), with: .color(.white))
        ctx.fill(Path(ellipseIn: rEye), with: .color(.white))

        // Pupils looking toward the cards on the left
        let pW = w * 0.052
        let pH = h * 0.052
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.355, y: h * 0.398, width: pW, height: pH)), with: .color(.black))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.535, y: h * 0.398, width: pW, height: pH)), with: .color(.black))

        // Tiny round 'o' mouth
        let mouthRect = CGRect(x: w * 0.40, y: h * 0.49, width: w * 0.075, height: h * 0.052)
        ctx.fill(Path(ellipseIn: mouthRect), with: .color(.white))
        ctx.fill(Path(ellipseIn: mouthRect.insetBy(dx: 2.0, dy: 2.0)), with: .color(.black))

        // Little puff dots floating out from the 'o' mouth toward the cards
        let dots: [(CGFloat, CGFloat, CGFloat)] = [
            (0.24, 0.52, 2.6),
            (0.18, 0.49, 2.2),
            (0.14, 0.54, 1.9),
            (0.10, 0.51, 1.6),
        ]
        for (dx, dy, r) in dots {
            ctx.fill(
                Path(ellipseIn: CGRect(x: w * dx - r, y: h * dy - r, width: r * 2, height: r * 2)),
                with: .color(.black.opacity(0.65))
            )
        }
    }
}
