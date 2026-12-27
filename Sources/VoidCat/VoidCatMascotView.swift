import SwiftUI
import AppKit
import VoidCatCore

enum VoidCatMascotState: Equatable {
    case idle
    case swallowing
    case spitting
}

/// Shared lightweight bridge between AppKit (panel geometry, vertical drags) and the SwiftUI cat rig.
@MainActor
enum CatPointerTracker {
    /// Current edge panel frame in AppKit screen coordinates (origin bottom-left).
    static var panelFrame: NSRect = .zero
    static var edgeSide: VoidEdgeSide = .right
    /// True in --render-snapshots headless mode: no live mouse reads, deterministic poses.
    static var headless: Bool = false
    /// Smoothed vertical drag velocity (pt per event-frame, positive = moving down).
    static var verticalDragVelocity: CGFloat = 0
    static var isVerticalDragging: Bool = false
    /// True while the cat has been pulled off the docked edge and is held by the scruff.
    static var carryActive: Bool = false
    /// Horizontal pointer speed in pt/s, positive when moving right. Drives the pendulum.
    static var carryVelocityX: CGFloat = 0
    static var carryVelocityTime: TimeInterval = 0
    /// Headless snapshot overrides.
    static var snapshotCarry: Double = 0
    static var snapshotSwing: Double = 0

    static let slotWidth: CGFloat = 196
    static let slotHeight: CGFloat = 180

    static var currentPose = VoidCatPose(emerge: 0.24)
    private static var dragBaseline: Int = NSPasteboard(name: .drag).changeCount
    private static var anchorPose: VoidCatPose?
    private(set) static var externalDragActive = false

    /// A pressed button alone is not a drag. Require a new system dragging pasteboard session.
    static func refreshDragDetection() {
        guard !headless else { return }
        let pb = NSPasteboard(name: .drag)
        let leftDown = (NSEvent.pressedMouseButtons & 1) != 0
        guard leftDown else {
            dragBaseline = pb.changeCount
            anchorPose = nil
            externalDragActive = false
            return
        }
        if anchorPose == nil { anchorPose = currentPose }
        guard !VoidDragCoordinator.isInternalDrag, !isVerticalDragging,
              pb.changeCount != dragBaseline else {
            externalDragActive = false
            return
        }
        let types = pb.types ?? []
        externalDragActive = types.contains { EdgeDropTypes.supported.contains($0) }
    }

    static func beginPointerPress() {
        guard !headless else { return }
        dragBaseline = NSPasteboard(name: .drag).changeCount
        externalDragActive = false
        anchorPose = currentPose
    }

    static func geometry(panelSize: CGSize, pose: VoidCatPose? = nil) -> VoidCatInteractionGeometry {
        let p = pose ?? currentPose
        return VoidCatInteractionGeometry(
            panelSize: panelSize,
            edgeSide: edgeSide,
            emerge: p.emerge,
            belly: p.belly,
            headShiftX: p.headShiftX,
            headShiftY: p.headShiftY
        )
    }

    /// Keep the entry zone stable while the cat leans forward to inhale.
    static func acceptsDrop(_ point: CGPoint, panelSize: CGSize) -> Bool {
        let current = geometry(panelSize: panelSize)
        if let anchor = anchorPose {
            return geometry(panelSize: panelSize, pose: anchor).containsDrop(point)
                || current.containsFace(point)
        }
        return current.containsDrop(point)
    }

    static func noteVerticalDrag(deltaY: CGFloat) {
        isVerticalDragging = true
        verticalDragVelocity = verticalDragVelocity * 0.6 + deltaY * 0.4
    }

    static func endVerticalDrag() {
        isVerticalDragging = false
    }
}

/// One damped spring channel (value + velocity), integrated with real dt.
struct RigSpring {
    var value: Double
    var velocity: Double = 0
    var target: Double

    init(_ v: Double) {
        value = v
        target = v
    }

    mutating func step(dt: Double, omega: Double, zeta: Double) {
        let steps = max(1, Int((dt / (1.0 / 120.0)).rounded(.up)))
        let h = dt / Double(steps)
        for _ in 0..<steps {
            let accel = -2.0 * zeta * omega * velocity - omega * omega * (value - target)
            velocity += accel * h
            value += velocity * h
        }
    }

    mutating func snap() {
        value = target
        velocity = 0
    }
}

/// Snapshot of all rig parameters handed to the Canvas each frame.
struct VoidCatPose {
    var emerge: Double = 0
    var pawReach: Double = 0
    var effort: Double = 0
    var pawAimY: Double = 0
    var strainPhase: Double = 0
    var burpProgress: Double = 0
    var squashX: Double = 1
    var squashY: Double = 1
    var belly: Double = 0
    var headTilt: Double = 0
    var headShiftX: Double = 0
    var headShiftY: Double = 0
    var eyeWide: Double = 0
    var blink: Double = 0
    var purr: Double = 0
    var earPerk: Double = 0
    var earTwitch: Double = 0
    var mouthOpen: Double = 0
    var tailSway: Double = 0
    var dragTilt: Double = 0
    var breath: Double = 0
    var pupilX: Double = 0
    var pupilY: Double = 0
    var vortexAngle: Double = 0
    var suctionPhase: Double = 0
    var puffPhase: Double = 0
    var catStyle: VoidCatStyle = .classicBlack
    /// 0 = docked peek, 1 = fully lifted by the scruff.
    var carry: Double = 0
    /// Pendulum angle in degrees around the scruff.
    var carrySwing: Double = 0
}

/// 60fps physics controller for the single unified VoidCat rig.
@MainActor
final class VoidCatRigController: ObservableObject {
    // Inputs (plain values written by the view; no publishing needed because TimelineView redraws every frame)
    var shelfOpen = false
    var dragTargeted = false
    var swallowPulse = false
    var hovered = false
    var edgeSide: VoidEdgeSide = .right
    var itemCount: Int = 0

    private var emerge = RigSpring(0.24)
    private var pawReach = RigSpring(0)
    private var effort = RigSpring(0)
    private var squash = RigSpring(0)      // + = squashed wide, - = stretched tall
    private var belly = RigSpring(0)
    private var headTilt = RigSpring(0)
    private var eyeWide = RigSpring(0)
    private var earPerk = RigSpring(0)
    private var mouth = RigSpring(0)
    private var purr = RigSpring(0)
    private var pupilX = RigSpring(0)
    private var pupilY = RigSpring(0)
    private var proximity = RigSpring(0)
    private var dragTilt = RigSpring(0)
    private var carry = RigSpring(0)
    private var carrySwing = RigSpring(0)

    private var lastDate: Date?
    private var clock: Double = 0
    private var tailPhase: Double = 0
    private var vortexAngle: Double = 0
    private var nextBlinkAt: Double = 2.4
    private var blinkStart: Double = -10
    private var nextTwitchAt: Double = 4.5
    private var twitchStart: Double = -10

    private var lastSwallowTrigger: Int?
    private var lastClearTrigger: Int?
    private var digestAt: Double = -10
    private var lastShelfOpen: Bool?
    private var gulpAt: Double = -10
    private var swallowInhaleUntil: Double = -10
    private var lastDragApproachAt: Double = -10
    private var spitAt: Double = -10
    private var suckAt: Double = -10
    private var burpAt: Double = -10
    private var hasBurpedForFull: Bool = false

    // Petting detection. Sampled from the real cursor each frame and limited to the visible cat body.
    private var petting = VoidCatPettingDetector()
    private var purrUntil: Double = -10

    /// Called on click/poke: immediate squash-and-stretch impulse.
    func poke() {
        squash.velocity += 7.5
        earPerk.velocity += 6
    }

    /// Sample the cursor in panel coordinates and smile only for a stroke on the visible cat body.
    private func updatePetting() {
        guard !CatPointerTracker.headless, CatPointerTracker.panelFrame != .zero else {
            petting.reset()
            return
        }
        let frame = CatPointerTracker.panelFrame
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
        // Drawing applies 85% of the pose head shift; match that so the hit region stays on the visible head.
        let pose = CatPointerTracker.currentPose
        let geometry = VoidCatInteractionGeometry(
            panelSize: frame.size,
            edgeSide: edgeSide,
            emerge: emerge.value,
            belly: belly.value,
            headShiftX: pose.headShiftX * 0.85,
            headShiftY: pose.headShiftY * 0.85
        )
        let buttonsDown = NSEvent.pressedMouseButtons != 0
        let dragging = buttonsDown
            || dragTargeted
            || CatPointerTracker.externalDragActive
            || CatPointerTracker.isVerticalDragging
            || VoidDragCoordinator.isInternalDrag
        let insideCat = geometry.containsPettingBody(point, pawReach: pawReach.value)
        if petting.observe(panelPoint: point, time: clock, insideCat: insideCat, dragging: dragging) {
            purrUntil = clock + 1.4
        }
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }

