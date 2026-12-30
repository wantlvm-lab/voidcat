import SwiftUI
import VoidCatCore

/// Unified full-body drag & carry layout.
/// `scruff.x` sits at exact horizontal center (`210`) so mirroring for left-edge docking
/// keeps the pinch point directly under the user's cursor on both sides.
enum VoidCatCarryLayout {
    static let canvasWidth: CGFloat = 420
    static let canvasHeight: CGFloat = 420
    static let panelWidth: CGFloat = 420
    static let panelHeight: CGFloat = 420
    static let scruff = CGPoint(x: 210, y: 108)
}

/// A single articulated 4-joint cartoon cat limb (shoulder/hip → elbow/knee → wrist/ankle → paw tip)
/// built via Forward Kinematics from fixed bone lengths + joint angles, rendered as ONE continuous
/// organic silhouette (no bolted-on oval paw ball, no wrist collar seam).
struct VoidCatLimb {
    var p0: CGPoint  // shoulder / hip socket (inside torso)
    var p1: CGPoint  // elbow / knee
    var p2: CGPoint  // wrist / ankle
    var p3: CGPoint  // paw tip center

    var rootHalfWidth: CGFloat
    var midHalfWidth: CGFloat
    var ankleHalfWidth: CGFloat
    var pawHalfWidth: CGFloat
    /// Soft rounded mitten cap projection along the tip tangent (relative to pawHalfWidth).
    var pawTipStretch: CGFloat = 1.06

    /// Where the continuous open-root ink outline starts on each side (0 = root, 1 = paw tip).
    /// Coordinate rule: normal(t) = (-tg.y, tg.x).
    /// - Downward limb (tg ≈ (0, +1)): `left` is FRONT (-x), `right` is BACK (+x).
    /// - Leftward limb (tg ≈ (-1, 0)): `left` is TOP (-y), `right` is BOTTOM (+y).
    var leftStrokeStartT: CGFloat = 0.18
    var rightStrokeStartT: CGFloat = 0.38

    /// 0 = resting toe ticks, 1 = open palm showing pink toe beans (when reaching hard).
    var effort: CGFloat = 0
    /// 0..1 visibility of black-cat interior toe details.
    var detailVisibility: CGFloat = 1
    /// 0..1 subtle off-white contour hint on pure-black near limbs overlapping the black torso.
    var blackInteriorRim: CGFloat = 0
    /// 0..1 overall limb visibility.
    var visibility: CGFloat = 1
    var isFar: Bool = false
    /// Where along t (0..1) the orange tabby cream sock begins.
    var sockStartT: CGFloat = 0.72
    /// Subtle tabby stripes on the limb.
    var stripeCount: Int = 2

    /// Pure Forward Kinematics constructor: exact bone lengths stay invariant across every pose!
    static func fromFK(
        socket: CGPoint,
        lengths: (CGFloat, CGFloat, CGFloat),
        angles: (CGFloat, CGFloat, CGFloat),
        rootHalfWidth: CGFloat,
        midHalfWidth: CGFloat,
        ankleHalfWidth: CGFloat,
        pawHalfWidth: CGFloat,
        pawTipStretch: CGFloat = 1.06,
        leftStrokeStartT: CGFloat = 0.18,
        rightStrokeStartT: CGFloat = 0.38,
        effort: CGFloat = 0,
        detailVisibility: CGFloat = 1,
        blackInteriorRim: CGFloat = 0,
        visibility: CGFloat = 1,
        isFar: Bool = false,
        sockStartT: CGFloat = 0.72,
        stripeCount: Int = 2
    ) -> VoidCatLimb {
        let p0 = socket
        let p1 = CGPoint(x: p0.x + cos(angles.0) * lengths.0, y: p0.y + sin(angles.0) * lengths.0)
        let p2 = CGPoint(x: p1.x + cos(angles.1) * lengths.1, y: p1.y + sin(angles.1) * lengths.1)
        let p3 = CGPoint(x: p2.x + cos(angles.2) * lengths.2, y: p2.y + sin(angles.2) * lengths.2)
        return VoidCatLimb(
            p0: p0, p1: p1, p2: p2, p3: p3,
            rootHalfWidth: rootHalfWidth,
            midHalfWidth: midHalfWidth,
            ankleHalfWidth: ankleHalfWidth,
            pawHalfWidth: pawHalfWidth,
            pawTipStretch: pawTipStretch,
            leftStrokeStartT: leftStrokeStartT,
            rightStrokeStartT: rightStrokeStartT,
            effort: effort,
            detailVisibility: detailVisibility,
            blackInteriorRim: blackInteriorRim,
            visibility: visibility,
            isFar: isFar,
            sockStartT: sockStartT,
            stripeCount: stripeCount
        )
    }

    func center(_ t: CGFloat) -> CGPoint {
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

    func tangent(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let dx = 3 * u * u * (p1.x - p0.x) + 6 * u * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x)
        let dy = 3 * u * u * (p1.y - p0.y) + 6 * u * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y)
        let len = max(0.001, hypot(dx, dy))
        return CGPoint(x: dx / len, y: dy / len)
    }

    func normal(_ t: CGFloat) -> CGPoint {
        let tg = tangent(t)
        return CGPoint(x: -tg.y, y: tg.x)
    }

    func halfWidth(_ t: CGFloat) -> CGFloat {
        if t < 0.45 {
            let k = smoothstep(0, 0.45, t)
            return lerp(rootHalfWidth, midHalfWidth, k)
        } else if t < 0.80 {
            let k = smoothstep(0.45, 0.80, t)
            return lerp(midHalfWidth, ankleHalfWidth, k)
        } else {
            let k = smoothstep(0.80, 1.0, t)
            return lerp(ankleHalfWidth, pawHalfWidth, k)
        }
    }

    var tipTangent: CGPoint { tangent(0.995) }
    var tipAngle: CGFloat {
        let tg = tipTangent
        return atan2(tg.y, tg.x)
    }

    fileprivate struct SampledLimb {
        let left: [CGPoint]
        let cap: [CGPoint]
        let right: [CGPoint]
        let steps: Int

        var silhouettePath: CGPath {
            let p = CGMutablePath()
            p.move(to: left[0])
            for i in 1..<left.count { p.addLine(to: left[i]) }
            for q in cap { p.addLine(to: q) }
            for i in stride(from: right.count - 1, through: 0, by: -1) { p.addLine(to: right[i]) }
            p.closeSubpath()
            return p
        }

        func openContourPath(leftStart: CGFloat, rightStart: CGFloat) -> CGPath {
            let lIdx = min(steps - 1, max(0, Int((leftStart * CGFloat(steps)).rounded())))
            let rIdx = min(steps - 1, max(0, Int((rightStart * CGFloat(steps)).rounded())))
            let p = CGMutablePath()
            p.move(to: left[lIdx])
            for i in (lIdx + 1)...steps { p.addLine(to: left[i]) }
            for q in cap { p.addLine(to: q) }
            for i in stride(from: steps, through: rIdx, by: -1) { p.addLine(to: right[i]) }
            return p
        }
    }

    fileprivate func sampled(steps: Int = 18) -> SampledLimb {
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        left.reserveCapacity(steps + 1)
        right.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let c = center(t)
            let n = normal(t)
            let hw = halfWidth(t)
            left.append(CGPoint(x: c.x + n.x * hw, y: c.y + n.y * hw))
            right.append(CGPoint(x: c.x - n.x * hw, y: c.y - n.y * hw))
        }

        let tip = p3
        let tg = tipTangent
        let n = CGPoint(x: -tg.y, y: tg.x)
        let r = halfWidth(1)
        let capSteps = 14
        var cap: [CGPoint] = []
        cap.reserveCapacity(capSteps - 1)
        for j in 1..<capSteps {
            let phi = CGFloat(j) / CGFloat(capSteps) * .pi
            let along = sin(phi) * r * pawTipStretch
            let across = cos(phi) * r
            cap.append(CGPoint(
                x: tip.x + tg.x * along + n.x * across,
                y: tip.y + tg.y * along + n.y * across
            ))
        }
        return SampledLimb(left: left, cap: cap, right: right, steps: steps)
    }

    var silhouettePath: CGPath {
        sampled().silhouettePath
    }

    func openContourPath(leftStart: CGFloat? = nil, rightStart: CGFloat? = nil) -> CGPath {
        sampled().openContourPath(leftStart: leftStart ?? leftStrokeStartT, rightStart: rightStart ?? rightStrokeStartT)
    }

    var sockPath: CGPath {
        let c0 = center(sockStartT)
        let n0 = normal(sockStartT)
        let tg0 = tangent(sockStartT)
        let hw0 = halfWidth(sockStartT) * 1.45

        let tip = p3
        let tg = tipTangent
        let n = CGPoint(x: -tg.y, y: tg.x)
        let farTip = CGPoint(
            x: tip.x + tg.x * (pawHalfWidth * pawTipStretch + 6),
            y: tip.y + tg.y * (pawHalfWidth * pawTipStretch + 6)
        )
        let r = pawHalfWidth * 1.6

        let p = CGMutablePath()
        let startL = CGPoint(x: c0.x + n0.x * hw0, y: c0.y + n0.y * hw0)
        let startR = CGPoint(x: c0.x - n0.x * hw0, y: c0.y - n0.y * hw0)
        let archCtrl = CGPoint(x: c0.x - tg0.x * 3.0, y: c0.y - tg0.y * 3.0)

        p.move(to: startL)
        p.addQuadCurve(to: startR, control: archCtrl)
        p.addLine(to: CGPoint(x: farTip.x - n.x * r, y: farTip.y - n.y * r))
        p.addLine(to: CGPoint(x: farTip.x + n.x * r, y: farTip.y + n.y * r))
        p.closeSubpath()
        return p
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}

