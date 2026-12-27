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

/// Shared tapered foreleg for both cat styles, emerging from the front of the chest below the chin.
struct VoidCatForeleg {
    var root: CGPoint
    var control: CGPoint
    var tip: CGPoint
    var w: CGFloat
    var h: CGFloat
    var effort: CGFloat
    var reach: CGFloat
    var exitT: CGFloat = 0.35

    func center(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * root.x + 2 * u * t * control.x + t * t * tip.x,
            y: u * u * root.y + 2 * u * t * control.y + t * t * tip.y
        )
    }

    func normal(_ t: CGFloat) -> CGPoint {
        let dx = 2 * (1 - t) * (control.x - root.x) + 2 * t * (tip.x - control.x)
        let dy = 2 * (1 - t) * (control.y - root.y) + 2 * t * (tip.y - control.y)
        let len = max(0.001, hypot(dx, dy))
        return CGPoint(x: -dy / len, y: dx / len)
    }

    func halfWidth(_ t: CGFloat) -> CGFloat {
        // Broad at the visible shoulder, gently tapering toward a rounded wrist.
        let v = max(0, (t - exitT) / max(0.001, 1 - exitT))
        let flare = pow(max(0, 1 - v / 0.55), 2)
        return w * (0.049 - 0.011 * v + 0.014 * flare)
    }

    func edge(_ t: CGFloat, side: CGFloat) -> CGPoint {
        let c = center(t)
        let n = normal(t)
        let half = halfWidth(t)
        return CGPoint(x: c.x + side * n.x * half, y: c.y + side * n.y * half)
    }

    var shape: Path {
        var upper: [CGPoint] = []
        var lower: [CGPoint] = []
        for i in 0...40 {
            let t = CGFloat(i) / 40
            let c = center(t)
            let n = normal(t)
            let half = halfWidth(t)
            upper.append(CGPoint(x: c.x + n.x * half, y: c.y + n.y * half))
            lower.append(CGPoint(x: c.x - n.x * half, y: c.y - n.y * half))
        }
        var p = Path()
        p.move(to: upper[0])
        for q in upper.dropFirst() { p.addLine(to: q) }
        for q in lower.reversed() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    var paw: Path {
        let scale = 0.72 + 0.28 * min(1, reach * 1.6)
        let pawW = w * 0.116 * scale
        let pawH = h * 0.080 * scale
        return Path(ellipseIn: CGRect(
            x: tip.x - pawW * 0.56,
            y: tip.y - pawH * 0.50,
            width: pawW,
            height: pawH
        ))
    }
}

