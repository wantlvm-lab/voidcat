import Foundation
import CoreGraphics

/// Shared interaction geometry. Panel coordinates have their origin at the top-left.
/// Interior coordinates measure horizontal distance inward from the docked screen edge.
public struct VoidCatInteractionGeometry: Sendable {
    public var panelSize: CGSize
    public var edgeSide: VoidEdgeSide
    public var emerge: Double
    public var belly: Double
    public var headShiftX: Double
    public var headShiftY: Double
    public var scale: Double

    public init(
        panelSize: CGSize,
        edgeSide: VoidEdgeSide,
        emerge: Double = 0.24,
        belly: Double = 0,
        headShiftX: Double = 0,
        headShiftY: Double = 0,
        scale: Double = 1
    ) {
        self.panelSize = panelSize
        self.edgeSide = edgeSide
        self.emerge = emerge
        self.belly = belly
        self.headShiftX = headShiftX
        self.headShiftY = headShiftY
        self.scale = scale
    }

    public static let frontMargin: Double = 18
    /// Tucked peek level while shyly dodging a close-range hover (paws tucked, solid opaque).
    public static let emptyRestingEmerge: Double = 0.22
    /// Normal outstretched resting peek used to anchor the close-range dodge trigger zone.
    public static let emptyDodgeTriggerEmerge: Double = 0.36
    /// Horizontal tuck offset toward the docked bezel while shyly dodging a close-range hover.
    public static let emptyDodgeTuckOffset: Double = 44.0
    /// Keep the cat 100% opaque while dodging (no ghost transparency).
    public static let emptyDodgeOpacity: Double = 1.0