/// Canonical Forward-Kinematics full-body VoidCat skeleton, anchored directly to the
/// approved vertical 3/4 cat proportions (`拎起 · 0件`). Every action (docked peek,
/// open two-paw reach, distant mouse grab, continuous pull-out, scruff dangle, and
/// multi-spring swing) is pure joint-angle & belly-roundness animation on this ONE skeleton.
struct VoidCatBodySkeleton {
    static let refW: CGFloat = 158
    static let refH: CGFloat = 180

    /// Canonical bone lengths (invariant across all poses!).
    private static let farFrontLengths: (CGFloat, CGFloat, CGFloat) = (23.5, 18.5, 14.0)
    private static let nearFrontLengths: (CGFloat, CGFloat, CGFloat) = (20.0, 18.5, 15.5)
    private static let farHindLengths: (CGFloat, CGFloat, CGFloat) = (23.0, 18.0, 14.0)
    private static let nearHindLengths: (CGFloat, CGFloat, CGFloat) = (24.0, 21.5, 17.0)

    var shoulder: CGPoint
    var midTorso: CGPoint
    var lowerBelly: CGPoint
    var hip: CGPoint

    var scruff: CGPoint
    var headCenter: CGPoint
    var headAngleDeg: Double

    var throat: CGPoint
    var nape: CGPoint
    var chestOuter: CGPoint
    var bellyMid: CGPoint
    var bellyLower: CGPoint
    var rumpBottom: CGPoint
    var rumpBack: CGPoint
    var backLower: CGPoint
    var backMid: CGPoint
    var backUpper: CGPoint

    var torsoPath: CGPath

    var farFrontLeg: VoidCatLimb
    var nearFrontLeg: VoidCatLimb
    var farHindLeg: VoidCatLimb
    var nearHindLeg: VoidCatLimb

    var tailRoot: CGPoint
    var tailC1: CGPoint
    var tailC2: CGPoint
    var tailTip: CGPoint

    var carry: CGFloat
    var belly: CGFloat

    static func buildTailPoints(
        pose: VoidCatPose,
        alignToScruff: Bool
    ) -> (origin: CGPoint, headCenter: CGPoint, root: CGPoint, c1: CGPoint, c2: CGPoint, tip: CGPoint) {
        let rawCarry = CGFloat(min(max(pose.carry, 0), 1))
        let s = smoothstep(0, 1, rawCarry)
        let belly = CGFloat(min(max(pose.belly, 0), 1.35))
        let sway = CGFloat(pose.tailSway)

        let baseSwing = CGFloat(pose.carrySwing)
        let upperSwingDeg = abs(pose.spineSwing) > 0.0001 ? CGFloat(pose.spineSwing) : baseSwing
        let lowerSwingDeg = abs(pose.hipSwing) > 0.0001 ? CGFloat(pose.hipSwing) : baseSwing * 1.42
        let tailSwingDeg = abs(pose.tailSwing) > 0.0001 ? CGFloat(pose.tailSwing) : baseSwing * 2.15
        let stretch = CGFloat(min(max(pose.scruffStretch, -0.10), 0.14)) * s

        let upperSwingRad = upperSwingDeg * .pi / 180.0
        let lowerSwingRad = lowerSwingDeg * .pi / 180.0
        let tailSwingRad = tailSwingDeg * .pi / 180.0

        let fall = CGFloat(min(max(pose.freeFall, 0), 1)) * s
        let fallFlutter = sin(CGFloat(pose.strainPhase) * 24.0) * fall
        let stalkWiggle = CGFloat(min(max(pose.stalkWiggle, 0), 1)) * (1 - s)
        let stalkWave = sin(CGFloat(pose.strainPhase) * 26.0) * stalkWiggle
        let stretchMul = 1 + stretch + fall * 0.055
        let l1 = lerp(35, 45, s) * stretchMul
        let l2 = lerp(34, 44, s) * stretchMul
        let l3 = lerp(24, 30, s) * stretchMul

        let a1 = lerp(0.07, 1.40, s) + upperSwingRad * 0.95 * s + stalkWave * 0.045
        let a2 = lerp(0.01, 1.56, s) + lerp(upperSwingRad, lowerSwingRad, 0.72) * s - stalkWave * 0.055
        let a3 = lerp(-0.06, 1.70, s) + lowerSwingRad * 1.18 * s + stalkWave * 0.065

        let shoulder = CGPoint.zero
        let midTorso = CGPoint(x: shoulder.x + cos(a1) * l1, y: shoulder.y + sin(a1) * l1)
        let lowerBelly = CGPoint(x: midTorso.x + cos(a2) * l2, y: midTorso.y + sin(a2) * l2)
        let hip = CGPoint(x: lowerBelly.x + cos(a3) * l3, y: lowerBelly.y + sin(a3) * l3)
        let tHip = CGPoint(x: cos(a3), y: sin(a3))
        let dHip = CGPoint(x: sin(a3), y: -cos(a3))

        let headBaseX = lerp(-34, -14, s) + CGFloat(pose.headShiftX) * 0.85 * (1 - s * 0.7)
        let headBaseY = lerp(-38, -20, s) + CGFloat(pose.headShiftY) * 0.85 * (1 - s * 0.7)
        let headCenter = CGPoint(x: headBaseX, y: headBaseY)
        let scruff = CGPoint(x: lerp(2, 16, s), y: lerp(-28, -38, s))
        let origin = alignToScruff ? scruff : headCenter

        let tailRoot = CGPoint(
            x: hip.x + dHip.x * 16 + tHip.x * 12,
            y: hip.y + dHip.y * 16 + tHip.y * 12
        )
        let huntWag = CGFloat(pose.tailHunting) * sin(CGFloat(pose.strainPhase) * 14.0) * 7.5 * (1 - s)
        let tailDockC1 = CGPoint(x: hip.x + 22, y: hip.y + 42 + belly * 6)
        let tailDockC2 = CGPoint(
            x: shoulder.x + 14 + sway * 0.22,
            y: min(68, shoulder.y + 68 + belly * 4) + sway * 0.14
        )
        let tailDockTip = CGPoint(
            x: shoulder.x - 24 - belly * 11 + sway * 0.36 + huntWag * 0.65,
            y: shoulder.y + 38 + belly * 5 - sway * 0.34 - huntWag * 1.15
        )
        let tailBaseSweepX = -sin(tailSwingRad) * 24 * s
        let tailHoldC1 = CGPoint(x: tailRoot.x + 38 + tailBaseSweepX * 0.42, y: tailRoot.y + 14)
        let tailHoldC2 = CGPoint(x: tailRoot.x + 50 + tailBaseSweepX * 1.10 + sway * 0.10, y: tailRoot.y + 58)
        let tailHoldTip = CGPoint(x: tailRoot.x + 22 + tailBaseSweepX * 1.65 + sway * 0.16, y: tailRoot.y + 72)
        let tailFallC1 = CGPoint(x: tailRoot.x + 40 + fallFlutter * 4, y: tailRoot.y - 14)
        let tailFallC2 = CGPoint(x: tailRoot.x + 56 + fallFlutter * 10, y: tailRoot.y - 62)
        let tailFallTip = CGPoint(x: tailRoot.x + 46 + fallFlutter * 15, y: tailRoot.y - 92)
        let tailCarryC1 = lerpPoint(tailHoldC1, tailFallC1, fall)
        let tailCarryC2 = lerpPoint(tailHoldC2, tailFallC2, fall)
        let tailCarryTip = lerpPoint(tailHoldTip, tailFallTip, fall)
        return (
            origin: origin,
            headCenter: headCenter,
            root: tailRoot,
            c1: lerpPoint(tailDockC1, tailCarryC1, s),
            c2: lerpPoint(tailDockC2, tailCarryC2, s),
            tip: lerpPoint(tailDockTip, tailCarryTip, s)
        )
    }

