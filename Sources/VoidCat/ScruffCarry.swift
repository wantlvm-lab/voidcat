import SwiftUI

/// Side-profile full body held by the scruff. Canonical drawing faces left,
/// matching the right-edge docked cat; the view mirrors it on the left edge.
enum ScruffCarryLayout {
    static let canvasWidth: CGFloat = 520
    static let canvasHeight: CGFloat = 560
    static let panelWidth: CGFloat = 520
    static let panelHeight: CGFloat = 560
    /// Pinch point, centered horizontally so mirroring keeps it under the cursor.
    static let scruff = CGPoint(x: 260, y: 78)
}

enum ScruffCarryArtist {
    /// Same reference size the docked cat uses, so the reused head stays identical.
    private static let refW: CGFloat = 158
    private static let refH: CGFloat = 188

    static func draw(pose: VoidCatPose, in ctx: inout GraphicsContext, size: CGSize) {
        let orange = pose.catStyle == .orangeTabby
        let belly = CGFloat(min(max(pose.belly, 0), 1.35))
        let swing = CGFloat(pose.carrySwing)
        let sway = CGFloat(pose.tailSway)

        var g = ctx
        let scruff = ScruffCarryLayout.scruff
        let design = CGPoint(x: 210, y: 70)
        g.translateBy(x: scruff.x - design.x, y: scruff.y - design.y)
        g.translateBy(x: design.x, y: design.y)
        g.rotate(by: .degrees(Double(swing)))
        g.translateBy(x: -design.x, y: -design.y)

        // Head sits in front of (left of) the scruff, same proportions as the docked cat.
        let headCenter = CGPoint(x: design.x - 34, y: design.y + 58)
        let w = refW
        let h = refH

        drawTail(orange: orange, belly: belly, sway: sway, in: g)
        drawHindLegs(orange: orange, belly: belly, far: true, in: g)
        drawFrontLegs(orange: orange, belly: belly, far: true, in: g)
        drawBody(orange: orange, belly: belly, headCenter: headCenter, in: g)
        drawHindLegs(orange: orange, belly: belly, far: false, in: g)
        drawFrontLegs(orange: orange, belly: belly, far: false, in: g)

        var headPose = pose
        // Ears settle a little, without changing the original ear shape.
        headPose.earPerk = min(pose.earPerk, -0.35)
        VoidCatArtist.drawHead(
            pose: headPose,
            in: g,
            w: w,
            h: h,
            headCenter: headCenter,
            sit: 1
        )
        VoidCatArtist.drawMouthAndSuctionVFX(
            pose: pose,
            in: g,
            headCtx: g,
            w: w,
            h: h,
            headCenter: headCenter
        )
    }

    private static func limb(
        root: CGPoint,
        control: CGPoint,
        tip: CGPoint,
        exitT: CGFloat = 0.05
    ) -> VoidCatForeleg {
        var leg = VoidCatForeleg(
            root: root,
            control: control,
            tip: tip,
            w: refW * 1.28,
            h: refH * 1.22,
            effort: 0,
            reach: 1
        )
        leg.exitT = exitT
        return leg
    }

    private static func paintLeg(_ leg: VoidCatForeleg, orange: Bool, far: Bool, in ctx: GraphicsContext) {
        if orange {
            let outer = StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
            ctx.stroke(leg.shape, with: .color(OrangeTabby.ink), style: outer)
            ctx.stroke(leg.paw, with: .color(OrangeTabby.ink), style: outer)
            VoidCatArtist.drawOrangeArm(in: ctx, arm: leg)
            if far {
                ctx.fill(leg.shape, with: .color(OrangeTabby.stripe.opacity(0.18)))
                ctx.fill(leg.paw, with: .color(OrangeTabby.stripe.opacity(0.10)))
            }
        } else {
            ctx.fill(leg.shape, with: .color(.black))
            ctx.fill(leg.paw, with: .color(.black))
            VoidCatArtist.drawClassicPawDetails(in: ctx, arm: leg)
        }
    }

