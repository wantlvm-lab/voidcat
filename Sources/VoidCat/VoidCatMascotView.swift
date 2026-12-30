import SwiftUI
import AppKit
import VoidCatCore

enum VoidCatMascotState: Equatable {
    case idle
    case swallowing
    case spitting
}

/// Reactive power & sleep state shared between `EdgePanelController` (system/display/lock observers),
/// `VoidCatRigController` (idle deep-sleep), and `VoidCatVectorLayerView` (display-link pause control).
@MainActor
final class CatPowerState: ObservableObject {
    static let shared = CatPowerState()

    /// True whenever rendering & pointer polling should be completely paused (0 fps, 0 timer wakeups).
    @Published private(set) var isRenderPaused: Bool = false
    /// True while the cat is in deep idle sleep (allows pointer polling to drop from 60Hz to 8Hz).
    @Published var isCatDeepSleeping: Bool = false

    var isPanelHidden: Bool = false { didSet { syncPaused() } }
    var isSystemSleeping: Bool = false { didSet { syncPaused() } }
    var isDisplaySleeping: Bool = false { didSet { syncPaused() } }
    var isSessionLocked: Bool = false { didSet { syncPaused() } }

    private func syncPaused() {
        let paused = VoidShelfLogic.isPowerPaused(
            panelHidden: isPanelHidden,
            systemSleeping: isSystemSleeping,
            displaySleeping: isDisplaySleeping,
            sessionLocked: isSessionLocked
        )
        if paused != isRenderPaused {
            isRenderPaused = paused
        }
    }
}

/// Publishes whether the tucked empty cat should show its subtle non-interactive "Hold ⌥ to move" badge.
@MainActor
final class VoidCatDodgeHintState: ObservableObject {
    static let shared = VoidCatDodgeHintState()
    @Published var visible: Bool = false
}

/// Shared lightweight bridge between AppKit (panel geometry, continuous pull-out drag) and the SwiftUI cat rig.
@MainActor
enum CatPointerTracker {
    /// Current edge panel frame in AppKit screen coordinates (origin bottom-left).
    static var panelFrame: NSRect = .zero
    static var edgeSide: VoidEdgeSide = .right
    /// True in headless snapshot/media rendering mode: no live mouse reads, deterministic poses.
    static var headless: Bool = false
    /// True while the user hid the desktop cat from the menu bar (reactively pauses rendering & timers).
    static var isPanelHidden: Bool {
        get { CatPowerState.shared.isPanelHidden }
        set { CatPowerState.shared.isPanelHidden = newValue }
    }
    /// Mirrors `store.settings.soundEnabled` so rig & drop cues respect the user's audio toggle.
    static var soundEnabled: Bool = true
    /// Mirrors `store.settings.autoDodgeWhenEmpty` so empty-state quiet peek & hover dodge stay in sync.
    static var autoDodgeWhenEmpty: Bool = true
    /// True while a one-shot rig animation (inhale, gulp, spit, suck, burp, digest, dizzy) owns the cat.
    static var isTransientRigAction: Bool = false
    /// Cached width of the screen hosting the panel, updated by `EdgePanelController` so the 60fps loop
    /// never scans `NSScreen.screens`.
    static var currentScreenWidth: Double = 1440.0
    /// Smoothed vertical drag velocity (pt per event-frame, positive = moving down).
    static var verticalDragVelocity: CGFloat = 0
    static var isVerticalDragging: Bool = false
    /// True while the full-body drag canvas (`420×420`) is active (from drag start through snap completion).
    static var carryActive: Bool = false
    /// Active facing edge side while carried (smoothly flips when crossing screen center).
    static var carryFacingSide: VoidEdgeSide = .right
    /// One-shot scruff anchor snap override used on release handoff so panel repositioning has 0.0pt visual jump.
    static var carryAnchorSnapOverride: CGPoint? = nil
    /// Continuous carry posture target (0 = horizontal docked along edge, 1 = vertically lifted by scruff).
    static var carryTarget: Double = 0
    /// Target scruff position inside the canonical 420×420 drag canvas (right-edge orientation; x = 420 is screen edge).
    static var carryCanvasScruff: CGPoint = VoidCatCarryLayout.scruff
    /// Horizontal & vertical pointer speed in pt/s, driving the multi-spring dangling physics.
    static var carryVelocityX: CGFloat = 0
    static var carryVelocityY: CGFloat = 0
    static var carryVelocityTime: TimeInterval = 0
    /// True while the cat is plummeting vertically after being released away from both screen edges.
    static var isFreeFalling: Bool = false
    /// Normalized downward fall speed (0..1) driving limb flutter & tail streaming.
    static var freeFallProgress: Double = 0
    /// When true, keeps the docked cat shifted completely behind the side bezel (invisible & multi-monitor safe).
    static var holdEdgeHidden: Bool = false
    /// Incremented right as the cat pops freshly back out from the side screen edge after falling off the bottom.
    static var reemergeToken: Int = 0
    /// Headless snapshot overrides.
    static var snapshotCarry: Double = 0
    static var snapshotSwing: Double = 0
    static var snapshotEmptyDodge: Double = 0

    static let slotWidth: CGFloat = 196
    static let slotHeight: CGFloat = 180

    static var currentPose = VoidCatPose(emerge: 0.24)
    private static let dragPasteboard = NSPasteboard(name: .drag)
    private static var dragBaseline: Int = NSPasteboard(name: .drag).changeCount
    private static var lastDragBaselineCheck: CFAbsoluteTime = 0
    private static var wasLeftMouseDown: Bool = false
    private static var anchorPose: VoidCatPose?
    private(set) static var externalDragActive = false

    /// A pressed button alone is not a drag. Require a new system dragging pasteboard session.
    static func refreshDragDetection() {
        guard !headless else { return }
        let leftDown = (NSEvent.pressedMouseButtons & 1) != 0
        guard leftDown else {
            let now = CFAbsoluteTimeGetCurrent()
            if wasLeftMouseDown || now - lastDragBaselineCheck >= 0.25 {
                dragBaseline = dragPasteboard.changeCount
                lastDragBaselineCheck = now
            }
            wasLeftMouseDown = false
            anchorPose = nil
            externalDragActive = false
            return
        }
        wasLeftMouseDown = true
        if anchorPose == nil { anchorPose = currentPose }
        guard !VoidDragCoordinator.isInternalDrag, !isVerticalDragging,
              dragPasteboard.changeCount != dragBaseline else {
            externalDragActive = false
            return
        }
        let types = dragPasteboard.types ?? []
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
    /// Playful mouse-snatch lunge (+ = dart forward to grab, - = hook & rake pull-back).
    var pawSwat: Double = 0
    /// Vertical cat-bat swing arc perpendicular to the lunge (-1.3 = raised high up, +1.3 = slapped low down).
    var pawSwatArc: Double = 0
    /// Wrist curl articulation (-1 = cocked back open slap, +1 = hooked inward scooping cursor back).
    var pawWristCurl: Double = 0
    /// 0..1 comic paw-swipe motion lines at peak strike velocity.
    var swatVFX: Double = 0
    /// 0..1 pre-pounce crouch & butt-wiggle hunting tension.
    var stalkWiggle: Double = 0
    /// 0..1 hunting tail-twitch energy when locking onto the cursor.
    var tailHunting: Double = 0
    /// Open palm / pink toe-bean visibility for playful grabs without triggering the straining face (0..1).
    var pawOpen: Double = 0
    /// 0..1 playful engagement when the cursor is teasing around the cat.
    var playfulness: Double = 0
    var strainPhase: Double = 0
    var burpProgress: Double = 0
    /// 0..1 brief celebratory sparkle pop right after gulping down an item.
    var gulpProgress: Double = 0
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
    /// 0 = docked horizontal peek, 1 = fully lifted by the scruff.
    var carry: Double = 0
    /// Base pendulum angle in degrees (used by static snapshots; live rig drives independent springs below).
    var carrySwing: Double = 0
    /// Independent multi-spring dangling physics channels (degrees / stretch ratio).
    var spineSwing: Double = 0
    var hipSwing: Double = 0
    var frontPawSwing: Double = 0
    var hindLegSwing: Double = 0
    var tailSwing: Double = 0
    var scruffStretch: Double = 0
    /// Live scruff anchor in canonical 420×420 carry canvas coordinates (smoothly springs back on release).
    var carryAnchorX: Double = Double(VoidCatCarryLayout.scruff.x)
    var carryAnchorY: Double = Double(VoidCatCarryLayout.scruff.y)
    /// 0 = held by scruff, 1 = vertically plummeting (startled face, flailing paws, upward-streaming tail).
    var freeFall: Double = 0
    /// 0 = normal docked peek, 1 = completely tucked behind the side screen bezel before re-emerging.
    var edgeHide: Double = 0
    /// 0..1 dizzy expression & orbiting stars triggered by shaking the scruff-lifted cat back and forth.
    var dizzy: Double = 0
    /// 0..1 sleepy drowsiness ramping up before falling asleep when the cursor stays idle.
    var drowsy: Double = 0
    /// 0..1 deep sleep state (curled up, closed ◡ ◡ eyes, floating Zzz, no cursor tracking).
    var sleep: Double = 0
    /// 0..1 shy tuck & fade while dodging ordinary hover when the pocket is empty.
    var emptyDodge: Double = 0
    /// Smooth horizontal facing scale (-1 = facing right on left edge, +1 = facing left on right edge).
    var facingScaleX: Double = 1.0
    /// True when the outer Canvas is horizontally mirrored (left edge), so glyphs like `Z z z` pre-flip and stay readable!
    var flipGlyphsX: Bool = false
}

/// 60fps physics controller for the single unified VoidCat rig.
@MainActor
final class VoidCatRigController {
    // Inputs (plain values written directly by `VoidCatVectorLayerView` / headless preview)
    var shelfOpen = false
    var dragTargeted = false
    var swallowPulse = false
    var hovered = false
    var edgeSide: VoidEdgeSide = .right
    var itemCount: Int = 0
    /// Edge-deduped sleep flag synced into `CatPowerState.shared.isCatDeepSleeping`.
    private var lastDeepSleeping: Bool = false
    /// Edge-deduped dodge-hint flag avoiding `@Published` KeyPath lookup on every 60fps tick.
    private var lastDodgeHintVisible: Bool = false

    private var emerge = RigSpring(0.36)
    private var pawReach = RigSpring(0.74)
    private var effort = RigSpring(0)
    private var pawSwat = RigSpring(0)
    private var pawSwatArc = RigSpring(0)
    private var pawWristCurl = RigSpring(0)
    private var swatVFX = RigSpring(0)
    private var stalkWiggle = RigSpring(0)
    private var tailHunting = RigSpring(0)
    private var pawOpen = RigSpring(0)
    private var playAttention = RigSpring(0)
    private var pawAimY = RigSpring(0)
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
    private var spineSwing = RigSpring(0)
    private var hipSwing = RigSpring(0)
    private var frontPawSwing = RigSpring(0)
    private var hindLegSwing = RigSpring(0)
    private var tailSwing = RigSpring(0)
    private var scruffStretch = RigSpring(0)
    private var carryAnchorX = RigSpring(Double(VoidCatCarryLayout.scruff.x))
    private var carryAnchorY = RigSpring(Double(VoidCatCarryLayout.scruff.y))
    private var freeFall = RigSpring(0)
    private var edgeHide = RigSpring(0)
    private var dizzy = RigSpring(0)
    private var drowsy = RigSpring(0)
    private var sleep = RigSpring(0)
    private var emptyDodge = RigSpring(0)
    private var dodgeExitDeadline: Double = -10
    private var facingScaleX = RigSpring(1.0)
    private var wasCarryActive = false
    private var hasInitializedFacing = false
    private var lastCarryFacingSide: VoidEdgeSide = .right
    private var lastReemergeToken: Int = 0
    private var lastCursorActivityAt: Double = 0
    private var wakeUpAt: Double = -10
    private static let drowsyStartDelay: Double = 10.0
    private static let sleepIdleDelay: Double = 18.0

    // Shake-to-dizzy state while held by the scruff.
    private var shakeEnergy: Double = 0
    private var lastShakeSignX: Int = 0
    private var lastShakeSignY: Int = 0
    private var lastShakeDirXAt: Double = -10
    private var lastShakeDirYAt: Double = -10
    private var lastShakeReversalAt: Double = -10
    private var dizzyUntil: Double = -10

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
    private var playedBurpSoundForAt: Double = -10
    private var lastPurrSoundAt: Double = -10

    // Petting detection. Sampled from the real cursor each frame and limited to the visible cat body.
    private var petting = VoidCatPettingDetector()
    private var purrUntil: Double = -10