    static func build(
        pose: VoidCatPose,
        bezelFromHead: CGFloat? = nil
    ) -> VoidCatBodySkeleton {
        let w = refW
        let h = refH
        let rawCarry = CGFloat(min(max(pose.carry, 0), 1))
        let s = smoothstep(0, 1, rawCarry)
        let belly = CGFloat(min(max(pose.belly, 0), 1.35))
        let lean = smoothstep(0.04, 0.96, CGFloat(min(max(pose.emerge, 0), 1)))
        let sway = CGFloat(pose.tailSway)
        let breath = CGFloat(pose.breath)

        // Independent multi-spring swing channels (fall back cleanly to cascaded `carrySwing` when unset).
        let baseSwing = CGFloat(pose.carrySwing)
        let upperSwingDeg = abs(pose.spineSwing) > 0.0001 ? CGFloat(pose.spineSwing) : baseSwing
        let lowerSwingDeg = abs(pose.hipSwing) > 0.0001 ? CGFloat(pose.hipSwing) : baseSwing * 1.42
        let frontSwingDeg = abs(pose.frontPawSwing) > 0.0001 ? CGFloat(pose.frontPawSwing) : baseSwing * 1.28
        let hindSwingDeg = abs(pose.hindLegSwing) > 0.0001 ? CGFloat(pose.hindLegSwing) : baseSwing * 1.65
        let tailSwingDeg = abs(pose.tailSwing) > 0.0001 ? CGFloat(pose.tailSwing) : baseSwing * 2.15
        let stretch = CGFloat(min(max(pose.scruffStretch, -0.10), 0.14)) * s

        let upperSwingRad = upperSwingDeg * .pi / 180.0
        let lowerSwingRad = lowerSwingDeg * .pi / 180.0
        let frontSwingRad = frontSwingDeg * .pi / 180.0
        let hindSwingRad = hindSwingDeg * .pi / 180.0
        let tailSwingRad = tailSwingDeg * .pi / 180.0

        // 1. Canonical 4-joint FK spine rooted at shoulder = (0, 0).
        // Slightly compact sitting perch when docked (`carry=0`) stretching naturally ~25% longer like a real
        // liquid cat when picked up by the scruff (`carry=1`) — also lets the curled tail peek naturally under the belly!
        let fall = CGFloat(min(max(pose.freeFall, 0), 1)) * s
        let fallFlutter = sin(CGFloat(pose.strainPhase) * 24.0) * fall
        let stalkWiggle = CGFloat(min(max(pose.stalkWiggle, 0), 1)) * (1 - s)
        let stalkWave = sin(CGFloat(pose.strainPhase) * 26.0) * stalkWiggle
        let stretchMul = 1 + stretch + fall * 0.055
        let l1 = lerp(35, 45, s) * stretchMul
        let l2 = lerp(34, 44, s) * stretchMul
        let l3 = lerp(24, 30, s) * stretchMul

        let a1 = lerp(0.07, 1.40, s) + upperSwingRad * 0.95 * s + stalkWave * 0.045
        let a2 = lerp(0.01, 1.56, s) + lerp(upperSwingRad, lowerSwingRad, 0.72) * s - stalkWave * 0.055
        let a3 = lerp(-0.06, 1.70, s) + lowerSwingRad * 1.18 * s + stalkWave * 0.065

        let shoulder = CGPoint.zero
        let midTorso = CGPoint(x: shoulder.x + cos(a1) * l1, y: shoulder.y + sin(a1) * l1)
        let lowerBelly = CGPoint(x: midTorso.x + cos(a2) * l2, y: midTorso.y + sin(a2) * l2)
        let hip = CGPoint(x: lowerBelly.x + cos(a3) * l3, y: lowerBelly.y + sin(a3) * l3)

        func dorsal(_ a: CGFloat) -> CGPoint { CGPoint(x: sin(a), y: -cos(a)) }
        func ventral(_ a: CGFloat) -> CGPoint { CGPoint(x: -sin(a), y: cos(a)) }

        let d1 = dorsal(a1)
        let v1 = ventral(a1)
        let d2 = dorsal((a1 + a2) * 0.5)
        let v2 = ventral((a1 + a2) * 0.5)
        let d3 = dorsal((a2 + a3) * 0.5)
        let v3 = ventral((a2 + a3) * 0.5)
        let tHip = CGPoint(x: cos(a3), y: sin(a3))
        let dHip = dorsal(a3)
        let vHip = ventral(a3)

        // 2. Head & smooth tapered Scruff Pinch (identical head scale everywhere).
        let headBaseX = lerp(-34, -14, s) + CGFloat(pose.headShiftX) * 0.85 * (1 - s * 0.7)
        let headBaseY = lerp(-38, -20, s) + CGFloat(pose.headShiftY) * 0.85 * (1 - s * 0.7)
        let headCenter = CGPoint(x: headBaseX, y: headBaseY)

        let scruff = CGPoint(
            x: lerp(2, 16, s),
            y: lerp(-28, -38, s)
        )
        let dizzyWobble = sin(pose.strainPhase * 5.2) * 8.5 * pose.dizzy
        let headAngleDeg = pose.headTilt * 0.85 * Double(1 - s)
            + Double(-lean) * 2.8 * Double(1 - s)
            + Double(s) * (-5.5)
            + Double(upperSwingDeg) * 0.35 * Double(s)
            + dizzyWobble

        // 3. Soft plush torso silhouette around the spine.
        // At carry=0: smooth, rounded, uninterrupted chest & belly curve matching the classic docked comfort.
        // At carry=1: exact approved `拎起 · 0件` proportions + 0→6 belly roundness.
        let bellyBulge = belly * lerp(26, 24, s)
        let breathExpand = breath * 1.1

        let throat = CGPoint(
            x: headCenter.x - w * lerp(0.10, 0.06, s),
            y: headCenter.y + h * lerp(0.08, 0.10, s)
        )
        let nape = CGPoint(
            x: headCenter.x + w * lerp(0.14, 0.12, s),
            y: headCenter.y + h * lerp(0.01, -0.06, s)
        )

        let chestR: CGFloat = lerp(31, 23, s) + bellyBulge * lerp(0.42, 0.28, s) + breathExpand
        let midBellyR: CGFloat = lerp(40, 34, s) + bellyBulge * lerp(1.02, 0.92, s) + breathExpand
        let lowBellyR: CGFloat = lerp(40, 39, s) + bellyBulge * 0.96 + breathExpand
        let rumpR: CGFloat = lerp(31, 31, s) + bellyBulge * 0.28

        let upperBackR: CGFloat = lerp(27, 24, s)
        let midBackR: CGFloat = lerp(30, 32, s) + belly * 4.0
        let lowBackR: CGFloat = lerp(30, 35, s) + belly * 5.0

        let chestOuter = CGPoint(
            x: shoulder.x + v1.x * chestR - lerp(15, 1, s) - bellyBulge * lerp(0.32, 0.05, s),
            y: shoulder.y + v1.y * chestR + lerp(6, 8, s)
        )
        let bellyMid = CGPoint(x: midTorso.x + v2.x * midBellyR, y: midTorso.y + v2.y * midBellyR)
        let bellyLower = CGPoint(x: lowerBelly.x + v3.x * lowBellyR, y: lowerBelly.y + v3.y * lowBellyR)
        let rumpBottom = CGPoint(
            x: hip.x + vHip.x * (rumpR * 0.70) + tHip.x * (rumpR * 0.74),
            y: hip.y + vHip.y * (rumpR * 0.70) + tHip.y * (rumpR * 0.74)
        )
        let rumpBack = CGPoint(
            x: hip.x + dHip.x * (rumpR * 0.96) + tHip.x * (rumpR * 0.56),
            y: hip.y + dHip.y * (rumpR * 0.96) + tHip.y * (rumpR * 0.56)
        )
        let backLower = CGPoint(x: lowerBelly.x + d3.x * lowBackR, y: lowerBelly.y + d3.y * lowBackR)
        let backMid = CGPoint(x: midTorso.x + d2.x * midBackR, y: midTorso.y + d2.y * midBackR)
        let backUpper = CGPoint(
            x: shoulder.x + d1.x * upperBackR + lerp(5, 3, s),
            y: shoulder.y + d1.y * upperBackR - lerp(0, 4, s)
        )

        let torso = CGMutablePath()
        torso.move(to: throat)
        torso.addCurve(
            to: bellyMid,
            control1: CGPoint(
                x: lerp(throat.x - lerp(6, 4, s), chestOuter.x, lerp(0.54, 0.65, s)),
                y: lerp(throat.y + lerp(12, 8, s), chestOuter.y, 0.66)
            ),
            control2: CGPoint(
                x: lerp(chestOuter.x, bellyMid.x, lerp(0.36, 0.50, s)) + v2.x * lerp(4.5, 2.5, s) - bellyBulge * lerp(0.22, 0.12, s),
                y: lerp(chestOuter.y, bellyMid.y, 0.58) + v2.y * lerp(4.5, 2.5, s)
            )
        )
        torso.addCurve(
            to: bellyLower,
            control1: CGPoint(
                x: bellyMid.x + cos(a2) * (l2 * 0.48) + v2.x * (3.5 + bellyBulge * 0.12),
                y: bellyMid.y + sin(a2) * (l2 * 0.48) + v2.y * (3.5 + bellyBulge * 0.12)
            ),
            control2: CGPoint(
                x: bellyLower.x - cos(a2) * (l2 * 0.42) + v3.x * 2.5,
                y: bellyLower.y - sin(a2) * (l2 * 0.42) + v3.y * 2.5
            )
        )
        torso.addCurve(
            to: rumpBottom,
            control1: CGPoint(
                x: bellyLower.x + cos(a3) * (l3 * 0.78) + v3.x * 5,
                y: bellyLower.y + sin(a3) * (l3 * 0.78) + v3.y * 5
            ),
            control2: CGPoint(
                x: rumpBottom.x + vHip.x * 18 - tHip.x * 3,
                y: rumpBottom.y + vHip.y * 18 - tHip.y * 3
            )
        )
        torso.addCurve(
            to: rumpBack,
            control1: CGPoint(
                x: hip.x + tHip.x * (rumpR * 1.18) + vHip.x * 4,
                y: hip.y + tHip.y * (rumpR * 1.18) + vHip.y * 4
            ),
            control2: CGPoint(
                x: hip.x + tHip.x * (rumpR * 1.04) + dHip.x * (rumpR * 0.74),
                y: hip.y + tHip.y * (rumpR * 1.04) + dHip.y * (rumpR * 0.74)
            )
        )
        torso.addCurve(
            to: backLower,
            control1: CGPoint(
                x: rumpBack.x - tHip.x * (l3 * 0.46) + dHip.x * 5,
                y: rumpBack.y - tHip.y * (l3 * 0.46) + dHip.y * 5
            ),
            control2: CGPoint(
                x: backLower.x + cos(a3) * (l3 * 0.36),
                y: backLower.y + sin(a3) * (l3 * 0.36)
            )
        )
        torso.addCurve(
            to: backMid,
            control1: CGPoint(x: backLower.x - cos(a2) * (l2 * 0.44), y: backLower.y - sin(a2) * (l2 * 0.44)),
            control2: CGPoint(x: backMid.x + cos(a2) * (l2 * 0.44), y: backMid.y + sin(a2) * (l2 * 0.44))
        )
        torso.addCurve(
            to: backUpper,
            control1: CGPoint(x: backMid.x - cos(a1) * (l1 * 0.46), y: backMid.y - sin(a1) * (l1 * 0.46)),
            control2: CGPoint(x: backUpper.x + cos(a1) * (l1 * 0.42), y: backUpper.y + sin(a1) * (l1 * 0.42))
        )
        if s > 0.01 {
            torso.addCurve(
                to: scruff,
                control1: CGPoint(
                    x: lerp(backUpper.x - 10, backUpper.x - 2, s),
                    y: lerp(backUpper.y, lerp(backUpper.y, scruff.y, 0.42), s)
                ),
                control2: CGPoint(
                    x: lerp(scruff.x + 12, scruff.x + 6, s),
                    y: scruff.y + lerp(2, 6, s)
                )
            )
            torso.addCurve(
                to: nape,
                control1: CGPoint(x: scruff.x - lerp(10, 7, s), y: scruff.y + lerp(1, 2, s)),
                control2: CGPoint(x: nape.x + 8, y: nape.y - lerp(3, 6, s))
            )
        } else {
            torso.addCurve(
                to: nape,
                control1: CGPoint(x: backUpper.x - 18, y: backUpper.y - 1),
                control2: CGPoint(x: nape.x + 18, y: nape.y - 2)
            )
        }
        torso.addCurve(
            to: throat,
            control1: CGPoint(x: headCenter.x + 4, y: headCenter.y + 8),
            control2: CGPoint(x: throat.x + 10, y: throat.y - 4)
        )
        torso.closeSubpath()

        // 4. PURE FORWARD-KINEMATICS + BEZEL-GRIP IK FRONT LIMBS
        // - FAR arm (left side of chest): stretches generously forward to welcome items or grab the distant cursor
        //   (pushed outward with belly so 6-item roundness never shortens the paw!).
        // - NEAR arm (right/near shoulder): grips right onto the physical vertical screen bezel when docked
        //   (holding on for dear life as the cat leans further out!), then smoothly releases and swings downward
        //   under gravity into the exact approved `拎起 · 0件` hanging arm when pulled off the screen edge!
        let reach = smoothstep(0.06, 0.96, CGFloat(pose.pawReach)) * (1 - s)
        let effort = CGFloat(pose.effort) * (1 - s)
        let swatLunge = CGFloat(pose.pawSwat) * (1 - s)
        let swatArc = CGFloat(pose.pawSwatArc) * (1 - s)
        let wristCurl = CGFloat(pose.pawWristCurl) * (1 - s)
        let palmOpen = max(effort, CGFloat(pose.pawOpen) * (1 - s))
        let playfulness = CGFloat(pose.playfulness) * (1 - s)
        let reachEase = pow(reach, 0.58)
        // Negative sign maps canvas-down (+pawAimY) to downward angle (< π) and canvas-up (-pawAimY) to upward angle (> π)!
        let aimTrackWeight = lerp(0.62, 1.0, max(reachEase, max(effort, playfulness)))
        let aimRad = -CGFloat(pose.pawAimY) * 0.44 * aimTrackWeight - swatArc * 0.40
        let grabWave = sin(CGFloat(pose.strainPhase) * 5.2) * 0.08 * smoothstep(0.35, 1.0, effort)
            + sin(CGFloat(pose.strainPhase) * 4.4) * 0.045 * playfulness * (1 - min(1, abs(swatLunge)))
        let idleBreath = breath * 0.03 * (1 - s) * (1 - max(effort, playfulness))

        let ffCarrySocket = CGPoint(x: shoulder.x - 16 - bellyBulge * 0.30, y: shoulder.y + 6)
        let nfCarrySocket = CGPoint(x: shoulder.x + 13 + bellyBulge * 0.08, y: shoulder.y + 8)
        let ffBellyOut = belly * 0.14
        let nfBellyOut = belly * 0.08
        let ffCarryA = (
            2.33 + ffBellyOut + frontSwingRad * 0.70 + fall * 0.58 + fallFlutter * 0.16,
            1.89 + ffBellyOut * 0.45 + frontSwingRad * 1.05 + fall * 0.85 + fallFlutter * 0.22,
            1.50 - ffBellyOut * 0.20 + frontSwingRad * 1.25 + fall * 1.05 + fallFlutter * 0.18
        )
        let nfCarryA = (
            1.47 - nfBellyOut + frontSwingRad * 0.70 - fall * 0.80 - fallFlutter * 0.16,
            1.84 - nfBellyOut * 0.30 + frontSwingRad * 1.05 - fall * 1.32 - fallFlutter * 0.22,
            2.03 + frontSwingRad * 1.25 - fall * 1.62 - fallFlutter * 0.18
        )

        // 4a. FAR Front Arm (always reaches out to track/chase the cursor, with full 6-move hunting articulation!).
        let ffDockSocket = CGPoint(
            x: chestOuter.x + 12 - bellyBulge * 0.40,
            y: headCenter.y + h * (0.255 + 0.016 * min(belly, 1)) - swatArc * 5.0
        )
        let baseLenScale = lerp(0.55, lerp(1.16, 1.32, effort), reachEase)
        let ffDockLenScale = max(0.46, baseLenScale + swatLunge * 0.23)
        let hookCurl = max(0, -swatLunge) * 0.44 + max(0, wristCurl) * 0.46
        let cockBack = max(0, -wristCurl) * 0.42
        let lungeExtend = max(0, swatLunge) * 0.14
        let ffDockA = (
            lerp(2.42, lerp(3.00, 3.12, effort), reachEase) + aimRad * 0.76 + idleBreath - hookCurl * 0.42 + lungeExtend * 0.32,
            lerp(2.84, lerp(3.12, 3.18, effort), reachEase) + aimRad * 1.04 + grabWave + hookCurl * 0.34 - cockBack * 0.28 + lungeExtend * 0.22,
            lerp(3.08, lerp(3.20, 3.22, effort), reachEase) + aimRad * 1.18 - hookCurl * 1.12 + cockBack * 0.65 + lungeExtend * 0.16
        )
        let farFrontLeg = VoidCatLimb.fromFK(
            socket: lerpPoint(ffDockSocket, ffCarrySocket, s),
            lengths: (
                lerp(farFrontLengths.0 * ffDockLenScale, farFrontLengths.0, s),
                lerp(farFrontLengths.1 * ffDockLenScale, farFrontLengths.1, s),
                lerp(farFrontLengths.2 * ffDockLenScale, farFrontLengths.2, s)
            ),
            angles: (lerp(ffDockA.0, ffCarryA.0, s), lerp(ffDockA.1, ffCarryA.1, s), lerp(ffDockA.2, ffCarryA.2, s)),
            rootHalfWidth: 9.0, midHalfWidth: 7.8, ankleHalfWidth: 6.5, pawHalfWidth: 7.8,
            pawTipStretch: 1.06, leftStrokeStartT: 0.08, rightStrokeStartT: 0.08,
            effort: max(palmOpen, fall * 0.85),
            detailVisibility: max(s, smoothstep(0.08, 0.30, reach)),
            blackInteriorRim: 0,
            visibility: max(smoothstep(0.03, 0.14, reach), smoothstep(0.05, 0.25, s)),
            isFar: true, sockStartT: 0.72, stripeCount: 2
        )

        // 4b. NEAR Front Arm — single-paw docked silhouette (cleanly hidden while docked `s == 0`),
        // emerging naturally downward into the approved 4-limb hanging pose when pulled out (`s: 0 → 1`)!
        _ = bezelFromHead
        let nfTuckSocket = CGPoint(x: shoulder.x + 8, y: shoulder.y + 10)
        let nfTuckA: (CGFloat, CGFloat, CGFloat) = (1.32, 1.72, 1.98)
        let nearFrontLeg = VoidCatLimb.fromFK(
            socket: lerpPoint(nfTuckSocket, nfCarrySocket, s),
            lengths: nearFrontLengths,
            angles: (
                lerp(nfTuckA.0, nfCarryA.0, s),
                lerp(nfTuckA.1, nfCarryA.1, s),
                lerp(nfTuckA.2, nfCarryA.2, s)
            ),
            rootHalfWidth: 10.0, midHalfWidth: 8.0, ankleHalfWidth: 6.6, pawHalfWidth: 7.9,
            pawTipStretch: 1.04,
            leftStrokeStartT: 0.16,
            rightStrokeStartT: 0.38,
            effort: fall * 0.85,
            detailVisibility: smoothstep(0.08, 0.28, s),
            blackInteriorRim: lerp(0.56, 0.62, s),
            visibility: smoothstep(0.08, 0.28, s),
            isFar: false, sockStartT: 0.70, stripeCount: 1
        )

        // 4c. FAR Hind Leg (left/far hip, behind torso — aligned right beneath far front arm!).
        let fhDockSocket = CGPoint(x: hip.x - 4, y: hip.y + 8 + belly * 4)
        let fhCarrySocket = CGPoint(x: hip.x - 12 - bellyBulge * 0.24, y: hip.y - 10)
        let fhSocket = lerpPoint(fhDockSocket, fhCarrySocket, s)

        let fhCarryA0 = 1.96 + belly * 0.08 + hindSwingRad * 0.75 + fall * 0.28 - fallFlutter * 0.14
        let fhCarryA1 = 1.63 + hindSwingRad * 1.05 + fall * 0.36 - fallFlutter * 0.18
        let fhCarryA2 = 1.71 + hindSwingRad * 1.25 + fall * 0.32 - fallFlutter * 0.14

        let farHindLeg = VoidCatLimb.fromFK(
            socket: fhSocket,
            lengths: farHindLengths,
            angles: (
                lerp(2.26, fhCarryA0, s),
                lerp(2.74, fhCarryA1, s),
                lerp(3.10, fhCarryA2, s)
            ),
            rootHalfWidth: 12.0,
            midHalfWidth: 9.0,
            ankleHalfWidth: 6.6,
            pawHalfWidth: 7.7,
            pawTipStretch: 1.08,
            leftStrokeStartT: 0.08,
            rightStrokeStartT: 0.08,
            effort: 0,
            detailVisibility: smoothstep(0.18, 0.45, s),
            blackInteriorRim: 0,
            visibility: smoothstep(0.05, 0.30, s),
            isFar: true,
            sockStartT: 0.74,
            stripeCount: 1
        )

        // 4d. NEAR Hind Leg (right/near plush orange haunch — aligned right beneath near front arm!).
        let nhDockSocket = CGPoint(x: hip.x + 12, y: hip.y + 6 + belly * 4)
        let nhCarrySocket = CGPoint(x: hip.x + 12, y: hip.y - 16)
        let nhSocket = lerpPoint(nhDockSocket, nhCarrySocket, s)

        let nhCarryA0 = 1.53 + hindSwingRad * 0.75 - fall * 0.26 + fallFlutter * 0.14
        let nhCarryA1 = 1.66 + hindSwingRad * 1.05 - fall * 0.34 + fallFlutter * 0.18
        let nhCarryA2 = 1.80 + hindSwingRad * 1.25 - fall * 0.28 + fallFlutter * 0.14

        let nearHindLeg = VoidCatLimb.fromFK(
            socket: nhSocket,
            lengths: nearHindLengths,
            angles: (
                lerp(2.08, nhCarryA0, s),
                lerp(2.62, nhCarryA1, s),
                lerp(3.10, nhCarryA2, s)
            ),
            rootHalfWidth: lerp(13.2, 15.0, s),
            midHalfWidth: lerp(9.4, 10.6, s),
            ankleHalfWidth: lerp(6.8, 7.2, s),
            pawHalfWidth: lerp(8.0, 8.3, s),
            pawTipStretch: 1.08,
            leftStrokeStartT: lerp(0.30, 0.18, s),
            rightStrokeStartT: lerp(0.42, 0.50, s),
            effort: 0,
            detailVisibility: smoothstep(0.18, 0.45, s),
            blackInteriorRim: lerp(0.0, 0.38, s),
            visibility: 1.0,
            isFar: false,
            sockStartT: 0.74,
            stripeCount: 1
        )

        // 5. Soft, Plump, FK-driven Tail (rooted genuinely inside rear rump, cascading follow-through!).
        // When docked (`s = 0`), sweeps gracefully down from the rump and curls forward & UPWARD into a soft
        // J-hook tip peeking playfully out from behind the screen edge (flicking excitedly when hunting!),
        // then smoothly unfurls downward into the hanging J-tail as the cat is pulled out (`s: 0 → 1`)!
        let tailRoot = CGPoint(
            x: hip.x + dHip.x * 16 + tHip.x * 12,
            y: hip.y + dHip.y * 16 + tHip.y * 12
        )
        let huntWag = CGFloat(pose.tailHunting) * sin(CGFloat(pose.strainPhase) * 14.0) * 7.5 * (1 - s)
        let tailDockC1 = CGPoint(
            x: hip.x + 22,
            y: hip.y + 42 + belly * 6
        )
        let tailDockC2 = CGPoint(
            x: shoulder.x + 14 + sway * 0.22,
            y: min(68, shoulder.y + 68 + belly * 4) + sway * 0.14
        )
        let tailDockTip = CGPoint(
            x: shoulder.x - 24 - belly * 11 + sway * 0.36 + huntWag * 0.65,
            y: shoulder.y + 38 + belly * 5 - sway * 0.34 - huntWag * 1.15
        )

        let tailBaseSweepX = -sin(tailSwingRad) * 24 * s
        let tailHoldC1 = CGPoint(x: tailRoot.x + 38 + tailBaseSweepX * 0.42, y: tailRoot.y + 14)
        let tailHoldC2 = CGPoint(x: tailRoot.x + 50 + tailBaseSweepX * 1.10 + sway * 0.10, y: tailRoot.y + 58)
        let tailHoldTip = CGPoint(x: tailRoot.x + 22 + tailBaseSweepX * 1.65 + sway * 0.16, y: tailRoot.y + 72)

        // When plummeting vertically, air resistance sweeps the tail & cream tip cleanly UPWARD outside the back!
        let tailFallC1 = CGPoint(x: tailRoot.x + 40 + fallFlutter * 4, y: tailRoot.y - 14)
        let tailFallC2 = CGPoint(x: tailRoot.x + 56 + fallFlutter * 10, y: tailRoot.y - 62)
        let tailFallTip = CGPoint(x: tailRoot.x + 46 + fallFlutter * 15, y: tailRoot.y - 92)

        let tailCarryC1 = lerpPoint(tailHoldC1, tailFallC1, fall)
        let tailCarryC2 = lerpPoint(tailHoldC2, tailFallC2, fall)
        let tailCarryTip = lerpPoint(tailHoldTip, tailFallTip, fall)

        return VoidCatBodySkeleton(
            shoulder: shoulder,
            midTorso: midTorso,
            lowerBelly: lowerBelly,
            hip: hip,
            scruff: scruff,
            headCenter: headCenter,
            headAngleDeg: headAngleDeg,
            throat: throat,
            nape: nape,
            chestOuter: chestOuter,
            bellyMid: bellyMid,
            bellyLower: bellyLower,
            rumpBottom: rumpBottom,
            rumpBack: rumpBack,
            backLower: backLower,
            backMid: backMid,
            backUpper: backUpper,
            torsoPath: torso,
            farFrontLeg: farFrontLeg,
            nearFrontLeg: nearFrontLeg,
            farHindLeg: farHindLeg,
            nearHindLeg: nearHindLeg,
            tailRoot: tailRoot,
            tailC1: lerpPoint(tailDockC1, tailCarryC1, s),
            tailC2: lerpPoint(tailDockC2, tailCarryC2, s),
            tailTip: lerpPoint(tailDockTip, tailCarryTip, s),
            carry: s,
            belly: belly
        )
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private static func lerpPoint(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}

/// Lightweight tail-only Bezier geometry shared with the native `CAShapeLayer` tail fast path.
struct VoidCatTailGeometry {
    let baseTransform: CGAffineTransform
    let bodyOffset: CGPoint
    let root: CGPoint
    let c1: CGPoint
    let c2: CGPoint
    let tip: CGPoint
}

/// Unified renderer for BOTH classic-black and orange-tabby skins from one `VoidCatBodySkeleton`.
/// Invariant layer order from 0% docked to 100% lifted:
/// Tail → Far Hind → Far Front → Torso → Near Hind → Near Front → Head!
enum VoidCatFullBodyArtist {
    /// Sleek moonlit-silver contour ink wrapping Classic Black VoidCat's head, torso, limbs, and tail
    /// so every arm, paw, leg, and chin separation reads clearly on BOTH dark wallpapers and white windows!
    static let blackOutlineColor = Color(red: 0.74, green: 0.77, blue: 0.84)
    static let blackOutlineStrokeColor = blackOutlineColor.opacity(0.92)
    static let blackOutlineFarColor = blackOutlineColor.opacity(0.90)
    static let blackWhiskerHaloColor = blackOutlineColor.opacity(0.45)
    static let blackPawToeColor = Color(red: 0.96, green: 0.95, blue: 0.92)
    static let blackPawPadColor = Color(red: 0.91, green: 0.66, blue: 0.68)
    static let blackOutlineWidth: CGFloat = 1.55

    static func draw(
        pose: VoidCatPose,
        in ctx: inout GraphicsContext,
        anchor: CGPoint,
        alignToScruff: Bool = true,
        showDockedRestLimb: Bool = true,
        bezelFromHead: CGFloat? = nil
    ) {
        var vc = VoidCatCanvasContext(swiftUI: ctx)
        draw(
            pose: pose,
            in: &vc,
            anchor: anchor,
            alignToScruff: alignToScruff,
            showDockedRestLimb: showDockedRestLimb,
            bezelFromHead: bezelFromHead
        )
    }

    static func draw(
        pose: VoidCatPose,
        in ctx: inout VoidCatCanvasContext,
        anchor: CGPoint,
        alignToScruff: Bool = true,
        showDockedRestLimb: Bool = true,
        bezelFromHead: CGFloat? = nil,
        layer: VoidCatDrawLayer = .all
    ) {
        let skel = VoidCatBodySkeleton.build(pose: pose, bezelFromHead: bezelFromHead)
        let origin = alignToScruff ? skel.scruff : skel.headCenter

        var g = ctx
        g.translateBy(x: anchor.x - origin.x, y: anchor.y - origin.y)

        let orange = pose.catStyle == .orangeTabby

        // 1. Tail behind torso.
        if layer != .bodyOnly {
            drawTail(skel: skel, orange: orange, in: g)
        }
        if layer == .tailOnly {
            return
        }

        // 2. Pre-sample visible front limbs once so drawLimb, drawTorso, and whiskerPaw share them.
        let farFrontVisible = skel.farFrontLeg.visibility > 0.02
        let farFrontSampled = farFrontVisible ? skel.farFrontLeg.sampled() : nil
        let farFrontShape = farFrontSampled?.silhouettePath
        let nearFrontVisible = skel.nearFrontLeg.visibility > 0.02
        let nearFrontSampled = nearFrontVisible ? skel.nearFrontLeg.sampled() : nil
        let nearFrontShape = nearFrontSampled?.silhouettePath

        let isDockedFarArm = skel.carry < 0.25 && farFrontVisible
        let unionBlackDockedArm = !orange && isDockedFarArm

        // Far hind leg behind torso.
        if skel.farHindLeg.visibility > 0.02 {
            let farHindSampled = skel.farHindLeg.sampled()
            let farHindShape = farHindSampled.silhouettePath
            g.recordShadowSilhouette(farHindShape)
            drawLimb(
                skel.farHindLeg,
                orange: orange,
                torsoPath: skel.torsoPath,
                precomputedSampled: farHindSampled,
                precomputedShape: farHindShape,
                in: g
            )
        }
        g.recordShadowSilhouette(skel.torsoPath)
        if let farFrontShape {
            g.recordShadowSilhouette(farFrontShape)
        }
        if unionBlackDockedArm, let farFrontSampled, let farFrontShape {
            // Classic stroke-then-fill union (same technique as head + ears): fuses torso and reaching arm
            // silhouettes seamlessly with zero `.inverse` RenderBox clip and zero root-seam gaps at any belly size!
            let unionStyle = StrokeStyle(lineWidth: Self.blackOutlineWidth * 2.0, lineCap: .round, lineJoin: .round)
            let outlineCol = Self.blackOutlineStrokeColor
            let unionOutline = CGMutablePath()
            unionOutline.addPath(skel.torsoPath)
            unionOutline.addPath(farFrontShape)
            g.stroke(unionOutline, with: .color(outlineCol), style: unionStyle)
            g.fill(skel.torsoPath, with: .color(.black))
            g.fill(farFrontShape, with: .color(.black))
            drawBlackPawDetails(skel.farFrontLeg, silhouette: farFrontShape, in: g)
            drawSwatVFX(pose: pose, limb: skel.farFrontLeg, orange: false, in: g)
            _ = farFrontSampled
        } else {
            if let farFrontSampled, let farFrontShape {
                drawLimb(
                    skel.farFrontLeg,
                    orange: orange,
                    torsoPath: skel.torsoPath,
                    precomputedSampled: farFrontSampled,
                    precomputedShape: farFrontShape,
                    in: g
                )
                drawSwatVFX(pose: pose, limb: skel.farFrontLeg, orange: orange, in: g)
            }
            let orangeDockedMaskShape: CGPath? = (orange && isDockedFarArm) ? farFrontShape : nil
            drawTorso(skel: skel, orange: orange, armMaskShape: orangeDockedMaskShape, in: g)
        }

        // 4. Near limbs on viewer-facing near shoulder & haunch (fade in smoothly on pull-out!).
        let nearHindSampled = skel.nearHindLeg.sampled()
        let nearHindShape = nearHindSampled.silhouettePath
        g.recordShadowSilhouette(nearHindShape)
        drawLimb(
            skel.nearHindLeg,
            orange: orange,
            torsoPath: skel.torsoPath,
            precomputedSampled: nearHindSampled,
            precomputedShape: nearHindShape,
            in: g
        )
        if let nearFrontSampled, let nearFrontShape {
            if skel.nearFrontLeg.visibility > 0.35 {
                g.recordShadowSilhouette(nearFrontShape)
            }
            var nearCtx = g
            nearCtx.opacity = Double(skel.nearFrontLeg.visibility)
            drawLimb(
                skel.nearFrontLeg,
                orange: orange,
                torsoPath: skel.torsoPath,
                precomputedSampled: nearFrontSampled,
                precomputedShape: nearFrontShape,
                in: nearCtx
            )
        }

        // 5. Beloved original head, face, whiskers & mouth VFX (with live suction / strain tremble!).
        let w = VoidCatBodySkeleton.refW
        let h = VoidCatBodySkeleton.refH
        let inhalePower = smoothstep(0.42, 0.95, CGFloat(pose.mouthOpen))
        let strainPower = smoothstep(0.45, 1.0, CGFloat(pose.effort))
        let trembleX = sin(CGFloat(pose.vortexAngle) * 0.35) * 1.15 * inhalePower
            + sin(CGFloat(pose.strainPhase) * 26.0) * 0.95 * strainPower
        let trembleY = cos(CGFloat(pose.vortexAngle) * 0.52) * 0.85 * inhalePower
            + cos(CGFloat(pose.strainPhase) * 31.0) * 0.70 * strainPower

        var headCtx = g
        let neckPivot = CGPoint(x: skel.headCenter.x + w * 0.04, y: skel.headCenter.y + h * 0.11)
        headCtx.translateBy(x: neckPivot.x + trembleX, y: neckPivot.y + trembleY)
        headCtx.rotate(by: .degrees(skel.headAngleDeg))
        headCtx.translateBy(x: -neckPivot.x, y: -neckPivot.y)

        let headPose = pose

        var whiskerPaw: CGPath? = nil
        if !orange {
            let addNear = skel.nearFrontLeg.visibility > 0.05 ? nearFrontShape : nil
            let addFar = skel.farFrontLeg.visibility > 0.05 ? farFrontShape : nil
            if addNear != nil || addFar != nil {
                let mapping = g.transform.concatenating(headCtx.transform.inverted())
                let combined = CGMutablePath()
                if let addNear {
                    combined.addPath(addNear, transform: mapping)
                }
                if let addFar {
                    combined.addPath(addFar, transform: mapping)
                }
                if !combined.isEmpty {
                    whiskerPaw = combined
                }
            }
        }

        VoidCatArtist.drawHead(
            pose: headPose,
            in: headCtx,
            w: w,
            h: h,
            headCenter: skel.headCenter,
            sit: max(CGFloat(pose.emerge), skel.carry),
            whiskerPaw: whiskerPaw
        )
        VoidCatArtist.drawMouthAndSuctionVFX(
            pose: headPose,
            in: g,
            headCtx: headCtx,
            w: w,
            h: h,
            headCenter: skel.headCenter
        )
        VoidCatArtist.drawDizzyVFX(
            pose: headPose,
            in: g,
            headCtx: headCtx,
            w: w,
            h: h,
            headCenter: skel.headCenter
        )
        if layer != .bodyOnly {
            VoidCatArtist.drawSleepVFX(
                pose: headPose,
                in: g,
                headCtx: headCtx,
                w: w,
                h: h,
                headCenter: skel.headCenter
            )
        }
    }

    // MARK: - Torso

    private static func drawTorso(
        skel: VoidCatBodySkeleton,
        orange: Bool,
        armMaskShape: CGPath?,
        in ctx: VoidCatCanvasContext
    ) {
        let body = skel.torsoPath
        if !orange {
            ctx.fill(body, with: .color(.black))
            ctx.stroke(
                body,
                with: .color(Self.blackOutlineStrokeColor),
                style: StrokeStyle(lineWidth: Self.blackOutlineWidth, lineCap: .round, lineJoin: .round)
            )
            return
        }

        ctx.fill(body, with: .color(OrangeTabby.fur))

        var clipped = ctx
        clipped.clip(to: body)

        // Spine-anchored dorsal & flank tabby stripes batched into 2 compound paths (8 layers → 2 layers).
        let dorsalStations: [(CGPoint, CGPoint, CGFloat, CGFloat)] = [
            (skel.backUpper, skel.shoulder, 0.54, 11.0),
            (lerpPoint(skel.backUpper, skel.backMid, 0.52), lerpPoint(skel.shoulder, skel.midTorso, 0.52), 0.70, 12.2),
            (skel.backMid, skel.midTorso, 0.62, 12.0),
            (lerpPoint(skel.backMid, skel.backLower, 0.52), lerpPoint(skel.midTorso, skel.lowerBelly, 0.52), 0.72, 12.2),
            (skel.backLower, skel.lowerBelly, 0.58, 11.5),
            (lerpPoint(skel.backLower, skel.rumpBack, 0.55), skel.hip, 0.50, 10.5),
        ]
        let dorsalMarks = CGMutablePath()
        for (idx, (outer, inner, depth, width)) in dorsalStations.enumerated() {
            let dirX = inner.x - outer.x
            let dirY = inner.y - outer.y
            let root = CGPoint(x: outer.x - dirX * 0.14, y: outer.y - dirY * 0.14)
            let tip = CGPoint(x: outer.x + dirX * depth, y: outer.y + dirY * depth)
            let bend: CGFloat = idx % 2 == 0 ? 3.2 : -2.2
            VoidCatArtist.addTabbyMark(to: dorsalMarks, from: root, to: tip, width: width, bend: bend)
        }
        clipped.fill(dorsalMarks, with: .color(OrangeTabby.stripe))

        let flankStations: [(CGPoint, CGPoint, CGFloat)] = [
            (lerpPoint(skel.midTorso, skel.backMid, 0.35), lerpPoint(skel.midTorso, skel.bellyMid, 0.22), 8.6),
            (lerpPoint(skel.lowerBelly, skel.backLower, 0.35), lerpPoint(skel.lowerBelly, skel.bellyLower, 0.25), 9.0),
        ]
        let flankMarks = CGMutablePath()
        for (start, end, width) in flankStations {
            VoidCatArtist.addTabbyMark(to: flankMarks, from: start, to: end, width: width, bend: 1.8)
        }
        clipped.fill(flankMarks, with: .color(OrangeTabby.stripe88))

        // Spine-anchored cream chest bib & soft rounded cream belly (smooth U-rounded bottom, no sharp V!).
        let bellyWidthFactor: CGFloat = 0.45 + 0.18 * min(skel.belly, 1.2)
        let innerChest = lerpPoint(skel.chestOuter, skel.shoulder, bellyWidthFactor)
        let innerMid = lerpPoint(skel.bellyMid, skel.midTorso, bellyWidthFactor + 0.08)
        let innerLow = lerpPoint(skel.bellyLower, skel.lowerBelly, bellyWidthFactor + 0.06)
        let creamBottom = lerpPoint(skel.bellyLower, skel.rumpBottom, 0.56)

        let outLow = CGPoint(
            x: skel.bellyLower.x + (skel.bellyLower.x - skel.lowerBelly.x) * 0.45,
            y: skel.bellyLower.y + (skel.bellyLower.y - skel.lowerBelly.y) * 0.45
        )
        let outMid = CGPoint(
            x: skel.bellyMid.x + (skel.bellyMid.x - skel.midTorso.x) * 0.45,
            y: skel.bellyMid.y + (skel.bellyMid.y - skel.midTorso.y) * 0.45
        )
        let outChest = CGPoint(
            x: skel.chestOuter.x + (skel.chestOuter.x - skel.shoulder.x) * 0.45,
            y: skel.chestOuter.y + (skel.chestOuter.y - skel.shoulder.y) * 0.45
        )

        let cream = CGMutablePath()
        cream.move(to: CGPoint(x: skel.throat.x - 10, y: skel.throat.y - 6))
        cream.addLine(to: CGPoint(x: skel.headCenter.x + 14, y: skel.throat.y - 6))
        cream.addCurve(
            to: innerMid,
            control1: CGPoint(x: innerChest.x + 6, y: innerChest.y - 8),
            control2: CGPoint(x: innerMid.x + 10, y: lerp(innerChest.y, innerMid.y, 0.55))
        )
        cream.addCurve(
            to: innerLow,
            control1: CGPoint(x: lerp(innerMid.x, innerLow.x, 0.45) + 7, y: lerp(innerMid.y, innerLow.y, 0.45)),
            control2: CGPoint(x: innerLow.x + 5, y: lerp(innerMid.y, innerLow.y, 0.85))
        )
        // Soft rounded U-bottom curving smoothly out past the lower belly edge (clipped cleanly by torso).
        cream.addCurve(
            to: outLow,
            control1: CGPoint(x: lerp(innerLow.x, creamBottom.x, 0.65), y: lerp(innerLow.y, creamBottom.y, 0.92) + 8),
            control2: CGPoint(x: lerp(creamBottom.x, outLow.x, 0.55), y: lerp(creamBottom.y, outLow.y, 0.72) + 8)
        )
        cream.addLine(to: outMid)
        cream.addLine(to: outChest)
        cream.closeSubpath()
        clipped.fill(cream, with: .color(OrangeTabby.cream))

        var outlineCtx = ctx
        if let armMaskShape {
            outlineCtx.clip(to: armMaskShape, options: .inverse)
        }
        outlineCtx.stroke(
            body,
            with: .color(OrangeTabby.ink),
            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        )
    }

    // MARK: - Unified Seamless Limbs

    private static func drawLimb(
        _ limb: VoidCatLimb,
        orange: Bool,
        torsoPath: CGPath,
        precomputedSampled: VoidCatLimb.SampledLimb? = nil,
        precomputedShape: CGPath? = nil,
        in ctx: VoidCatCanvasContext
    ) {
        let sampled = precomputedSampled ?? limb.sampled()
        let shape = precomputedShape ?? sampled.silhouettePath

        if !orange {
            ctx.fill(shape, with: .color(.black))
            let blackStyle = StrokeStyle(lineWidth: Self.blackOutlineWidth, lineCap: .round, lineJoin: .round)
            if limb.isFar {
                ctx.stroke(shape, with: .color(Self.blackOutlineFarColor), style: blackStyle)
            } else {
                // Full continuous anatomical open-root contour (matching Orange Tabby's clear arm/leg separation!)
                ctx.stroke(
                    sampled.openContourPath(leftStart: limb.leftStrokeStartT, rightStart: limb.rightStrokeStartT),
                    with: .color(Self.blackOutlineStrokeColor),
                    style: blackStyle
                )
            }
            drawBlackPawDetails(limb, silhouette: shape, in: ctx)
            return
        }

        ctx.fill(shape, with: .color(OrangeTabby.fur))

        var limbClip = ctx
        limbClip.clip(to: shape)

        let limbMarks = CGMutablePath()
        if limb.stripeCount >= 2 {
            for (t, depth) in [(CGFloat(0.36), CGFloat(0.54)), (CGFloat(0.58), CGFloat(0.46))] {
                let c = limb.center(t)
                let n = limb.normal(t)
                let hw = limb.halfWidth(t)
                let side: CGFloat = abs(limb.tangent(t).y) > abs(limb.tangent(t).x) ? -1 : 1
                let root = CGPoint(x: c.x + side * n.x * (hw + 1.5), y: c.y + side * n.y * (hw + 1.5))
                let tip = CGPoint(x: c.x + side * n.x * hw * (1 - 2 * depth), y: c.y + side * n.y * hw * (1 - 2 * depth))
                VoidCatArtist.addTabbyMark(to: limbMarks, from: root, to: tip, width: 4.2, bend: -0.6)
            }
        } else {
            let t: CGFloat = 0.42
            let depth: CGFloat = 0.46
            let c = limb.center(t)
            let n = limb.normal(t)
            let hw = limb.halfWidth(t)
            let side: CGFloat = abs(limb.tangent(t).y) > abs(limb.tangent(t).x) ? -1 : 1
            let root = CGPoint(x: c.x + side * n.x * (hw + 1.5), y: c.y + side * n.y * (hw + 1.5))
            let tip = CGPoint(x: c.x + side * n.x * hw * (1 - 2 * depth), y: c.y + side * n.y * hw * (1 - 2 * depth))
            VoidCatArtist.addTabbyMark(to: limbMarks, from: root, to: tip, width: 4.2, bend: -0.6)
        }
        limbClip.fill(limbMarks, with: .color(OrangeTabby.stripe92))

        limbClip.fill(limb.sockPath, with: .color(OrangeTabby.cream))
        drawOrangePawDetails(limb, in: limbClip)

        if limb.isFar {
            limbClip.fill(shape, with: .color(OrangeTabby.stripe15))
        }

        let outlineStyle = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        if limb.isFar {
            ctx.stroke(shape, with: .color(OrangeTabby.ink), style: outlineStyle)
        } else {
            ctx.stroke(
                sampled.openContourPath(leftStart: limb.leftStrokeStartT, rightStart: limb.rightStrokeStartT),
                with: .color(OrangeTabby.ink),
                style: outlineStyle
            )
        }
    }

    /// Crisp dual-stroke comic motion-swish arcs right beside the reaching paw during peak mouse-snatch strikes!
    private static func drawSwatVFX(
        pose: VoidCatPose,
        limb: VoidCatLimb,
        orange: Bool,
        in ctx: VoidCatCanvasContext
    ) {
        let strength = CGFloat(min(max(pose.swatVFX, 0), 1)) * (1 - CGFloat(min(max(pose.carry, 0), 1)))
        guard strength > 0.08 else { return }

        let alpha = Double(smoothstep(0.08, 0.50, strength))
        let tip = limb.p3
        let tg = limb.tipTangent
        let n = CGPoint(x: -tg.y, y: tg.x)
        let arcDir: CGFloat = pose.pawSwatArc >= 0 ? 1.0 : -1.0

        let outerColor = orange
            ? OrangeTabby.ink
            : Color(red: 0.42, green: 0.24, blue: 0.88)
        let innerColor = orange
            ? OrangeTabby.cream
            : Color(red: 0.96, green: 0.94, blue: 1.00)
        let outerAlpha = (orange ? 0.86 : 0.92) * alpha
        let innerAlpha = (orange ? 0.96 : 0.98) * alpha

        let specs: [(dist: CGFloat, span: CGFloat, sideOffset: CGFloat, lineW: CGFloat)] = [
            (11.5, 13.0, 2.0, 1.55),
            (17.0, 10.0, 5.5, 1.25),
        ]
        for s in specs {
            let center = CGPoint(
                x: tip.x + tg.x * s.dist - n.x * arcDir * s.sideOffset,
                y: tip.y + tg.y * s.dist - n.y * arcDir * s.sideOffset
            )
            let p0 = CGPoint(
                x: center.x - n.x * s.span * 0.55 - tg.x * 3.5,
                y: center.y - n.y * s.span * 0.55 - tg.y * 3.5
            )
            let p1 = CGPoint(
                x: center.x + n.x * s.span * 0.65 - tg.x * 1.5,
                y: center.y + n.y * s.span * 0.65 - tg.y * 1.5
            )
            let ctrl = CGPoint(
                x: center.x + tg.x * 4.5,
                y: center.y + tg.y * 4.5
            )
            var swish = Path()
            swish.move(to: p0)
            swish.addQuadCurve(to: p1, control: ctrl)
            ctx.withOpacity(outerAlpha).stroke(swish, with: .color(outerColor), style: StrokeStyle(lineWidth: s.lineW + 1.5, lineCap: .round))
            ctx.withOpacity(innerAlpha).stroke(swish, with: .color(innerColor), style: StrokeStyle(lineWidth: s.lineW, lineCap: .round))
        }
    }

    private static func drawBlackPawDetails(_ limb: VoidCatLimb, silhouette: CGPath, in ctx: VoidCatCanvasContext) {
        let vis = limb.detailVisibility
        guard vis > 0.05 else { return }
        let angle = limb.tipAngle
        let r = limb.pawHalfWidth
        let tipBase = limb.p3

        var local = ctx
        local.clip(to: silhouette)
        local.translateBy(x: tipBase.x, y: tipBase.y)
        local.rotate(by: .radians(Double(angle)))

        let palm = smoothstep(0.26, 0.40, limb.effort)
        let toeFade = 1 - palm

        if toeFade > 0.02 {
            let toes = CGMutablePath()
            let tipX = r * limb.pawTipStretch * 0.90
            let innerX = r * 0.24
            toes.move(to: CGPoint(x: tipX, y: -r * 0.34))
            toes.addQuadCurve(
                to: CGPoint(x: innerX, y: -r * 0.26),
                control: CGPoint(x: (tipX + innerX) * 0.5, y: -r * 0.36)
            )
            toes.move(to: CGPoint(x: tipX, y: r * 0.34))
            toes.addQuadCurve(
                to: CGPoint(x: innerX, y: r * 0.26),
                control: CGPoint(x: (tipX + innerX) * 0.5, y: r * 0.36)
            )
            local.withOpacity(Double(0.74 * toeFade * vis * (limb.isFar ? 0.68 : 1.0))).stroke(
                toes,
                with: .color(Self.blackPawToeColor),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            )
        }

        if palm > 0.02 {
            let pads = CGMutablePath()
            pads.addEllipse(in: CGRect(x: -r * 0.35, y: -r * 0.34, width: r * 0.68, height: r * 0.68))
            let tr = r * 0.19
            pads.addEllipse(in: CGRect(x: 0.42 * r - tr, y: -0.42 * r - tr, width: tr * 2, height: tr * 2))
            pads.addEllipse(in: CGRect(x: 0.60 * r - tr, y: -tr, width: tr * 2, height: tr * 2))
            pads.addEllipse(in: CGRect(x: 0.42 * r - tr, y: 0.42 * r - tr, width: tr * 2, height: tr * 2))
            local.withOpacity(Double(0.94 * palm)).fill(pads, with: .color(Self.blackPawPadColor))
        }
    }

    private static func drawOrangePawDetails(_ limb: VoidCatLimb, in ctx: VoidCatCanvasContext) {
        let angle = limb.tipAngle
        let r = limb.pawHalfWidth
        let tipBase = limb.p3

        var local = ctx
        local.translateBy(x: tipBase.x, y: tipBase.y)
        local.rotate(by: .radians(Double(angle)))

        if limb.effort > 0.18 {
            let pads = CGMutablePath()
            pads.addEllipse(in: CGRect(x: -r * 0.35, y: -r * 0.34, width: r * 0.68, height: r * 0.68))
            let tr = r * 0.18
            pads.addEllipse(in: CGRect(x: 0.42 * r - tr, y: -0.42 * r - tr, width: tr * 2, height: tr * 2))
            pads.addEllipse(in: CGRect(x: 0.60 * r - tr, y: -tr, width: tr * 2, height: tr * 2))
            pads.addEllipse(in: CGRect(x: 0.42 * r - tr, y: 0.42 * r - tr, width: tr * 2, height: tr * 2))
            local.fill(pads, with: .color(OrangeTabby.nose88))
        } else {
            let toes = CGMutablePath()
            let tipX = r * limb.pawTipStretch * 0.92
            let innerX = r * 0.34
            toes.move(to: CGPoint(x: tipX, y: -r * 0.32))
            toes.addLine(to: CGPoint(x: innerX, y: -r * 0.24))
            toes.move(to: CGPoint(x: tipX, y: r * 0.32))
            toes.addLine(to: CGPoint(x: innerX, y: r * 0.24))
            local.stroke(
                toes,
                with: .color(OrangeTabby.ink72),
                style: StrokeStyle(lineWidth: 1.05, lineCap: .round)
            )
        }
    }

    // MARK: - Tail

    private static func drawTail(skel: VoidCatBodySkeleton, orange: Bool, in ctx: VoidCatCanvasContext) {
        let root = skel.tailRoot
        let c1 = skel.tailC1
        let c2 = skel.tailC2
        let tip = skel.tailTip

        var path = Path()
        path.move(to: root)
        path.addCurve(to: tip, control1: c1, control2: c2)

        let tailWidth: CGFloat = 13.5
        let round = StrokeStyle(lineWidth: tailWidth, lineCap: .round, lineJoin: .round)

        if !orange {
            ctx.stroke(
                path,
                with: .color(Self.blackOutlineColor.opacity(0.92)),
                style: StrokeStyle(lineWidth: tailWidth + Self.blackOutlineWidth * 2.0, lineCap: .round, lineJoin: .round)
            )
            ctx.stroke(path, with: .color(.black), style: round)
            return
        }

        ctx.stroke(
            path,
            with: .color(OrangeTabby.ink),
            style: StrokeStyle(lineWidth: tailWidth + 3.6, lineCap: .round, lineJoin: .round)
        )
        ctx.stroke(path, with: .color(OrangeTabby.fur), style: round)

        let outline = path.strokedPath(round)
        var clipped = ctx
        clipped.clip(to: outline)

        for t in [CGFloat(0.28), CGFloat(0.46), CGFloat(0.64)] {
            let pt = cubic(root, c1, c2, tip, t)
            let ahead = cubic(root, c1, c2, tip, min(1, t + 0.02))
            let behind = cubic(root, c1, c2, tip, max(0, t - 0.02))
            var tx = ahead.x - behind.x
            var ty = ahead.y - behind.y
            let len = max(0.001, hypot(tx, ty))
            tx /= len
            ty /= len
            let nx = -ty
            let ny = tx
            let reach = tailWidth * 0.72
            var band = Path()
            band.move(to: CGPoint(x: pt.x + nx * reach, y: pt.y + ny * reach))
            band.addLine(to: CGPoint(x: pt.x - nx * reach, y: pt.y - ny * reach))
            clipped.stroke(
                band,
                with: .color(OrangeTabby.stripe),
                style: StrokeStyle(lineWidth: 3.4, lineCap: .butt, lineJoin: .round)
            )
        }

        let tipStart: CGFloat = 0.82
        let tipRoot = cubic(root, c1, c2, tip, tipStart)
        let tipC1 = cubic(root, c1, c2, tip, tipStart + 0.06)
        var tipPath = Path()
        tipPath.move(to: tipRoot)
        tipPath.addCurve(to: tip, control1: tipC1, control2: tip)
        clipped.stroke(tipPath, with: .color(OrangeTabby.cream), style: round)
    }

    // MARK: - Math helpers

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private static func lerpPoint(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    static func cubicPoint(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        cubic(p0, p1, p2, p3, t)
    }

    private static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
        let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
        return CGPoint(x: x, y: y)
    }
}
