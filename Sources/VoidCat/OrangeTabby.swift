import SwiftUI
import VoidCatCore

/// Warm, hand-drawn storybook palette for the orange tabby skin.
enum OrangeTabby {
    static let fur = Color(red: 0.955, green: 0.690, blue: 0.405)
    static let furLight = Color(red: 0.985, green: 0.765, blue: 0.490)
    static let stripe = Color(red: 0.735, green: 0.405, blue: 0.190)
    static let ink = Color(red: 0.345, green: 0.205, blue: 0.135)
    static let cream = Color(red: 1.000, green: 0.955, blue: 0.855)
    static let pink = Color(red: 0.955, green: 0.665, blue: 0.625)
    static let nose = Color(red: 0.875, green: 0.475, blue: 0.455)
}

extension VoidCatArtist {
    /// Tapered brush-like tabby marking from a wide root to a pointed tip.
    static func tabbyMark(from root: CGPoint, to tip: CGPoint, width: CGFloat, bend: CGFloat = 0) -> Path {
        let dx = tip.x - root.x
        let dy = tip.y - root.y
        let len = max(0.001, hypot(dx, dy))
        let nx = -dy / len
        let ny = dx / len
        let mid = CGPoint(x: (root.x + tip.x) / 2 + nx * bend, y: (root.y + tip.y) / 2 + ny * bend)
        var p = Path()
        p.move(to: CGPoint(x: root.x + nx * width / 2, y: root.y + ny * width / 2))
        p.addQuadCurve(to: tip, control: CGPoint(x: mid.x + nx * width * 0.30, y: mid.y + ny * width * 0.30))
        p.addQuadCurve(
            to: CGPoint(x: root.x - nx * width / 2, y: root.y - ny * width / 2),
            control: CGPoint(x: mid.x - nx * width * 0.30, y: mid.y - ny * width * 0.30)
        )
        p.closeSubpath()
        return p
    }

    static func drawOrangeHead(
        in ctx: VoidCatCanvasContext,
        skull: Path,
        leftEar: Path,
        rightEar: Path,
        lTip: CGPoint,
        rTip: CGPoint,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint,
        jawDrop: CGFloat
    ) {
        let cx = headCenter.x
        let cy = headCenter.y
        let rx = w * 0.245
        let ry = h * 0.135

        // Stroke all parts first, then fill: the inner half disappears and the ears join the head seamlessly.
        let outer = StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
        for part in [leftEar, rightEar, skull] {
            ctx.stroke(part, with: .color(OrangeTabby.ink), style: outer)
        }
        for part in [leftEar, rightEar, skull] {
            ctx.fill(part, with: .color(OrangeTabby.fur))
        }

        func innerEar(_ points: [CGPoint]) -> Path {
            let center = CGPoint(
                x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                y: points.map(\.y).reduce(0, +) / CGFloat(points.count)
            )
            let inset = points.map { p in
                CGPoint(x: center.x + (p.x - center.x) * 0.58, y: center.y + (p.y - center.y) * 0.62)
            }
            var p = Path()
            p.move(to: inset[0])
            p.addQuadCurve(to: inset[1], control: CGPoint(x: (inset[0].x + inset[1].x) / 2, y: (inset[0].y + inset[1].y) / 2))
            p.addLine(to: inset[2])
            p.closeSubpath()
            return p
        }

        let leftInner = innerEar([
            CGPoint(x: cx - rx * 0.86, y: cy - ry * 0.30),
            CGPoint(x: lTip.x + w * 0.022, y: lTip.y + h * 0.012),
            CGPoint(x: cx - rx * 0.14, y: cy - ry * 0.86)
        ])
        let rightInner = innerEar([
            CGPoint(x: cx + rx * 0.14, y: cy - ry * 0.86),
            CGPoint(x: rTip.x - w * 0.022, y: rTip.y + h * 0.012),
            CGPoint(x: cx + rx * 0.86, y: cy - ry * 0.30)
        ])
        for ear in [leftInner, rightInner] {
            ctx.fill(ear, with: .color(OrangeTabby.pink))
            ctx.stroke(ear, with: .color(OrangeTabby.pink), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }

        var face = ctx
        face.clip(to: skull)

        // Classic forehead "M", drawn as three tapered markings.
        let forehead: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-0.36, -0.98, -0.25, -0.48),
            (0.00, -1.04, -0.02, -0.40),
            (0.36, -0.98, 0.23, -0.48)
        ]
        for (x0, y0, x1, y1) in forehead {
            let mark = tabbyMark(
                from: CGPoint(x: cx + rx * x0, y: cy + ry * y0),
                to: CGPoint(x: cx + rx * x1, y: cy + ry * y1),
                width: rx * 0.17
            )
            face.fill(mark, with: .color(OrangeTabby.stripe))
        }