    // Playful mouse-snatching ("抢鼠标") repertoire when the cursor teases around the cat.
    private enum MousePlayMove: Int {
        case stalkPounce   // crouch, butt-wiggle, explosive forward lunge, hook drag-in
        case rapidFlurry   // fast triple "bap-bap-bap!" alternating cat slaps
        case curiousTap    // head-tilt, ginger double boop-tap on a still/slow cursor
        case overheadSlap  // raise paw high above face, smack straight down & hold
        case scoopSweep    // wide circular arc sweeping & scooping cursor toward chest
        case feintFlutter  // eager forward stretch + kitten paw-flutter at cursor
    }
    private var lastMouseScreen: NSPoint?
    private var lastPlayMotionAt: Double = -10
    private var swatStartAt: Double = -10
    private var swatDuration: Double = 0.55
    private var swatDir: Double = 1.0
    private var currentPlayMove: MousePlayMove = .stalkPounce
    private var nextSwatAllowedAt: Double = 0
    private var swatCounter: Int = 0
    private var playHeadTiltOffset: Double = 0
    private var playEmergeOffset: Double = 0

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
            if CatPointerTracker.soundEnabled && (clock - lastPurrSoundAt) > 1.8 {
                lastPurrSoundAt = clock
                SoundSynthesizer.shared.playPurr()
            }
        }
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }

    /// Advances the simulation to `date` and returns the pose to draw.
    func advance(to date: Date, swallowTrigger: Int, clearTrigger: Int = 0) -> VoidCatPose {
        let headless = CatPointerTracker.headless
        var rawDt: Double = 0
        if let last = lastDate {
            rawDt = date.timeIntervalSince(last)
        }
        lastDate = date
        rawDt = min(max(rawDt, 0), 0.25)
        // Allow dt to track 6–10fps intervals in real time (RigSpring substeps at 120Hz for stability)
        // so slow calm/sleep animations never lag behind `clock` and falsely trigger 60fps wakeups.
        let dt: Double = headless ? 0 : min(rawDt, 0.18)
        clock += headless ? 0 : rawDt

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

        let effectiveEdgeSide = (!headless && CatPointerTracker.carryActive)
            ? CatPointerTracker.carryFacingSide
            : edgeSide

        // Live pointer ----------------------------------------------------
        var dist: Double = 10_000
        var toMouseX: Double = 0   // interior-space, + = toward screen interior
        var toMouseY: Double = 0   // canvas-space, + = down
        var screenWidth: Double = 1440.0
        var mouseSpeed: Double = 0
        var mouseMoveDist: Double = 0
        if !headless && CatPointerTracker.panelFrame != .zero {
            let mouse = NSEvent.mouseLocation
            if let prev = lastMouseScreen {
                let mdx = Double(mouse.x - prev.x)
                let mdy = Double(mouse.y - prev.y)
                mouseMoveDist = (mdx * mdx + mdy * mdy).squareRoot()
                if dt > 0 {
                    mouseSpeed = mouseMoveDist / max(dt, 1.0 / 120.0)
                }
            } else {
                lastCursorActivityAt = clock
            }
            lastMouseScreen = mouse
            let head = headScreenPoint()
            let dxScreen = Double(mouse.x - head.x)
            let dyScreen = Double(mouse.y - head.y)
            dist = (dxScreen * dxScreen + dyScreen * dyScreen).squareRoot()
            let interiorSign: Double = effectiveEdgeSide == .right ? -1 : 1
            toMouseX = dxScreen * interiorSign
            toMouseY = -dyScreen
            screenWidth = max(600.0, CatPointerTracker.currentScreenWidth)
        }

        let prox = max(0, min(1, 1 - dist / 260.0))
        proximity.target = hovered ? max(prox, 0.6) : prox

        // Screen-width-aware reach: always wants to grab the cursor; leans further out across the screen,
        // and triggers the straining expression only when cursor approaches the opposite screen edge!
        let acrossRatio: Double = (!headless && !shelfOpen && !CatPointerTracker.carryActive)
            ? Self.clamp(toMouseX / screenWidth, 0.0, 1.0)
            : 0.0
        let farPeek: Double = Self.clamp((acrossRatio - 0.18) / 0.70, 0.0, 1.0)
        let oppositeEdgeEffort: Double = (!hovered && !CatPointerTracker.carryActive)
            ? Self.clamp((acrossRatio - 0.78) / 0.17, 0.0, 1.0)
            : 0.0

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
        if isBurping && playedBurpSoundForAt != burpAt {
            playedBurpSoundForAt = burpAt
            if CatPointerTracker.soundEnabled {
                SoundSynthesizer.shared.playBurp()
            }
        }
        let isBurpPending = !headless && burpAt > 0 && clock >= gulpAt && clock < burpAt
        let isBurpLocked = isBurpPending || isBurping
        let sinceDigest = clock - digestAt
        let digestDuration = 1.25
        let digestT: Double = (!headless && sinceDigest >= 0 && sinceDigest < digestDuration) ? (sinceDigest / digestDuration) : 0.0
        let isDigesting = digestT > 0.0

        // Check if the cat just finished falling off-screen and should emerge fresh from the side bezel.
        if !headless {
            if CatPointerTracker.holdEdgeHidden {
                edgeHide.value = 1.0
                edgeHide.target = 1.0
                edgeHide.velocity = 0
                emerge.value = 0.22
                emerge.velocity = 0
                pawReach.value = 0.20
                pawReach.velocity = 0
                freeFall.value = 0
                freeFall.target = 0
                freeFall.velocity = 0
                dizzyUntil = -10
                shakeEnergy = 0
                dizzy.value = 0
                dizzy.target = 0
                dizzy.velocity = 0
            } else if CatPointerTracker.reemergeToken != lastReemergeToken {
                lastReemergeToken = CatPointerTracker.reemergeToken
                edgeHide.value = 1.0
                edgeHide.velocity = 0
                edgeHide.target = 0.0
                emerge.value = 0.22
                emerge.velocity = 0
                pawReach.value = 0.25
                pawReach.velocity = 0
                freeFall.value = 0
                freeFall.target = 0
                freeFall.velocity = 0
                dizzyUntil = -10
                shakeEnergy = 0
                dizzy.value = 0
                dizzy.target = 0
                dizzy.velocity = 0
                squash.velocity += 4.2
                earPerk.velocity += 5.0
            } else {
                edgeHide.target = 0.0
            }
        }
        let isFalling = !headless && CatPointerTracker.isFreeFalling
        freeFall.target = isFalling ? 1.0 : 0.0

        // Shake-to-dizzy detection while held by the scruff in open air.
        // Straight cross-screen drags have 0 velocity reversals and never trigger dizziness;
        // shaking back-and-forth (horizontal, vertical, or circular) accumulates shakeEnergy!
        if !headless {
            let canAccumulateShake = CatPointerTracker.carryActive
                && !isFalling
                && carry.value > 0.45
                && CatPointerTracker.carryTarget > 0.45
            if canAccumulateShake {
                let age = Date().timeIntervalSinceReferenceDate - CatPointerTracker.carryVelocityTime
                let rawVx = age > 0.08 ? 0.0 : Double(CatPointerTracker.carryVelocityX)
                let rawVy = age > 0.08 ? 0.0 : Double(CatPointerTracker.carryVelocityY)
                var reversed = false
                if abs(rawVx) > 340 {
                    let signX = rawVx > 0 ? 1 : -1
                    if lastShakeSignX != 0 && signX != lastShakeSignX
                        && (clock - lastShakeDirXAt) < 0.65
                        && (clock - lastShakeReversalAt) > 0.07 {
                        reversed = true
                    }
                    lastShakeSignX = signX
                    lastShakeDirXAt = clock
                }
                if abs(rawVy) > 340 {
                    let signY = rawVy > 0 ? 1 : -1
                    if lastShakeSignY != 0 && signY != lastShakeSignY
                        && (clock - lastShakeDirYAt) < 0.65
                        && (clock - lastShakeReversalAt) > 0.07 {
                        reversed = true
                    }
                    lastShakeSignY = signY
                    lastShakeDirYAt = clock
                }
                if reversed {
                    let wasDizzy = clock < dizzyUntil
                    lastShakeReversalAt = clock
                    shakeEnergy = min(1.8, shakeEnergy + 0.40)
                    if shakeEnergy >= 0.95 {
                        dizzyUntil = max(dizzyUntil, clock + (wasDizzy ? 2.8 : 3.5))
                        if !wasDizzy {
                            squash.velocity += 3.2
                            headTilt.velocity += 22.0
                            if CatPointerTracker.soundEnabled {
                                SoundSynthesizer.shared.playDizzy()
                            }
                        }
                    }
                } else if (clock - lastShakeReversalAt) > 0.32 {
                    shakeEnergy = max(0, shakeEnergy - dt * 0.90)
                }
            } else {
                shakeEnergy = max(0, shakeEnergy - dt * 2.2)
                lastShakeSignX = 0
                lastShakeSignY = 0
            }
        }
        let isDizzy = !headless
            && clock < dizzyUntil
            && !isFalling
            && !isDigesting
            && !isBurpLocked
            && !swallowing
            && !isSuckingBack
        dizzy.target = isDizzy ? 1.0 : 0.0

        // Idle cursor sleep detection:
        // After 18s of stillness the cat gets drowsy (heavy eyelids, relaxes paw);
        // after 25s it curls up and falls asleep (stops tracking mouse, slow breathing, Zzz);
        // any cursor movement or interaction immediately wakes it up with a cute perk!
        let buttonsDown = !headless && NSEvent.pressedMouseButtons != 0
        let hasActiveInteraction = mouseMoveDist > 1.5
            || buttonsDown
            || shelfOpen
            || swallowing
            || isGulping
            || isSpittingOut
            || isSuckingBack
            || isBurpLocked
            || isDigesting
            || isFalling
            || isDizzy
            || CatPointerTracker.carryActive
            || CatPointerTracker.holdEdgeHidden
            || VoidDragCoordinator.isInternalDrag
            || clock < purrUntil
        if !headless && hasActiveInteraction {
            if sleep.value > 0.30 {
                wakeUpAt = clock
                squash.velocity += 4.2
                earPerk.velocity += 4.8
                nextSwatAllowedAt = max(nextSwatAllowedAt, clock + 0.65)
            }
            lastCursorActivityAt = clock
        }
        let idleSeconds = headless ? 0.0 : max(0.0, clock - lastCursorActivityAt)
        let isSleeping = !headless && idleSeconds >= Self.sleepIdleDelay
        let drowsyTarget = (!headless && !isSleeping && idleSeconds >= Self.drowsyStartDelay)
            ? Self.clamp((idleSeconds - Self.drowsyStartDelay) / (Self.sleepIdleDelay - Self.drowsyStartDelay), 0.0, 1.0)
            : (isSleeping ? 1.0 : 0.0)
        drowsy.target = drowsyTarget
        sleep.target = isSleeping ? 1.0 : 0.0
        let justWokeUp = !headless && (clock - wakeUpAt) >= 0 && (clock - wakeUpAt) < 0.45

        let deepSleepNow = !headless && isSleeping && sleep.value > 0.96
        if deepSleepNow != lastDeepSleeping {
            lastDeepSleeping = deepSleepNow
            DispatchQueue.main.async {
                if CatPowerState.shared.isCatDeepSleeping != deepSleepNow {
                    CatPowerState.shared.isCatDeepSleeping = deepSleepNow
                }
            }
        }

        // Suppress cursor distance tracking once drowsy / asleep or resting quietly in empty-dodge mode.
        let optionKeyHeld = !headless && NSEvent.modifierFlags.contains(.option)
        let isTransientAction = swallowing
            || isGulping
            || isSuckingBack
            || isSpittingOut
            || isBurpLocked
            || isDigesting
            || isDizzy
        if !headless {
            CatPointerTracker.isTransientRigAction = isTransientAction
        }
        let canAutoDodgeEmpty = !headless
            && CatPointerTracker.autoDodgeWhenEmpty
            && itemCount == 0
            && !shelfOpen
            && !CatPointerTracker.carryActive
            && !CatPointerTracker.isVerticalDragging
            && !CatPointerTracker.holdEdgeHidden
            && !CatPointerTracker.externalDragActive
            && !VoidDragCoordinator.isInternalDrag
            && !optionKeyHeld
            && !isFalling
            && !isTransientAction

        var isDodgingHover = false
        if canAutoDodgeEmpty && CatPointerTracker.panelFrame != .zero {
            let frame = CatPointerTracker.panelFrame
            let mouse = NSEvent.mouseLocation
            let panelPoint = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
            let restingGeo = VoidCatInteractionGeometry(
                panelSize: frame.size,
                edgeSide: edgeSide,
                emerge: VoidCatInteractionGeometry.emptyDodgeTriggerEmerge
            )
            if restingGeo.containsEmptyDodgeZone(panelPoint, padding: 10) {
                dodgeExitDeadline = clock + 0.45
                isDodgingHover = true
            } else if clock < dodgeExitDeadline {
                isDodgingHover = true
            }
        } else {
            dodgeExitDeadline = -10
        }
        emptyDodge.target = isDodgingHover ? 1.0 : 0.0
        let shouldShowDodgeHint = !headless && isDodgingHover && !optionKeyHeld
        if lastDodgeHintVisible != shouldShowDodgeHint {
            lastDodgeHintVisible = shouldShowDodgeHint
            DispatchQueue.main.async {
                if VoidCatDodgeHintState.shared.visible != shouldShowDodgeHint {
                    VoidCatDodgeHintState.shared.visible = shouldShowDodgeHint
                }
            }
        }

        // Only suppress reaching & mouse play while actively dodging a close-range hover;
        // everywhere else on the desktop, keep the exact outstretched behavior of the previous version.
        let awakeTrackFactor = Self.clamp(1.0 - max(sleep.value * 1.4, drowsy.value * 0.85), 0.0, 1.0)
        let dodgeSuppression = isDodgingHover ? 0.0 : 1.0
        let effectiveFarPeek = farPeek * awakeTrackFactor * dodgeSuppression
        let effectiveOppositeEffort = oppositeEdgeEffort * awakeTrackFactor * dodgeSuppression

        // Playful mouse-snatching ("抢鼠标") when the cursor is around the cat!
        let canPlayWithMouse = !headless
            && !isDodgingHover
            && !shelfOpen
            && !swallowing
            && !isSuckingBack
            && !isBurpLocked
            && !isDigesting
            && !isFalling
            && !isSleeping
            && drowsy.value < 0.15
            && sleep.value < 0.15
            && !CatPointerTracker.holdEdgeHidden
            && !CatPointerTracker.carryActive
            && !VoidDragCoordinator.isInternalDrag
            && !buttonsDown
            && purr.value < 0.28
            && dizzy.value < 0.28
        let playZone: Double = (canPlayWithMouse && toMouseX > -35)
            ? Self.clamp((300.0 - dist) / 145.0, 0.0, 1.0)
            : 0.0
        if playZone > 0.15 && mouseSpeed > 32 {
            lastPlayMotionAt = clock
        }
        let mouseRecentlyMoved = (clock - lastPlayMotionAt) < 3.8
        playAttention.target = playZone

        // Rich multi-move cat hunting repertoire when the cursor teases nearby!
        var swatTarget = 0.0
        var swatArcTarget = 0.0
        var pawOpenTarget = 0.0
        var wristCurlTarget = 0.0
        var swatVFXTarget = 0.0
        var stalkWiggleTarget = 0.0
        var huntingTailTarget = playZone * 0.65
        playHeadTiltOffset = 0
        playEmergeOffset = 0

        if canPlayWithMouse && playZone > 0.14 {
            let activeT = (clock - swatStartAt) / max(0.1, swatDuration)
            if activeT >= 1.0 && clock >= nextSwatAllowedAt {
                let triggerMoving = mouseSpeed > 36
                let triggerParked = playZone > 0.45 && mouseRecentlyMoved && clock >= nextSwatAllowedAt + 0.35
                if triggerMoving || triggerParked {
                    swatCounter += 1
                    let candidate: MousePlayMove
                    if triggerMoving && mouseSpeed > 210 {
                        // Fast teasing wiggle: alternate rapid bap-bap-bap flurry, overhead slap, and wide scoop!
                        let fastMoves: [MousePlayMove] = [.rapidFlurry, .overheadSlap, .scoopSweep, .stalkPounce]
                        candidate = fastMoves[swatCounter % fastMoves.count]
                    } else if triggerParked && !triggerMoving {
                        // Cursor parked teasingly near paw: curious double-tap, stalk-and-pounce, or playful flutter!
                        let slowMoves: [MousePlayMove] = [.curiousTap, .stalkPounce, .feintFlutter, .overheadSlap]
                        candidate = slowMoves[swatCounter % slowMoves.count]
                    } else {
                        // Normal drifting cursor: rich full rotation across all 6 moves!
                        let allMoves: [MousePlayMove] = [
                            .stalkPounce, .overheadSlap, .rapidFlurry, .scoopSweep, .curiousTap, .feintFlutter
                        ]
                        candidate = allMoves[swatCounter % allMoves.count]
                    }
                    // Anti-repeat: never play the exact same move twice in a row.
                    if candidate == currentPlayMove {
                        let nextIdx = (candidate.rawValue + 1) % 6
                        currentPlayMove = MousePlayMove(rawValue: nextIdx) ?? .stalkPounce
                    } else {
                        currentPlayMove = candidate
                    }

                    swatStartAt = clock
                    if toMouseY < -28 {
                        swatDir = -1.0
                    } else if toMouseY > 28 {
                        swatDir = 1.0
                    } else {
                        swatDir = (swatCounter % 2 == 0) ? 1.0 : -1.0
                    }

                    switch currentPlayMove {
                    case .stalkPounce:
                        swatDuration = 1.02
                        nextSwatAllowedAt = clock + swatDuration + (playZone > 0.55 ? 0.36 : 0.62)
                        squash.velocity -= 2.2
                    case .rapidFlurry:
                        swatDuration = 0.78
                        nextSwatAllowedAt = clock + swatDuration + (playZone > 0.55 ? 0.32 : 0.58)
                        squash.velocity += 2.6
                    case .curiousTap:
                        swatDuration = 0.92
                        nextSwatAllowedAt = clock + swatDuration + 0.68
                        squash.velocity += 1.4
                    case .overheadSlap:
                        swatDuration = 0.84
                        nextSwatAllowedAt = clock + swatDuration + (playZone > 0.55 ? 0.38 : 0.64)
                        squash.velocity += 2.2
                    case .scoopSweep:
                        swatDuration = 0.88
                        nextSwatAllowedAt = clock + swatDuration + (playZone > 0.55 ? 0.36 : 0.62)
                        squash.velocity += 2.0
                    case .feintFlutter:
                        swatDuration = 0.82
                        nextSwatAllowedAt = clock + swatDuration + 0.52
                        squash.velocity += 1.8
                    }
                    earPerk.velocity += 2.4
                }
            }

            let t = (clock - swatStartAt) / max(0.1, swatDuration)
            if t >= 0 && t < 1.0 {
                switch currentPlayMove {
                case .stalkPounce:
                    // 1. Crouch + cute pre-pounce butt-wiggle → 2. Explosive forward pounce → 3. Hook drag-in!
                    if t < 0.42 {
                        let c = t / 0.42
                        swatTarget = -0.34 * sin(c * .pi * 0.65)
                        swatArcTarget = sin(t * 28.0) * 0.14
                        wristCurlTarget = 0.45
                        stalkWiggleTarget = sin(c * .pi)
                        huntingTailTarget = 1.0
                        playEmergeOffset = -0.09 * sin(c * .pi * 0.8)
                        playHeadTiltOffset = sin(t * 26.0) * 3.8 + 4.0
                    } else if t < 0.68 {
                        let p = (t - 0.42) / 0.26
                        swatTarget = 1.32
                        swatArcTarget = 0.45 * swatDir * sin(p * .pi)
                        pawOpenTarget = 1.0
                        wristCurlTarget = -0.55
                        swatVFXTarget = sin(p * .pi)
                        huntingTailTarget = 0.95
                        playEmergeOffset = 0.24
                        playHeadTiltOffset = -9.5
                    } else {
                        let r = (t - 0.68) / 0.32
                        swatTarget = -0.52 * sin(r * .pi)
                        swatArcTarget = 0.22 * swatDir * (1.0 - r)
                        wristCurlTarget = 0.92 * sin(r * .pi)
                        playEmergeOffset = 0.06 * (1.0 - r)
                        playHeadTiltOffset = -3.0 * (1.0 - r)
                    }

                case .rapidFlurry:
                    // Triple rapid alternating cat slaps ("bap-bap-bap!") with crisp swoosh lines!
                    let beat = t * 3.0
                    let beatIdx = Int(beat)
                    let u = beat - Double(beatIdx)
                    let altDir = (beatIdx % 2 == 0) ? swatDir : -swatDir
                    huntingTailTarget = 1.0
                    playEmergeOffset = 0.14
                    if u < 0.24 {
                        swatTarget = -0.22
                        swatArcTarget = -0.78 * altDir
                        wristCurlTarget = -0.30
                        pawOpenTarget = 0.35
                        playHeadTiltOffset = -4.0 * altDir
                    } else if u < 0.66 {
                        let s = (u - 0.24) / 0.42
                        swatTarget = 1.08
                        swatArcTarget = 0.84 * altDir
                        pawOpenTarget = 1.0
                        wristCurlTarget = -0.45
                        swatVFXTarget = sin(s * .pi)
                        playHeadTiltOffset = 6.5 * altDir - 5.0
                    } else {
                        swatTarget = -0.28
                        swatArcTarget = 0.20 * altDir
                        wristCurlTarget = 0.55
                    }

                case .curiousTap:
                    // Head-tilted ginger double boop-tap ("poke... poke? is it alive?")
                    huntingTailTarget = 0.72
                    if t < 0.24 {
                        swatTarget = 0.32
                        swatArcTarget = -0.35
                        playHeadTiltOffset = 11.0
                        playEmergeOffset = 0.08
                    } else if t < 0.48 {
                        let u = (t - 0.24) / 0.24
                        swatTarget = 0.58 + 0.22 * sin(u * .pi)
                        swatArcTarget = -0.30 + 0.75 * sin(u * .pi)
                        pawOpenTarget = 0.55 * sin(u * .pi)
                        wristCurlTarget = 0.25 * sin(u * .pi)
                        playHeadTiltOffset = 10.5
                        playEmergeOffset = 0.12
                    } else if t < 0.76 {
                        let u = (t - 0.48) / 0.28
                        swatTarget = 0.62 + 0.28 * sin(u * .pi)
                        swatArcTarget = -0.22 + 0.82 * sin(u * .pi)
                        pawOpenTarget = 0.80 * sin(u * .pi)
                        wristCurlTarget = 0.35 * sin(u * .pi)
                        playHeadTiltOffset = -9.5
                        playEmergeOffset = 0.15
                    } else {
                        let u = (t - 0.76) / 0.24
                        swatTarget = -0.20 * sin(u * .pi)
                        swatArcTarget = 0.0
                        playHeadTiltOffset = -6.0 * (1.0 - u)
                    }

                case .overheadSlap:
                    // High dramatic wind-up above face → smack straight down & pin!
                    huntingTailTarget = 0.95
                    if t < 0.34 {
                        let u = t / 0.34
                        swatTarget = -0.18 + 0.15 * u
                        swatArcTarget = -1.25 * sin(u * .pi * 0.5)
                        pawOpenTarget = 0.90 * u
                        wristCurlTarget = -0.75 * u
                        playHeadTiltOffset = -10.0 * u
                        playEmergeOffset = 0.06
                    } else if t < 0.58 {
                        let u = (t - 0.34) / 0.24
                        swatTarget = 1.10
                        swatArcTarget = -1.25 + 2.35 * min(1.0, u * 1.25)
                        pawOpenTarget = 1.0
                        wristCurlTarget = 0.20
                        swatVFXTarget = sin(u * .pi)
                        playHeadTiltOffset = 8.5 * u - 5.0
                        playEmergeOffset = 0.20
                    } else if t < 0.78 {
                        // Cheeky brief "gotcha!" pin hold
                        swatTarget = 0.92
                        swatArcTarget = 0.96
                        pawOpenTarget = 0.85
                        wristCurlTarget = 0.40
                        playHeadTiltOffset = 4.0
                        playEmergeOffset = 0.16
                    } else {
                        let u = (t - 0.78) / 0.22
                        swatTarget = 0.92 * (1.0 - u) - 0.25 * sin(u * .pi)
                        swatArcTarget = 0.96 * (1.0 - u)
                        wristCurlTarget = 0.75 * sin(u * .pi)
                    }

                case .scoopSweep:
                    // Wide graceful 180° circular sweep scooping the cursor back into its den!
                    huntingTailTarget = 0.90
                    let angle = t * .pi * 2.0
                    swatTarget = sin(angle - 0.45) * 0.92 + 0.28
                    swatArcTarget = -cos(angle) * 0.96 * swatDir
                    pawOpenTarget = (t > 0.18 && t < 0.60) ? 1.0 : 0.0
                    wristCurlTarget = (t > 0.52) ? 1.05 * sin(((t - 0.52) / 0.48) * .pi) : -0.35 * sin(t * .pi)
                    swatVFXTarget = (t > 0.22 && t < 0.62) ? sin(((t - 0.22) / 0.40) * .pi) : 0.0
                    playHeadTiltOffset = -7.5 * sin(t * .pi) + swatArcTarget * 4.0
                    playEmergeOffset = 0.18 * sin(t * .pi)

                case .feintFlutter:
                    // Eager forward stretch + rapid kitten paw-flutter trying to snag a slippery cursor!
                    huntingTailTarget = 0.88
                    if t < 0.76 {
                        let env = sin((t / 0.76) * .pi)
                        swatTarget = 0.88 * env + sin(t * 28.0) * 0.24 * env
                        swatArcTarget = cos(t * 24.0) * 0.56 * env * swatDir
                        pawOpenTarget = 0.95 * env
                        wristCurlTarget = sin(t * 26.0) * 0.55 * env
                        swatVFXTarget = 0.65 * env
                        playHeadTiltOffset = -6.0 * env + sin(t * 14.0) * 5.0 * env
                        playEmergeOffset = 0.16 * env
                    } else {
                        let u = (t - 0.76) / 0.24
                        swatTarget = -0.30 * sin(u * .pi)
                        wristCurlTarget = 0.65 * sin(u * .pi)
                    }
                }
            } else {
                // Between moves: alert, alive hunter's poise with curious head-tilt & subtle paw hover-bob!
                swatTarget = sin(clock * 3.6) * 0.09 * playZone
                swatArcTarget = cos(clock * 2.7) * 0.18 * playZone
                wristCurlTarget = (0.18 + 0.18 * sin(clock * 4.2)) * playZone
                playHeadTiltOffset = sin(clock * 1.9) * 5.5 * playZone
            }
        } else if farPeek > 0.25 && canPlayWithMouse {
            // Even when cursor is further across the screen: occasional playful "come here!" finger-flex beckon!
            let cycle = (clock * 0.42).truncatingRemainder(dividingBy: 1.0)
            if cycle < 0.28 {
                let u = cycle / 0.28
                wristCurlTarget = sin(u * .pi * 2.0) * 0.45 * farPeek
                pawOpenTarget = sin(u * .pi) * 0.55 * farPeek
            }
            huntingTailTarget = farPeek * 0.45
        }
        pawSwat.target = swatTarget
        pawSwatArc.target = swatArcTarget
        pawWristCurl.target = wristCurlTarget
        swatVFX.target = swatVFXTarget
        stalkWiggle.target = stalkWiggleTarget
        tailHunting.target = huntingTailTarget
        pawOpen.target = pawOpenTarget

        // Targets ---------------------------------------------------------
        // Keep the cat comfortably peeking out with paw extended; only tuck in while dodging close hover.
        let basePeek = 0.36
        let playLean = 0.14 * playAttention.value + 0.10 * max(0, pawSwat.value) + playEmergeOffset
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
        } else if CatPointerTracker.carryActive {
            // Keep canonical docked peek level steady while carried so snap-to-dock lands with 0.0pt jump.
            emergeTarget = basePeek
        } else if isDodgingHover {
            // Close-range hover dodge: shyly tuck into the edge while staying 100% opaque.
            emergeTarget = VoidCatInteractionGeometry.emptyRestingEmerge
        } else if isSleeping {
            // Tucked cozy into the edge for a peaceful nap!
            emergeTarget = 0.24
        } else {
            // Comfortably leaned out at all times; lunges forward when playing nearby or stretches out for far cursor
            let drowsyEase = basePeek - 0.10 * drowsy.value
            emergeTarget = max(drowsyEase + 0.40 * effectiveFarPeek, drowsyEase + playLean)
        }
        emerge.target = min(1, emergeTarget)
        // Reaching paw stays extended in normal & hover states;
        // tucks away snugly during close-range dodge, sleep, or swallow/burp/digest one-shot animations.
        if isBurpLocked || isDigesting || swallowing || isSuckingBack || isSleeping || isDodgingHover {
            pawReach.target = 0.0
        } else if shelfOpen {
            pawReach.target = 0.85
        } else if purr.value > 0.35 || dizzy.value > 0.35 {
            pawReach.target = 0.68
        } else {
            let awakeReach = min(1.0, 0.74 + 0.26 * effectiveFarPeek + 0.08 * playZone)
            pawReach.target = awakeReach * (1.0 - 0.68 * drowsy.value)
        }
        effort.target = (!shelfOpen && !swallowing && !isSuckingBack && !isBurpLocked && !isDigesting && !isDizzy && !isSleeping)
            ? effectiveOppositeEffort
            : 0.0

        if isFalling || justWokeUp {
            eyeWide.target = 1.0
        } else if isSleeping {
            eyeWide.target = 0.0
        } else if drowsy.value > 0.05 {
            eyeWide.target = max(0.12, 0.62 * (1.0 - 0.82 * drowsy.value))
        } else if isDizzy {
            eyeWide.target = 0.92
        } else if isBurpLocked {
            eyeWide.target = isBurpPending ? 0.85 : 0.65
        } else if swallowing || isSuckingBack || isSpittingOut {
            eyeWide.target = 1.0
        } else if shelfOpen {
            eyeWide.target = 1.0
        } else if playZone > 0.15 {
            eyeWide.target = max(0.76, 0.88 * playZone)
        } else if isDodgingHover {
            eyeWide.target = 0.48
        } else if hovered {
            eyeWide.target = 0.74
        } else {
            eyeWide.target = max(0.62, max(0.35 * proximity.target, 0.82 * effectiveFarPeek))
        }
        earPerk.target = isFalling
            ? -0.24
            : (isDizzy
                ? -0.18
                : (isSleeping || isDodgingHover
                    ? -0.14
                    : (justWokeUp
                        ? 0.32
                        : (CatPointerTracker.carryActive
                            ? 0.0
                            : (isBurpLocked
                                ? 0.20
                                : min(
                                    0.35,
                                    ((hovered ? 0.18 : 0)
                                        + proximity.target * 0.12
                                        + playZone * 0.18
                                        + effectiveFarPeek * 0.18
                                        + ((swallowing || isSuckingBack) ? 0.30 : 0)
                                        + (shelfOpen ? 0.12 : 0)) * (1.0 - 0.75 * drowsy.value)
                                ))))))

        var mouthTarget = 0.0
        if isFalling {
            // Startled cute 'o' mouth while plummeting downward (wind streaks suppressed via pose.freeFall)
            mouthTarget = 0.56
        } else if isDigesting {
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

        if canAutoDodgeEmpty {
            petting.reset()
        } else {
            updatePetting()
        }
        purr.target = (clock < purrUntil || (isBurping && burpT < 0.88) || (isDigesting && digestT < 0.85)) ? 1 : 0

        // Head tilt: playful on hover/play, crane forward toward cursor, recoil when spitting, rest gently during sleep
        var tilt = 0.0
        if isSleeping {
            tilt = 7.5
        } else {
            if hovered { tilt += -6 * awakeTrackFactor }
            tilt += -4.5 * proximity.value * Self.clamp(toMouseX / 180, -1, 1) * awakeTrackFactor
            if !isBurpLocked {
                tilt += -9.0 * effectiveFarPeek // crane curiously toward distant mouse
                tilt += -4.5 * playAttention.value - 3.6 * max(0, pawSwat.value) + 5.0 * pawAimY.value * playAttention.value + playHeadTiltOffset
            }
            if drowsy.value > 0.05 { tilt += 6.5 * drowsy.value }
            if swallowing { tilt += 5 }
            if sinceSpit < 0.35 { tilt += -7 * (1 - sinceSpit / 0.35) }
            if purr.value > 0.1 { tilt += 4 * purr.value }
            if isDigesting { tilt += sin(digestT * .pi * 2.5) * 6.5 * (1.0 - digestT) }
        }
        headTilt.target = tilt

        // Pupils & vertical paw aim follow the real cursor tightly across the entire screen (paused when sleeping!).
        if headless {
            pupilX.target = shelfOpen || swallowing ? -0.7 : -0.35
            pupilY.target = 0.08
            pawAimY.target = 0.0
        } else if isSleeping {
            pupilX.target = 0.0
            pupilY.target = 0.20
            pawAimY.target = 0.0
        } else {
            let eyeHorizSpan = playZone > 0.1 ? 260.0 : 420.0
            let eyeHorizCenter = playZone > 0.1 ? 85.0 : 160.0
            let horizNorm = Self.clamp((toMouseX - eyeHorizCenter) / eyeHorizSpan, -0.85, 1.0)
            let vertNorm = Self.clamp(toMouseY / (playZone > 0.1 ? 150.0 : 260.0), -1.0, 1.0)
            pupilX.target = -horizNorm * awakeTrackFactor
            pupilY.target = vertNorm * awakeTrackFactor + 0.18 * drowsy.value
            let pawVertSpan = playZone > 0.1 ? 115.0 : 240.0
            pawAimY.target = (isBurpLocked || isDigesting || shelfOpen)
                ? 0.0
                : Self.clamp((toMouseY - 38.0) / pawVertSpan, -1.0, 1.0) * awakeTrackFactor
        }
        if isFalling {
            pupilX.target = 0.0
            pupilY.target = 0.95
        } else if swallowing && !headless { pupilX.target = -1 } // look toward the incoming file / vortex

        // Drag tilt with physical weight
        if !headless {
            if !CatPointerTracker.isVerticalDragging {
                CatPointerTracker.verticalDragVelocity *= CGFloat(max(0, 1 - dt * 8))
            }
            dragTilt.target = Self.clamp(Double(CatPointerTracker.verticalDragVelocity) / 2.2, -9, 9)
        }

        carry.target = CatPointerTracker.carryActive ? CatPointerTracker.carryTarget : 0
        if let snap = CatPointerTracker.carryAnchorSnapOverride {
            carryAnchorX.value = Double(snap.x)
            carryAnchorX.velocity = 0
            carryAnchorY.value = Double(snap.y)
            carryAnchorY.velocity = 0
            CatPointerTracker.carryAnchorSnapOverride = nil
        }

        let desiredFacingScale = effectiveEdgeSide == .left ? -1.0 : 1.0
        if !hasInitializedFacing {
            facingScaleX.target = desiredFacingScale
            facingScaleX.snap()
            lastCarryFacingSide = effectiveEdgeSide
            hasInitializedFacing = true
        }

        if isFalling {
            // Startled vertical free-fall: gentle body flutter & slight air-resistance stretch!
            let fallWave = sin(clock * 22.0) * (3.5 + 4.5 * CatPointerTracker.freeFallProgress)
            carrySwing.target = fallWave * 0.45
            spineSwing.target = fallWave * 0.50
            hipSwing.target = -fallWave * 0.65
            frontPawSwing.target = fallWave * 1.25
            hindLegSwing.target = -fallWave * 1.15
            tailSwing.target = fallWave * 1.50
            scruffStretch.target = 0.06 * CatPointerTracker.freeFallProgress
            carryAnchorX.target = Double(CatPointerTracker.carryCanvasScruff.x)
            carryAnchorY.target = Double(CatPointerTracker.carryCanvasScruff.y)
            facingScaleX.target = desiredFacingScale
        } else if CatPointerTracker.carryActive {
            let age = Date().timeIntervalSinceReferenceDate - CatPointerTracker.carryVelocityTime
            let rawVx = age > 0.08 ? 0 : Double(CatPointerTracker.carryVelocityX)
            let rawVy = age > 0.08 ? 0 : Double(CatPointerTracker.carryVelocityY)
            // Mirror sign based on active carry facing so the hanging body ALWAYS lags physically behind cursor motion!
            let canonicalVx = effectiveEdgeSide == .left ? -rawVx : rawVx
            let drive = Self.clamp(canonicalVx / 48.0, -18, 18) * carry.target
            carrySwing.target = drive
            spineSwing.target = drive * 0.95
            hipSwing.target = drive * 1.42
            frontPawSwing.target = drive * 1.30
            hindLegSwing.target = drive * 1.68
            tailSwing.target = drive * 2.25
            // Vertical lift/drop gives a soft liquid-cat elastic stretch/compress bounce!
            scruffStretch.target = Self.clamp(rawVy / 1400.0, -0.07, 0.09) * carry.target
            carryAnchorX.target = Double(CatPointerTracker.carryCanvasScruff.x)
            carryAnchorY.target = Double(CatPointerTracker.carryCanvasScruff.y)
            facingScaleX.target = desiredFacingScale
            if !wasCarryActive {
                // Snap anchor & facing on the very first frame of drag so there is zero slide-in lag at pickup.
                carryAnchorX.snap()
                carryAnchorY.snap()
                facingScaleX.snap()
                lastCarryFacingSide = effectiveEdgeSide
                wasCarryActive = true
            } else if effectiveEdgeSide != lastCarryFacingSide {
                // Mid-air cross-side turnaround: give dangling limbs & tail organic rotational follow-through!
                let flipImpulse = desiredFacingScale
                carrySwing.velocity += flipImpulse * 22.0
                spineSwing.velocity += flipImpulse * 26.0
                hipSwing.velocity += flipImpulse * 36.0
                frontPawSwing.velocity += flipImpulse * 30.0
                hindLegSwing.velocity += flipImpulse * 40.0
                tailSwing.velocity += flipImpulse * 56.0
                earPerk.velocity += 3.2
                lastCarryFacingSide = effectiveEdgeSide
            }
        } else {
            wasCarryActive = false
            facingScaleX.target = desiredFacingScale
            facingScaleX.snap()
            lastCarryFacingSide = effectiveEdgeSide
            carrySwing.target = 0
            spineSwing.target = 0
            hipSwing.target = 0
            frontPawSwing.target = 0
            hindLegSwing.target = 0
            tailSwing.target = 0
            scruffStretch.target = 0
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
            emerge.snap(); pawReach.snap(); effort.snap(); pawSwat.snap(); pawSwatArc.snap(); pawWristCurl.snap(); swatVFX.snap(); stalkWiggle.snap(); tailHunting.snap(); pawOpen.snap(); playAttention.snap(); pawAimY.snap()
            squash.snap(); belly.snap(); headTilt.snap(); eyeWide.snap()
            earPerk.snap(); mouth.snap(); purr.snap(); pupilX.snap(); pupilY.snap(); dragTilt.snap()
            carry.snap(); carrySwing.snap()
            spineSwing.snap(); hipSwing.snap(); frontPawSwing.snap(); hindLegSwing.snap(); tailSwing.snap(); scruffStretch.snap()
            carryAnchorX.snap(); carryAnchorY.snap()
            freeFall.snap(); edgeHide.snap()
            dizzy.snap(); drowsy.snap(); sleep.snap(); emptyDodge.snap(); facingScaleX.snap()
            if swallowing { vortexAngle = 35 }
        } else {
            proximity.step(dt: dt, omega: 9, zeta: 0.9)
            let emergeOmega = shelfOpen ? 13.5 : 14.5
            let emergeZeta = shelfOpen ? 0.96 : 0.98
            emerge.step(dt: dt, omega: emergeOmega, zeta: emergeZeta)
            pawReach.step(dt: dt, omega: isDodgingHover ? 17.0 : 11.5, zeta: 0.92)
            effort.step(dt: dt, omega: 10.5, zeta: 0.90)
            pawSwat.step(dt: dt, omega: 22.0, zeta: 0.56)
            pawSwatArc.step(dt: dt, omega: 20.0, zeta: 0.54)
            pawWristCurl.step(dt: dt, omega: 20.0, zeta: 0.62)
            swatVFX.step(dt: dt, omega: 28.0, zeta: 0.85)
            stalkWiggle.step(dt: dt, omega: 14.0, zeta: 0.80)
            tailHunting.step(dt: dt, omega: 9.0, zeta: 0.85)
            pawOpen.step(dt: dt, omega: 24.0, zeta: 0.78)
            playAttention.step(dt: dt, omega: 9.5, zeta: 0.86)
            pawAimY.step(dt: dt, omega: 15.0, zeta: 0.78)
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
            carry.step(dt: dt, omega: 13.5, zeta: 0.86)
            carrySwing.step(dt: dt, omega: 8.0, zeta: 0.58)
            // Staggered spring frequencies create organic follow-through from spine → hips → paws → tail!
            spineSwing.step(dt: dt, omega: 8.5, zeta: 0.56)
            hipSwing.step(dt: dt, omega: 6.4, zeta: 0.48)
            frontPawSwing.step(dt: dt, omega: 9.2, zeta: 0.45)
            hindLegSwing.step(dt: dt, omega: 5.8, zeta: 0.42)
            tailSwing.step(dt: dt, omega: 4.9, zeta: 0.36)
            scruffStretch.step(dt: dt, omega: 14.0, zeta: 0.52)
            let anchorOmega = CatPointerTracker.carryTarget > 0.05 ? 28.0 : 14.5
            let anchorZeta = CatPointerTracker.carryTarget > 0.05 ? 0.96 : 0.88
            carryAnchorX.step(dt: dt, omega: anchorOmega, zeta: anchorZeta)
            carryAnchorY.step(dt: dt, omega: anchorOmega, zeta: anchorZeta)
            freeFall.step(dt: dt, omega: 18.0, zeta: 0.68)
            edgeHide.step(dt: dt, omega: 9.8, zeta: 0.72)
            dizzy.step(dt: dt, omega: 11.0, zeta: 0.82)
            drowsy.step(dt: dt, omega: 5.5, zeta: 0.92)
            sleep.step(dt: dt, omega: isSleeping ? 4.8 : 15.0, zeta: 0.90)
            let dodgeOmega = isDodgingHover ? 15.0 : (canAutoDodgeEmpty ? 10.5 : 16.0)
            let dodgeZeta = isDodgingHover ? 0.92 : 0.86
            emptyDodge.step(dt: dt, omega: dodgeOmega, zeta: dodgeZeta)
            facingScaleX.step(dt: dt, omega: 14.0, zeta: 0.78)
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
        let excitement = max(happyTail, max(swallowing ? 1 : 0, max(shelfOpen ? 0.6 : 0, max(tailHunting.value, max(proximity.value * 0.5 * awakeTrackFactor, effectiveFarPeek * 0.45)))))
        let sleepTailCalm = 1.0 - 0.72 * sleep.value
        tailPhase += dt * (2.6 + 5.6 * excitement) * (1.0 - 0.55 * sleep.value)
        let huntingTwitch = sin(tailPhase * 2.7) * 7.5 * tailHunting.value * sleepTailCalm
        let tailSway = ((sin(tailPhase) + 0.35 * sin(tailPhase * 1.7 + 0.8)) * (11.0 + 11.0 * excitement) + huntingTwitch) * sleepTailCalm

        vortexAngle += dt * 380 * max(0.15, mouth.value)
        if vortexAngle > 3600 { vortexAngle -= 3600 }

        var pose = VoidCatPose()
        pose.emerge = emerge.value
        pose.pawReach = Self.clamp(pawReach.value, 0, 1)
        pose.effort = Self.clamp(effort.value, 0, 1)
        pose.pawAimY = Self.clamp(pawAimY.value, -1, 1)
        pose.pawSwat = Self.clamp(pawSwat.value, -0.7, 1.45)
        pose.pawSwatArc = Self.clamp(pawSwatArc.value, -1.4, 1.4)
        pose.pawWristCurl = Self.clamp(pawWristCurl.value, -1.2, 1.25)
        pose.swatVFX = Self.clamp(swatVFX.value, 0, 1)
        pose.stalkWiggle = Self.clamp(stalkWiggle.value, 0, 1)
        pose.tailHunting = Self.clamp(tailHunting.value, 0, 1)
        pose.pawOpen = Self.clamp(pawOpen.value, 0, 1)
        pose.playfulness = Self.clamp(playAttention.value, 0, 1)
        pose.strainPhase = headless ? 0.25 : clock
        pose.burpProgress = burpT
        pose.gulpProgress = (!headless && sinceGulp >= 0 && sinceGulp < 0.44) ? (sinceGulp / 0.44) : 0.0
        let s = Self.clamp(squash.value, -0.25, 0.3)
        pose.squashX = 1 + s * 0.8 - purr.value * 0.02
        pose.squashY = 1 - s + purr.value * 0.03
        pose.belly = max(0, belly.value)
        pose.headTilt = headTilt.value
        let horizHead = Self.clamp((toMouseX - 160.0) / 420.0, -0.6, 1.0)
        let headTrackWeight = isDodgingHover ? 0.25 : 1.0
        pose.headShiftX = CatPointerTracker.carryActive ? 0 : (-4.5 * horizHead * awakeTrackFactor * headTrackWeight - 5.5 * effectiveFarPeek - 4.2 * max(0, pawSwat.value))
        pose.headShiftY = CatPointerTracker.carryActive ? 0 : (2.5 * Self.clamp(toMouseY / 300.0, -1, 1) * awakeTrackFactor * headTrackWeight + 1.8 * pawAimY.value * playAttention.value + 3.2 * sleep.value)
        pose.eyeWide = Self.clamp(eyeWide.value, 0, 1)
        pose.blink = headless ? 0 : blink
        pose.purr = purr.value
        pose.earPerk = Self.clamp(earPerk.value, -0.45, 1.3)
        pose.earTwitch = headless ? 0 : twitch
        pose.mouthOpen = Self.clamp(mouth.value, 0, 1)
        pose.tailSway = headless ? 0 : tailSway
        pose.dragTilt = dragTilt.value
        if headless {
            pose.carry = CatPointerTracker.snapshotCarry
            pose.carrySwing = CatPointerTracker.snapshotSwing
            pose.emptyDodge = CatPointerTracker.snapshotEmptyDodge
            pose.facingScaleX = edgeSide == .left ? -1.0 : 1.0
        } else {
            pose.carry = max(0, min(1, carry.value))
            pose.carrySwing = carrySwing.value
            pose.spineSwing = spineSwing.value
            pose.hipSwing = hipSwing.value
            pose.frontPawSwing = frontPawSwing.value
            pose.hindLegSwing = hindLegSwing.value
            pose.tailSwing = tailSwing.value
            pose.scruffStretch = scruffStretch.value
            pose.carryAnchorX = carryAnchorX.value
            pose.carryAnchorY = carryAnchorY.value
            pose.freeFall = Self.clamp(freeFall.value, 0, 1)
            pose.edgeHide = Self.clamp(edgeHide.value, 0, 1)
            pose.dizzy = Self.clamp(dizzy.value, 0, 1)
            pose.drowsy = Self.clamp(drowsy.value, 0, 1)
            pose.sleep = Self.clamp(sleep.value, 0, 1)
            pose.emptyDodge = Self.clamp(emptyDodge.value, 0, 1)
            pose.facingScaleX = Self.clamp(facingScaleX.value, -1.04, 1.04)
        }
        // Slower, deeper cozy breathing rhythm while asleep!
        let awakeBreath = sin(clock * 1.9)
        let sleepBreath = sin(clock * 1.15) * 1.85
        pose.breath = headless ? 0 : (awakeBreath * (1.0 - sleep.value) + sleepBreath * sleep.value)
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

/// Unified continuous VoidCat character:
/// - Live desktop app: pure AppKit `CAShapeLayer` vector layer tree (zero `TimelineView` / `Canvas` / `RBLayer`!).
/// - Headless `ImageRenderer` snapshots: SwiftUI `Canvas` fallback (since `ImageRenderer` skips `NSViewRepresentable`).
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

    static let slotWidth: CGFloat = CatPointerTracker.slotWidth
    static let slotHeight: CGFloat = CatPointerTracker.slotHeight

    var body: some View {
        let w = carried ? VoidCatCarryLayout.canvasWidth : Self.slotWidth
        let h = carried ? VoidCatCarryLayout.canvasHeight : Self.slotHeight
        if CatPointerTracker.headless {
            VoidCatHeadlessMascotView(
                edgeSide: edgeSide,
                itemCount: itemCount,
                shelfOpen: shelfOpen,
                dragTargeted: dragTargeted,
                swallowPulse: swallowPulse,
                swallowTrigger: swallowTrigger,
                clearTrigger: clearTrigger,
                catStyle: catStyle,
                carried: carried
            )
            .frame(width: w, height: h)
            .fixedSize()
        } else {
            VoidCatVectorLayerRepresentable(
                edgeSide: edgeSide,
                itemCount: itemCount,
                shelfOpen: shelfOpen,
                dragTargeted: dragTargeted,
                swallowPulse: swallowPulse,
                swallowTrigger: swallowTrigger,
                clearTrigger: clearTrigger,
                catStyle: catStyle,
                carried: carried
            )
            .frame(width: w, height: h)
            .fixedSize()
        }
    }
}

private struct VoidCatHeadlessMascotView: View {
    let edgeSide: VoidEdgeSide
    let itemCount: Int
    var shelfOpen: Bool = false
    var dragTargeted: Bool = false
    var swallowPulse: Bool = false
    var swallowTrigger: Int = 0
    var clearTrigger: Int = 0
    var catStyle: VoidCatStyle = .classicBlack
    var carried: Bool = false

    private let rig = VoidCatRigController()

    var body: some View {
        ZStack(alignment: edgeSide == .right ? .topLeading : .topTrailing) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { timeline in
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
                let visualScaleX: CGFloat = edgeSide == .left ? -1 : 1
                let renderPose: VoidCatPose = {
                    var p = pose
                    p.flipGlyphsX = visualScaleX < 0
                    return p
                }()
                ZStack {
                    Canvas { context, size in
                        VoidCatArtist.draw(pose: renderPose, in: &context, size: size)
                    }
                    .scaleEffect(x: visualScaleX, y: 1)
                    .shadow(color: Color.black.opacity(0.18), radius: 2.8, x: 0, y: 1.5)

                    if itemCount > 0 && !shelfOpen && !carried {
                        let badgePos = VoidCatArtist.headTopBadgePosition(
                            pose: pose,
                            size: CGSize(width: VoidCatMascotView.slotWidth, height: VoidCatMascotView.slotHeight),
                            edgeSide: edgeSide
                        )
                        let edgeAlpha = max(0, min(1, 1.0 - (pose.edgeHide - 0.15) / 0.35))
                        let dizzyBadgeAlpha = max(0, min(1, 1.0 - pose.dizzy * 1.4))
                        let badgeAlpha = edgeAlpha * dizzyBadgeAlpha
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
                            .opacity(badgeAlpha)
                            .position(x: badgePos.x, y: badgePos.y)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(
                width: carried ? VoidCatCarryLayout.canvasWidth : VoidCatMascotView.slotWidth,
                height: carried ? VoidCatCarryLayout.canvasHeight : VoidCatMascotView.slotHeight
            )
        }
        .onAppear { syncInputs() }
        .onChange(of: shelfOpen) { _ in syncInputs() }
        .onChange(of: dragTargeted) { _ in syncInputs() }
        .onChange(of: swallowPulse) { _ in syncInputs() }
        .onChange(of: edgeSide) { _ in syncInputs() }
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
        let hideShiftX = CGFloat(max(0, min(1, pose.edgeHide))) * 155.0
        let baseHeadX = lerp(w * 0.56, w * 0.42, lean)
        let baseHeadY = lerp(h * 0.41, h * 0.37, lean)
        let hx = extraFront + shiftX + hideShiftX + baseHeadX + CGFloat(pose.headShiftX) * 0.85
        let hy = baseHeadY + CGFloat(pose.headShiftY) * 0.85
        // Float cleanly right above the ears (clamped inside the top margin)
        let canonicalX = hx - w * 0.01
        let canonicalY = max(12, hy - h * 0.29)
        let finalX = edgeSide == .left ? (size.width - canonicalX) : canonicalX
        return CGPoint(x: min(max(16, finalX), size.width - 16), y: canonicalY)
    }
    static func draw(pose: VoidCatPose, in ctx: inout GraphicsContext, size: CGSize) {
        var vc = VoidCatCanvasContext(swiftUI: ctx)
        draw(pose: pose, in: &vc, size: size)
    }

    static func draw(pose: VoidCatPose, in ctx: inout VoidCatCanvasContext, size: CGSize, layer: VoidCatDrawLayer = .all) {
        // Unified full-body VoidCat renderer for EVERY state (docked peek, open two-paw reach,
        // continuous screen-edge pull-out, and scruff-lifted pendulum) — zero cross-fade!
        // On SwiftUI Canvas, clip past `x = size.width` (the physical screen bezel in canonical right-edge coords);
        // on the native CALayer backend, `bezelClipLayer.masksToBounds = true` handles it in hardware with zero mask.
        let bezelClip: Path? = ctx.isCALayerBackend
            ? nil
            : Path(CGRect(x: -48, y: -48, width: size.width + 48, height: size.height + 96))

        if size.width > 300 {
            // Full-body drag/carry canvas (`420×420`): anchor scruff at live tracked coordinate.
            let anchor = CGPoint(x: pose.carryAnchorX, y: pose.carryAnchorY)
            var base = ctx
            if let bezelClip { base.clip(to: bezelClip) }
            if pose.carry < 0.15 {
                let edgeWeight = CGFloat(1 - pose.carry / 0.15)
                let breathY = 1 + 0.010 * CGFloat(pose.breath) * edgeWeight
                base.translateBy(x: anchor.x, y: anchor.y)
                base.rotate(by: .degrees(pose.dragTilt * 0.65 * Double(edgeWeight)))
                base.scaleBy(x: 1 + (CGFloat(pose.squashX) - 1) * edgeWeight, y: (1 + (CGFloat(pose.squashY) - 1) * edgeWeight) * breathY)
                base.translateBy(x: -anchor.x, y: -anchor.y)
            }
            let carryS = smoothstep(0, 1, CGFloat(min(max(pose.carry, 0), 1)))
            let headRelX = lerp(-34, -14, carryS) + CGFloat(pose.headShiftX) * 0.85 * (1 - carryS * 0.7) - lerp(2, 16, carryS)
            let dragBezelFromHead = size.width - (anchor.x + headRelX)
            VoidCatFullBodyArtist.draw(
                pose: pose,
                in: &base,
                anchor: anchor,
                alignToScruff: true,
                bezelFromHead: dragBezelFromHead,
                layer: layer
            )
            return
        }

        // Docked slot (`196×180`, x = size.width is the screen bezel):
        // Place the exact same full-body cat behind the edge so the bezel naturally clips its hind half!
        let refW = min(size.width, 158.0)
        let extraFront = max(0, size.width - refW)
        let w = refW
        let h = size.height
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        let lean = smoothstep(0.04, 0.96, e)

        let shiftX = lerp(w * 0.28, w * 0.02, lean)
        let hideShiftX = CGFloat(max(0, min(1, pose.edgeHide))) * 155.0
            + CGFloat(max(0, min(1, pose.emptyDodge))) * CGFloat(VoidCatInteractionGeometry.emptyDodgeTuckOffset)
        let pivot = CGPoint(x: w * 0.96, y: h * 0.56)

        var base = ctx
        if let bezelClip { base.clip(to: bezelClip) }
        base.translateBy(x: extraFront + shiftX + hideShiftX, y: 0)
        base.translateBy(x: pivot.x, y: pivot.y)
        let leanAngle = Double(-lean) * 2.4
        base.rotate(by: .degrees(pose.dragTilt * 0.70 + leanAngle))
        let breathY = 1 + 0.011 * CGFloat(pose.breath)
        base.scaleBy(x: CGFloat(pose.squashX), y: CGFloat(pose.squashY) * breathY)
        base.translateBy(x: -pivot.x, y: -pivot.y)

        let baseHeadX = lerp(w * 0.56, w * 0.42, lean)
        let baseHeadY = lerp(h * 0.41, h * 0.37, lean)
        let headAnchor = CGPoint(
            x: baseHeadX + CGFloat(pose.headShiftX) * 0.85,
            y: baseHeadY + CGFloat(pose.headShiftY) * 0.85
        )
        let bezelFromHead = size.width - (extraFront + shiftX + hideShiftX + headAnchor.x)
        var dockedPose = pose
        dockedPose.carry = 0
        VoidCatFullBodyArtist.draw(
            pose: dockedPose,
            in: &base,
            anchor: headAnchor,
            alignToScruff: false,
            bezelFromHead: bezelFromHead,
            layer: layer
        )
    }

    /// Shared base transform & anchor math for `VoidCatVectorLayerView` fast-path tail & sleep layers.
    static func tailGeometry(pose: VoidCatPose, size: CGSize) -> VoidCatTailGeometry {
        if size.width > 300 {
            let anchor = CGPoint(x: pose.carryAnchorX, y: pose.carryAnchorY)
            var xf = CGAffineTransform.identity
            if pose.carry < 0.15 {
                let edgeWeight = CGFloat(1 - pose.carry / 0.15)
                let breathY = 1 + 0.010 * CGFloat(pose.breath) * edgeWeight
                xf = xf.translatedBy(x: anchor.x, y: anchor.y)
                    .rotated(by: CGFloat(pose.dragTilt * 0.65 * Double(edgeWeight) * .pi / 180.0))
                    .scaledBy(x: 1 + (CGFloat(pose.squashX) - 1) * edgeWeight, y: (1 + (CGFloat(pose.squashY) - 1) * edgeWeight) * breathY)
                    .translatedBy(x: -anchor.x, y: -anchor.y)
            }
            let tp = VoidCatBodySkeleton.buildTailPoints(pose: pose, alignToScruff: true)
            return VoidCatTailGeometry(
                baseTransform: xf,
                bodyOffset: CGPoint(x: anchor.x - tp.origin.x, y: anchor.y - tp.origin.y),
                root: tp.root,
                c1: tp.c1,
                c2: tp.c2,
                tip: tp.tip
            )
        }

        let refW = min(size.width, 158.0)
        let extraFront = max(0, size.width - refW)
        let w = refW
        let h = size.height
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        let lean = smoothstep(0.04, 0.96, e)
        let shiftX = lerp(w * 0.28, w * 0.02, lean)
        let hideShiftX = CGFloat(max(0, min(1, pose.edgeHide))) * 155.0
            + CGFloat(max(0, min(1, pose.emptyDodge))) * CGFloat(VoidCatInteractionGeometry.emptyDodgeTuckOffset)
        let pivot = CGPoint(x: w * 0.96, y: h * 0.56)
        let leanAngle = Double(-lean) * 2.4
        let breathY = 1 + 0.011 * CGFloat(pose.breath)
        let xf = CGAffineTransform.identity
            .translatedBy(x: extraFront + shiftX + hideShiftX, y: 0)
            .translatedBy(x: pivot.x, y: pivot.y)
            .rotated(by: CGFloat((pose.dragTilt * 0.70 + leanAngle) * .pi / 180.0))
            .scaledBy(x: CGFloat(pose.squashX), y: CGFloat(pose.squashY) * breathY)
            .translatedBy(x: -pivot.x, y: -pivot.y)
        let headAnchor = CGPoint(
            x: lerp(w * 0.56, w * 0.42, lean) + CGFloat(pose.headShiftX) * 0.85,
            y: lerp(h * 0.41, h * 0.37, lean) + CGFloat(pose.headShiftY) * 0.85
        )
        var dockedPose = pose
        dockedPose.carry = 0
        let tp = VoidCatBodySkeleton.buildTailPoints(pose: dockedPose, alignToScruff: false)
        return VoidCatTailGeometry(
            baseTransform: xf,
            bodyOffset: CGPoint(x: headAnchor.x - tp.origin.x, y: headAnchor.y - tp.origin.y),
            root: tp.root,
            c1: tp.c1,
            c2: tp.c2,
            tip: tp.tip
        )
    }

    static func sleepOrigin(pose: VoidCatPose, size: CGSize) -> CGPoint {
        let rw = VoidCatBodySkeleton.refW
        let rh = VoidCatBodySkeleton.refH
        let rx = rw * 0.245
        let ry = rh * 0.135
        if size.width > 300 {
            let anchor = CGPoint(x: pose.carryAnchorX, y: pose.carryAnchorY)
            let tp = VoidCatBodySkeleton.buildTailPoints(pose: pose, alignToScruff: true)
            let headInCanvas = CGPoint(x: anchor.x + tp.headCenter.x - tp.origin.x, y: anchor.y + tp.headCenter.y - tp.origin.y)
            return CGPoint(x: headInCanvas.x - rx * 0.92, y: headInCanvas.y - ry * 0.88)
        }
        let refW = min(size.width, 158.0)
        let extraFront = max(0, size.width - refW)
        let w = refW
        let h = size.height
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        let lean = smoothstep(0.04, 0.96, e)
        let shiftX = lerp(w * 0.28, w * 0.02, lean)
        let hideShiftX = CGFloat(max(0, min(1, pose.edgeHide))) * 155.0
            + CGFloat(max(0, min(1, pose.emptyDodge))) * CGFloat(VoidCatInteractionGeometry.emptyDodgeTuckOffset)
        let pivot = CGPoint(x: w * 0.96, y: h * 0.56)
        let leanAngle = Double(-lean) * 2.4
        let breathY = 1 + 0.011 * CGFloat(pose.breath)
        let xf = CGAffineTransform.identity
            .translatedBy(x: extraFront + shiftX + hideShiftX, y: 0)
            .translatedBy(x: pivot.x, y: pivot.y)
            .rotated(by: CGFloat((pose.dragTilt * 0.70 + leanAngle) * .pi / 180.0))
            .scaledBy(x: CGFloat(pose.squashX), y: CGFloat(pose.squashY) * breathY)
            .translatedBy(x: -pivot.x, y: -pivot.y)
        let headAnchor = CGPoint(
            x: lerp(w * 0.56, w * 0.42, lean) + CGFloat(pose.headShiftX) * 0.85,
            y: lerp(h * 0.41, h * 0.37, lean) + CGFloat(pose.headShiftY) * 0.85
        )
        return CGPoint(x: headAnchor.x - rx * 0.92, y: headAnchor.y - ry * 0.88).applying(xf)
    }

    /// Canonical docked head & scruff positions inside the 196×180 slot (used for zero-jump drag handoff).
    static func dockedHeadPoint(pose: VoidCatPose, slotSize: CGSize = CGSize(width: 196, height: 180)) -> CGPoint {
        let refW = min(slotSize.width, 158.0)
        let extraFront = max(0, slotSize.width - refW)
        let e = CGFloat(max(0.0, min(1.0, pose.emerge)))
        let lean = smoothstep(0.04, 0.96, e)
        let shiftX = lerp(refW * 0.28, refW * 0.02, lean)
        let baseHeadX = lerp(refW * 0.56, refW * 0.42, lean)
        let baseHeadY = lerp(slotSize.height * 0.41, slotSize.height * 0.37, lean)
        return CGPoint(
            x: extraFront + shiftX + baseHeadX + CGFloat(pose.headShiftX) * 0.85,
            y: baseHeadY + CGFloat(pose.headShiftY) * 0.85
        )
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    static func drawHead(
        pose: VoidCatPose,
        in ctx: VoidCatCanvasContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint,
        sit: CGFloat,
        whiskerPaw: CGPath? = nil
    ) {
        let cx = headCenter.x
        let cy = headCenter.y
        let rx = w * 0.245
        let ry = h * 0.135

        // Soft organic cat head; lower jaw physically drops down as the cat opens its mouth wide to inhale!
        let jawDrop = smoothstep(0.42, 0.95, CGFloat(pose.mouthOpen)) * ry * 0.14
        let skull = CGMutablePath()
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

        // Organic curved cat ears
        let perk = CGFloat(pose.earPerk) * h * 0.028
        let twitch = CGFloat(pose.earTwitch) * w * 0.024

        let lBaseOuter = CGPoint(x: cx - rx * 0.86, y: cy - ry * 0.30)
        let lBaseInner = CGPoint(x: cx - rx * 0.14, y: cy - ry * 0.86)
        let lTip = CGPoint(x: cx - rx * 0.96 - twitch - CGFloat(pose.earPerk) * w * 0.01, y: cy - ry * 2.10 - perk)
        let leftEar = CGMutablePath()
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

        let rBaseInner = CGPoint(x: cx + rx * 0.14, y: cy - ry * 0.86)
        let rBaseOuter = CGPoint(x: cx + rx * 0.86, y: cy - ry * 0.30)
        let rTip = CGPoint(x: cx + rx * 0.94 + CGFloat(pose.earPerk) * w * 0.01, y: cy - ry * 2.12 - perk)
        let rightEar = CGMutablePath()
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

        ctx.recordShadowSilhouette(leftEar)
        ctx.recordShadowSilhouette(rightEar)
        ctx.recordShadowSilhouette(skull)

        if pose.catStyle == .orangeTabby {
            drawOrangeHead(
                in: ctx, skull: skull, leftEar: leftEar, rightEar: rightEar,
                lTip: lTip, rTip: rTip, w: w, h: h, headCenter: headCenter, jawDrop: jawDrop
            )
        } else {
            // Stroke ears + skull BEFORE filling with pitch black (batched into 2 layers instead of 6).
            let headCombined = CGMutablePath()
            headCombined.addPath(leftEar)
            headCombined.addPath(rightEar)
            headCombined.addPath(skull)
            let headOuter = StrokeStyle(
                lineWidth: VoidCatFullBodyArtist.blackOutlineWidth * 2.0,
                lineCap: .round,
                lineJoin: .round
            )
            ctx.stroke(headCombined, with: .color(VoidCatFullBodyArtist.blackOutlineStrokeColor), style: headOuter)
            ctx.fill(headCombined, with: .color(.black))
        }

        drawEyes(pose: pose, in: ctx, w: w, h: h, headCenter: headCenter)

        // Subtle suction pull bends inner whiskers slightly forward when inhaling
        let inhalePull = max(0, (CGFloat(pose.mouthOpen) - 0.42) / 0.58) * rx * 0.14

        let orangeWhiskers = pose.catStyle == .orangeTabby
        let blackWhiskerCtx: VoidCatCanvasContext = {
            if orangeWhiskers { return ctx }
            var c = ctx
            if let whiskerPaw = whiskerPaw, !whiskerPaw.isEmpty {
                // Fast C `boundingBoxOfPath` avoids RenderBox `Path.boundingRect`.
                let whiskerBounds = CGRect(
                    x: cx - rx * 1.72 - 6,
                    y: cy + ry * 0.10 - 6,
                    width: rx * 3.38 + 12,
                    height: ry * 1.00 + abs(inhalePull) + 16
                )
                if whiskerPaw.boundingBoxOfPath.intersects(whiskerBounds) {
                    // Keep the classic black paw's small markings clear of crossing whiskers.
                    c.clip(to: whiskerPaw, options: .inverse)
                }
            }
            return c
        }()

        // Batch all 6 non-overlapping whiskers into ONE path (12 CAShapeLayers → 2 CAShapeLayers!).
        let whiskers = CGMutablePath()
        // Inner (left) cheek whiskers
        whiskers.move(to: CGPoint(x: cx - rx * 0.78, y: cy + ry * 0.26))
        whiskers.addQuadCurve(to: CGPoint(x: cx - rx * 1.66, y: cy + ry * 0.26 + inhalePull * 0.4), control: CGPoint(x: cx - rx * 1.24, y: cy + ry * 0.18 + inhalePull * 0.2))
        whiskers.move(to: CGPoint(x: cx - rx * 0.76, y: cy + ry * 0.45))
        whiskers.addQuadCurve(to: CGPoint(x: cx - rx * 1.62, y: cy + ry * 0.64 + inhalePull * 0.3), control: CGPoint(x: cx - rx * 1.22, y: cy + ry * 0.47 + inhalePull * 0.15))
        whiskers.move(to: CGPoint(x: cx - rx * 0.68, y: cy + ry * 0.63))
        whiskers.addQuadCurve(to: CGPoint(x: cx - rx * 1.42, y: cy + ry * 1.02), control: CGPoint(x: cx - rx * 1.08, y: cy + ry * 0.76))
        // Outer (right) cheek whiskers
        whiskers.move(to: CGPoint(x: cx + rx * 0.78, y: cy + ry * 0.26))
        whiskers.addQuadCurve(to: CGPoint(x: cx + rx * 1.56, y: cy + ry * 0.26), control: CGPoint(x: cx + rx * 1.20, y: cy + ry * 0.18))
        whiskers.move(to: CGPoint(x: cx + rx * 0.76, y: cy + ry * 0.45))
        whiskers.addQuadCurve(to: CGPoint(x: cx + rx * 1.54, y: cy + ry * 0.63), control: CGPoint(x: cx + rx * 1.18, y: cy + ry * 0.47))
        whiskers.move(to: CGPoint(x: cx + rx * 0.68, y: cy + ry * 0.63))
        whiskers.addQuadCurve(to: CGPoint(x: cx + rx * 1.38, y: cy + ry * 0.98), control: CGPoint(x: cx + rx * 1.06, y: cy + ry * 0.76))

        if orangeWhiskers {
            ctx.stroke(whiskers, with: .color(OrangeTabby.cream75), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            ctx.stroke(whiskers, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
        } else {
            blackWhiskerCtx.stroke(
                whiskers,
                with: .color(VoidCatFullBodyArtist.blackWhiskerHaloColor),
                style: StrokeStyle(lineWidth: 2.35, lineCap: .round)
            )
            blackWhiskerCtx.stroke(whiskers, with: .color(.black), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        }
    }

    private static func drawEyes(
        pose: VoidCatPose,
        in ctx: VoidCatCanvasContext,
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
            let arcs = CGMutablePath()
            for c in centers {
                arcs.move(to: CGPoint(x: c.x - w * 0.062, y: c.y + h * 0.015))
                arcs.addQuadCurve(
                    to: CGPoint(x: c.x + w * 0.062, y: c.y + h * 0.015),
                    control: CGPoint(x: c.x, y: c.y - h * 0.040)
                )
            }
            ctx.stroke(arcs, with: .color(eyeInk), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
            return
        }

        // Dizzy @_@ spinning counter-rotating Archimedean spiral eyes (+ cute cheek blush on Classic Black)!
        if pose.dizzy > 0.25 {
            let dizzyAlpha = Double(smoothstep(0.25, 0.58, CGFloat(pose.dizzy)))
            let dEyeW = w * 0.150
            let dEyeH = h * 0.114
            let spiralMaxR = min(dEyeW, dEyeH) * 0.42
            let spin = CGFloat(pose.strainPhase) * 6.4
            let turns: CGFloat = 2.20
            let steps = 48

            for (idx, c) in centers.enumerated() {
                let rect = CGRect(x: c.x - dEyeW / 2, y: c.y - dEyeH / 2, width: dEyeW, height: dEyeH)
                let disc = Path(ellipseIn: rect)
                ctx.fill(disc, with: .color(orange ? OrangeTabby.cream : .white))

                var spiralCtx = ctx
                spiralCtx.clip(to: Path(ellipseIn: rect.insetBy(dx: 1.0, dy: 1.0)))

                let dir: CGFloat = idx == 0 ? 1.0 : -1.0
                let baseAngle = spin * dir + (idx == 0 ? 0.0 : 1.1)
                let thetaMax = turns * 2.0 * .pi
                var spiral = Path()
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let theta = t * thetaMax
                    let r = spiralMaxR * t
                    let pt = CGPoint(
                        x: c.x + cos(baseAngle + theta * dir) * r,
                        y: c.y + sin(baseAngle + theta * dir) * r
                    )
                    if step == 0 {
                        spiral.move(to: pt)
                    } else {
                        spiral.addLine(to: pt)
                    }
                }
                spiralCtx.withOpacity(0.95 * dizzyAlpha).stroke(
                    spiral,
                    with: .color(orange ? OrangeTabby.ink : Color.black),
                    style: StrokeStyle(lineWidth: 1.70, lineCap: .round, lineJoin: .round)
                )

                if orange {
                    ctx.stroke(disc, with: .color(OrangeTabby.ink.opacity(0.90)), style: StrokeStyle(lineWidth: 1.35))
                }
            }

            // Soft rosy dizzy cheek blush (adds adorable warmth on Classic Black; subtly boosts Orange Tabby).
            let blushColor = Color(red: 0.99, green: 0.52, blue: 0.63)
            let blushCtx = ctx.withOpacity((orange ? 0.34 : 0.62) * dizzyAlpha)
            let blushY = cy + h * 0.052
            for bx in [cx - w * 0.172, cx + w * 0.145] {
                let blushRect = CGRect(x: bx - 5.2, y: blushY - 2.6, width: 10.4, height: 5.2)
                blushCtx.fill(Path(ellipseIn: blushRect), with: .color(blushColor))
            }
            return
        }

        // Peaceful closed sleeping eyelids (gentle downward-curving ◡ ◡ arcs, distinct from happy ^ ^ purr!)
        if pose.sleep > 0.35 {
            let sleepAlpha = Double(smoothstep(0.35, 0.72, CGFloat(pose.sleep)))
            let arcs = CGMutablePath()
            let lashes = CGMutablePath()
            for (idx, c) in centers.enumerated() {
                arcs.move(to: CGPoint(x: c.x - w * 0.060, y: c.y - h * 0.004))
                arcs.addQuadCurve(
                    to: CGPoint(x: c.x + w * 0.060, y: c.y - h * 0.004),
                    control: CGPoint(x: c.x, y: c.y + h * 0.036)
                )
                let outerSign: CGFloat = idx == 0 ? -1 : 1
                lashes.move(to: CGPoint(x: c.x + outerSign * w * 0.056, y: c.y + h * 0.002))
                lashes.addLine(to: CGPoint(x: c.x + outerSign * w * 0.072, y: c.y + h * 0.014))
            }
            ctx.withOpacity(0.95 * sleepAlpha).stroke(
                arcs,
                with: .color(eyeInk),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
            )
            ctx.withOpacity(0.75 * sleepAlpha).stroke(
                lashes,
                with: .color(eyeInk),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
            )
            return
        }

        let blink = CGFloat(pose.blink)
        if blink > 0.85 {
            let lines = CGMutablePath()
            for c in centers {
                lines.move(to: CGPoint(x: c.x - w * 0.062, y: c.y))
                lines.addLine(to: CGPoint(x: c.x + w * 0.062, y: c.y))
            }
            ctx.stroke(lines, with: .color(eyeInk), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            return
        }

        let eyeW = lerp(w * 0.155, w * 0.142, wide)
        let eyeH = lerp(h * 0.088, h * 0.118, wide) * (1 - blink * 0.9)

        for (idx, c) in centers.enumerated() {
            let rect = CGRect(x: c.x - eyeW / 2, y: c.y - eyeH / 2, width: eyeW, height: eyeH)
            let eyeEllipse = CGPath(ellipseIn: rect, transform: nil)
            var eyeCtx = ctx
            let slantDeg = (idx == 0 ? 4.5 : -4.5) * Double(1 - wide)
            eyeCtx.translateBy(x: c.x, y: c.y)
            eyeCtx.rotate(by: .degrees(slantDeg))
            eyeCtx.translateBy(x: -c.x, y: -c.y)

            eyeCtx.clip(to: eyeEllipse)
            eyeCtx.fill(eyeEllipse, with: .color(orange ? OrangeTabby.cream : .white))

            let pW = lerp(w * 0.056, w * 0.052, wide)
            let pH = lerp(h * 0.044, h * 0.052, wide)
            let px = c.x + CGFloat(pose.pupilX) * w * 0.046
            let py = c.y + h * 0.008 * (1 - wide) + CGFloat(pose.pupilY) * h * 0.024
            if orange {
                let ow = pW * 1.30
                let oh = pH * 1.38
                eyeCtx.fill(
                    CGPath(ellipseIn: CGRect(x: px - ow / 2, y: py - oh / 2, width: ow, height: oh), transform: nil),
                    with: .color(OrangeTabby.ink)
                )
                let hr = ow * 0.17
                eyeCtx.fill(
                    CGPath(ellipseIn: CGRect(x: px - ow * 0.20 - hr, y: py - oh * 0.22 - hr, width: hr * 2, height: hr * 2), transform: nil),
                    with: .color(.white)
                )
            } else {
                eyeCtx.fill(
                    CGPath(ellipseIn: CGRect(x: px - pW / 2, y: py - pH / 2, width: pW, height: pH), transform: nil),
                    with: .color(.black)
                )
            }
            // Tiny crisp catchlight dot when eyes are open wide -> kills uncanny blank stare!
            if wide > 0.55 {
                let hlR = pW * 0.19
                let hlAlpha = Double(smoothstep(0.55, 0.90, wide)) * 0.92
                eyeCtx.withOpacity(hlAlpha).fill(
                    CGPath(ellipseIn: CGRect(x: px - pW * 0.24 - hlR, y: py - pH * 0.24 - hlR, width: hlR * 2, height: hlR * 2), transform: nil),
                    with: .color(.white)
                )
            }

            let effort = CGFloat(pose.effort)
            if effort > 0.12 {
                // Determined "trying SO hard to grab the cursor!" angled squinting brow + tight lower cheek squeeze
                let eAmt = smoothstep(0.12, 0.88, effort)
                let innerDrop = eyeH * (0.14 + 0.38 * eAmt)
                let outerDrop = eyeH * (0.04 + 0.12 * eAmt)
                let brow = CGMutablePath()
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
                        CGPath(rect: CGRect(x: rect.minX - 2, y: rect.maxY - lowerSqueeze, width: rect.width + 4, height: lowerSqueeze + 3), transform: nil),
                        with: .color(lid)
                    )
                }
            } else {
                let drowsyLid = CGFloat(min(max(pose.drowsy, 0), 1)) * eyeH * 0.34
                let lidDrop = min(eyeH * 0.72, (1 - wide) * eyeH * (orange ? 0.28 : 0.46) + drowsyLid)
                if lidDrop > 0.3 {
                    eyeCtx.fill(
                        CGPath(rect: CGRect(x: rect.minX - 2, y: rect.minY - 2, width: rect.width + 4, height: lidDrop + 2), transform: nil),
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
                    let drowsyLid = CGFloat(min(max(pose.drowsy, 0), 1)) * eyeH * 0.34
                    leftDrop = min(eyeH * 0.72, (1 - wide) * eyeH * 0.28 + drowsyLid)
                    rightDrop = leftDrop
                }
                var rim = ctx
                rim.translateBy(x: c.x, y: c.y)
                rim.rotate(by: .degrees(slantDeg))
                rim.translateBy(x: -c.x, y: -c.y)

                let slope = (rightDrop - leftDrop) / rect.width
                func lidY(_ x: CGFloat) -> CGFloat { rect.minY + leftDrop + slope * (x - rect.minX) }
                let hasLid = leftDrop > 0.3 || rightDrop > 0.3
                let visible = CGMutablePath()
                visible.move(to: CGPoint(x: rect.minX - 3, y: hasLid ? lidY(rect.minX - 3) : rect.minY - 3))
                visible.addLine(to: CGPoint(x: rect.maxX + 3, y: hasLid ? lidY(rect.maxX + 3) : rect.minY - 3))
                visible.addLine(to: CGPoint(x: rect.maxX + 3, y: lower > 0.3 ? rect.maxY - lower : rect.maxY + 3))
                visible.addLine(to: CGPoint(x: rect.minX - 3, y: lower > 0.3 ? rect.maxY - lower : rect.maxY + 3))
                visible.closeSubpath()

                var outline = rim
                outline.clip(to: visible)
                outline.stroke(eyeEllipse, with: .color(OrangeTabby.ink88), style: StrokeStyle(lineWidth: 1.25))

                var lids = rim
                lids.clip(to: CGPath(ellipseIn: rect.insetBy(dx: -0.5, dy: -0.5), transform: nil))
                if hasLid {
                    let line = CGMutablePath()
                    line.move(to: CGPoint(x: rect.minX - 2, y: lidY(rect.minX - 2)))
                    line.addLine(to: CGPoint(x: rect.maxX + 2, y: lidY(rect.maxX + 2)))
                    lids.stroke(line, with: .color(OrangeTabby.ink88), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                }
                if lower > 0.3 {
                    let line = CGMutablePath()
                    line.move(to: CGPoint(x: rect.minX - 2, y: rect.maxY - lower))
                    line.addLine(to: CGPoint(x: rect.maxX + 2, y: rect.maxY - lower))
                    lids.stroke(line, with: .color(OrangeTabby.ink88), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
            }
        }
    }

    /// Crisp 4-point storybook sparkle (`✦`) for void-cat eating & burping VFX.
    private static func sparkleStar(center: CGPoint, radius r: CGFloat) -> Path {
        let inner = r * 0.28
        var p = Path()
        p.move(to: CGPoint(x: center.x, y: center.y - r))
        p.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y - inner))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x + inner, y: center.y + inner))
        p.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y + inner))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x - inner, y: center.y - inner))
        p.closeSubpath()
        return p
    }

    /// Crisp 5-point classic cartoon star (`★`) for dizzy head-top orbit VFX.
    private static func cartoonStar(
        center: CGPoint,
        outerRadius R: CGFloat,
        innerRadius r: CGFloat,
        points: Int = 5,
        rotation: CGFloat = -.pi / 2
    ) -> Path {
        var p = Path()
        let count = points * 2
        for i in 0..<count {
            let angle = rotation + CGFloat(i) * .pi / CGFloat(points)
            let rad = (i % 2 == 0) ? R : r
            let pt = CGPoint(x: center.x + cos(angle) * rad, y: center.y + sin(angle) * rad)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    /// Orbiting cartoon dizzy halo & stars floating around the crown when shaken back and forth!
    /// High-contrast dual-stroke palette pops clearly on pure white, pure dark, and split backdrops.
    static func drawDizzyVFX(
        pose: VoidCatPose,
        in bodyCtx: VoidCatCanvasContext,
        headCtx: VoidCatCanvasContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint
    ) {
        let dizzy = CGFloat(min(max(pose.dizzy, 0), 1))
        guard dizzy > 0.06 else { return }

        let alpha = Double(smoothstep(0.06, 0.42, dizzy))
        let orange = pose.catStyle == .orangeTabby
        let cx = headCenter.x
        let cy = headCenter.y
        let rx = w * 0.245
        let ry = h * 0.135
        let carry = CGFloat(min(max(pose.carry, 0), 1))

        // Keep halo comfortably inside the 196×180 docked canvas top margin, and lift slightly higher in 420×420 carry canvas.
        let haloCenter = CGPoint(
            x: cx - w * 0.01,
            y: cy - ry * lerp(1.56, 1.92, carry)
        )
        let orbitRX = rx * lerp(1.02, 1.18, carry) * (0.86 + 0.14 * dizzy)
        let orbitRY = ry * lerp(0.32, 0.38, carry) * (0.86 + 0.14 * dizzy)
        let tiltDeg: Double = -5.5 + sin(pose.strainPhase * 3.4) * 3.5

        var orbitCtx = headCtx
        orbitCtx.translateBy(x: haloCenter.x, y: haloCenter.y)
        orbitCtx.rotate(by: .degrees(tiltDeg))

        let rimColor = orange
            ? OrangeTabby.ink
            : Color(red: 0.40, green: 0.22, blue: 0.86)
        let goldFill = Color(red: 1.00, green: 0.88, blue: 0.34)
        let brightFill = orange
            ? OrangeTabby.cream
            : Color(red: 0.96, green: 0.92, blue: 1.00)

        let phase = CGFloat(pose.strainPhase) * 3.6

        // Two swirling curved comic motion swoosh arcs along the tilted elliptical orbit.
        let arcSpecs: [(offset: CGFloat, span: CGFloat)] = [
            (0.0, 2.15),
            (.pi, 1.95),
        ]
        for spec in arcSpecs {
            let segs = 22
            var arc = Path()
            for s in 0...segs {
                let u = CGFloat(s) / CGFloat(segs)
                let theta = phase + spec.offset + u * spec.span
                let pt = CGPoint(x: cos(theta) * orbitRX, y: sin(theta) * orbitRY)
                if s == 0 { arc.move(to: pt) } else { arc.addLine(to: pt) }
            }
            orbitCtx.withOpacity(0.86 * alpha).stroke(
                arc,
                with: .color(rimColor),
                style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
            )
            orbitCtx.withOpacity(0.95 * alpha).stroke(
                arc,
                with: .color(goldFill),
                style: StrokeStyle(lineWidth: 1.35, lineCap: .round)
            )
        }

        // 3 classic 5-point cartoon stars + 2 crisp 4-point twinkles orbiting in pseudo-3D depth
        // (sorted back-to-front by sin(theta) so foreground stars always overlap neatly!).
        struct OrbitStar {
            let theta: CGFloat
            let radius: CGFloat
            let isFivePoint: Bool
            let useGold: Bool
            let spinRate: CGFloat
        }
        let rawStars: [OrbitStar] = [
            OrbitStar(theta: phase + 0.35, radius: 6.4, isFivePoint: true, useGold: true, spinRate: 2.8),
            OrbitStar(theta: phase + 2.45, radius: 5.6, isFivePoint: true, useGold: false, spinRate: -3.2),
            OrbitStar(theta: phase + 4.55, radius: 6.0, isFivePoint: true, useGold: true, spinRate: 2.5),
            OrbitStar(theta: phase + 1.40, radius: 3.9, isFivePoint: false, useGold: false, spinRate: 0),
            OrbitStar(theta: phase + 3.50, radius: 3.5, isFivePoint: false, useGold: true, spinRate: 0),
        ]
        let sortedStars = rawStars.sorted { sin($0.theta) < sin($1.theta) }

        for st in sortedStars {
            let depth = (sin(st.theta) + 1.0) * 0.5 // 0 = back of halo, 1 = front of halo
            let scale = lerp(0.76, 1.14, depth)
            let depthAlpha = alpha * Double(lerp(0.76, 1.0, depth))
            let pt = CGPoint(
                x: cos(st.theta) * orbitRX,
                y: sin(st.theta) * orbitRY
            )
            let r = st.radius * scale
            let shape: Path = st.isFivePoint
                ? cartoonStar(
                    center: pt,
                    outerRadius: r,
                    innerRadius: r * 0.45,
                    rotation: -.pi / 2 + CGFloat(pose.strainPhase) * st.spinRate
                )
                : sparkleStar(center: pt, radius: r)

            orbitCtx.withOpacity(0.95 * depthAlpha).stroke(
                shape,
                with: .color(rimColor),
                style: StrokeStyle(lineWidth: st.isFivePoint ? 2.1 : 1.7, lineJoin: .round)
            )
            orbitCtx.withOpacity(0.98 * depthAlpha).fill(
                shape,
                with: .color(st.useGold ? goldFill : brightFill)
            )
        }
    }

    /// Floating cartoon `Z z z` sleep glyphs rising gently in front of the snoozing cat!
    /// Dual-stroke palette pops clearly on pure white, pure dark, and split backdrops without colliding with the count badge.
    static func drawSleepVFX(
        pose: VoidCatPose,
        in bodyCtx: VoidCatCanvasContext,
        headCtx: VoidCatCanvasContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint
    ) {
        let sleep = CGFloat(min(max(pose.sleep, 0), 1))
        guard sleep > 0.15 else { return }

        let baseAlpha = Double(smoothstep(0.15, 0.55, sleep))
        let orange = pose.catStyle == .orangeTabby
        let cx = headCenter.x
        let cy = headCenter.y
        let rx = w * 0.245
        let ry = h * 0.135

        let outerColor = orange
            ? OrangeTabby.ink
            : Color(red: 0.40, green: 0.22, blue: 0.86)
        let innerColor = orange
            ? OrangeTabby.cream
            : Color(red: 0.95, green: 0.92, blue: 1.00)

        let cycleBase = pose.strainPhase * 0.36
        let origin = CGPoint(x: cx - rx * 0.92, y: cy - ry * 0.88)

        for i in 0..<3 {
            let p = CGFloat((cycleBase + Double(i) / 3.0).truncatingRemainder(dividingBy: 1.0))
            let fade = Double(sin(p * .pi)) * baseAlpha
            guard fade > 0.03 else { continue }

            let driftX = -p * 26.0 + sin(p * .pi * 2.0 + CGFloat(i) * 1.4) * 3.8
            let driftY = -p * 38.0
            let pt = CGPoint(x: origin.x + driftX, y: origin.y + driftY)
            let halfW = lerp(3.0, 5.6, p)
            let halfH = halfW * 1.08
            let tiltDeg = Double(sin(p * .pi * 2.0 + CGFloat(i)) * 9.0 - 7.0)

            var zCtx = bodyCtx
            zCtx.translateBy(x: pt.x, y: pt.y)
            if pose.flipGlyphsX {
                zCtx.scaleBy(x: -1, y: 1)
            }
            zCtx.rotate(by: .degrees(tiltDeg))

            var zPath = Path()
            zPath.move(to: CGPoint(x: -halfW, y: -halfH))
            zPath.addLine(to: CGPoint(x: halfW, y: -halfH))
            zPath.addLine(to: CGPoint(x: -halfW, y: halfH))
            zPath.addLine(to: CGPoint(x: halfW, y: halfH))

            let strokeW = lerp(1.35, 2.05, p)
            zCtx.withOpacity(0.92 * fade).stroke(
                zPath,
                with: .color(outerColor),
                style: StrokeStyle(lineWidth: strokeW + 2.1, lineCap: .round, lineJoin: .round)
            )
            zCtx.withOpacity(0.98 * fade).stroke(
                zPath,
                with: .color(innerColor),
                style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            )
        }
    }

    /// Clean B&W comic cat mouth:
    /// - Sitting open / purring: delicate minimal white 'ω' cat smile
    /// - Inhaling / swallowing: classic cute cartoon open mouth + high-contrast suction VFX
    ///   (classic black VoidCat gets luminous void-violet + starlight suction ripples, ribbons & sparkles
    ///   plus glossy iridescent burp bubbles so both effects pop cleanly on light AND dark wallpapers!).
    static func drawMouthAndSuctionVFX(
        pose: VoidCatPose,
        in bodyCtx: VoidCatCanvasContext,
        headCtx: VoidCatCanvasContext,
        w: CGFloat,
        h: CGFloat,
        headCenter: CGPoint
    ) {
        let orange = pose.catStyle == .orangeTabby
        let m = CGFloat(pose.mouthOpen)
        let cx = headCenter.x
        let cy = headCenter.y

        // Brief gulp-complete sparkle pop right after snapping the mouth shut on a swallowed item!
        let gulpT = CGFloat(pose.gulpProgress)
        if gulpT > 0.02 && gulpT < 0.98 {
            let fade = Double(sin(gulpT * .pi))
            let spread = 0.40 + 0.85 * gulpT
            let origin = CGPoint(x: cx - w * 0.14, y: cy + h * 0.04)
            let stars: [(dx: CGFloat, dy: CGFloat, r: CGFloat)] = [
                (-w * 0.19, -h * 0.07, 4.6),
                (-w * 0.26, h * 0.06, 3.6),
                (-w * 0.14, h * 0.14, 3.0),
            ]
            let rimColor = orange ? OrangeTabby.ink : Color(red: 0.42, green: 0.24, blue: 0.88)
            let fillColor = orange ? OrangeTabby.cream : Color(red: 0.97, green: 0.94, blue: 1.0)
            let rimCtx = bodyCtx.withOpacity((orange ? 0.85 : 0.95) * fade)
            let fillCtx = bodyCtx.withOpacity((orange ? 0.96 : 0.98) * fade)
            for s in stars {
                let pt = CGPoint(x: origin.x + s.dx * spread, y: origin.y + s.dy * spread)
                let star = sparkleStar(center: pt, radius: s.r * (0.65 + 0.45 * sin(gulpT * .pi)))
                rimCtx.stroke(star, with: .color(rimColor), style: StrokeStyle(lineWidth: 2.0, lineJoin: .round))
                fillCtx.fill(star, with: .color(fillColor))
            }
        }

        // Dizzy wavy squiggle mouth ('～') when shaken back and forth!
        let dizzyAmt = CGFloat(min(max(pose.dizzy, 0), 1))
        if dizzyAmt > 0.25 && m < 0.20 {
            let alpha = Double(smoothstep(0.25, 0.55, dizzyAmt)) * Double(1 - smoothstep(0.08, 0.20, m))
            let my = cy + h * 0.066
            let mx = cx - w * 0.015
            let halfW = w * 0.056
            let amp = h * 0.014
            let wavePhase = CGFloat(pose.strainPhase) * 6.5
            let steps = 20
            var wave = Path()
            for i in 0...steps {
                let u = CGFloat(i) / CGFloat(steps)
                let x = mx + (u * 2 - 1) * halfW
                let envelope = sin(u * .pi)
                let y = my + sin(u * .pi * 3.0 + wavePhase) * amp * (0.45 + 0.55 * envelope)
                if i == 0 {
                    wave.move(to: CGPoint(x: x, y: y))
                } else {
                    wave.addLine(to: CGPoint(x: x, y: y))
                }
            }
            headCtx.withOpacity(0.92 * alpha).stroke(
                wave,
                with: .color(orange ? OrangeTabby.ink : .white),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
            )
            if m <= 0.10 { return }
        }

        // Straining tight clenched mouth when reaching hard to grab a distant cursor!
        let effort = CGFloat(pose.effort)
        if effort > 0.22 && m < 0.20 {
            let alpha = Double(smoothstep(0.22, 0.65, effort)) * Double(1 - smoothstep(0.08, 0.20, m))
            let my = cy + h * 0.068
            let mx = cx - w * 0.022
            let grit = CGMutablePath()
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
            headCtx.withOpacity(0.90 * alpha).stroke(
                grit,
                with: .color(orange ? OrangeTabby.ink : .white),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
            )
            if m <= 0.10 { return }
        }

        // Always-visible cute minimal 'ω' cat mouth in resting/peeking/playing/lifted states
        // (smoothly cross-fading out into dizzy '～', strained '^', or open mouth on inhale/burp/fall).
        let effortFade = 1 - smoothstep(0.15, 0.42, effort)
        let dizzyFade = 1 - smoothstep(0.20, 0.45, dizzyAmt)
        let carryDeadpan = smoothstep(0.35, 0.90, CGFloat(pose.carry)) * (1 - CGFloat(min(max(pose.freeFall, 0), 1)))
        let happyBoost = max(
            smoothstep(0.55, 0.92, CGFloat(pose.emerge)),
            max(smoothstep(0.20, 0.65, CGFloat(pose.playfulness)), CGFloat(max(0, (pose.purr - 0.35) / 0.40)))
        ) * (1 - carryDeadpan)
        let smileStrength = lerp(0.84, 0.96, happyBoost) * effortFade * dizzyFade
        if smileStrength > 0.05 && m < 0.20 {
            let alpha = Double(min(1, smileStrength)) * Double(1 - smoothstep(0.08, 0.20, m))
            let my = cy + h * 0.064
            let mx = cx - w * 0.015
            let halfW = w * lerp(lerp(0.043, 0.048, happyBoost), 0.036, carryDeadpan)
            let dipY = h * lerp(lerp(0.017, 0.023, happyBoost), 0.011, carryDeadpan)
            let cornerLift = h * lerp(0.001, 0.004, happyBoost)
            let smile = CGMutablePath()
            smile.move(to: CGPoint(x: mx - halfW, y: my - cornerLift))
            smile.addQuadCurve(
                to: CGPoint(x: mx, y: my - h * 0.002),
                control: CGPoint(x: mx - halfW * 0.50, y: my + dipY)
            )
            smile.addQuadCurve(
                to: CGPoint(x: mx + halfW, y: my - cornerLift),
                control: CGPoint(x: mx + halfW * 0.50, y: my + dipY)
            )
            headCtx.withOpacity(0.88 * alpha).stroke(
                smile,
                with: .color(orange ? OrangeTabby.ink : .white),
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
        let mouthAlpha = orange ? Double(min(1, v * 3.0)) : Double(min(1, v * 1.8))

        // Brighter berry-rose cavity on pitch-black fur so the open mouth reads clearly even at a glance.
        let cavityColor = orange
            ? Color(red: 0.48, green: 0.19, blue: 0.25)
            : Color(red: 0.62, green: 0.21, blue: 0.34)
        let mouthCtx = headCtx.withOpacity(mouthAlpha)
        mouthCtx.fill(mouthPath, with: .color(cavityColor))

        var inner = mouthCtx
        inner.clip(to: mouthPath)
        let tongueRect = CGRect(
            x: mouthCenter.x - rx * 0.85,
            y: mouthCenter.y + ry * 0.05,
            width: rx * 1.70,
            height: ry * 1.30
        )
        let tongueColor = orange
            ? Color(red: 0.95, green: 0.58, blue: 0.65)
            : Color(red: 1.00, green: 0.64, blue: 0.74)
        inner.fill(Path(ellipseIn: tongueRect), with: .color(tongueColor))

        if orange {
            mouthCtx.stroke(mouthPath, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
        } else {
            // Subtle starlight-lavender lip rim lifts the open mouth crisply off the pitch-black head.
            mouthCtx.withOpacity(0.76).stroke(
                mouthPath,
                with: .color(Color(red: 0.95, green: 0.92, blue: 1.0)),
                style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)
            )
        }

        // Cute floating burp bubbles drifting up from the mouth when full (>= 6 items)!
        let burpT = CGFloat(pose.burpProgress)
        if burpT > 0.02 && burpT < 0.98 {
            let fade = Double(sin(burpT * .pi))
            if orange {
                let specs: [(dx: CGFloat, dy: CGFloat, r: CGFloat, lag: CGFloat)] = [
                    (-w * 0.24, -h * 0.04, 3.6, 0.00),
                    (-w * 0.35, -h * 0.14, 5.4, 0.10),
                    (-w * 0.43, -h * 0.24, 3.0, 0.20),
                ]
                for s in specs {
                    let t = max(0, min(1, (burpT - s.lag) / max(0.01, 1 - s.lag)))
                    guard t > 0.02 else { continue }
                    let bx = mouthCenter.x - w * 0.12 + s.dx * (0.45 + 0.75 * t)
                    let by = mouthCenter.y + h * 0.02 + s.dy * (0.30 + 0.95 * t)
                    let r = s.r * (0.65 + 0.45 * sin(t * .pi))
                    let bubble = Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2))
                    bodyCtx.withOpacity(0.90 * fade).fill(bubble, with: .color(OrangeTabby.cream))
                    bodyCtx.withOpacity(0.84 * fade).stroke(bubble, with: .color(OrangeTabby.ink), style: StrokeStyle(lineWidth: 1.25))
                }
            } else {
                // Classic Black VoidCat: high-contrast iridescent void-soap bubbles + puff ticks + sparkles
                // (deep violet outer ring pops on pure white; luminous pastel fill + white glint pops on pure black!).
                let voidViolet = Color(red: 0.42, green: 0.24, blue: 0.88)
                let voidFill = Color(red: 0.82, green: 0.77, blue: 1.00)
                let voidMint = Color(red: 0.76, green: 0.95, blue: 1.00)

                // Crisp little comic burp puff ticks rising cleanly above the whiskers during the puff beat
                if burpT < 0.62 {
                    let puffFade = Double(sin((burpT / 0.62) * .pi))
                    for idx in 0..<2 {
                        let angle: CGFloat = idx == 0 ? 0.56 : 0.24
                        let d0: CGFloat = w * (0.18 + 0.08 * burpT)
                        let d1: CGFloat = d0 + w * 0.075
                        var tick = Path()
                        tick.move(to: CGPoint(x: mouthCenter.x - cos(angle) * d0, y: mouthCenter.y - sin(angle) * d0))
                        tick.addLine(to: CGPoint(x: mouthCenter.x - cos(angle) * d1, y: mouthCenter.y - sin(angle) * d1))
                        bodyCtx.withOpacity(0.90 * puffFade).stroke(tick, with: .color(voidViolet), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        bodyCtx.withOpacity(0.95 * puffFade).stroke(tick, with: .color(Color.white), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                    }
                }

                let specs: [(dx: CGFloat, dy: CGFloat, r: CGFloat, lag: CGFloat, mint: Bool)] = [
                    (-w * 0.22, -h * 0.03, 4.3, 0.00, false),
                    (-w * 0.34, -h * 0.14, 6.6, 0.08, true),
                    (-w * 0.45, -h * 0.24, 5.0, 0.16, false),
                    (-w * 0.30, -h * 0.26, 3.2, 0.24, true),
                ]
                for (i, s) in specs.enumerated() {
                    let t = max(0, min(1, (burpT - s.lag) / max(0.01, 1 - s.lag)))
                    guard t > 0.02 else { continue }
                    let wobble = sin(t * .pi * 2.4 + CGFloat(i) * 1.3) * 2.4
                    let bx = mouthCenter.x - w * 0.10 + s.dx * (0.42 + 0.78 * t) + wobble
                    let by = mouthCenter.y + h * 0.01 + s.dy * (0.28 + 0.96 * t)
                    let r = s.r * (0.68 + 0.42 * sin(t * .pi))
                    let bubble = Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2))
                    bodyCtx.withOpacity(0.58 * fade).fill(bubble, with: .color(s.mint ? voidMint : voidFill))
                    bodyCtx.withOpacity(0.95 * fade).stroke(bubble, with: .color(voidViolet), style: StrokeStyle(lineWidth: 2.0))
                    let innerRim = Path(ellipseIn: CGRect(x: bx - r + 1.0, y: by - r + 1.0, width: max(1, (r - 1.0) * 2), height: max(1, (r - 1.0) * 2)))
                    bodyCtx.withOpacity(0.88 * fade).stroke(innerRim, with: .color(Color.white), style: StrokeStyle(lineWidth: 0.95))
                    // Glossy cartoon specular highlight dot
                    let glintR = max(1.1, r * 0.25)
                    let glint = Path(ellipseIn: CGRect(x: bx - r * 0.42 - glintR, y: by - r * 0.40 - glintR, width: glintR * 2, height: glintR * 2))
                    bodyCtx.withOpacity(0.96 * fade).fill(glint, with: .color(Color.white))
                }

                // 2 drifting void-star sparkles accompanying the bubbles
                for (dx, dy, r, lag) in [(-w * 0.26, -h * 0.18, CGFloat(4.2), CGFloat(0.06)), (-w * 0.43, -h * 0.11, CGFloat(3.4), CGFloat(0.18))] {
                    let t = max(0, min(1, (burpT - lag) / max(0.01, 1 - lag)))
                    guard t > 0.04 else { continue }
                    let sx = mouthCenter.x - w * 0.10 + dx * (0.45 + 0.75 * t)
                    let sy = mouthCenter.y + dy * (0.35 + 0.85 * t)
                    let star = sparkleStar(center: CGPoint(x: sx, y: sy), radius: r * (0.65 + 0.45 * sin(t * .pi)))
                    bodyCtx.withOpacity(0.92 * fade).stroke(star, with: .color(voidViolet), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                    bodyCtx.withOpacity(0.96 * fade).fill(star, with: .color(Color(red: 1.0, green: 0.97, blue: 0.84)))
                }
            }
        }

        // Suction airflow wind streaks & motes IN THE AIR IN FRONT OF THE MOUTH (suppressed during burp & startled free-fall)
        let windIntensity = (burpT > 0.02 || pose.freeFall > 0.05) ? 0 : smoothstep(0.45, 0.95, m)
        guard windIntensity > 0.04 else { return }
        let suction = pose.suctionPhase
        let intakePt = CGPoint(x: mouthCenter.x - rx * 0.95, y: mouthCenter.y + ry * 0.08)

        let voidViolet = Color(red: 0.44, green: 0.25, blue: 0.90)
        let starlight = Color(red: 0.94, green: 0.91, blue: 1.00)
        let warmStar = Color(red: 1.00, green: 0.95, blue: 0.80)

        // Classic Black VoidCat: contracting dimensional suction ripple rings cleanly in front of the mouth!
        if !orange {
            for rIdx in 0..<2 {
                let p = CGFloat((suction * 1.15 + Double(rIdx) * 0.5).truncatingRemainder(dividingBy: 1.0))
                let eased = p * p
                let dist = lerp(w * 0.33, w * 0.12, eased)
                let ringRX = lerp(4.8, 1.8, eased)
                let ringRY = lerp(12.5, 4.2, eased)
                let center = CGPoint(x: intakePt.x - dist, y: intakePt.y)
                let ring = Path(ellipseIn: CGRect(x: center.x - ringRX, y: center.y - ringRY, width: ringRX * 2, height: ringRY * 2))
                let ringAlpha = Double(sin(p * .pi)) * Double(windIntensity)
                headCtx.withOpacity(0.80 * ringAlpha).stroke(ring, with: .color(voidViolet), style: StrokeStyle(lineWidth: 2.3))
                headCtx.withOpacity(0.88 * ringAlpha).stroke(ring, with: .color(starlight), style: StrokeStyle(lineWidth: 1.0))
            }
        }

        // Curved comic airflow ribbons rushing smoothly from outside into intakePt (zero hairpin kinks!)
        let streakCount = orange ? 5 : 6
        for i in 0..<streakCount {
            let phase = CGFloat((suction * 1.2 + Double(i) / Double(streakCount)).truncatingRemainder(dividingBy: 1.0))
            let eased = phase * phase
            let spread = CGFloat(i) - CGFloat(streakCount - 1) * 0.5
            let fanAngle = CGFloat.pi + spread * (orange ? 0.21 : 0.20)
            let maxDist = w * (orange ? 0.42 : 0.44)
            let minDist = w * 0.04

            let headDist = lerp(maxDist, minDist, eased)
            let segLen = w * lerp(orange ? 0.16 : 0.18, 0.055, eased)
            let tailDist = headDist + segLen

            let startPt = CGPoint(
                x: intakePt.x + cos(fanAngle) * tailDist,
                y: intakePt.y + sin(fanAngle) * tailDist * 0.82
            )
            let endPt = CGPoint(
                x: intakePt.x + cos(fanAngle) * headDist,
                y: intakePt.y + sin(fanAngle) * headDist * 0.82
            )
            let bendScale = min(1.0, segLen / (w * 0.16))
            let midAngle = fanAngle + (fanAngle > .pi ? -0.075 : 0.075) * bendScale
            let midDist = (tailDist + headDist) * 0.5
            let ctrlPt = CGPoint(
                x: intakePt.x + cos(midAngle) * midDist,
                y: intakePt.y + sin(midAngle) * midDist * 0.82
            )

            var wind = Path()
            wind.move(to: startPt)
            wind.addQuadCurve(to: endPt, control: ctrlPt)

            let alpha = Double(sin(phase * .pi)) * Double(windIntensity)
            let strokeW = lerp(orange ? 1.2 : 1.5, orange ? 2.0 : 2.5, 1 - eased)
            let outerColor = orange ? OrangeTabby.ink : voidViolet
            let innerColor = orange ? OrangeTabby.cream : starlight
            headCtx.withOpacity(alpha * (orange ? 0.78 : 0.94)).stroke(
                wind,
                with: .color(outerColor),
                style: StrokeStyle(lineWidth: strokeW + (orange ? 1.3 : 1.8), lineCap: .round)
            )
            headCtx.withOpacity(alpha * (orange ? 0.96 : 0.98)).stroke(
                wind,
                with: .color(innerColor),
                style: StrokeStyle(lineWidth: strokeW, lineCap: .round)
            )
        }

        // Crisp air-suction particles & 4-point sparkles rushing into the mouth from outside
        let moteCount = orange ? 6 : 7
        for i in 0..<moteCount {
            let phase = CGFloat((suction * 1.45 + Double(i) / Double(moteCount)).truncatingRemainder(dividingBy: 1.0))
            let eased = phase * phase
            let fanAngle = CGFloat.pi + CGFloat((i % 5) - 2) * 0.25
            let dist = lerp(w * (orange ? 0.44 : 0.48), w * 0.03, eased)
            let pt = CGPoint(
                x: intakePt.x + cos(fanAngle) * dist,
                y: intakePt.y + sin(fanAngle) * dist * 0.85
            )
            let alpha = Double(sin(phase * .pi)) * Double(windIntensity)
            if !orange && i % 2 == 0 {
                let sr = lerp(4.4, 1.8, eased) * windIntensity
                let star = sparkleStar(center: pt, radius: sr)
                headCtx.withOpacity(alpha * 0.94).stroke(star, with: .color(voidViolet), style: StrokeStyle(lineWidth: 1.7, lineJoin: .round))
                headCtx.withOpacity(alpha * 0.98).fill(star, with: .color(i % 4 == 0 ? warmStar : starlight))
            } else {
                let r = lerp(orange ? 2.1 : 2.6, 0.9, eased) * windIntensity
                let outer = orange ? OrangeTabby.ink : voidViolet
                let inner = orange ? OrangeTabby.cream : starlight
                headCtx.withOpacity(alpha * (orange ? 0.72 : 0.94)).fill(
                    Path(ellipseIn: CGRect(x: pt.x - r - 0.8, y: pt.y - r - 0.8, width: (r + 0.8) * 2, height: (r + 0.8) * 2)),
                    with: .color(outer)
                )
                headCtx.withOpacity(alpha * (orange ? 0.96 : 0.98)).fill(
                    Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                    with: .color(inner)
                )
            }
        }
    }
}