extension VoidCatArtist {
    private static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u
        let b = 3 * u * u * t
        let c = 3 * u * t * t
        let d = t * t * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }

    /// Tapered brush-like tabby marking from a wide root to a pointed tip.
    private static func tabbyMark(from root: CGPoint, to tip: CGPoint, width: CGFloat, bend: CGFloat = 0) -> Path {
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

    static func drawOrangeBody(
        in ctx: GraphicsContext,
        body: Path,
        w: CGFloat,
        h: CGFloat,
        belly: CGFloat,
        throatTop: CGPoint,
        chestCtrl1: CGPoint,
        chestCtrl2: CGPoint,
        bellyEdgeBottom: CGPoint,
        backEdgeTop: CGPoint,
        backCtrl1: CGPoint,
        backCtrl2: CGPoint,
        napeTop: CGPoint,
        headCenter: CGPoint,
        arm: VoidCatForeleg? = nil
    ) {
        var outline = Path()
        outline.move(to: throatTop)
        outline.addCurve(to: bellyEdgeBottom, control1: chestCtrl1, control2: chestCtrl2)
        outline.move(to: backEdgeTop)
        outline.addCurve(to: napeTop, control1: backCtrl2, control2: backCtrl1)

        if let arm = arm {
            // Draw the foreleg behind the torso so its root stays hidden inside the chest.
            let outer = StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
            ctx.stroke(arm.shape, with: .color(OrangeTabby.ink), style: outer)
            ctx.stroke(arm.paw, with: .color(OrangeTabby.ink), style: outer)
            drawOrangeArm(in: ctx, arm: arm)
        }

        ctx.fill(body, with: .color(OrangeTabby.fur))

        var clipped = ctx
        clipped.clip(to: body)
        func front(_ t: CGFloat) -> CGPoint {
            cubic(throatTop, chestCtrl1, chestCtrl2, bellyEdgeBottom, t)
        }
        func back(_ t: CGFloat) -> CGPoint {
            // t = 0 at the nape, t = 1 at the screen edge
            cubic(napeTop, backCtrl1, backCtrl2, backEdgeTop, t)
        }

        // Rounded cream belly, anchored to the front contour and growing with fullness.
        let fullness = min(belly, 1.35)
        var left = front(0.30)
        for i in 0...60 {
            let q = front(CGFloat(i) / 60.0 * 0.85)
            if q.x < left.x { left = q }
        }
        let topY = headCenter.y + h * 0.075
        let bottomY = min(h * 0.965, bellyEdgeBottom.y - h * 0.012)
        let bellyWidth = w * (0.205 + 0.235 * fullness)
        let bellyHeight = max(h * 0.20, bottomY - topY)

        // Chest bib connects the chin to the round belly.
        var bib = Path()
        bib.move(to: CGPoint(x: headCenter.x - w * 0.16, y: topY - h * 0.02))
        bib.addLine(to: CGPoint(x: headCenter.x + w * 0.075, y: topY - h * 0.02))
        bib.addQuadCurve(
            to: CGPoint(x: left.x + bellyWidth * 0.70, y: topY + bellyHeight * 0.48),
            control: CGPoint(x: headCenter.x + w * 0.08, y: topY + bellyHeight * 0.25)
        )
        bib.addLine(to: CGPoint(x: left.x - w * 0.08, y: topY + bellyHeight * 0.48))
        bib.closeSubpath()

        let roundBelly = Path(ellipseIn: CGRect(
            x: left.x - bellyWidth * 0.16,
            y: topY + bellyHeight * 0.10,
            width: bellyWidth * 1.16,
            height: bellyHeight * 0.90
        ))

        // Tabby stripes anchored to the head and spread across the whole body.
        // The body clip keeps every stripe inside the silhouette in every pose.
        let backOffsets: [CGFloat] = [0.02, 0.15, 0.28, 0.41, 0.54, 0.67]
        for (i, offset) in backOffsets.enumerated() {
            let x = headCenter.x + w * offset
            let rootY = min(back(0).y, back(1).y) - 5
            let length = h * (i % 2 == 0 ? 0.145 : 0.185) * (1 + 0.15 * fullness)
            let mark = tabbyMark(
                from: CGPoint(x: x + w * 0.012, y: rootY),
                to: CGPoint(x: x - w * 0.025, y: rootY + length),
                width: w * 0.047,
                bend: -w * 0.014
            )
            clipped.fill(mark, with: .color(OrangeTabby.stripe))
        }

        // Flank stripes: staggered markings below the back, visible when the cat peeks out.
        let flank: [(CGFloat, CGFloat, CGFloat)] = [
            (0.20, 0.43, 0.17),
            (0.43, 0.50, 0.20),
            (0.66, 0.43, 0.18),
            (0.30, 0.76, 0.18),
            (0.53, 0.79, 0.20),
            (0.75, 0.73, 0.17)
        ]
        for (ox, oy, length) in flank {
            let x = headCenter.x + w * ox
            let y = topY + bellyHeight * oy
            let mark = tabbyMark(
                from: CGPoint(x: x + w * length * 0.5, y: y - h * 0.025),
                to: CGPoint(x: x - w * length * 0.5, y: y + h * 0.020),
                width: h * 0.036,
                bend: h * 0.008
            )
            clipped.fill(mark, with: .color(OrangeTabby.stripe))
        }

        clipped.fill(bib, with: .color(OrangeTabby.cream))
        clipped.fill(roundBelly, with: .color(OrangeTabby.cream))

        // Outline only the visible front and back; the closing edge is off-screen.
        var outlineCtx = ctx
        if let arm = arm {
            // Keep the chest contour open across the foreleg, without changing outline weight.
            outlineCtx.clip(to: arm.shape, options: .inverse)
            outlineCtx.clip(to: arm.paw, options: .inverse)
        }
        outlineCtx.stroke(outline, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
    }

    static func drawOrangeArm(in ctx: GraphicsContext, arm: VoidCatForeleg) {
        let shape = arm.shape
        let paw = arm.paw
        let w = arm.w

        // The torso is filled afterwards, hiding the root inside the chest.
        ctx.fill(shape, with: .color(OrangeTabby.fur))

        // Two tapered tabby marks on the visible forearm, distributed between chest and wrist.
        var armClip = ctx
        armClip.clip(to: shape)
        let visible = max(0, 1 - arm.exitT)
        for (fraction, length) in [(CGFloat(0.30), CGFloat(0.78)), (CGFloat(0.60), CGFloat(0.62))] {
            let t = arm.exitT + visible * fraction
            let c = arm.center(t)
            let n = arm.normal(t)
            let half = arm.halfWidth(t)
            // normal points upward for the canonical leftward arm.
            let root = CGPoint(x: c.x + n.x * (half + 1), y: c.y + n.y * (half + 1))
            let end = CGPoint(
                x: c.x + n.x * half * (1 - 2 * length) - 1.5,
                y: c.y + n.y * half * (1 - 2 * length)
            )
            armClip.fill(tabbyMark(from: root, to: end, width: w * 0.027, bend: -0.6), with: .color(OrangeTabby.stripe))
        }

        // Cream mitten paw.
        ctx.fill(paw, with: .color(OrangeTabby.cream))

        let b = paw.boundingRect
        let pc = CGPoint(x: b.midX - b.width * 0.02, y: b.midY + b.height * 0.10)
        if arm.effort > 0.18 {
            // Reaching paw turns its palm outward, showing pink toe beans.
            let main = CGRect(x: pc.x - b.width * 0.17, y: pc.y - b.height * 0.10, width: b.width * 0.36, height: b.height * 0.36)
            ctx.fill(Path(ellipseIn: main), with: .color(OrangeTabby.nose.opacity(0.88)))
            for (ox, oy) in [(CGFloat(-0.29), CGFloat(-0.20)), (CGFloat(-0.02), CGFloat(-0.34)), (CGFloat(0.26), CGFloat(-0.20))] {
                let r = b.width * 0.075
                let dot = CGRect(x: b.midX + ox * b.width - r, y: b.midY + oy * b.height - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: dot), with: .color(OrangeTabby.nose.opacity(0.88)))
            }
        } else {
            var toes = Path()
            for oy in [CGFloat(-0.16), CGFloat(0.16)] {
                toes.move(to: CGPoint(x: b.minX + b.width * 0.08, y: b.midY + b.height * oy))
                toes.addLine(to: CGPoint(x: b.minX + b.width * 0.30, y: b.midY + b.height * oy * 0.8))
            }
            ctx.stroke(toes, with: .color(OrangeTabby.ink.opacity(0.72)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
        }
    }

    static func drawOrangeHead(
        in ctx: GraphicsContext,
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
