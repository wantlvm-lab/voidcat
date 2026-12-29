import AppKit
import QuartzCore
import SwiftUI
import Combine
import VoidCatCore

/// Minimal color-only shading matching SwiftUI `GraphicsContext.Shading` call sites (`.color(...)`).
enum VoidCatShading {
    case color(Color)

    var swiftUIColor: Color {
        switch self {
        case .color(let c):
            return c
        }
    }
}

/// One clip step captured by the `CALayer` / `CAShapeLayer` vector backend.
struct VoidCatClipStep {
    let id: UInt64
    let path: CGPath
    let transform: CGAffineTransform
    let isInverse: Bool
}

/// Value-type vector graphics context that drives BOTH:
/// - SwiftUI `GraphicsContext` (used by `OrangeTabby` preview and headless `ImageRenderer` snapshots)
/// - Native CoreAnimation `CAShapeLayer` tree (`VoidCatLayerSceneBuilder`) with zero RenderBox / `RBLayer`!
struct VoidCatCanvasContext {
    private enum Backend {
        case swiftUI(GraphicsContext)
        case caLayer(VoidCatLayerSceneBuilder)
    }

    private var backend: Backend
    private(set) var transform: CGAffineTransform
    var opacity: Double
    private var clips: [VoidCatClipStep]

    init(swiftUI context: GraphicsContext) {
        self.backend = .swiftUI(context)
        self.transform = context.transform
        self.opacity = context.opacity
        self.clips = []
    }

    init(caLayer builder: VoidCatLayerSceneBuilder) {
        self.backend = .caLayer(builder)
        self.transform = .identity
        self.opacity = 1.0
        self.clips = []
    }

    var isCALayerBackend: Bool {
        if case .caLayer = backend { return true }
        return false
    }

    mutating func translateBy(x: CGFloat, y: CGFloat) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.translateBy(x: x, y: y)
            backend = .swiftUI(ctx)
            transform = ctx.transform
        case .caLayer:
            transform = transform.translatedBy(x: x, y: y)
        }
    }

    mutating func rotate(by angle: Angle) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.rotate(by: angle)
            backend = .swiftUI(ctx)
            transform = ctx.transform
        case .caLayer:
            transform = transform.rotated(by: CGFloat(angle.radians))
        }
    }

    mutating func scaleBy(x: CGFloat, y: CGFloat) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.scaleBy(x: x, y: y)
            backend = .swiftUI(ctx)
            transform = ctx.transform
        case .caLayer:
            transform = transform.scaledBy(x: x, y: y)
        }
    }

    mutating func clip(to path: Path, options: GraphicsContext.ClipOptions = []) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.clip(to: path, options: options)
            backend = .swiftUI(ctx)
        case .caLayer(let builder):
            let id = builder.nextClipID()
            clips.append(
                VoidCatClipStep(
                    id: id,
                    path: path.cgPath,
                    transform: transform,
                    isInverse: options.contains(.inverse)
                )
            )
        }
    }

    func fill(_ path: Path, with shading: VoidCatShading) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.opacity = opacity
            ctx.fill(path, with: .color(shading.swiftUIColor))
        case .caLayer(let builder):
            builder.recordFill(
                path: path.cgPath,
                color: shading.swiftUIColor,
                transform: transform,
                opacity: opacity,
                clips: clips
            )
        }
    }

    func stroke(_ path: Path, with shading: VoidCatShading, style: StrokeStyle) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.opacity = opacity
            ctx.stroke(path, with: .color(shading.swiftUIColor), style: style)
        case .caLayer(let builder):
            builder.recordStroke(
                path: path.cgPath,
                color: shading.swiftUIColor,
                style: style,
                transform: transform,
                opacity: opacity,
                clips: clips
            )
        }
    }
}

/// Pooled native `CALayer` / `CAShapeLayer` scene builder.
/// Updates existing shape layers in place inside a disabled-actions `CATransaction` —
/// zero SwiftUI `AttributeGraph`, zero `RBLayer`, zero `RB::SurfacePool`, zero `MTLCommandQueue`.
final class VoidCatLayerSceneBuilder {
    private struct DrawCommand {
        let isStroke: Bool
        let path: CGPath
        let color: Color
        let style: StrokeStyle?
        let transform: CGAffineTransform
        let opacity: Float
        let clips: [VoidCatClipStep]
    }