    private static func drawFrontLegs(orange: Bool, belly: CGFloat, far: Bool, in ctx: GraphicsContext) {
        let leg: VoidCatForeleg
        if far {
            // Far front leg stays tucked just behind the near paw, shorter and slightly bent.
            leg = limb(
                root: CGPoint(x: 162, y: 186),
                control: CGPoint(x: 150, y: 214),
                tip: CGPoint(x: 146, y: 246)
            )
        } else {
            // Near front paw drops from the chest, softly bent forward, still the original chubby paw.
            leg = limb(
                root: CGPoint(x: 150, y: 182),
                control: CGPoint(x: 128, y: 214),
                tip: CGPoint(x: 122, y: 252)
            )
        }
        paintLeg(leg, orange: orange, far: far, in: ctx)
    }

    private static func drawHindLegs(orange: Bool, belly: CGFloat, far: Bool, in ctx: GraphicsContext) {
        let drop = belly * 10
        let leg: VoidCatForeleg
        if far {
            // Far hind leg hangs a little behind, shorter, with a soft backward bend.
            leg = limb(
                root: CGPoint(x: 294, y: 326 + drop * 0.35),
                control: CGPoint(x: 312, y: 350 + drop),
                tip: CGPoint(x: 302, y: 376 + drop)
            )
        } else {
            // Near hind leg drops under the rump, slightly forward, softly bent.
            leg = limb(
                root: CGPoint(x: 270, y: 338 + drop * 0.35),
                control: CGPoint(x: 254, y: 364 + drop),
                tip: CGPoint(x: 262, y: 392 + drop)
            )
        }
        paintLeg(leg, orange: orange, far: far, in: ctx)
    }

    private static func bodyPath(belly: CGFloat, headCenter: CGPoint) -> Path {
        let bulge = belly * 28
        let drop = belly * 22
        let scruff = CGPoint(x: 210, y: 70)

        let throat = CGPoint(x: headCenter.x - 6, y: headCenter.y + 18)
        let chest = CGPoint(x: headCenter.x - 22, y: headCenter.y + 70)
        let bellyFront = CGPoint(x: headCenter.x - 16 - bulge * 0.55, y: 286 + drop * 0.3)
        let bellyBottom = CGPoint(x: 206 - bulge * 0.2, y: 352 + drop)
        let rumpBottom = CGPoint(x: 286, y: 348 + drop * 0.7)
        let rumpBack = CGPoint(x: 318, y: 300 + drop * 0.25)
        let backMid = CGPoint(x: 292, y: 188)

        var body = Path()
        body.move(to: throat)
        body.addCurve(
            to: bellyFront,
            control1: chest,
            control2: CGPoint(x: chest.x - 4, y: 246)
        )
        body.addCurve(
            to: bellyBottom,
            control1: CGPoint(x: bellyFront.x - 2, y: 334 + drop),
            control2: CGPoint(x: 168, y: 356 + drop)
        )
        body.addCurve(
            to: rumpBack,
            control1: CGPoint(x: 250, y: 360 + drop),
            control2: CGPoint(x: rumpBottom.x + 28, y: 332 + drop * 0.4)
        )
        body.addCurve(
            to: backMid,
            control1: CGPoint(x: rumpBack.x + 2, y: 250),
            control2: CGPoint(x: backMid.x + 16, y: 214)
        )
        // Rounded lift into the scruff, tucked behind the head so there is no gap or spike.
        body.addCurve(
            to: CGPoint(x: scruff.x + 2, y: scruff.y + 4),
            control1: CGPoint(x: 274, y: 132),
            control2: CGPoint(x: scruff.x + 34, y: scruff.y + 18)
        )
        body.addCurve(
            to: CGPoint(x: headCenter.x + 18, y: headCenter.y - 8),
            control1: CGPoint(x: scruff.x - 18, y: scruff.y + 2),
            control2: CGPoint(x: headCenter.x + 36, y: headCenter.y - 28)
        )
        body.addCurve(
            to: throat,
            control1: CGPoint(x: headCenter.x + 8, y: headCenter.y + 6),
            control2: CGPoint(x: headCenter.x + 2, y: headCenter.y + 14)
        )
        body.closeSubpath()
        return body
    }

