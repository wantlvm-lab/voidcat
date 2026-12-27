import Foundation
import CoreGraphics
import VoidCatCore

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("PASS \(name)")
    } else {
        failures += 1
        print("FAIL \(name) \(detail)")
    }
}

func geometry(side: VoidEdgeSide, emerge: Double, panel: CGSize = CGSize(width: 200, height: 188)) -> VoidCatInteractionGeometry {
    VoidCatInteractionGeometry(panelSize: panel, edgeSide: side, emerge: emerge)
}

func headCenter(_ geo: VoidCatInteractionGeometry) -> CGPoint {
    geo.panelPoint(geo.head)
}

/// Back-and-forth along one axis, staying inside a small radius.
func stroke(
    around center: CGPoint,
    axis: String,
    amplitude: CGFloat,
    cycles: Int,
    geo: VoidCatInteractionGeometry,
    dragging: Bool = false,
    startTime: Double = 0
) -> (triggered: Bool, detector: VoidCatPettingDetector, time: Double) {
    var detector = VoidCatPettingDetector()
    var time = startTime
    var triggered = false
    let steps = 6
    for _ in 0..<cycles {
        for direction in [CGFloat(1), CGFloat(-1)] {
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let offset = direction * amplitude * (2 * t - 1)
                let p: CGPoint
                if axis == "x" {
                    p = CGPoint(x: center.x + offset, y: center.y)
                } else {
                    p = CGPoint(x: center.x, y: center.y + offset)
                }
                time += 1.0 / 60.0
                if detector.observe(panelPoint: p, time: time, insideCat: geo.containsPettingBody(p), dragging: dragging) {
                    triggered = true
                }
            }
        }
    }
    return (triggered, detector, time)
}

let sides: [VoidEdgeSide] = [.right, .left]
let emerges: [Double] = [0.24, 0.62, 1.0]

for side in sides {
    for emerge in emerges {
        let geo = geometry(side: side, emerge: emerge)
        let head = headCenter(geo)
        let label = "\(side) emerge \(emerge)"

        check("head center is pettable \(label)", geo.containsPettingHead(head))

        let vertical = stroke(around: head, axis: "y", amplitude: 8, cycles: 3, geo: geo)
        check("vertical pet on head triggers \(label)", vertical.triggered)

        let horizontal = stroke(around: head, axis: "x", amplitude: 10, cycles: 3, geo: geo)
        check("horizontal pet on head triggers \(label)", horizontal.triggered)

        // Belly: well below the chin.
        let belly = CGPoint(x: side == .left ? 8 : geo.panelSize.width - 8, y: geo.head.y + 46)
        check("belly is inside cat \(label)", geo.containsPettingBody(belly), "belly=\(belly) head=\(head)")
        let bellyStroke = stroke(around: belly, axis: "y", amplitude: 10, cycles: 4, geo: geo)
        check("vertical rub on belly triggers \(label)", bellyStroke.triggered)

        // Blank area toward the interior, beside the cat.
        let blankInterior = CGPoint(x: geo.head.x + 78, y: geo.head.y + 8)
        let blank = geo.panelPoint(blankInterior)
        check("interior blank is outside cat \(label)", !geo.containsPettingBody(blank), "blank=\(blank)")
        let blankStroke = stroke(around: blank, axis: "y", amplitude: 12, cycles: 4, geo: geo)
        check("vertical shake on blank does not trigger \(label)", !blankStroke.triggered)

        // Far away, including points outside the panel.
        let far = CGPoint(x: side == .right ? 20 : geo.panelSize.width - 20, y: geo.panelSize.height - 8)
        let farStroke = stroke(around: far, axis: "y", amplitude: 14, cycles: 4, geo: geo)
        check("far vertical shake does not trigger \(label)", !farStroke.triggered)

        // Shake far away, then pass across the head once. Must not fire.
        var detector = VoidCatPettingDetector()
        var time = 0.0
        var fired = false
        for i in 0..<16 {
            let y = far.y + CGFloat((i % 2 == 0) ? -12 : 12)
            time += 1.0 / 60.0
            if detector.observe(panelPoint: CGPoint(x: far.x, y: y), time: time, insideCat: geo.containsPettingBody(CGPoint(x: far.x, y: y)), dragging: false) {
                fired = true
            }
        }
        // One pass through the head, no reversal.
        for i in 0..<5 {
            let p = CGPoint(x: head.x + CGFloat(i - 2) * 4, y: head.y)
            time += 1.0 / 60.0
            if detector.observe(panelPoint: p, time: time, insideCat: geo.containsPettingBody(p), dragging: false) {
                fired = true
            }
        }
        check("far shake then brief head pass does not trigger \(label)", !fired)

        // Dragging on the head must not trigger.
        let dragged = stroke(around: head, axis: "y", amplitude: 8, cycles: 4, geo: geo, dragging: true)
        check("drag on head does not trigger \(label)", !dragged.triggered)

        // Leaving the head clears progress: one reversal on the head, leave, return, one more reversal is not enough
        // if the earlier reversal was cleared. Do a single reversal, leave, then a single reversal.
        var partial = VoidCatPettingDetector()
        time = 0
        fired = false
        let path1: [CGPoint] = [
            CGPoint(x: head.x, y: head.y - 6),
            CGPoint(x: head.x, y: head.y + 6),
            CGPoint(x: head.x, y: head.y - 6)
        ]
        for p in path1 {
            time += 1.0 / 60.0
            if partial.observe(panelPoint: p, time: time, insideCat: geo.containsPettingBody(p), dragging: false) { fired = true }
        }
        time += 1.0 / 60.0
        if partial.observe(panelPoint: blank, time: time, insideCat: geo.containsPettingBody(blank), dragging: false) { fired = true }
        let path2: [CGPoint] = [
            CGPoint(x: head.x, y: head.y + 6),
            CGPoint(x: head.x, y: head.y - 6)
        ]
        for p in path2 {
            time += 1.0 / 60.0
            if partial.observe(panelPoint: p, time: time, insideCat: geo.containsPettingBody(p), dragging: false) { fired = true }
        }
        check("leaving cat clears partial stroke \(label)", !fired)
    }
}