    private final class ClipGroup {
        /// Outer-to-inner chain of clip container layers (each masked by a `CAShapeLayer`).
        var chain: [(host: CALayer, mask: CAShapeLayer)] = []
        var shapes: [CAShapeLayer] = []
    }

    private struct LayoutEntry: Equatable {
        let isClipped: Bool
        let clipDepth: Int
        let shapeCount: Int
    }

    private var commands: [DrawCommand] = []
    private var clipCounter: UInt64 = 0
    private var canvasSize: CGSize = .zero
    private var backingScale: CGFloat = 2.0

    private var rootShapePool: [CAShapeLayer] = []
    private var clipGroupPool: [ClipGroup] = []
    private var lastLayout: [LayoutEntry] = []

    /// Caches resolved `CGColor` for repeated flat palette colors (bounded so animated opacity colors stay tidy).
    private var colorCache: [Color: CGColor] = [:]

    func beginFrame(canvasSize: CGSize, backingScale: CGFloat) {
        self.canvasSize = canvasSize
        self.backingScale = backingScale
        commands.removeAll(keepingCapacity: true)
        clipCounter = 0
    }

    func nextClipID() -> UInt64 {
        clipCounter &+= 1
        return clipCounter
    }

    func recordFill(
        path: CGPath,
        color: Color,
        transform: CGAffineTransform,
        opacity: Double,
        clips: [VoidCatClipStep]
    ) {
        commands.append(
            DrawCommand(
                isStroke: false,
                path: path,
                color: color,
                style: nil,
                transform: transform,
                opacity: Float(opacity),
                clips: clips
            )
        )
    }

    func recordStroke(
        path: CGPath,
        color: Color,
        style: StrokeStyle,
        transform: CGAffineTransform,
        opacity: Double,
        clips: [VoidCatClipStep]
    ) {
        commands.append(
            DrawCommand(
                isStroke: true,
                path: path,
                color: color,
                style: style,
                transform: transform,
                opacity: Float(opacity),
                clips: clips
            )
        )
    }

    func commit(into drawLayer: CALayer) {
        // Group consecutive commands sharing the exact same clip-ID stack to preserve Z-order
        // while keeping unclipped primitives flat under `drawLayer`.
        var runs: [(clips: [VoidCatClipStep], start: Int, count: Int)] = []
        runs.reserveCapacity(16)
        var i = 0
        while i < commands.count {
            let start = i
            let refClips = commands[i].clips
            i += 1
            while i < commands.count && sameClipStack(commands[i].clips, refClips) {
                i += 1
            }
            runs.append((clips: refClips, start: start, count: i - start))
        }

        var desiredLayout: [LayoutEntry] = []
        desiredLayout.reserveCapacity(runs.count)
        var desiredTopLayers: [CALayer] = []
        desiredTopLayers.reserveCapacity(commands.count)

        var rootShapeIndex = 0
        var clipGroupIndex = 0

        for run in runs {
            if run.clips.isEmpty {
                for j in run.start..<(run.start + run.count) {
                    let layer = acquireRootShape(at: rootShapeIndex)
                    rootShapeIndex += 1
                    configure(shape: layer, with: commands[j])
                    desiredTopLayers.append(layer)
                }
                desiredLayout.append(LayoutEntry(isClipped: false, clipDepth: 0, shapeCount: run.count))
            } else {
                let group = acquireClipGroup(at: clipGroupIndex)
                clipGroupIndex += 1
                configure(clipGroup: group, clips: run.clips, commands: commands[run.start..<(run.start + run.count)])
                desiredTopLayers.append(group.chain[0].host)
                desiredLayout.append(LayoutEntry(isClipped: true, clipDepth: run.clips.count, shapeCount: run.count))
            }
        }

        // Only replace `sublayers` when the topology actually changed; during steady animation
        // every layer stays mounted and updates in place.
        if desiredLayout != lastLayout || (drawLayer.sublayers?.count ?? 0) != desiredTopLayers.count {
            drawLayer.sublayers = desiredTopLayers
            lastLayout = desiredLayout
        }

        // Hide unused pooled nodes (not attached when `sublayers` matches `desiredTopLayers`).
        if rootShapeIndex < rootShapePool.count {
            for idx in rootShapeIndex..<rootShapePool.count {
                rootShapePool[idx].isHidden = true
            }
        }
        if clipGroupIndex < clipGroupPool.count {
            for idx in clipGroupIndex..<clipGroupPool.count {
                clipGroupPool[idx].chain.first?.host.isHidden = true
            }
        }
    }

