import Foundation
import CoreGraphics

/// Petting detection limited to the visible cat silhouette.
///
/// The smile used to be driven by SwiftUI onContinuousHover on the whole 196×180 cat slot,
/// and only looked at horizontal deltas. Any back-and-forth the slot received — on the belly,
/// the paws, or the transparent margin inside the slot — could start a smile, while a vertical
/// rub on the head itself was ignored.
///
/// This detector is fed the real cursor once per frame in panel coordinates (origin top-left)
/// and only accumulates a stroke while the cursor is inside the visible cat silhouette.
public struct VoidCatPettingDetector: Sendable {
    /// Ignore sub-pixel jitter.
    public static let minimumStep: Double = 1.6
    /// A single-frame jump larger than this is a pass-through, not a stroke.
    public static let jumpDistance: Double = 90
    /// Reversals older than this no longer count.
    public static let reversalWindow: Double = 1.3
    /// Samples farther apart than this start a fresh stroke.
    public static let maximumSampleGap: Double = 0.25
    public static let reversalsToTrigger = 2

    private var lastPoint: CGPoint?
    private var lastTime: Double?
    private var lastDX: Double = 0
    private var lastDY: Double = 0
    private var reversals: [Double] = []

    public init() {}

    /// Drop the accumulated stroke. Call when the cursor leaves the head or a drag begins.
    public mutating func reset() {
        lastPoint = nil
        lastTime = nil
        lastDX = 0
        lastDY = 0
        reversals.removeAll()
    }

    /// Observe one cursor sample in panel coordinates.
    /// Returns true on the sample that completes a back-and-forth pet on the head.
    @discardableResult
    public mutating func observe(
        panelPoint: CGPoint,
        time: Double,
        insideCat: Bool,
        dragging: Bool
    ) -> Bool {
        guard !dragging && insideCat else {
            reset()
            return false
        }

        guard let last = lastPoint, let previousTime = lastTime else {
            lastPoint = panelPoint
            lastTime = time
            return false
        }

        let gap = time - previousTime
        let dx = Double(panelPoint.x - last.x)
        let dy = Double(panelPoint.y - last.y)
        let distance = (dx * dx + dy * dy).squareRoot()

        if gap < 0 || gap > Self.maximumSampleGap || distance > Self.jumpDistance {
            // Re-entered after a gap, or crossed the head too fast to be a stroke.
            reversals.removeAll()
            lastDX = 0
            lastDY = 0
            lastPoint = panelPoint
            lastTime = time
            return false
        }

        // Keep the anchor until the cursor has moved far enough, so slow strokes still add up.
        guard distance >= Self.minimumStep else { return false }

        // A reversal is any change of direction past roughly a right angle,
        // so horizontal, vertical, and diagonal rubs all count.
        let previousLength = (lastDX * lastDX + lastDY * lastDY).squareRoot()
        if previousLength > 0 {
            let dot = (dx * lastDX + dy * lastDY) / (distance * previousLength)
            if dot < -0.25 {
                reversals.append(time)
            }
        }
        lastDX = dx
        lastDY = dy
        lastPoint = panelPoint
        lastTime = time

        reversals.removeAll { time - $0 > Self.reversalWindow }
        if reversals.count >= Self.reversalsToTrigger {
            reversals.removeAll()
            return true
        }
        return false
    }
}

extension VoidCatInteractionGeometry {
    /// Visible head used for petting: the skull plus the ears, in panel coordinates.
    /// Follows the docked edge, the current emerge lean, and the live head shift.
    /// The belly, paws, and empty slot margin are outside this region.
    public func containsPettingHead(_ panelPoint: CGPoint) -> Bool {
        guard panelPoint.x >= 0, panelPoint.y >= 0,
              panelPoint.x <= panelSize.width, panelPoint.y <= panelSize.height else {
            return false
        }
        let p = interiorPoint(panelPoint)
        let h = head
        let s = scale
        let hx = Double(h.x)
        let hy = Double(h.y)
        let x = Double(p.x)
        let y = Double(p.y)

        // Skull. Matches the drawn head (rx = 158 * 0.245, ry = 180 * 0.135) with a 1.5pt rim.
        let rx = (158.0 * 0.245 + 1.5) * s
        let ry = (180.0 * 0.135 + 1.5) * s
        if rx > 0, ry > 0 {
            let nx = (x - hx) / rx
            let ny = (y - hy) / ry
            if nx * nx + ny * ny <= 1 { return true }
        }

        // Ears rise above the skull. Stop at the crown so the band does not spill onto the cheeks.
        let earTop = hy - 54 * s
        let earBottom = hy - 6 * s
        if y >= earTop && y <= earBottom {
            let t = (y - earTop) / max(earBottom - earTop, 0.001)
            let half = (16 + 22 * t) * s
            if abs(x - hx) <= half { return true }
        }
        return false
    }
}

extension VoidCatInteractionGeometry {
    /// Visible cat silhouette for petting: head, ears, back, and belly.
    /// `containsCat` compares panel y with artwork coordinates that assume a canvas
    /// whose top is `panelHeight/2 - 90`. Compact panels are close to that, but the
    /// expanded shelf is much taller, so remap y before testing the silhouette.
    public func containsPettingBody(_ panelPoint: CGPoint, pawReach: Double = 0) -> Bool {
        let canvasTop = Double(panelSize.height) / 2 - 90
        let adjusted = CGPoint(x: panelPoint.x, y: panelPoint.y - CGFloat(canvasTop))
        let canvas = VoidCatInteractionGeometry(
            panelSize: CGSize(width: panelSize.width, height: 180),
            edgeSide: edgeSide,
            emerge: emerge,
            belly: belly,
            headShiftX: headShiftX,
            headShiftY: headShiftY,
            scale: scale
        )
        return canvas.containsCat(adjusted, pawReach: pawReach)
    }
}