    /// Advances the simulation to `date` and returns the pose to draw.
    func advance(to date: Date, swallowTrigger: Int, clearTrigger: Int = 0) -> VoidCatPose {
        let headless = CatPointerTracker.headless
        var dt: Double = 0
        if let last = lastDate {
            dt = date.timeIntervalSince(last)
        }
        lastDate = date
        dt = min(max(dt, 0), 1.0 / 30.0)
        if headless { dt = 0 }
        clock += dt

        // Event detection -------------------------------------------------
        if itemCount < 6 {
            hasBurpedForFull = false
        }
        if let prev = lastSwallowTrigger, swallowTrigger != prev {
            let fromDragDrop = dragTargeted || (clock - lastDragApproachAt < 0.45)
            if fromDragDrop {
                // Mouth was already open inhaling the dragged file: gulp shut immediately with zero second inhale
                swallowInhaleUntil = -10
                gulpAt = clock
            } else {
                // Clipboard / screenshot swallow: one crisp inhale then gulp shut
                swallowInhaleUntil = clock + 0.24
                gulpAt = clock + 0.24
            }
            squash.velocity += 5.0
            belly.velocity += 9.0
            // Trigger burp ONLY on the first moment VoidCat reaches 6 items (not on 7th+ or open/close)
            if itemCount >= 6 && !hasBurpedForFull {
                hasBurpedForFull = true
                burpAt = gulpAt + 0.18
            }
        } else if lastSwallowTrigger == nil && itemCount >= 6 {
            // Already >= 6 on app launch: mark as already burped so it doesn't fire unexpectedly
            hasBurpedForFull = true
        }
        lastSwallowTrigger = swallowTrigger

        if let prev = lastClearTrigger, clearTrigger != prev {
            // Satisfied digestion: cancel any open-mouth/suction/spit/burp and play a happy slim-down wiggle!
            digestAt = clock
            spitAt = -10
            suckAt = -10
            swallowInhaleUntil = -10
            burpAt = -10
            hasBurpedForFull = false
            squash.velocity += 6.5
            belly.velocity -= 8.0
            earPerk.velocity += 4.5
        }
        lastClearTrigger = clearTrigger

        if let prev = lastShelfOpen, shelfOpen != prev {
            if shelfOpen {
                if itemCount > 0 {
                    spitAt = clock
                    squash.velocity -= 4.8
                }
            } else {
                if itemCount > 0 {
                    suckAt = clock
                    gulpAt = clock + 0.34
                }
                squash.velocity += 3.2
            }
        }
        lastShelfOpen = shelfOpen

        // Live pointer ----------------------------------------------------
        var dist: Double = 10_000
        var toMouseX: Double = 0   // interior-space, + = toward screen interior
        var toMouseY: Double = 0   // canvas-space, + = down
        var screenWidth: Double = 1440.0
        if !headless && CatPointerTracker.panelFrame != .zero {
            let mouse = NSEvent.mouseLocation
            let head = headScreenPoint()
            let dxScreen = Double(mouse.x - head.x)
            let dyScreen = Double(mouse.y - head.y)
            dist = (dxScreen * dxScreen + dyScreen * dyScreen).squareRoot()
            let interiorSign: Double = edgeSide == .right ? -1 : 1
            toMouseX = dxScreen * interiorSign
            toMouseY = -dyScreen
            if let screen = NSScreen.screens.first(where: { $0.frame.intersects(CatPointerTracker.panelFrame) }) ?? NSScreen.main {
                screenWidth = max(600.0, Double(screen.frame.width))
            }
        }

        let prox = max(0, min(1, 1 - dist / 260.0))
        proximity.target = hovered ? max(prox, 0.6) : prox

        // Screen-width-aware reach: never shrinks back when near; leans out smoothly as cursor crosses the screen,
        // and triggers the straining expression only when cursor approaches the opposite screen edge!
        let acrossRatio: Double = (!headless && !shelfOpen && !hovered)
            ? Self.clamp(toMouseX / screenWidth, 0.0, 1.0)
            : 0.0
        let farPeek: Double = Self.clamp((acrossRatio - 0.14) / 0.74, 0.0, 1.0)
        let oppositeEdgeEffort: Double = Self.clamp((acrossRatio - 0.78) / 0.17, 0.0, 1.0)

        // Only an actual external drag immediately in front of the face or mouth triggers inhalation.
        var approachActive = false
        if !headless && CatPointerTracker.panelFrame != .zero {
            CatPointerTracker.refreshDragDetection()
            let frame = CatPointerTracker.panelFrame
            let mouse = NSEvent.mouseLocation
            let point = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
            approachActive = CatPointerTracker.externalDragActive
                && !CatPointerTracker.isVerticalDragging
                && CatPointerTracker.acceptsDrop(point, panelSize: frame.size)
        }
        var approach = 0.0
        if dragTargeted || approachActive {
            approach = 1.0
        }
        if dragTargeted || approach > 0.35 {
            lastDragApproachAt = clock
        }
        let sinceGulp = clock - gulpAt
        let isGulping = !headless && sinceGulp >= 0 && sinceGulp < 0.34
        let isOneShotInhale = !headless && clock < swallowInhaleUntil
        let swallowing = dragTargeted || isOneShotInhale || (!isGulping && approach > 0.05)
        let sinceSpit = clock - spitAt
        let sinceSuck = clock - suckAt
        let sinceBurp = clock - burpAt
        let isSuckingBack = !headless && !shelfOpen && sinceSuck >= 0 && sinceSuck < 0.34
        let isSpittingOut = !headless && shelfOpen && sinceSpit >= 0 && sinceSpit < 0.38
        let burpDuration = 2.20
        let burpT: Double = (!headless && sinceBurp >= 0 && sinceBurp < burpDuration) ? (sinceBurp / burpDuration) : 0.0
        let isBurping = burpT > 0.0
        let isBurpPending = !headless && burpAt > 0 && clock >= gulpAt && clock < burpAt
        let isBurpLocked = isBurpPending || isBurping
        let sinceDigest = clock - digestAt
        let digestDuration = 1.25
        let digestT: Double = (!headless && sinceDigest >= 0 && sinceDigest < digestDuration) ? (sinceDigest / digestDuration) : 0.0
        let isDigesting = digestT > 0.0

        // Targets ---------------------------------------------------------
        let basePeek = 0.24
        var emergeTarget: Double
        if isDigesting {
            // Satisfied digestion pose: stay comfortably visible while slimming down & squinting happily
            emergeTarget = 0.56
        } else if isBurpLocked {
            // Uninterruptible gulp -> burp sequence: stay steadily leaned out with zero default/idle animation in between!
            emergeTarget = shelfOpen ? 1.0 : 0.62
        } else if shelfOpen {
            emergeTarget = 1.0
        } else if isSuckingBack {
            // Stay leaned out while sucking orbiting miniatures back into the mouth!
            emergeTarget = 0.86
        } else if swallowing {
            emergeTarget = 0.62
        } else {
            // Stay at basePeek when mouse is near; lean further and further out as mouse moves away
            emergeTarget = basePeek + 0.52 * farPeek
        }
        emerge.target = min(1, emergeTarget)
        pawReach.target = (isBurpLocked || isDigesting) ? 0.0 : (shelfOpen ? 0.85 : ((swallowing || isSuckingBack) ? 0.0 : farPeek))
        effort.target = (!shelfOpen && !swallowing && !isSuckingBack && !isBurpLocked && !isDigesting) ? oppositeEdgeEffort : 0.0

        if isBurpLocked {
            eyeWide.target = isBurpPending ? 0.85 : 0.65
        } else if swallowing || isSuckingBack || isSpittingOut {
            eyeWide.target = 1.0
        } else if shelfOpen {
            eyeWide.target = 1.0
        } else if hovered {
            eyeWide.target = 0.58
        } else {
            eyeWide.target = max(0.35 * proximity.target, 0.55 * farPeek)
        }
        earPerk.target = isBurpLocked
            ? 0.55
            : min(
                1.2,
                (hovered ? 0.8 : 0)
                    + proximity.target * 0.5
                    + farPeek * 0.75
                    + ((swallowing || isSuckingBack) ? 1.0 : 0)
                    + (shelfOpen ? 0.35 : 0)
            )

        var mouthTarget = 0.0
        if isDigesting {
            // Digestion: mouth stays happily closed (:3), never opens to suck!
            mouthTarget = 0.0
        } else if isBurpPending {
            // Brief closed gulp right before burp (no other mouth motion)
            mouthTarget = 0.0
        } else if isBurping {
            // Uninterruptible 2.2s satisfied burp: gentle round 'o' mouth with soft two-beat puff
            if burpT < 0.78 {
                let env = sin((burpT / 0.78) * .pi)
                let pulse = 0.82 + 0.18 * sin(burpT * 10.5)
                mouthTarget = 0.46 * env * pulse
            }
        } else {
            if isSpittingOut {
                // Open mouth wide to spit miniatures onto the orbit, then close smoothly
                let p = sinceSpit / 0.38
                mouthTarget = max(mouthTarget, 0.92 * sin(min(1.0, p) * .pi))
            }
            if isSuckingBack {
                // Wide suction mouth while pulling miniatures back in
                mouthTarget = max(mouthTarget, 0.96)
            }
            if !isGulping && approach > 0.05 { mouthTarget = max(mouthTarget, 0.35 + 0.65 * approach) }
            if dragTargeted || isOneShotInhale { mouthTarget = 1.0 }
            if isGulping { mouthTarget = 0.0 } // gulp: mouth snaps shut cleanly with no second inhale
        }
        mouth.target = mouthTarget

        updatePetting()
        purr.target = (clock < purrUntil || (isBurping && burpT < 0.88) || (isDigesting && digestT < 0.85)) ? 1 : 0

        // Head tilt: playful on hover, crane forward when mouse is far away, recoil when spitting
        var tilt = 0.0
        if hovered { tilt += -6 }
        tilt += -4.5 * proximity.value * Self.clamp(toMouseX / 180, -1, 1)
        if !isBurpLocked { tilt += -9.0 * farPeek } // crane curiously toward distant mouse
        if swallowing { tilt += 5 }
        if sinceSpit < 0.35 { tilt += -7 * (1 - sinceSpit / 0.35) }
        if purr.value > 0.1 { tilt += 4 * purr.value }
        if isDigesting { tilt += sin(digestT * .pi * 2.5) * 6.5 * (1.0 - digestT) }
        headTilt.target = tilt

        // Pupils follow the real cursor BOTH horizontally & vertically!
        // Note: in canonical canvas coords, the cat faces -x (interior). When edgeSide == .left,
        // .scaleEffect(x: -1) mirrors -x to screen +x (right). So toward interior is ALWAYS -x in canonical coords!
        if headless {
            pupilX.target = shelfOpen || swallowing ? -0.7 : -0.2
            pupilY.target = 0.1
        } else {
            // Map horizontal position smoothly across the screen so moving left <-> right sweeps pupils clearly:
            // toMouseX <= 0 (near/behind edge) -> +0.85 (look toward edge)
            // toMouseX ~ 180 (front close) -> 0.0 (center)
            // toMouseX >= 900 (far across screen) -> -1.0 (look far out into screen)
            let horizNorm = Self.clamp((toMouseX - 160.0) / 420.0, -0.85, 1.0)
            let vertNorm = Self.clamp(toMouseY / 260.0, -1.0, 1.0)
            pupilX.target = -horizNorm
            pupilY.target = vertNorm
        }
        if swallowing && !headless { pupilX.target = -1 } // look toward the incoming file / vortex

        // Drag tilt with physical weight
        if !headless {
            if !CatPointerTracker.isVerticalDragging {
                CatPointerTracker.verticalDragVelocity *= CGFloat(max(0, 1 - dt * 8))
            }
            dragTilt.target = Self.clamp(Double(CatPointerTracker.verticalDragVelocity) / 2.2, -9, 9)
        }

        carry.target = CatPointerTracker.carryActive ? 1 : 0
        if CatPointerTracker.carryActive {
            let age = Date().timeIntervalSinceReferenceDate - CatPointerTracker.carryVelocityTime
            let vx = age > 0.08 ? 0 : Double(CatPointerTracker.carryVelocityX)
            // Dragging right makes the body lag to the left.
            carrySwing.target = Self.clamp(-vx / 55.0, -16, 16)
        } else {
            carrySwing.target = 0
        }

        // Belly roundness grows with stored items and caps at max roundness at 6 items (storage itself is unlimited!)
        let fullness = min(Double(itemCount), 6.0) / 6.0
        let restingFullness = (shelfOpen && sinceSpit > 0.14) ? (fullness * 0.35) : fullness
        let gulpBoost = (sinceGulp >= 0 && sinceGulp < 0.28) ? 0.32 : 0.0
        let burpBoost = isBurping ? (0.26 * sin(min(1.0, burpT / 0.78) * .pi) * (0.85 + 0.15 * sin(burpT * 10.5))) : 0.0
        belly.target = restingFullness + gulpBoost + burpBoost

        // Integrate -------------------------------------------------------
        if headless {
            proximity.snap()
            emerge.snap(); pawReach.snap(); effort.snap(); squash.snap(); belly.snap(); headTilt.snap(); eyeWide.snap()
            earPerk.snap(); mouth.snap(); purr.snap(); pupilX.snap(); pupilY.snap(); dragTilt.snap()
            carry.snap(); carrySwing.snap()
            if swallowing { vortexAngle = 35 }
        } else {
            proximity.step(dt: dt, omega: 9, zeta: 0.9)
            let emergeOmega = shelfOpen ? 13.5 : 14.5
            let emergeZeta = shelfOpen ? 0.96 : 0.98
            emerge.step(dt: dt, omega: emergeOmega, zeta: emergeZeta)
            pawReach.step(dt: dt, omega: 11.5, zeta: 0.92)
            effort.step(dt: dt, omega: 10.5, zeta: 0.90)
            squash.step(dt: dt, omega: 14, zeta: 0.88)
            belly.step(dt: dt, omega: 16, zeta: 0.45)
            headTilt.step(dt: dt, omega: 11, zeta: 0.7)
            eyeWide.step(dt: dt, omega: 14, zeta: 0.8)
            earPerk.step(dt: dt, omega: 18, zeta: 0.55)
            mouth.step(dt: dt, omega: 15, zeta: 0.75)
            purr.step(dt: dt, omega: 8, zeta: 0.9)
            pupilX.step(dt: dt, omega: 16, zeta: 0.85)
            pupilY.step(dt: dt, omega: 16, zeta: 0.85)
            dragTilt.step(dt: dt, omega: 10, zeta: 0.6)
            carry.step(dt: dt, omega: 14, zeta: 0.86)
            carrySwing.step(dt: dt, omega: 7.5, zeta: 0.62)
        }

        // Idle rhythms ----------------------------------------------------
        if clock >= nextBlinkAt {
            blinkStart = clock
            nextBlinkAt = clock + 3.5 + Double.random(in: -0.6...0.9)
        }
        let blinkT = clock - blinkStart
        var blink = 0.0
        if blinkT >= 0 && blinkT < 0.16 {
            blink = blinkT < 0.07 ? blinkT / 0.07 : 1 - (blinkT - 0.07) / 0.09
        }

        if clock >= nextTwitchAt {
            twitchStart = clock
            nextTwitchAt = clock + 5.0 + Double.random(in: 0...3)
        }
        let twT = clock - twitchStart
        let twitch = (twT >= 0 && twT < 0.3) ? sin(twT / 0.3 * .pi) : 0

        let happyTail = max(purr.value, burpT > 0.02 ? 0.75 : 0)
        let excitement = max(happyTail, max(swallowing ? 1 : 0, max(shelfOpen ? 0.6 : 0, max(proximity.value * 0.5, farPeek * 0.45))))
        tailPhase += dt * (2.6 + 4.8 * excitement)
        let tailSway = (sin(tailPhase) + 0.35 * sin(tailPhase * 1.7 + 0.8)) * (10.0 + 10.0 * excitement)

        vortexAngle += dt * 380 * max(0.15, mouth.value)
        if vortexAngle > 3600 { vortexAngle -= 3600 }

        var pose = VoidCatPose()
        pose.emerge = emerge.value
        pose.pawReach = Self.clamp(pawReach.value, 0, 1)
        pose.effort = Self.clamp(effort.value, 0, 1)
        pose.pawAimY = Self.clamp(pupilY.value, -1, 1)
        pose.strainPhase = headless ? 0.25 : clock
        pose.burpProgress = burpT
        let s = Self.clamp(squash.value, -0.25, 0.3)
        pose.squashX = 1 + s * 0.8 - purr.value * 0.02
        pose.squashY = 1 - s + purr.value * 0.03
        pose.belly = max(0, belly.value)
        pose.headTilt = headTilt.value
        let horizHead = Self.clamp((toMouseX - 160.0) / 420.0, -0.6, 1.0)
        pose.headShiftX = -4.5 * horizHead - 5.5 * farPeek
        pose.headShiftY = 2.5 * Self.clamp(toMouseY / 300.0, -1, 1)
        pose.eyeWide = Self.clamp(eyeWide.value, 0, 1)
        pose.blink = headless ? 0 : blink
        pose.purr = purr.value
        pose.earPerk = Self.clamp(earPerk.value, 0, 1.3)
        pose.earTwitch = headless ? 0 : twitch
        pose.mouthOpen = Self.clamp(mouth.value, 0, 1)
        pose.tailSway = headless ? 0 : tailSway
        pose.dragTilt = dragTilt.value
        if headless {
            pose.carry = CatPointerTracker.snapshotCarry
            pose.carrySwing = CatPointerTracker.snapshotSwing
        } else {
            pose.carry = carry.value
            pose.carrySwing = carrySwing.value
        }
        pose.breath = headless ? 0 : sin(clock * 1.9)
        pose.pupilX = pupilX.value
        pose.pupilY = pupilY.value
        pose.vortexAngle = vortexAngle
        pose.suctionPhase = headless ? 0.3 : (clock * 1.6).truncatingRemainder(dividingBy: 1)
        pose.puffPhase = headless ? 0.4 : (clock * 0.8).truncatingRemainder(dividingBy: 1)
        if !headless { CatPointerTracker.currentPose = pose }
        return pose
    }