    private func sameClipStack(_ a: [VoidCatClipStep], _ b: [VoidCatClipStep]) -> Bool {
        if a.count != b.count { return false }
        for idx in 0..<a.count where a[idx].id != b[idx].id {
            return false
        }
        return true
    }

    private func resolveCGColor(_ color: Color) -> CGColor {
        if let cached = colorCache[color] {
            return cached
        }
        let cg = NSColor(color).cgColor
        if colorCache.count < 256 {
            colorCache[color] = cg
        }
        return cg
    }

    private func makeShapeLayer() -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.bounds = .zero
        layer.position = .zero
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        layer.contentsScale = backingScale
        layer.fillColor = nil
        layer.strokeColor = nil
        return layer
    }

    private func acquireRootShape(at index: Int) -> CAShapeLayer {
        while rootShapePool.count <= index {
            rootShapePool.append(makeShapeLayer())
        }
        let layer = rootShapePool[index]
        layer.isHidden = false
        layer.contentsScale = backingScale
        return layer
    }

    private func acquireClipGroup(at index: Int) -> ClipGroup {
        while clipGroupPool.count <= index {
            clipGroupPool.append(ClipGroup())
        }
        return clipGroupPool[index]
    }

    private func configure(
        clipGroup: ClipGroup,
        clips: [VoidCatClipStep],
        commands slice: ArraySlice<DrawCommand>
    ) {
        while clipGroup.chain.count < clips.count {
            let host = CALayer()
            host.bounds = .zero
            host.position = .zero
            host.anchorPoint = .zero
            host.masksToBounds = false
            host.contentsScale = backingScale

            let mask = CAShapeLayer()
            mask.bounds = .zero
            mask.position = .zero
            mask.anchorPoint = .zero
            mask.fillColor = NSColor.black.cgColor
            mask.strokeColor = nil
            mask.contentsScale = backingScale
            host.mask = mask

            if let prev = clipGroup.chain.last {
                prev.host.addSublayer(host)
            }
            clipGroup.chain.append((host: host, mask: mask))
        }

        // Update outer-to-inner mask shapes.
        let outerBounds = CGRect(
            x: -500,
            y: -500,
            width: canvasSize.width + 1000,
            height: canvasSize.height + 1000
        )
        for (depth, step) in clips.enumerated() {
            let node = clipGroup.chain[depth]
            node.host.isHidden = false
            node.host.contentsScale = backingScale
            node.mask.contentsScale = backingScale
            if step.isInverse {
                // Combine canvas-covering outer rect with transformed hole path under even-odd rule.
                let hole = CGMutablePath()
                hole.addRect(outerBounds)
                hole.addPath(step.path, transform: step.transform)
                node.mask.setAffineTransform(.identity)
                node.mask.fillRule = .evenOdd
                node.mask.path = hole
            } else {
                node.mask.setAffineTransform(step.transform)
                node.mask.fillRule = .nonZero
                node.mask.path = step.path
            }
        }

        let innerHost = clipGroup.chain[clips.count - 1].host
        // Detach any extra deeper clip hosts if depth shrank.
        if clipGroup.chain.count > clips.count {
            for extra in clipGroup.chain[clips.count...] {
                extra.host.removeFromSuperlayer()
            }
            clipGroup.chain.removeSubrange(clips.count...)
        }

        var desiredChildren: [CALayer] = []
        desiredChildren.reserveCapacity(slice.count)
        for (offset, cmd) in slice.enumerated() {
            while clipGroup.shapes.count <= offset {
                clipGroup.shapes.append(makeShapeLayer())
            }
            let shape = clipGroup.shapes[offset]
            shape.isHidden = false
            shape.contentsScale = backingScale
            configure(shape: shape, with: cmd)
            desiredChildren.append(shape)
        }
        if slice.count < clipGroup.shapes.count {
            for idx in slice.count..<clipGroup.shapes.count {
                clipGroup.shapes[idx].isHidden = true
            }
        }
        if (innerHost.sublayers?.count ?? 0) != desiredChildren.count ||
            zip(innerHost.sublayers ?? [], desiredChildren).contains(where: { $0 !== $1 }) {
            innerHost.sublayers = desiredChildren
        }
    }

    private func configure(shape: CAShapeLayer, with cmd: DrawCommand) {
        shape.path = cmd.path
        shape.setAffineTransform(cmd.transform)
        shape.opacity = cmd.opacity
        let cgColor = resolveCGColor(cmd.color)

        if cmd.isStroke, let style = cmd.style {
            shape.fillColor = nil
            shape.strokeColor = cgColor
            shape.lineWidth = style.lineWidth
            shape.miterLimit = style.miterLimit
            switch style.lineCap {
            case .butt: shape.lineCap = .butt
            case .round: shape.lineCap = .round
            case .square: shape.lineCap = .square
            @unknown default: shape.lineCap = .butt
            }
            switch style.lineJoin {
            case .miter: shape.lineJoin = .miter
            case .round: shape.lineJoin = .round
            case .bevel: shape.lineJoin = .bevel
            @unknown default: shape.lineJoin = .miter
            }
            if style.dash.isEmpty {
                shape.lineDashPattern = nil
                shape.lineDashPhase = 0
            } else {
                shape.lineDashPattern = style.dash.map { NSNumber(value: Double($0)) }
                shape.lineDashPhase = style.dashPhase
            }
        } else {
            shape.fillColor = cgColor
            shape.strokeColor = nil
            shape.fillRule = .nonZero
        }
    }
}