    private static func drawBody(orange: Bool, belly: CGFloat, headCenter: CGPoint, in ctx: GraphicsContext) {
        let body = bodyPath(belly: belly, headCenter: headCenter)
        if !orange {
            ctx.fill(body, with: .color(.black))
            return
        }

        ctx.stroke(body, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        ctx.fill(body, with: .color(OrangeTabby.fur))

        var clipped = ctx
        clipped.clip(to: body)
        let bulge = belly * 28
        let drop = belly * 22

        let cream = Path(ellipseIn: CGRect(
            x: headCenter.x - 30 - bulge * 0.35,
            y: headCenter.y + 26,
            width: 58 + bulge * 0.8,
            height: 176 + drop
        ))
        clipped.fill(cream, with: .color(OrangeTabby.cream))

        let stripes: [(CGFloat, CGFloat, CGFloat)] = [
            (246, 132, 26),
            (266, 156, 32),
            (282, 184, 34),
            (292, 214, 30),
            (294, 244, 26),
            (258, 220, 24),
            (274, 252, 26),
            (246, 258, 22)
        ]
        for (x, y, len) in stripes {
            var mark = Path()
            mark.move(to: CGPoint(x: x, y: y))
            mark.addQuadCurve(
                to: CGPoint(x: x - 8, y: y + len),
                control: CGPoint(x: x - 10, y: y + len * 0.45)
            )
            clipped.stroke(mark, with: .color(OrangeTabby.stripe), style: StrokeStyle(lineWidth: 5.0, lineCap: .round))
        }
    }

    private static func drawTail(orange: Bool, belly: CGFloat, sway: CGFloat, in ctx: GraphicsContext) {
        let drop = belly * 12
        let root = CGPoint(x: 304, y: 318 + drop * 0.4)
        let c1 = CGPoint(x: 352, y: 346 + drop)
        let c2 = CGPoint(x: 368 + sway * 0.08, y: 404 + drop)
        let tip = CGPoint(x: 338 + sway * 0.12, y: 442 + drop)
        var path = Path()
        path.move(to: root)
        path.addCurve(to: tip, control1: c1, control2: c2)

        let width: CGFloat = 13.5
        let round = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        if orange {
            ctx.stroke(path, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: width + 4, lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: .color(OrangeTabby.fur), style: round)
            var clipped = ctx
            clipped.clip(to: path.strokedPath(round))
            for t in [CGFloat(0.36), 0.54, 0.72] {
                let pt = cubic(root, c1, c2, tip, t)
                let ahead = cubic(root, c1, c2, tip, min(1, t + 0.03))
                let behind = cubic(root, c1, c2, tip, max(0, t - 0.03))
                var tx = ahead.x - behind.x
                var ty = ahead.y - behind.y
                let len = max(0.001, hypot(tx, ty))
                tx /= len
                ty /= len
                let reach = width * 0.75
                var band = Path()
                band.move(to: CGPoint(x: pt.x - ty * reach, y: pt.y + tx * reach))
                band.addLine(to: CGPoint(x: pt.x + ty * reach, y: pt.y - tx * reach))
                clipped.stroke(band, with: .color(OrangeTabby.stripe), style: StrokeStyle(lineWidth: 3.2, lineCap: .butt))
            }
            let tipStart: CGFloat = 0.86
            let tipRoot = cubic(root, c1, c2, tip, tipStart)
            var tipPath = Path()
            tipPath.move(to: tipRoot)
            tipPath.addCurve(to: tip, control1: cubic(root, c1, c2, tip, 0.93), control2: tip)
            clipped.stroke(tipPath, with: .color(OrangeTabby.cream), style: round)
        } else {
            ctx.stroke(path, with: .color(.black), style: round)
        }
    }

    private static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x,
            y: u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y
        )
    }
}