    /// Approximate head center in AppKit screen coordinates.
    private func headScreenPoint() -> NSPoint {
        let frame = CatPointerTracker.panelFrame
        let slotW = CatPointerTracker.slotWidth
        // Slot sits flush against the docked screen edge.
        let slotLeft: CGFloat = edgeSide == .right ? frame.maxX - slotW : frame.minX
        // Head center in canvas coordinates (right-edge orientation), including the emerge shift.
        let shift = CGFloat((1 - max(0, min(1, emerge.value))) * 40)
        var hx = slotW * 0.52 + shift
        if edgeSide == .left { hx = slotW - hx }
        let hy = CatPointerTracker.slotHeight * 0.40
        let slotTop = frame.midY + CatPointerTracker.slotHeight / 2
        return NSPoint(x: slotLeft + hx, y: slotTop - hy)
    }
}

/// Unified continuous VoidCat character: one Canvas, driven by the parametric rig at 60fps.
struct VoidCatMascotView: View {
    let state: VoidCatMascotState
    let edgeSide: VoidEdgeSide
    let itemCount: Int
    var shelfOpen: Bool = false
    var dragTargeted: Bool = false
    var swallowPulse: Bool = false
    var swallowTrigger: Int = 0
    var clearTrigger: Int = 0
    var catStyle: VoidCatStyle = .classicBlack
    var carried: Bool = false

    @StateObject private var rig = VoidCatRigController()
    private final class HoverFlag { var inside = false }
    private let hoverBox = HoverFlag()

    static let slotWidth: CGFloat = CatPointerTracker.slotWidth
    static let slotHeight: CGFloat = CatPointerTracker.slotHeight