/// Pure AppKit `NSView` rendering VoidCat at full 60fps via pooled native `CAShapeLayer` nodes.
/// Completely bypasses SwiftUI `TimelineView`, `AttributeGraph`, `Canvas`, and RenderBox `RBLayer`.
@MainActor
final class VoidCatVectorLayerView: NSView {
    let rig = VoidCatRigController()
    private let sceneBuilder = VoidCatLayerSceneBuilder()

    private let mirrorLayer = CALayer()
    private let bezelClipLayer = CALayer()
    private let drawLayer = CALayer()

    // Native item-count badge (never flipped by horizontal docking mirror!).
    private let badgeContainer = CALayer()
    private let badgeText = CATextLayer()
    private var lastBadgeCount: Int = -1
    private var lastBadgeStyle: VoidCatStyle = .classicBlack

    // Inputs synced from SwiftUI wrapper.
    var edgeSide: VoidEdgeSide = .right
    var itemCount: Int = 0
    var shelfOpen: Bool = false
    var dragTargeted: Bool = false
    var swallowPulse: Bool = false
    var swallowTrigger: Int = 0
    var clearTrigger: Int = 0
    var catStyle: VoidCatStyle = .classicBlack
    var carried: Bool = false

    private var powerCancellable: AnyCancellable?
    private var trackingAreaBox: NSTrackingArea?
    private var hoverInside = false