        // Cheek stripes.
        for side in [CGFloat(-1), CGFloat(1)] {
            for (y, length) in [(CGFloat(0.02), CGFloat(0.30)), (CGFloat(0.34), CGFloat(0.25))] {
                let mark = tabbyMark(
                    from: CGPoint(x: cx + side * rx * 1.06, y: cy + ry * (y - 0.04)),
                    to: CGPoint(x: cx + side * rx * (1.0 - length), y: cy + ry * (y + 0.06)),
                    width: ry * 0.17
                )
                face.fill(mark, with: .color(OrangeTabby.stripe))
            }
        }

        // Soft blush.
        for side in [CGFloat(-1), CGFloat(1)] {
            let blush = CGRect(
                x: cx + side * rx * 0.66 - rx * 0.16,
                y: cy + ry * 0.43,
                width: rx * 0.32,
                height: ry * 0.22
            )
            face.fill(Path(ellipseIn: blush), with: .color(OrangeTabby.pink.opacity(0.55)))
        }

        // Cream muzzle: two overlapping lobes plus a chin that follows the jaw.
        let mx = cx - w * 0.015
        let muzzleY = cy + h * 0.066
        var muzzle = Path()
        muzzle.addEllipse(in: CGRect(x: mx - w * 0.105, y: muzzleY - h * 0.030, width: w * 0.112, height: h * 0.072))
        muzzle.addEllipse(in: CGRect(x: mx - w * 0.007, y: muzzleY - h * 0.030, width: w * 0.108, height: h * 0.072))
        muzzle.addEllipse(in: CGRect(x: mx - w * 0.085, y: muzzleY - h * 0.005, width: w * 0.170, height: h * 0.075 + jawDrop))
        face.fill(muzzle, with: .color(OrangeTabby.cream))

        // Small pink nose.
        let nx = mx
        let ny = cy + h * 0.039
        var nose = Path()
        nose.move(to: CGPoint(x: nx - w * 0.019, y: ny - h * 0.006))
        nose.addQuadCurve(to: CGPoint(x: nx + w * 0.019, y: ny - h * 0.006), control: CGPoint(x: nx, y: ny - h * 0.013))
        nose.addQuadCurve(to: CGPoint(x: nx, y: ny + h * 0.010), control: CGPoint(x: nx + w * 0.014, y: ny + h * 0.003))
        nose.addQuadCurve(to: CGPoint(x: nx - w * 0.019, y: ny - h * 0.006), control: CGPoint(x: nx - w * 0.014, y: ny + h * 0.003))
        nose.closeSubpath()
        face.fill(nose, with: .color(OrangeTabby.nose))

    }
}

/// Static miniature of either cat, rendered by the same artist as the live desktop cat.
struct VoidCatStylePreview: View {
    let style: VoidCatStyle
    var size: CGSize = CGSize(width: 76, height: 58)

    var body: some View {
        Canvas { context, canvasSize in
            let source = CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
            var pose = VoidCatPose()
            pose.emerge = 1
            pose.eyeWide = 0.85
            pose.pawReach = 0.65
            pose.belly = 0.25
            pose.pupilX = -0.3
            pose.catStyle = style
            // Crop to the visible cat, which occupies the right-hand portion of the slot.
            let crop = CGRect(x: 48, y: 8, width: 148, height: 164)
            let scale = min(canvasSize.width / crop.width, canvasSize.height / crop.height)
            context.translateBy(
                x: (canvasSize.width - crop.width * scale) / 2 - crop.minX * scale,
                y: (canvasSize.height - crop.height * scale) / 2 - crop.minY * scale
            )
            context.scaleBy(x: scale, y: scale)
            context.clip(to: Path(CGRect(origin: .zero, size: source)))
            VoidCatArtist.draw(pose: pose, in: &context, size: source)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