    var body: some View {
        ZStack(alignment: edgeSide == .right ? .topLeading : .topTrailing) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let pose: VoidCatPose = {
                    rig.shelfOpen = shelfOpen
                    rig.dragTargeted = dragTargeted
                    rig.swallowPulse = swallowPulse
                    rig.edgeSide = edgeSide
                    rig.itemCount = itemCount
                    var current = rig.advance(to: timeline.date, swallowTrigger: swallowTrigger, clearTrigger: clearTrigger)
                    current.catStyle = catStyle
                    return current
                }()
                ZStack {
                    Canvas { context, size in
                        VoidCatArtist.draw(pose: pose, in: &context, size: size)
                    }
                    .scaleEffect(x: edgeSide == .left ? -1 : 1, y: 1)
                    // Tight crisp rim so pitch-black VoidCat stays razor-sharp on dark wallpapers without foggy blur
                    .shadow(color: catStyle == .orangeTabby ? OrangeTabby.cream.opacity(0.55) : Color.white.opacity(0.55), radius: 0.9, x: 0, y: 0)
                    .shadow(color: catStyle == .orangeTabby ? OrangeTabby.cream.opacity(0.16) : Color.white.opacity(0.24), radius: 2.2, x: 0, y: 0)
                    .shadow(color: Color.black.opacity(0.16), radius: 3.5, x: 0, y: 2)

                    if itemCount > 0 && !shelfOpen && !carried {
                        let badgePos = VoidCatArtist.headTopBadgePosition(
                            pose: pose,
                            size: CGSize(width: Self.slotWidth, height: Self.slotHeight),
                            edgeSide: edgeSide
                        )
                        Text("\(itemCount)")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundColor(catStyle == .orangeTabby ? OrangeTabby.cream : .white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(catStyle == .orangeTabby ? OrangeTabby.ink : Color.black.opacity(0.92))
                                    .overlay(Capsule().stroke(catStyle == .orangeTabby ? OrangeTabby.cream : Color.white.opacity(0.95), lineWidth: 1.3))
                            )
                            .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
                            .position(x: badgePos.x, y: badgePos.y)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(
                width: carried ? ScruffCarryLayout.canvasWidth : Self.slotWidth,
                height: carried ? ScruffCarryLayout.canvasHeight : Self.slotHeight
            )
        }
        .frame(
            width: carried ? ScruffCarryLayout.canvasWidth : Self.slotWidth,
            height: carried ? ScruffCarryLayout.canvasHeight : Self.slotHeight
        )
        .fixedSize()
        .onAppear { syncInputs() }
        .onChange(of: shelfOpen) { _ in syncInputs() }
        .onChange(of: dragTargeted) { _ in syncInputs() }
        .onChange(of: swallowPulse) { _ in syncInputs() }
        .onChange(of: edgeSide) { _ in syncInputs() }
        .onContinuousHover { phase in
            switch phase {
            case .active:
                if !hoverBox.inside {
                    hoverBox.inside = true
                    rig.hovered = true
                }
            case .ended:
                hoverBox.inside = false
                rig.hovered = false
            }
        }

    }

    private func syncInputs() {
        rig.shelfOpen = shelfOpen
        rig.dragTargeted = dragTargeted
        rig.swallowPulse = swallowPulse
        rig.edgeSide = edgeSide
        rig.itemCount = itemCount
    }
}

/// Pure drawing of the approved VoidCat identity from continuous rig parameters.
/// Drawn in right-edge coordinates (x = w is the screen edge); mirrored horizontally for left-edge docking.
enum VoidCatArtist {
    /// Live screen-local coordinate right above VoidCat's head so the item-count badge moves in lockstep with the cat.
    static func headTopBadgePosition(pose: VoidCatPose, size: CGSize, edgeSide: VoidEdgeSide) -> CGPoint {
        let refW = min(size.width, 158.0)
        let extraFront = max(0, size.width - refW)
        let w = refW
        let h = size.height
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        let lean = smoothstep(0.04, 0.96, e)
        let shiftX = lerp(w * 0.28, w * 0.02, lean)
        let baseHeadX = lerp(w * 0.56, w * 0.42, lean)
        let baseHeadY = lerp(h * 0.41, h * 0.37, lean)
        let hx = extraFront + shiftX + baseHeadX + CGFloat(pose.headShiftX) * 0.85
        let hy = baseHeadY + CGFloat(pose.headShiftY) * 0.85
        // Float cleanly right above the ears (clamped inside the top margin)
        let canonicalX = hx - w * 0.01
        let canonicalY = max(12, hy - h * 0.29)
        let finalX = edgeSide == .left ? (size.width - canonicalX) : canonicalX
        return CGPoint(x: min(max(16, finalX), size.width - 16), y: canonicalY)
    }
    static func draw(pose: VoidCatPose, in ctx: inout GraphicsContext, size: CGSize) {
        let carry = max(0, min(1, pose.carry))
        if carry > 0.001 {
            if carry < 0.999 {
                var docked = ctx
                docked.opacity = 1 - carry
                drawDocked(pose: pose, in: &docked, size: size)
            }
            var lifted = ctx
            lifted.opacity = carry
            ScruffCarryArtist.draw(pose: pose, in: &lifted, size: size)
            return
        }
        drawDocked(pose: pose, in: &ctx, size: size)
    }

    private static func drawDocked(pose: VoidCatPose, in ctx: inout GraphicsContext, size: CGSize) {
        // Keep the cat's body scale consistent (158pt reference width) anchored flush to the bezel at x = size.width,
        // leaving extra unclipped open-side margin when size.width > 132 so the outstretched grabbing paw never clips.
        let refW = min(size.width, 158.0)
        let extraFront = max(0, size.width - refW)
        let w = refW
        let h = size.height
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        // Smooth lean-out progress: 0 = shy edge peek, 1 = leaning far out while gripping the screen edge
        let lean = smoothstep(0.04, 0.96, e)

        // Silky level glide from behind the bezel — back stays rooted at x = w (never floats off the edge)
        let shiftX = lerp(w * 0.28, w * 0.02, lean)
        let pivot = CGPoint(x: w * 0.96, y: h * 0.56)

        var base = ctx
        base.translateBy(x: extraFront + shiftX, y: 0)
        // Gentle body pivot anchored right at the screen bezel
        base.translateBy(x: pivot.x, y: pivot.y)
        let leanAngle = Double(-lean) * 2.4
        base.rotate(by: .degrees(pose.dragTilt * 0.70 + leanAngle))
        let breathY = 1 + 0.011 * CGFloat(pose.breath)
        base.scaleBy(x: CGFloat(pose.squashX), y: CGFloat(pose.squashY) * breathY)
        base.translateBy(x: -pivot.x, y: -pivot.y)

        // Live head center: leans naturally outward from the bezel as lean goes 0 -> 1
        let baseHeadX = lerp(w * 0.56, w * 0.42, lean)
        let baseHeadY = lerp(h * 0.41, h * 0.37, lean)
        let hx = baseHeadX + CGFloat(pose.headShiftX) * 0.85
        let hy = baseHeadY + CGFloat(pose.headShiftY) * 0.85
        let headCenter = CGPoint(x: hx, y: hy)

        // Tail sits behind the torso so its root stays tucked into the lower rear hip.
        drawHangingTail(pose: pose, in: base, w: w, h: h, lean: lean)

        let bodyForeleg = drawSeamlessEdgeClingBody(pose: pose, in: base, w: w, h: h, lean: lean, headCenter: headCenter)

        // Head group rotates subtly around the upper neck/head pivot (+ micro suction tremble when inhaling hard)
        let inhalePower = smoothstep(0.42, 0.95, CGFloat(pose.mouthOpen))
        let strainPower = smoothstep(0.45, 1.0, CGFloat(pose.effort))
        let trembleX = sin(CGFloat(pose.vortexAngle) * 0.35) * 1.15 * inhalePower
            + sin(CGFloat(pose.strainPhase) * 26.0) * 0.95 * strainPower
        let trembleY = cos(CGFloat(pose.vortexAngle) * 0.52) * 0.85 * inhalePower
            + cos(CGFloat(pose.strainPhase) * 31.0) * 0.70 * strainPower
        var head = base
        let neckPivot = CGPoint(x: hx + w * 0.04, y: hy + h * 0.11)
        head.translateBy(x: neckPivot.x + trembleX, y: neckPivot.y + trembleY)
        head.rotate(by: .degrees(pose.headTilt * 0.85 + Double(-lean) * 3.0))
        head.translateBy(x: -neckPivot.x, y: -neckPivot.y)
        var whiskerPaw: Path? = nil
        if pose.catStyle == .classicBlack, let bodyForeleg = bodyForeleg {
            let mapping = base.transform.concatenating(head.transform.inverted())
            whiskerPaw = bodyForeleg.paw.applying(mapping)
        }
        drawHead(pose: pose, in: head, w: w, h: h, headCenter: headCenter, sit: lean, whiskerPaw: whiskerPaw)

        drawMouthAndSuctionVFX(pose: pose, in: base, headCtx: head, w: w, h: h, headCenter: headCenter)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }


    /// Soft cartoon tail: one continuous curve that slips out from the rear hip,
    /// sweeps down in a plump J, and lifts the tip inward. Drawn with round caps.
    private static func drawHangingTail(
        pose: VoidCatPose,
        in ctx: GraphicsContext,
        w: CGFloat,
        h: CGFloat,
        lean: CGFloat
    ) {
        let belly = CGFloat(min(max(pose.belly, 0), 1.35))
        let sway = CGFloat(pose.tailSway)
        // Root is buried in the rear hip, toward the bezel and behind the torso,
        // so the visible tail leaves from the back-lower side instead of the belly center.
        // Follow the rounding belly downward so a full belly does not swallow the tail,
        // but keep the lowest stroke above the panel bottom.
        let bellyShift = belly * h * 0.038
        let root = CGPoint(
            x: lerp(w * 0.88, w * 0.86, lean),
            y: lerp(h * 0.70, h * 0.68, lean) + bellyShift * 0.55
        )
        let c1 = CGPoint(
            x: lerp(w * 0.84, w * 0.80, lean),
            y: min(h * 0.93, lerp(h * 0.90, h * 0.88, lean) + bellyShift)
        )
        let c2 = CGPoint(
            x: lerp(w * 0.58, w * 0.54, lean) + sway * 0.04,
            y: min(h * 0.955, h * 0.935 + bellyShift * 0.7)
        )
        let tip = CGPoint(
            x: lerp(w * 0.40, w * 0.36, lean) + sway * 0.12,
            y: min(h * 0.90, h * 0.835 + bellyShift * 0.45) - sway * 0.008
        )

        var path = Path()
        path.move(to: root)
        path.addCurve(to: tip, control1: c1, control2: c2)

        let tailWidth: CGFloat = 13.5
        let round = StrokeStyle(lineWidth: tailWidth, lineCap: .round, lineJoin: .round)

        if pose.catStyle == .orangeTabby {
            ctx.stroke(
                path,
                with: .color(OrangeTabby.ink),
                style: StrokeStyle(lineWidth: tailWidth + 4, lineCap: .round, lineJoin: .round)
            )
            ctx.stroke(path, with: .color(OrangeTabby.fur), style: round)

            let outline = path.strokedPath(round)
            var clipped = ctx
            clipped.clip(to: outline)

            let marks: [CGFloat] = [0.42, 0.58, 0.74]
            for t in marks {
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
                    style: StrokeStyle(lineWidth: 3.2, lineCap: .butt, lineJoin: .round)
                )
            }

            let tipStart: CGFloat = 0.86
            let tipRoot = cubic(root, c1, c2, tip, tipStart)
            let tipC1 = cubic(root, c1, c2, tip, tipStart + 0.05)
            var tipPath = Path()
            tipPath.move(to: tipRoot)
            tipPath.addCurve(to: tip, control1: tipC1, control2: tip)
            clipped.stroke(tipPath, with: .color(OrangeTabby.cream), style: round)
        } else {
            ctx.stroke(path, with: .color(.black), style: round)
        }
    }