// Left and right head centers should be mirrors of each other on the same panel.
do {
    let panel = CGSize(width: 200, height: 188)
    let right = geometry(side: .right, emerge: 0.24, panel: panel)
    let left = geometry(side: .left, emerge: 0.24, panel: panel)
    let rh = headCenter(right)
    let lh = headCenter(left)
    check("left/right head centers mirror", abs((panel.width - rh.x) - lh.x) < 0.01 && abs(rh.y - lh.y) < 0.01,
          "right=\(rh) left=\(lh)")
}

// Expanded panel: head stays docked to the edge and vertically centered.
do {
    let panel = CGSize(width: 386, height: 432)
    for side in sides {
        let geo = geometry(side: side, emerge: 0.5, panel: panel)
        let head = headCenter(geo)
        check("expanded panel head pettable \(side)", geo.containsPettingHead(head))
        let vertical = stroke(around: head, axis: "y", amplitude: 8, cycles: 3, geo: geo)
        check("expanded panel vertical pet \(side)", vertical.triggered)
        let below = CGPoint(x: side == .left ? 8 : geo.panelSize.width - 8, y: geo.head.y + 40)
        let bellyStroke = stroke(around: below, axis: "y", amplitude: 10, cycles: 4, geo: geo)
        check("expanded panel belly rub triggers \(side)", bellyStroke.triggered)
    }
}


// Diagonal rub on the body.
do {
    for side in sides {
        let geo = geometry(side: side, emerge: 0.24)
        let head = headCenter(geo)
        let body = CGPoint(x: side == .left ? 10 : geo.panelSize.width - 10, y: geo.head.y + 36)
        check("body point inside cat \(side)", geo.containsPettingBody(body), "body=\(body)")
        var detector = VoidCatPettingDetector()
        var time = 0.0
        var fired = false
        let sign: CGFloat = 1
        for _ in 0..<4 {
            for direction in [CGFloat(1), CGFloat(-1)] {
                for i in 1...6 {
                    let t = CGFloat(i) / 6
                    let offset = direction * 5 * (2 * t - 1)
                    let p = CGPoint(x: body.x + offset * sign, y: body.y + offset)
                    time += 1.0 / 60.0
                    if detector.observe(panelPoint: p, time: time, insideCat: geo.containsPettingBody(p), dragging: false) {
                        fired = true
                    }
                }
            }
        }
        check("diagonal rub on body triggers \(side)", fired)
        _ = head
    }
}

if failures == 0 {
    print("ALL PASSED")
} else {
    print("FAILURES \(failures)")
    exit(1)
}