    // Adaptive display scheduler: `CADisplayLink` on macOS 14+, `Timer` fallback on macOS 13.
    private var displayLinkObject: AnyObject?
    private var fallbackTimer: Timer?
    private var activeTimerInterval: Double = 0
    private var currentCanvasSize: CGSize = CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
    private var lastBackingScale: CGFloat = 2.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
        powerCancellable = CatPowerState.shared.$isRenderPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                self?.syncScheduler(paused: paused)
            }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if #available(macOS 14.0, *), let link = displayLinkObject as? CADisplayLink {
            link.invalidate()
        }
        fallbackTimer?.invalidate()
    }

    /// Pass all clicks/drags through to SwiftUI's outer `mascotInteractiveZone` gesture & context menu.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastBackingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if window != nil {
            updateLayerGeometry(for: canvasSize)
            renderFrame(at: Date())
            syncScheduler(paused: CatPowerState.shared.isRenderPaused)
        } else {
            stopScheduler()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        lastBackingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeContainer.contentsScale = lastBackingScale
        badgeText.contentsScale = lastBackingScale
        CATransaction.commit()
        renderFrame(at: Date())
    }

    override func layout() {
        super.layout()
        updateLayerGeometry(for: canvasSize)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaBox {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaBox = area
    }

    override func mouseEntered(with event: NSEvent) {
        if !hoverInside {
            hoverInside = true
            rig.hovered = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverInside = false
        rig.hovered = false
    }

    private var canvasSize: CGSize {
        carried
            ? CGSize(width: VoidCatCarryLayout.canvasWidth, height: VoidCatCarryLayout.canvasHeight)
            : CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        mirrorLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        mirrorLayer.isGeometryFlipped = true
        mirrorLayer.masksToBounds = false
        mirrorLayer.shadowColor = NSColor.black.cgColor
        mirrorLayer.shadowOpacity = 0.18
        mirrorLayer.shadowRadius = 2.8
        mirrorLayer.shadowOffset = CGSize(width: 0, height: 1.5)

        bezelClipLayer.masksToBounds = true
        bezelClipLayer.anchorPoint = .zero
        drawLayer.masksToBounds = false
        drawLayer.anchorPoint = .zero

        bezelClipLayer.addSublayer(drawLayer)
        mirrorLayer.addSublayer(bezelClipLayer)
        root.addSublayer(mirrorLayer)

        // Native crisp rounded item-count badge (sits unflipped above the ears).
        badgeContainer.masksToBounds = false
        badgeContainer.borderWidth = 1.3
        badgeContainer.shadowColor = NSColor.black.cgColor
        badgeContainer.shadowOpacity = 0.25
        badgeContainer.shadowRadius = 3.0
        badgeContainer.shadowOffset = CGSize(width: 0, height: -1.0)
        badgeContainer.contentsScale = lastBackingScale
        badgeContainer.isHidden = true

        badgeText.alignmentMode = .center
        badgeText.contentsScale = lastBackingScale
        let baseFont = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        let roundedFont = baseFont.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11.5) } ?? baseFont
        badgeText.font = roundedFont
        badgeText.fontSize = 11.5
        badgeContainer.addSublayer(badgeText)
        root.addSublayer(badgeContainer)

        updateLayerGeometry(for: canvasSize)
    }

    private func updateLayerGeometry(for size: CGSize) {
        currentCanvasSize = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mirrorLayer.bounds = CGRect(origin: .zero, size: size)
        mirrorLayer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // 48pt bleed on open sides (left/top/bottom), hard bezel clip at x = size.width.
        bezelClipLayer.frame = CGRect(x: -48, y: -48, width: size.width + 48, height: size.height + 96)
        drawLayer.frame = CGRect(x: 48, y: 48, width: size.width, height: size.height)
        CATransaction.commit()
    }

    func syncInputsAndRender() {
        rig.shelfOpen = shelfOpen
        rig.dragTargeted = dragTargeted
        rig.swallowPulse = swallowPulse
        rig.edgeSide = edgeSide
        rig.itemCount = itemCount
        if currentCanvasSize != canvasSize {
            updateLayerGeometry(for: canvasSize)
        }
        renderFrame(at: Date())
    }

    func renderFrame(at date: Date) {
        rig.shelfOpen = shelfOpen
        rig.dragTargeted = dragTargeted
        rig.swallowPulse = swallowPulse
        rig.edgeSide = edgeSide
        rig.itemCount = itemCount

        var pose = rig.advance(to: date, swallowTrigger: swallowTrigger, clearTrigger: clearTrigger)
        pose.catStyle = catStyle

        let visualScaleX: CGFloat = {
            if carried && !CatPointerTracker.headless {
                let raw = pose.facingScaleX
                return abs(raw) < 0.04 ? (raw >= 0 ? 0.04 : -0.04) : CGFloat(raw)
            }
            return edgeSide == .left ? -1 : 1
        }()
        pose.flipGlyphsX = visualScaleX < 0

        let size = canvasSize
        if currentCanvasSize != size {
            updateLayerGeometry(for: size)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mirrorLayer.transform = CATransform3DMakeScale(visualScaleX, 1, 1)

        sceneBuilder.beginFrame(canvasSize: size, backingScale: lastBackingScale)
        var vc = VoidCatCanvasContext(caLayer: sceneBuilder)
        VoidCatArtist.draw(pose: pose, in: &vc, size: size)
        sceneBuilder.commit(into: drawLayer)

        updateBadge(pose: pose, size: size)
        CATransaction.commit()

        // Match adaptive FPS without publishing through SwiftUI.
        let desired = rig.latestDesiredInterval
        if abs(desired - activeTimerInterval) > 0.0005 && !CatPowerState.shared.isRenderPaused {
            syncScheduler(paused: false)
        }
    }

    private func updateBadge(pose: VoidCatPose, size: CGSize) {
        guard itemCount > 0 && !shelfOpen && !carried else {
            badgeContainer.isHidden = true
            return
        }
        let edgeAlpha = max(0, min(1, 1.0 - (pose.edgeHide - 0.15) / 0.35))
        let dizzyBadgeAlpha = max(0, min(1, 1.0 - pose.dizzy * 1.4))
        let alpha = Float(edgeAlpha * dizzyBadgeAlpha)
        if alpha <= 0.01 {
            badgeContainer.isHidden = true
            return
        }
        badgeContainer.isHidden = false
        badgeContainer.opacity = alpha

        if itemCount != lastBadgeCount || catStyle != lastBadgeStyle {
            lastBadgeCount = itemCount
            lastBadgeStyle = catStyle
            let isOrange = catStyle == .orangeTabby
            let text = "\(itemCount)"
            badgeText.string = text
            badgeText.foregroundColor = NSColor(isOrange ? OrangeTabby.cream : .white).cgColor
            badgeContainer.backgroundColor = NSColor(isOrange ? OrangeTabby.ink : Color.black.opacity(0.92)).cgColor
            badgeContainer.borderColor = NSColor(isOrange ? OrangeTabby.cream : Color.white.opacity(0.95)).cgColor

            let baseFont = NSFont.systemFont(ofSize: 11.5, weight: .bold)
            let font = baseFont.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11.5) } ?? baseFont
            let measured = (text as NSString).size(withAttributes: [.font: font])
            let w = max(20, ceil(measured.width) + 12)
            let h: CGFloat = 18
            badgeContainer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            badgeContainer.cornerRadius = h / 2
            badgeText.frame = CGRect(x: 0, y: (h - ceil(measured.height)) / 2 - 0.5, width: w, height: ceil(measured.height) + 1)
        }

        let pos = VoidCatArtist.headTopBadgePosition(pose: pose, size: size, edgeSide: edgeSide)
        // Root layer uses AppKit's default bottom-left origin.
        badgeContainer.position = CGPoint(x: pos.x, y: size.height - pos.y)
    }

    private func stopScheduler() {
        if #available(macOS 14.0, *), let link = displayLinkObject as? CADisplayLink {
            link.invalidate()
            displayLinkObject = nil
        }
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        activeTimerInterval = 0
    }

    private func syncScheduler(paused: Bool) {
        if paused || window == nil {
            stopScheduler()
            return
        }
        let interval = max(1.0 / 60.0, rig.latestDesiredInterval)
        let targetFPS = Float(max(6.0, min(60.0, (1.0 / interval).rounded())))
        activeTimerInterval = interval

        if #available(macOS 14.0, *) {
            let link: CADisplayLink
            if let existing = displayLinkObject as? CADisplayLink {
                link = existing
            } else {
                link = displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
                link.add(to: .main, forMode: .common)
                link.add(to: .main, forMode: .eventTracking)
                displayLinkObject = link
            }
            link.preferredFrameRateRange = CAFrameRateRange(minimum: targetFPS, maximum: targetFPS, preferred: targetFPS)
            link.isPaused = false
        } else {
            fallbackTimer?.invalidate()
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.renderFrame(at: Date())
                }
            }
            timer.tolerance = interval >= 0.08 ? 0.015 : 0.002
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
            fallbackTimer = timer
        }
    }

    @available(macOS 14.0, *)
    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        renderFrame(at: Date())
    }
}