    private static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let x = u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x
        let y = u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y
        return CGPoint(x: x, y: y)
    }

    /// Grounded edge-clinging upper body + smooth rounded back/belly + cute paws gripping the bezel.
    @discardableResult
    private static func drawSeamlessEdgeClingBody(
        pose: VoidCatPose,
        in ctx: GraphicsContext,
        w: CGFloat,
        h: CGFloat,
        lean: CGFloat,
        headCenter: CGPoint
    ) -> VoidCatForeleg? {
        let belly = CGFloat(min(max(pose.belly, 0), 1.35))
        // Noticeable, adorable round belly growth from 0 -> 6 items (max roundness at belly == 1.0)
        let bellyBulge = belly * w * 0.20
        let bellyDrop = belly * h * 0.075

        let throatTop = CGPoint(x: headCenter.x - w * 0.10, y: headCenter.y + h * 0.08)
        let napeTop = CGPoint(x: headCenter.x + w * 0.15, y: headCenter.y + h * 0.03)
        let offEdgeX = w + 38.0

        // Smooth rounded chest & chubby belly leaning outward from the bezel, sweeping back into the screen edge
        let chestCtrl1 = CGPoint(
            x: lerp(headCenter.x - w * 0.06, headCenter.x - w * 0.16, lean) - bellyBulge * 0.75,
            y: lerp(headCenter.y + h * 0.20, headCenter.y + h * 0.25, lean) + bellyDrop * 0.25
        )
        let chestCtrl2 = CGPoint(
            x: lerp(w * 0.68, w * 0.36, lean) - bellyBulge * 1.35,
            y: lerp(h * 0.74, h * 0.80, lean) + bellyDrop
        )
        let bellyEdgeBottom = CGPoint(
            x: offEdgeX,
            y: min(h * 0.97, lerp(h * 0.88, h * 0.90, lean) + bellyDrop * 0.70)
        )

        // Smooth, natural convex back curve into the bezel (no upward fin/spike)
        let backEdgeTop = CGPoint(
            x: offEdgeX,
            y: lerp(h * 0.45, h * 0.43, lean)
        )
        let backCtrl1 = CGPoint(
            x: lerp(w * 0.86, w * 0.76, lean),
            y: lerp(h * 0.44, h * 0.42, lean)
        )
        let backCtrl2 = CGPoint(
            x: offEdgeX,
            y: lerp(h * 0.45, h * 0.43, lean)
        )

        var body = Path()
        body.move(to: throatTop)
        body.addCurve(to: bellyEdgeBottom, control1: chestCtrl1, control2: chestCtrl2)
        body.addLine(to: backEdgeTop)
        body.addCurve(to: napeTop, control1: backCtrl2, control2: backCtrl1)
        body.closeSubpath()
        // Both skins share one foreleg, drawn behind the torso and hidden at the root.
        let foreleg = makeForeleg(
            pose: pose, body: body, w: w, h: h, belly: belly, headCenter: headCenter,
            throatTop: throatTop, chestCtrl1: chestCtrl1, chestCtrl2: chestCtrl2,
            bellyEdgeBottom: bellyEdgeBottom
        )

        if pose.catStyle == .orangeTabby {
            drawOrangeBody(
                in: ctx, body: body, w: w, h: h, belly: belly,
                throatTop: throatTop, chestCtrl1: chestCtrl1, chestCtrl2: chestCtrl2,
                bellyEdgeBottom: bellyEdgeBottom, backEdgeTop: backEdgeTop,
                backCtrl1: backCtrl1, backCtrl2: backCtrl2, napeTop: napeTop,
                headCenter: headCenter, arm: foreleg
            )
        } else {
            if let foreleg = foreleg {
                // Seamless pure-black silhouette with only a small detail on the paw.
                ctx.fill(foreleg.shape, with: .color(.black))
                ctx.fill(foreleg.paw, with: .color(.black))
                drawClassicPawDetails(in: ctx, arm: foreleg)
            }
            ctx.fill(body, with: .color(.black))
        }
        return foreleg
    }

    static func drawClassicPawDetails(in ctx: GraphicsContext, arm: VoidCatForeleg) {
        let b = arm.paw.boundingRect
        let visibility = smoothstep(0.18, 0.48, arm.reach)
        guard visibility > 0 else { return }
        // A short, continuous crossfade keeps the paw from becoming blank mid-turn.
        let palm = smoothstep(0.26, 0.40, arm.effort)
        let toeFade = 1 - palm

        var detail = ctx
        detail.clip(to: arm.paw)

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: b.minX + b.width * x, y: b.minY + b.height * y)
        }

        // Two delicate curved toe divisions, slightly finer than the white ω smile.
        if toeFade > 0 {
            var toes = Path()
            toes.move(to: pt(0.14, 0.33))
            toes.addQuadCurve(to: pt(0.41, 0.37), control: pt(0.27, 0.32))
            toes.move(to: pt(0.14, 0.67))
            toes.addQuadCurve(to: pt(0.41, 0.63), control: pt(0.27, 0.68))
            detail.stroke(
                toes,
                with: .color(Color(red: 0.96, green: 0.95, blue: 0.92).opacity(Double(0.80 * visibility * toeFade))),
                style: StrokeStyle(lineWidth: 1.30 * arm.w / 158, lineCap: .round, lineJoin: .round)
            )
        }

        // The reaching paw turns outward to reveal a small, muted pink paw print.
        if palm > 0 {
            let padColor = Color(red: 0.91, green: 0.66, blue: 0.68)
            let color = padColor.opacity(Double(0.94 * visibility * palm))

            // Main pad: rounded, with a softly indented lower edge.
            var main = Path()
            main.move(to: pt(0.50, 0.43))
            main.addCurve(to: pt(0.72, 0.70), control1: pt(0.60, 0.43), control2: pt(0.72, 0.58))
            main.addCurve(to: pt(0.50, 0.77), control1: pt(0.72, 0.83), control2: pt(0.59, 0.81))
            main.addCurve(to: pt(0.28, 0.70), control1: pt(0.41, 0.81), control2: pt(0.28, 0.83))
            main.addCurve(to: pt(0.50, 0.43), control1: pt(0.28, 0.58), control2: pt(0.40, 0.43))
            main.closeSubpath()
            detail.fill(main, with: .color(color))

            for (x, y) in [(CGFloat(0.23), CGFloat(0.40)), (CGFloat(0.50), CGFloat(0.25)), (CGFloat(0.77), CGFloat(0.40))] {
                let c = pt(x, y)
                let rw = b.width * 0.085
                let rh = b.height * 0.115
                detail.fill(
                    Path(ellipseIn: CGRect(x: c.x - rw, y: c.y - rh, width: rw * 2, height: rh * 2)),
                    with: .color(color)
                )
            }
        }
    }

    /// Shared foreleg geometry for every cat style, anchored to the current chest contour.
    private static func makeForeleg(
        pose: VoidCatPose,
        body: Path,
        w: CGFloat,
        h: CGFloat,
        belly: CGFloat,
        headCenter: CGPoint,
        throatTop: CGPoint,
        chestCtrl1: CGPoint,
        chestCtrl2: CGPoint,
        bellyEdgeBottom: CGPoint
    ) -> VoidCatForeleg? {
        let reach = smoothstep(0.06, 0.96, CGFloat(pose.pawReach))
        guard reach > 0.01 else { return nil }
        let effort = CGFloat(pose.effort)
        let aimY = CGFloat(pose.pawAimY) * h * 0.065 * effort
        let grabPulse = sin(CGFloat(pose.strainPhase) * 5.2) * w * 0.018 * smoothstep(0.35, 1.0, effort)
        let strainJitter = sin(CGFloat(pose.strainPhase) * 28.0) * 0.8 * smoothstep(0.50, 1.0, effort)
        let idleWave = CGFloat(pose.breath) * 1.5 * reach * (1 - effort)

        func frontPoint(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            let a = u * u * u
            let b = 3 * u * u * t
            let c = 3 * u * t * t
            let d = t * t * t
            return CGPoint(
                x: a * throatTop.x + b * chestCtrl1.x + c * chestCtrl2.x + d * bellyEdgeBottom.x,
                y: a * throatTop.y + b * chestCtrl1.y + c * chestCtrl2.y + d * bellyEdgeBottom.y
            )
        }

        // Shoulder sits well below the chin and follows the growing belly outward.
        let shoulderY = headCenter.y + h * (0.255 + 0.015 * min(belly, 1))
        var anchor = frontPoint(0.2)
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0...120 {
            let q = frontPoint(CGFloat(i) / 120 * 0.65)
            let distance = abs(q.y - shoulderY)
            if distance < best {
                best = distance
                anchor = q
            }
        }

        let root = CGPoint(x: anchor.x + w * 0.13, y: anchor.y + h * 0.025)
        let target = CGPoint(
            x: anchor.x - w * lerp(0.205, 0.285, effort) - grabPulse,
            y: anchor.y - h * lerp(0.030, 0.060, effort) + aimY - idleWave + strainJitter
        )
        let tucked = CGPoint(x: anchor.x + w * 0.035, y: anchor.y + h * 0.010)
        let tip = CGPoint(
            x: lerp(tucked.x, target.x, reach),
            y: lerp(tucked.y, target.y, reach)
        )
        let control = CGPoint(
            x: lerp(root.x, tip.x, 0.52),
            y: lerp(root.y, tip.y, 0.52) + h * lerp(0.025, 0.010, effort)
        )
        var foreleg = VoidCatForeleg(
            root: root, control: control, tip: tip,
            w: w, h: h, effort: effort, reach: reach
        )
        for i in 0...60 {
            let t = CGFloat(i) / 60
            if !body.contains(foreleg.center(t)) {
                foreleg.exitT = t
                break
            }
            if i == 60 { foreleg.exitT = 1 }
        }
        return foreleg
    }

    static func drawHead(
        pose: VoidCatPose,
        in ctx: GraphicsContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint,
        sit: CGFloat,
        whiskerPaw: Path? = nil
    ) {
        let cx = headCenter.x
        let cy = headCenter.y
        let rx = w * 0.245
        let ry = h * 0.135

        // Soft organic cat head; lower jaw physically drops down as the cat opens its mouth wide to inhale!
        let jawDrop = smoothstep(0.42, 0.95, CGFloat(pose.mouthOpen)) * ry * 0.14
        var skull = Path()
        skull.move(to: CGPoint(x: cx, y: cy - ry))
        skull.addCurve(
            to: CGPoint(x: cx + rx, y: cy + ry * 0.12),
            control1: CGPoint(x: cx + rx * 0.68, y: cy - ry),
            control2: CGPoint(x: cx + rx * 1.04, y: cy - ry * 0.42)
        )
        skull.addCurve(
            to: CGPoint(x: cx, y: cy + ry * 1.02 + jawDrop),
            control1: CGPoint(x: cx + rx * 0.98, y: cy + ry * 0.78 + jawDrop * 0.55),
            control2: CGPoint(x: cx + rx * 0.56, y: cy + ry * 1.04 + jawDrop)
        )
        skull.addCurve(
            to: CGPoint(x: cx - rx, y: cy + ry * 0.12),
            control1: CGPoint(x: cx - rx * 0.56, y: cy + ry * 1.04 + jawDrop),
            control2: CGPoint(x: cx - rx * 0.98, y: cy + ry * 0.78 + jawDrop * 0.55)
        )
        skull.addCurve(
            to: CGPoint(x: cx, y: cy - ry),
            control1: CGPoint(x: cx - rx * 1.04, y: cy - ry * 0.42),
            control2: CGPoint(x: cx - rx * 0.68, y: cy - ry)
        )
        skull.closeSubpath()
        if pose.catStyle != .orangeTabby { ctx.fill(skull, with: .color(.black)) }

        // Organic curved cat ears
        let perk = CGFloat(pose.earPerk) * h * 0.028
        let twitch = CGFloat(pose.earTwitch) * w * 0.024

        let lBaseOuter = CGPoint(x: cx - rx * 0.86, y: cy - ry * 0.30)
        let lBaseInner = CGPoint(x: cx - rx * 0.14, y: cy - ry * 0.86)
        let lTip = CGPoint(x: cx - rx * 0.96 - twitch - CGFloat(pose.earPerk) * w * 0.01, y: cy - ry * 2.10 - perk)
        var leftEar = Path()
        leftEar.move(to: lBaseOuter)
        leftEar.addCurve(
            to: lTip,
            control1: CGPoint(x: cx - rx * 1.02, y: cy - ry * 1.05),
            control2: CGPoint(x: lTip.x - w * 0.02, y: lTip.y + h * 0.04)
        )
        leftEar.addQuadCurve(
            to: CGPoint(x: lTip.x + w * 0.055, y: lTip.y + h * 0.025),
            control: CGPoint(x: lTip.x + w * 0.02, y: lTip.y - h * 0.018)
        )
        leftEar.addCurve(
            to: lBaseInner,
            control1: CGPoint(x: cx - rx * 0.46, y: cy - ry * 1.55),
            control2: CGPoint(x: cx - rx * 0.25, y: cy - ry * 1.12)
        )
        leftEar.closeSubpath()
        if pose.catStyle != .orangeTabby { ctx.fill(leftEar, with: .color(.black)) }

        let rBaseInner = CGPoint(x: cx + rx * 0.14, y: cy - ry * 0.86)
        let rBaseOuter = CGPoint(x: cx + rx * 0.86, y: cy - ry * 0.30)
        let rTip = CGPoint(x: cx + rx * 0.94 + CGFloat(pose.earPerk) * w * 0.01, y: cy - ry * 2.12 - perk)
        var rightEar = Path()
        rightEar.move(to: rBaseInner)
        rightEar.addCurve(
            to: CGPoint(x: rTip.x - w * 0.055, y: rTip.y + h * 0.025),
            control1: CGPoint(x: cx + rx * 0.26, y: cy - ry * 1.15),
            control2: CGPoint(x: cx + rx * 0.46, y: cy - ry * 1.58)
        )
        rightEar.addQuadCurve(
            to: rTip,
            control: CGPoint(x: rTip.x - w * 0.018, y: rTip.y - h * 0.018)
        )
        rightEar.addCurve(
            to: rBaseOuter,
            control1: CGPoint(x: rTip.x + w * 0.02, y: rTip.y + h * 0.045),
            control2: CGPoint(x: cx + rx * 1.02, y: cy - ry * 1.05)
        )
        rightEar.closeSubpath()
        if pose.catStyle == .orangeTabby {
            drawOrangeHead(
                in: ctx, skull: skull, leftEar: leftEar, rightEar: rightEar,
                lTip: lTip, rTip: rTip, w: w, h: h, headCenter: headCenter, jawDrop: jawDrop
            )
        } else {
            ctx.fill(rightEar, with: .color(.black))
        }

        drawEyes(pose: pose, in: ctx, w: w, h: h, headCenter: headCenter)

        // Subtle suction pull bends inner whiskers slightly forward when inhaling
        let inhalePull = max(0, (CGFloat(pose.mouthOpen) - 0.42) / 0.58) * rx * 0.14

        // Whiskers on BOTH cheeks!
        // Inner (left) cheek whiskers
        let leftWhiskers: [(CGPoint, CGPoint, CGPoint)] = [
            (
                CGPoint(x: cx - rx * 0.78, y: cy + ry * 0.26),
                CGPoint(x: cx - rx * 1.24, y: cy + ry * 0.18 + inhalePull * 0.2),
                CGPoint(x: cx - rx * 1.66, y: cy + ry * 0.26 + inhalePull * 0.4)
            ),
            (
                CGPoint(x: cx - rx * 0.76, y: cy + ry * 0.45),
                CGPoint(x: cx - rx * 1.22, y: cy + ry * 0.47 + inhalePull * 0.15),
                CGPoint(x: cx - rx * 1.62, y: cy + ry * 0.64 + inhalePull * 0.3)
            ),
            (
                CGPoint(x: cx - rx * 0.68, y: cy + ry * 0.63),
                CGPoint(x: cx - rx * 1.08, y: cy + ry * 0.76),
                CGPoint(x: cx - rx * 1.42, y: cy + ry * 1.02)
            ),
        ]
        // Outer (right) cheek whiskers — matching graceful curve on the opposite side
        let rightWhiskers: [(CGPoint, CGPoint, CGPoint)] = [
            (
                CGPoint(x: cx + rx * 0.78, y: cy + ry * 0.26),
                CGPoint(x: cx + rx * 1.20, y: cy + ry * 0.18),
                CGPoint(x: cx + rx * 1.56, y: cy + ry * 0.26)
            ),
            (
                CGPoint(x: cx + rx * 0.76, y: cy + ry * 0.45),
                CGPoint(x: cx + rx * 1.18, y: cy + ry * 0.47),
                CGPoint(x: cx + rx * 1.54, y: cy + ry * 0.63)
            ),
            (
                CGPoint(x: cx + rx * 0.68, y: cy + ry * 0.63),
                CGPoint(x: cx + rx * 1.06, y: cy + ry * 0.76),
                CGPoint(x: cx + rx * 1.38, y: cy + ry * 0.98)
            ),
        ]
        for (start, ctrl, end) in leftWhiskers + rightWhiskers {
            var p = Path()
            p.move(to: start)
            p.addQuadCurve(to: end, control: ctrl)
            if pose.catStyle == .orangeTabby {
                ctx.stroke(p, with: .color(OrangeTabby.cream.opacity(0.75)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ctx.stroke(p, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
            } else {
                var whiskerCtx = ctx
                if let whiskerPaw = whiskerPaw {
                    // Keep the classic black paw's small markings clear of crossing whiskers.
                    whiskerCtx.clip(to: whiskerPaw, options: .inverse)
                }
                whiskerCtx.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
            }
        }
    }

    private static func drawEyes(
        pose: VoidCatPose,
        in ctx: GraphicsContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint
    ) {
        let orange = pose.catStyle == .orangeTabby
        let eyeInk: Color = orange ? OrangeTabby.ink : .white
        let lid: Color = orange ? OrangeTabby.fur : .black
        let wide = CGFloat(pose.eyeWide)
        let inhale = max(0, (CGFloat(pose.mouthOpen) - 0.42) / 0.58)
        let cx = headCenter.x
        let cy = headCenter.y
        // Lift eyes slightly when mouth opens wide so they stay 100% clear & expressive
        let eyeY = cy - h * 0.006 - inhale * h * 0.016
        let centers = [
            CGPoint(x: cx - w * 0.105, y: eyeY),
            CGPoint(x: cx + w * 0.075, y: eyeY)
        ]

        if pose.purr > 0.5 {
            for c in centers {
                var arc = Path()
                arc.move(to: CGPoint(x: c.x - w * 0.062, y: c.y + h * 0.015))
                arc.addQuadCurve(
                    to: CGPoint(x: c.x + w * 0.062, y: c.y + h * 0.015),
                    control: CGPoint(x: c.x, y: c.y - h * 0.040)
                )
                ctx.stroke(arc, with: .color(eyeInk), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
            }
            return
        }

        let blink = CGFloat(pose.blink)
        if blink > 0.85 {
            for c in centers {
                var line = Path()
                line.move(to: CGPoint(x: c.x - w * 0.062, y: c.y))
                line.addLine(to: CGPoint(x: c.x + w * 0.062, y: c.y))
                ctx.stroke(line, with: .color(eyeInk), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            }
            return
        }

        let eyeW = lerp(w * 0.155, w * 0.142, wide)
        let eyeH = lerp(h * 0.088, h * 0.118, wide) * (1 - blink * 0.9)

        for (idx, c) in centers.enumerated() {
            let rect = CGRect(x: c.x - eyeW / 2, y: c.y - eyeH / 2, width: eyeW, height: eyeH)
            var eyeCtx = ctx
            let slantDeg = (idx == 0 ? 4.5 : -4.5) * Double(1 - wide)
            eyeCtx.translateBy(x: c.x, y: c.y)
            eyeCtx.rotate(by: .degrees(slantDeg))
            eyeCtx.translateBy(x: -c.x, y: -c.y)

            eyeCtx.clip(to: Path(ellipseIn: rect))
            eyeCtx.fill(Path(ellipseIn: rect), with: .color(orange ? OrangeTabby.cream : .white))

            let pW = lerp(w * 0.056, w * 0.052, wide)
            let pH = lerp(h * 0.044, h * 0.052, wide)
            let px = c.x + CGFloat(pose.pupilX) * w * 0.046
            let py = c.y + h * 0.008 * (1 - wide) + CGFloat(pose.pupilY) * h * 0.024
            if orange {
                let ow = pW * 1.30
                let oh = pH * 1.38
                eyeCtx.fill(
                    Path(ellipseIn: CGRect(x: px - ow / 2, y: py - oh / 2, width: ow, height: oh)),
                    with: .color(OrangeTabby.ink)
                )
                let hr = ow * 0.17
                eyeCtx.fill(
                    Path(ellipseIn: CGRect(x: px - ow * 0.20 - hr, y: py - oh * 0.22 - hr, width: hr * 2, height: hr * 2)),
                    with: .color(.white)
                )
            } else {
                eyeCtx.fill(
                    Path(ellipseIn: CGRect(x: px - pW / 2, y: py - pH / 2, width: pW, height: pH)),
                    with: .color(.black)
                )
            }
            // Tiny crisp catchlight dot when eyes are open wide -> kills uncanny blank stare!
            if wide > 0.55 {
                let hlR = pW * 0.19
                let hlAlpha = Double(smoothstep(0.55, 0.90, wide)) * 0.92
                eyeCtx.fill(
                    Path(ellipseIn: CGRect(x: px - pW * 0.24 - hlR, y: py - pH * 0.24 - hlR, width: hlR * 2, height: hlR * 2)),
                    with: .color(.white.opacity(hlAlpha))
                )
            }

            let effort = CGFloat(pose.effort)
            if effort > 0.12 {
                // Determined "trying SO hard to grab the cursor!" angled squinting brow + tight lower cheek squeeze
                let eAmt = smoothstep(0.12, 0.88, effort)
                let innerDrop = eyeH * (0.14 + 0.38 * eAmt)
                let outerDrop = eyeH * (0.04 + 0.12 * eAmt)
                var brow = Path()
                brow.move(to: CGPoint(x: rect.minX - 3, y: rect.minY - 3))
                brow.addLine(to: CGPoint(x: rect.maxX + 3, y: rect.minY - 3))
                if idx == 0 {
                    // Left eye (facing interior): inner corner is maxX -> slopes down toward nose!
                    brow.addLine(to: CGPoint(x: rect.maxX + 3, y: rect.minY + innerDrop))
                    brow.addLine(to: CGPoint(x: rect.minX - 3, y: rect.minY + outerDrop))
                } else {
                    // Right eye: inner corner is minX -> slopes down toward nose!
                    brow.addLine(to: CGPoint(x: rect.maxX + 3, y: rect.minY + outerDrop))
                    brow.addLine(to: CGPoint(x: rect.minX - 3, y: rect.minY + innerDrop))
                }
                brow.closeSubpath()
                eyeCtx.fill(brow, with: .color(lid))

                // Lower cheek push-up when really straining (effort > 0.45)
                let lowerSqueeze = smoothstep(0.42, 1.0, effort) * eyeH * 0.22
                if lowerSqueeze > 0.3 {
                    eyeCtx.fill(
                        Path(CGRect(x: rect.minX - 2, y: rect.maxY - lowerSqueeze, width: rect.width + 4, height: lowerSqueeze + 3)),
                        with: .color(lid)
                    )
                }
            } else {
                let lidDrop = (1 - wide) * eyeH * (orange ? 0.28 : 0.46)
                if lidDrop > 0.3 {
                    eyeCtx.fill(
                        Path(CGRect(x: rect.minX - 2, y: rect.minY - 2, width: rect.width + 4, height: lidDrop + 2)),
                        with: .color(lid)
                    )
                }
            }
            if orange {
                // Outline only the visible part of the eye, with a drawn eyelid across the top.
                var leftDrop: CGFloat = 0
                var rightDrop: CGFloat = 0
                var lower: CGFloat = 0
                if effort > 0.12 {
                    let eAmt = smoothstep(0.12, 0.88, effort)
                    let innerDrop = eyeH * (0.14 + 0.38 * eAmt)
                    let outerDrop = eyeH * (0.04 + 0.12 * eAmt)
                    leftDrop = idx == 0 ? outerDrop : innerDrop
                    rightDrop = idx == 0 ? innerDrop : outerDrop
                    lower = smoothstep(0.42, 1.0, effort) * eyeH * 0.22
                } else {
                    leftDrop = (1 - wide) * eyeH * 0.28
                    rightDrop = leftDrop
                }
                var rim = ctx
                rim.translateBy(x: c.x, y: c.y)
                rim.rotate(by: .degrees(slantDeg))
                rim.translateBy(x: -c.x, y: -c.y)

                let slope = (rightDrop - leftDrop) / rect.width
                func lidY(_ x: CGFloat) -> CGFloat { rect.minY + leftDrop + slope * (x - rect.minX) }
                let hasLid = leftDrop > 0.3 || rightDrop > 0.3
                var visible = Path()
                visible.move(to: CGPoint(x: rect.minX - 3, y: hasLid ? lidY(rect.minX - 3) : rect.minY - 3))
                visible.addLine(to: CGPoint(x: rect.maxX + 3, y: hasLid ? lidY(rect.maxX + 3) : rect.minY - 3))
                visible.addLine(to: CGPoint(x: rect.maxX + 3, y: lower > 0.3 ? rect.maxY - lower : rect.maxY + 3))
                visible.addLine(to: CGPoint(x: rect.minX - 3, y: lower > 0.3 ? rect.maxY - lower : rect.maxY + 3))
                visible.closeSubpath()

                var outline = rim
                outline.clip(to: visible)
                outline.stroke(Path(ellipseIn: rect), with: .color(OrangeTabby.ink.opacity(0.88)), style: StrokeStyle(lineWidth: 1.25))

                var lids = rim
                lids.clip(to: Path(ellipseIn: rect.insetBy(dx: -0.5, dy: -0.5)))
                if hasLid {
                    var line = Path()
                    line.move(to: CGPoint(x: rect.minX - 2, y: lidY(rect.minX - 2)))
                    line.addLine(to: CGPoint(x: rect.maxX + 2, y: lidY(rect.maxX + 2)))
                    lids.stroke(line, with: .color(OrangeTabby.ink.opacity(0.88)), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                }
                if lower > 0.3 {
                    var line = Path()
                    line.move(to: CGPoint(x: rect.minX - 2, y: rect.maxY - lower))
                    line.addLine(to: CGPoint(x: rect.maxX + 2, y: rect.maxY - lower))
                    lids.stroke(line, with: .color(OrangeTabby.ink.opacity(0.88)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
            }
        }
    }

    /// Clean B&W comic cat mouth:
    /// - Sitting open / purring: delicate minimal white 'ω' cat smile
    /// - Inhaling / swallowing: classic cute B&W cartoon open D-mouth (solid crisp white cavity with soft-gray tongue crescent — zero creepy target rings!)
    ///   plus dynamic suction wind streaks & particles streaming from the air IN FRONT of the mouth straight in.
    static func drawMouthAndSuctionVFX(
        pose: VoidCatPose,
        in bodyCtx: GraphicsContext,
        headCtx: GraphicsContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint
    ) {
        let m = CGFloat(pose.mouthOpen)
        let cx = headCenter.x
        let cy = headCenter.y

        // Straining tight clenched mouth when reaching hard to grab a distant cursor!
        let effort = CGFloat(pose.effort)
        if effort > 0.22 && m < 0.20 {
            let alpha = Double(smoothstep(0.22, 0.65, effort)) * Double(1 - smoothstep(0.08, 0.20, m))
            let my = cy + h * 0.068
            let mx = cx - w * 0.022
            var grit = Path()
            // Tight little strained wavy/clenched comic cat mouth ("hnnng almost got it!")
            grit.move(to: CGPoint(x: mx - w * 0.044, y: my + h * 0.004))
            grit.addQuadCurve(
                to: CGPoint(x: mx, y: my - h * 0.006),
                control: CGPoint(x: mx - w * 0.022, y: my - h * 0.012)
            )
            grit.addQuadCurve(
                to: CGPoint(x: mx + w * 0.044, y: my + h * 0.004),
                control: CGPoint(x: mx + w * 0.022, y: my - h * 0.012)
            )
            headCtx.stroke(
                grit,
                with: .color((pose.catStyle == .orangeTabby ? OrangeTabby.ink : .white).opacity(0.90 * alpha)),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
            )
            if m <= 0.10 { return }
        }

        // Clean, cute minimal 'ω' cat mouth when sitting out (shelf open) or purring
        let sitSmile = smoothstep(0.55, 0.92, CGFloat(pose.emerge)) * (1 - smoothstep(0.15, 0.45, effort))
        let smileStrength = max(sitSmile * 0.92, CGFloat(max(0, (pose.purr - 0.45) / 0.35)))
        if smileStrength > 0.05 && m < 0.20 {
            let alpha = Double(min(1, smileStrength)) * Double(1 - smoothstep(0.08, 0.20, m))
            let my = cy + h * 0.064
            let mx = cx - w * 0.015
            var smile = Path()
            smile.move(to: CGPoint(x: mx - w * 0.048, y: my - h * 0.003))
            smile.addQuadCurve(
                to: CGPoint(x: mx, y: my - h * 0.002),
                control: CGPoint(x: mx - w * 0.024, y: my + h * 0.022)
            )
            smile.addQuadCurve(
                to: CGPoint(x: mx + w * 0.048, y: my - h * 0.003),
                control: CGPoint(x: mx + w * 0.024, y: my + h * 0.022)
            )
            headCtx.stroke(
                smile,
                with: .color((pose.catStyle == .orangeTabby ? OrangeTabby.ink : .white).opacity(0.88 * alpha)),
                style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
            )
            if m <= 0.10 { return }
        }

        // Open mouth for inhaling / swallowing (smoothly opens from small cute 'D' to wide PopCat comic maw)
        let v = smoothstep(0.18, 0.95, m)
        guard v > 0.03 else { return }

        // Small, low, genuinely cute rounded cat mouth well below the eyes (ZERO uncanny vampire grin!)
        let mouthCenter = CGPoint(
            x: cx - w * lerp(0.015, 0.025, v),
            y: cy + h * lerp(0.078, 0.095, v)
        )
        let rx = w * lerp(0.026, 0.058, v)
        let ry = h * lerp(0.018, 0.044, v)

        let mouthRect = CGRect(
            x: mouthCenter.x - rx,
            y: mouthCenter.y - ry,
            width: rx * 2,
            height: ry * 2
        )
        let mouthPath = Path(ellipseIn: mouthRect)
        let mouthAlpha = pose.catStyle == .orangeTabby ? Double(min(1, v * 3.0)) : Double(min(1, v * 1.4))

        // Soft warm-rose cat mouth interior (super cute on pure-black cat, zero sticker outline)
        headCtx.fill(mouthPath, with: .color(Color(red: 0.48, green: 0.19, blue: 0.25).opacity(mouthAlpha)))

        var inner = headCtx
        inner.clip(to: mouthPath)
        let tongueRect = CGRect(
            x: mouthCenter.x - rx * 0.85,
            y: mouthCenter.y + ry * 0.05,
            width: rx * 1.70,
            height: ry * 1.30
        )
        inner.fill(
            Path(ellipseIn: tongueRect),
            with: .color(Color(red: 0.95, green: 0.58, blue: 0.65).opacity(mouthAlpha))
        )

        if pose.catStyle == .orangeTabby {
            headCtx.stroke(mouthPath, with: .color(OrangeTabby.ink.opacity(mouthAlpha)), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        }

        // Cute floating burp bubbles drifting up from the mouth when full (>= 6 items)!
        let burpT = CGFloat(pose.burpProgress)
        if burpT > 0.02 && burpT < 0.98 {
            let fade = Double(sin(burpT * .pi))
            let specs: [(dx: CGFloat, dy: CGFloat, r: CGFloat, lag: CGFloat)] = [
                (-w * 0.24, -h * 0.04, 3.4, 0.00),
                (-w * 0.34, -h * 0.14, 5.0, 0.10),
                (-w * 0.42, -h * 0.23, 2.8, 0.20),
            ]
            for s in specs {
                let t = max(0, min(1, (burpT - s.lag) / max(0.01, 1 - s.lag)))
                guard t > 0.02 else { continue }
                let bx = mouthCenter.x - w * 0.12 + s.dx * (0.45 + 0.75 * t)
                let by = mouthCenter.y + h * 0.02 + s.dy * (0.30 + 0.95 * t)
                let r = s.r * (0.65 + 0.45 * sin(t * .pi))
                let bubble = Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2))
                if pose.catStyle == .orangeTabby {
                    bodyCtx.fill(bubble, with: .color(OrangeTabby.cream.opacity(0.88 * fade)))
                    bodyCtx.stroke(bubble, with: .color(OrangeTabby.ink.opacity(0.80 * fade)), style: StrokeStyle(lineWidth: 1.2))
                } else {
                    bodyCtx.fill(bubble, with: .color(Color.white.opacity(0.28 * fade)))
                    bodyCtx.stroke(bubble, with: .color(Color.white.opacity(0.92 * fade)), style: StrokeStyle(lineWidth: 1.3))
                }
            }
        }

        // Suction airflow wind streaks & motes IN THE AIR IN FRONT OF THE MOUTH (suppressed during burp)
        let windIntensity = burpT > 0.02 ? 0 : smoothstep(0.45, 0.95, m)
        guard windIntensity > 0.04 else { return }
        let suction = pose.suctionPhase
        let intakePt = CGPoint(x: mouthCenter.x - rx * 0.95, y: mouthCenter.y + ry * 0.08)

        // 5 sleek curved comic airflow streaks rushing from outside into intakePt
        for i in 0..<5 {
            let phase = CGFloat((suction * 1.2 + Double(i) / 5.0).truncatingRemainder(dividingBy: 1.0))
            let eased = phase * phase
            // Narrow horizontal fan strictly IN FRONT of the mouth (angles around pi = straight left)
            let fanAngle = CGFloat.pi + CGFloat(i - 2) * 0.22
            let maxDist = w * 0.46
            let minDist = w * 0.04

            let headDist = lerp(maxDist, minDist, eased)
            let tailDist = min(maxDist * 1.05, headDist + w * lerp(0.18, 0.06, eased))

            let startPt = CGPoint(
                x: intakePt.x + cos(fanAngle) * tailDist,
                y: intakePt.y + sin(fanAngle) * tailDist * 0.85
            )
            let endPt = CGPoint(
                x: intakePt.x + cos(fanAngle) * headDist,
                y: intakePt.y + sin(fanAngle) * headDist * 0.85
            )
            let midAngle = fanAngle + (fanAngle > .pi ? -0.10 : 0.10) * (1 - eased)
            let midDist = (tailDist + headDist) * 0.5
            let ctrlPt = CGPoint(
                x: intakePt.x + cos(midAngle) * midDist,
                y: intakePt.y + sin(midAngle) * midDist * 0.85
            )

            var wind = Path()
            wind.move(to: startPt)
            wind.addQuadCurve(to: endPt, control: ctrlPt)

            let alpha = Double(sin(phase * .pi)) * Double(windIntensity)
            let strokeW = lerp(1.1, 2.0, 1 - eased)
            headCtx.stroke(
                wind,
                with: .color(.black.opacity(alpha * 0.48)),
                style: StrokeStyle(lineWidth: strokeW + 1.2, lineCap: .round)
            )
            headCtx.stroke(
                wind,
                with: .color(.white.opacity(alpha * 0.90)),
                style: StrokeStyle(lineWidth: strokeW, lineCap: .round)
            )
        }

        // 6 small crisp air-suction particles rushing into the mouth from outside
        for i in 0..<6 {
            let phase = CGFloat((suction * 1.45 + Double(i) / 6.0).truncatingRemainder(dividingBy: 1.0))
            let eased = phase * phase
            let fanAngle = CGFloat.pi + CGFloat((i % 5) - 2) * 0.24
            let dist = lerp(w * 0.44, w * 0.03, eased)
            let pt = CGPoint(
                x: intakePt.x + cos(fanAngle) * dist,
                y: intakePt.y + sin(fanAngle) * dist * 0.85
            )
            let r = lerp(2.1, 0.8, eased) * windIntensity
            let alpha = Double(sin(phase * .pi)) * Double(windIntensity)
            headCtx.fill(
                Path(ellipseIn: CGRect(x: pt.x - r - 0.5, y: pt.y - r - 0.5, width: (r + 0.5) * 2, height: (r + 0.5) * 2)),
                with: .color(.black.opacity(alpha * 0.45))
            )
            headCtx.fill(
                Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                with: .color(.white.opacity(alpha * 0.92))
            )
        }
    }
}