    private var lean: Double {
        let e = max(0, min(1, emerge))
        let t = max(0, min(1, (e - 0.04) / 0.92))
        return t * t * (3 - 2 * t)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    public var head: CGPoint {
        let l = lean
        let w = 158.0
        let h = 180.0
        let shift = lerp(w * 0.28, w * 0.02, l)
        let hx = shift + lerp(w * 0.56, w * 0.42, l) + headShiftX
        let hy = lerp(h * 0.41, h * 0.37, l) + headShiftY
        return CGPoint(x: (w - hx) * scale, y: Double(panelSize.height) / 2 + (hy - h / 2) * scale)
    }

    public var mouth: CGPoint {
        let h = head
        return CGPoint(x: h.x + 0.015 * 158 * scale, y: h.y + 0.068 * 180 * scale)
    }

    public func interiorPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: edgeSide == .left ? p.x : panelSize.width - p.x, y: p.y)
    }

    public func panelPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: edgeSide == .left ? p.x : panelSize.width - p.x, y: p.y)
    }

    private func ellipse(_ p: CGPoint, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> Bool {
        guard rx > 0, ry > 0 else { return false }
        let x = (Double(p.x) - cx) / rx
        let y = (Double(p.y) - cy) / ry
        return x * x + y * y <= 1
    }

    private func insidePanel(_ p: CGPoint) -> Bool {
        p.x >= 0 && p.y >= 0 && p.x <= panelSize.width && p.y <= panelSize.height
    }

    /// Compact drop target covering the face and mouth, extending 18pt beyond the front cheek.
    public func containsDrop(_ panelPoint: CGPoint) -> Bool {
        guard insidePanel(panelPoint) else { return false }
        let p = interiorPoint(panelPoint)
        let h = head
        let centerOffset = 3.0
        let rx = 158.0 * 0.245 + Self.frontMargin - centerOffset
        return ellipse(p, Double(h.x) + centerOffset * scale, Double(h.y) + 6 * scale, rx * scale, 38 * scale)
    }

    /// The visible face itself, used when the cat leans forward during inhalation.
    public func containsFace(_ panelPoint: CGPoint) -> Bool {
        guard insidePanel(panelPoint) else { return false }
        let p = interiorPoint(panelPoint)
        let h = head
        return ellipse(p, Double(h.x), Double(h.y) + 2 * scale, 158 * 0.245 * scale, 180 * 0.15 * scale)
    }

    /// Approximate visible silhouette for ordinary clicks. Transparent surroundings pass through.
    public func containsCat(
        _ panelPoint: CGPoint,
        pawReach: Double = 0,
        pawAimY: Double = 0,
        pawSwatArc: Double = 0
    ) -> Bool {
        guard insidePanel(panelPoint) else { return false }
        let p = interiorPoint(panelPoint)
        let h = head
        let s = scale
        let x = Double(p.x)
        let y = Double(p.y)
        let hx = Double(h.x)
        let hy = Double(h.y)

        if ellipse(p, hx, hy, (38.7 + 3) * s, (25.5 + 3) * s) { return true }

        // Ears rise above the head.
        let earTop = hy - 55 * s
        let earBottom = hy - 8 * s
        if y >= earTop && y <= earBottom {
            let t = (y - earTop) / (earBottom - earTop)
            let half = (25 + 14 * t) * s
            if abs(x - hx) <= half { return true }
        }

        // Body: sample the same front chest curve used by the artist.
        let w = 158.0
        let hh = 180.0
        let b = min(max(belly, 0), 1.35)
        let bulge = b * w * 0.20
        let drop = b * hh * 0.075
        let l = lean

        // Canonical coordinates increase toward the right screen edge.
        let cx = w - hx / s
        let cy = hy / s
        let p0 = (cx - w * 0.10, cy + hh * 0.08)
        let p1 = (lerp(cx - w * 0.06, cx - w * 0.16, l) - bulge * 0.75, lerp(cy + hh * 0.20, cy + hh * 0.25, l) + drop * 0.25)
        let p2 = (lerp(w * 0.68, w * 0.36, l) - bulge * 1.35, lerp(hh * 0.74, hh * 0.80, l) + drop)
        let p3 = (w + 38, min(hh * 0.97, lerp(hh * 0.88, hh * 0.90, l) + drop))
        let nape = (cx + w * 0.15, cy + hh * 0.03)
        let back = (w + 38, lerp(hh * 0.45, hh * 0.43, l))

        var polygon: [(Double, Double)] = []
        for i in 0...24 {
            let t = Double(i) / 24
            let u = 1 - t
            let a = u * u * u, bb = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            polygon.append((a * p0.0 + bb * p1.0 + c * p2.0 + d * p3.0,
                            a * p0.1 + bb * p1.1 + c * p2.1 + d * p3.1))
        }
        polygon.append(back)
        polygon.append(nape)

        let qx = w - x / s
        let qy = y / s
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], c = polygon[j]
            if (a.1 > qy) != (c.1 > qy) {
                let cross = (c.0 - a.0) * (qy - a.1) / (c.1 - a.1) + a.0
                if qx < cross { inside.toggle() }
            }
            j = i
        }
        if inside { return true }

        // Curled under-belly docked J-tail peeking out from behind the screen edge.
        let tailBase = (w + 6.0, min(hh * 0.94, cy + 102.0 + b * 6.0))
        let tailTip = (cx + 10.0 - b * 11.0, min(hh * 0.88, cy + 78.0 + b * 5.0))
        let tvx = tailTip.0 - tailBase.0, tvy = tailTip.1 - tailBase.1
        let tLen2 = tvx * tvx + tvy * tvy
        if tLen2 > 0 {
            let tt = max(0, min(1, ((qx - tailBase.0) * tvx + (qy - tailBase.1) * tvy) / tLen2))
            let tdx = qx - (tailBase.0 + tvx * tt), tdy = qy - (tailBase.1 + tvy * tt)
            if tdx * tdx + tdy * tdy <= 9.5 * 9.5 { return true }
        }

        // Extended far foreleg (following live vertical pawAimY / overhead swat arc) stays clickable & pettable.
        if pawReach > 0.03 {
            let rawReach = max(0, min(1, (pawReach - 0.06) / 0.90))
            let reach = pow(rawReach, 0.58)
            let shoulderY = cy + hh * (0.255 + 0.016 * min(b, 1)) - pawSwatArc * 5.0
            var anchor = p0
            var best = Double.greatestFiniteMagnitude
            for q in polygon.prefix(17) {
                if abs(q.1 - shoulderY) < best {
                    best = abs(q.1 - shoulderY)
                    anchor = q
                }
            }
            let start = (anchor.0 + w * 0.04, anchor.1)
            let armLen = lerp(6.0, w * 0.34, reach)
            let aimAngle = .pi - pawAimY * 0.42 - pawSwatArc * 0.38
            let end = (start.0 + cos(aimAngle) * armLen, start.1 + sin(aimAngle) * armLen)
            let vx = end.0 - start.0, vy = end.1 - start.1
            let len2 = vx * vx + vy * vy
            let t = len2 > 0 ? max(0, min(1, ((qx - start.0) * vx + (qy - start.1) * vy) / len2)) : 0
            let dx = qx - (start.0 + vx * t), dy = qy - (start.1 + vy * t)
            if dx * dx + dy * dy <= 11.5 * 11.5 { return true }
        }
        return false
    }

    /// Invariant close-range hover trigger zone anchored to the normal outstretched empty silhouette
    /// (independent of live dodge tuck) so ducking away from the cursor never oscillates.
    public func containsEmptyDodgeZone(_ panelPoint: CGPoint, padding: Double = 10) -> Bool {
        guard insidePanel(panelPoint) else { return false }
        let rest = VoidCatInteractionGeometry(
            panelSize: panelSize,
            edgeSide: edgeSide,
            emerge: Self.emptyDodgeTriggerEmerge,
            belly: 0,
            headShiftX: 0,
            headShiftY: 0,
            scale: scale
        )
        if rest.containsCat(panelPoint, pawReach: 0.74) {
            return true
        }
        let p = rest.interiorPoint(panelPoint)
        let h = rest.head
        let s = scale
        let pad = max(0, padding) * s

        // Head + ears envelope (slightly padded so dodging starts right as the cursor nears the cat).
        if ellipse(p, Double(h.x), Double(h.y), (38.7 + 4) * s + pad, (25.5 + 4) * s + pad) {
            return true
        }
        let x = Double(p.x)
        let y = Double(p.y)
        let earTop = Double(h.y) - 55 * s - pad
        let earBottom = Double(h.y) + 64 * s + pad
        // Covers the cheek and resting outstretched paw (~105pt from bezel) plus small padding,
        // without triggering when the cursor is further out on the desktop.
        let frontEdge = Double(h.x) + 62 * s + pad
        return x >= 0 && x <= frontEdge && y >= earTop && y <= earBottom
    }

    /// Aspect-preserving drag thumbnail. Never enlarges an already smaller preview.
    public static func thumbnailSize(for original: CGSize, maxSide: CGFloat = 40) -> CGSize? {
        let w = original.width, h = original.height
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return nil }
        let factor = min(1, maxSide / max(w, h))
        return CGSize(width: max(1, w * factor), height: max(1, h * factor))
    }

    /// Place the thumbnail in front of and slightly below the mouth, leaving the eyes visible.
    public func thumbnailFrame(original: CGSize, index: Int = 0) -> CGRect? {
        guard let size = Self.thumbnailSize(for: original) else { return nil }
        let h = head
        let m = mouth
        let offset = CGFloat(min(max(index, 0), 3)) * 3
        var x = h.x + CGFloat(40 * scale) + offset
        var y = m.y + CGFloat(2 * scale) + offset
        x = max(0, min(x, panelSize.width - size.width))
        y = max(0, min(y, panelSize.height - size.height))
        let left = edgeSide == .left ? x : panelSize.width - x - size.width
        return CGRect(x: left, y: y, width: size.width, height: size.height)
    }
}