/// SwiftUI bridge hosting the native `CAShapeLayer`-backed `VoidCatVectorLayerView`.
struct VoidCatVectorLayerRepresentable: NSViewRepresentable {
    let edgeSide: VoidEdgeSide
    let itemCount: Int
    let shelfOpen: Bool
    let dragTargeted: Bool
    let swallowPulse: Bool
    let swallowTrigger: Int
    let clearTrigger: Int
    let catStyle: VoidCatStyle
    let carried: Bool

    func makeNSView(context: Context) -> VoidCatVectorLayerView {
        let view = VoidCatVectorLayerView(
            frame: NSRect(
                x: 0,
                y: 0,
                width: carried ? VoidCatCarryLayout.canvasWidth : CatPointerTracker.slotWidth,
                height: carried ? VoidCatCarryLayout.canvasHeight : CatPointerTracker.slotHeight
            )
        )
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: VoidCatVectorLayerView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: VoidCatVectorLayerView) {
        view.edgeSide = edgeSide
        view.itemCount = itemCount
        view.shelfOpen = shelfOpen
        view.dragTargeted = dragTargeted
        view.swallowPulse = swallowPulse
        view.swallowTrigger = swallowTrigger
        view.clearTrigger = clearTrigger
        view.catStyle = catStyle
        view.carried = carried
        view.syncInputsAndRender()
    }
}
