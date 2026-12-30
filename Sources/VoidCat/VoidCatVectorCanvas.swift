import AppKit
import QuartzCore
import SwiftUI
import Combine
import VoidCatCore

/// Splits the vector scene into static/body vs animated tail layers so steady 60fps
/// tail sway updates only the 2 tail shape layers without touching the body tree.
enum VoidCatDrawLayer {
    case all
    case tailOnly
    case bodyOnly
}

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

    func withOpacity(_ factor: Double) -> VoidCatCanvasContext {
        var copy = self
        copy.opacity *= factor
        return copy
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

    mutating func clip(to path: CGPath, options: GraphicsContext.ClipOptions = []) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.clip(to: Path(path), options: options)
            backend = .swiftUI(ctx)
        case .caLayer(let builder):
            let id = builder.nextClipID()
            clips.append(
                VoidCatClipStep(
                    id: id,
                    path: path,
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

    func fill(_ path: CGPath, with shading: VoidCatShading) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.opacity = opacity
            ctx.fill(Path(path), with: .color(shading.swiftUIColor))
        case .caLayer(let builder):
            builder.recordFill(
                path: path,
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

    func stroke(_ path: CGPath, with shading: VoidCatShading, style: StrokeStyle) {
        switch backend {
        case .swiftUI(var ctx):
            ctx.opacity = opacity
            ctx.stroke(Path(path), with: .color(shading.swiftUIColor), style: style)
        case .caLayer(let builder):
            builder.recordStroke(
                path: path,
                color: shading.swiftUIColor,
                style: style,
                transform: transform,
                opacity: opacity,
                clips: clips
            )
        }
    }

    func recordShadowSilhouette(_ path: CGPath) {
        if case .caLayer(let builder) = backend {
            builder.recordShadowSilhouette(path: path, transform: transform)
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

    private final class ShapeState {
        var path: CGPath?
        var transform: CGAffineTransform = .identity
        var opacity: Float = 1.0
        var isStroke: Bool = false
        var swiftUIColor: Color?
        var color: CGColor?
        var lineWidth: CGFloat = 1.0
        var miterLimit: CGFloat = 10.0
        var lineCap: CGLineCap = .butt
        var lineJoin: CGLineJoin = .miter
        var dashPattern: [CGFloat]?
        var dashPhase: CGFloat = 0
        var initialized: Bool = false
    }

    private final class ShapeNode {
        let layer: CAShapeLayer
        let state = ShapeState()
        init(layer: CAShapeLayer) { self.layer = layer }
    }

    private final class ClipGroup {
        /// Outer-to-inner chain of clip container layers (each masked by a `CAShapeLayer`).
        var chain: [(host: CALayer, mask: CAShapeLayer, lastPath: CGPath?, lastTransform: CGAffineTransform, lastIsInverse: Bool, lastMaskIsEvenOdd: Bool, lastMaskXfIsIdentity: Bool)] = []
        var shapes: [ShapeNode] = []
        var lastInnerHost: CALayer?
        var lastChildCount: Int = -1
    }

    private struct LayoutEntry: Equatable {
        let isClipped: Bool
        let clipDepth: Int
        let shapeCount: Int
    }

    private var commands: [DrawCommand] = []
    private(set) var shadowPath = CGMutablePath()
    private var clipCounter: UInt64 = 0
    private var canvasSize: CGSize = .zero
    private var backingScale: CGFloat = 2.0

    private var rootShapePool: [ShapeNode] = []
    private var clipGroupPool: [ClipGroup] = []
    private var lastLayout: [LayoutEntry] = []
    private var lastTopLayerCount: Int = -1
    private var scratchRuns: [(clips: [VoidCatClipStep], start: Int, count: Int)] = []
    private var scratchLayout: [LayoutEntry] = []
    private var scratchTopLayers: [CALayer] = []

    /// Caches resolved `CGColor` values in the window's active `CGColorSpace` so QuartzCore's
    /// `CA_CGColorGetRGBComponents` skips ColorSync / ICC profile matching on every commit.
    private var colorCache: [Color: CGColor] = [:]
    private(set) var targetColorSpace: CGColorSpace = VoidCatLayerSceneBuilder.defaultColorSpace
    private var cachedBlack: CGColor = VoidCatLayerSceneBuilder.makeCGColor(.black, in: VoidCatLayerSceneBuilder.defaultColorSpace)
    private var cachedWhite: CGColor = VoidCatLayerSceneBuilder.makeCGColor(.white, in: VoidCatLayerSceneBuilder.defaultColorSpace)

    static let defaultColorSpace: CGColorSpace = NSScreen.main?.colorSpace?.cgColorSpace
        ?? CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()

    static func makeCGColor(_ color: Color, in space: CGColorSpace) -> CGColor {
        if color == .black {
            return CGColor(colorSpace: space, components: [0, 0, 0, 1]) ?? CGColor.black
        }
        if color == .white {
            return CGColor(colorSpace: space, components: [1, 1, 1, 1]) ?? CGColor.white
        }
        let targetNS = NSColorSpace(cgColorSpace: space) ?? .sRGB
        let ns = NSColor(color).usingColorSpace(targetNS)
            ?? NSColor(color).usingColorSpace(.sRGB)
            ?? NSColor(color).usingColorSpace(.deviceRGB)
            ?? NSColor(color)
        return CGColor(
            colorSpace: space,
            components: [ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent]
        ) ?? ns.cgColor
    }

    static func plainSRGB(_ color: Color, in space: CGColorSpace = defaultColorSpace) -> CGColor {
        makeCGColor(color, in: space)
    }

    func updateColorSpace(_ space: CGColorSpace) {
        guard space != targetColorSpace else { return }
        targetColorSpace = space
        colorCache.removeAll(keepingCapacity: true)
        cachedBlack = Self.makeCGColor(.black, in: space)
        cachedWhite = Self.makeCGColor(.white, in: space)
        for node in rootShapePool {
            node.state.initialized = false
        }
        for group in clipGroupPool {
            for node in group.shapes {
                node.state.initialized = false
            }
        }
    }

    func beginFrame(canvasSize: CGSize, backingScale: CGFloat) {
        self.canvasSize = canvasSize
        self.backingScale = backingScale
        commands.removeAll(keepingCapacity: true)
        shadowPath = CGMutablePath()
        clipCounter = 0
    }

    func recordShadowSilhouette(path: CGPath, transform: CGAffineTransform) {
        if transform.isIdentity {
            shadowPath.addPath(path)
        } else {
            shadowPath.addPath(path, transform: transform)
        }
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
        scratchRuns.removeAll(keepingCapacity: true)
        var i = 0
        while i < commands.count {
            let start = i
            let refClips = commands[i].clips
            i += 1
            while i < commands.count && sameClipStack(commands[i].clips, refClips) {
                i += 1
            }
            scratchRuns.append((clips: refClips, start: start, count: i - start))
        }

        scratchLayout.removeAll(keepingCapacity: true)
        scratchTopLayers.removeAll(keepingCapacity: true)

        var rootShapeIndex = 0
        var clipGroupIndex = 0

        for run in scratchRuns {
            if run.clips.isEmpty {
                for j in run.start..<(run.start + run.count) {
                    let node = acquireRootShape(at: rootShapeIndex)
                    rootShapeIndex += 1
                    configure(node: node, with: commands[j])
                    scratchTopLayers.append(node.layer)
                }
                scratchLayout.append(LayoutEntry(isClipped: false, clipDepth: 0, shapeCount: run.count))
            } else {
                let group = acquireClipGroup(at: clipGroupIndex)
                clipGroupIndex += 1
                configure(clipGroup: group, clips: run.clips, commands: commands[run.start..<(run.start + run.count)])
                scratchTopLayers.append(group.chain[0].host)
                scratchLayout.append(LayoutEntry(isClipped: true, clipDepth: run.clips.count, shapeCount: run.count))
            }
        }

        // Only replace `sublayers` when the topology actually changed; during steady animation
        // every layer stays mounted and updates in place.
        if scratchLayout != lastLayout || lastTopLayerCount != scratchTopLayers.count {
            drawLayer.sublayers = scratchTopLayers
            lastLayout = scratchLayout
            lastTopLayerCount = scratchTopLayers.count
        }

        // Hide unused pooled nodes (only touch setter when state changes).
        if rootShapeIndex < rootShapePool.count {
            for idx in rootShapeIndex..<rootShapePool.count where !rootShapePool[idx].layer.isHidden {
                rootShapePool[idx].layer.isHidden = true
            }
        }
        if clipGroupIndex < clipGroupPool.count {
            for idx in clipGroupIndex..<clipGroupPool.count {
                if let host = clipGroupPool[idx].chain.first?.host, !host.isHidden {
                    host.isHidden = true
                }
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
        if color == .black { return cachedBlack }
        if color == .white { return cachedWhite }
        if let cached = colorCache[color] {
            return cached
        }
        let cg = Self.makeCGColor(color, in: targetColorSpace)
        if colorCache.count >= 512 {
            colorCache.removeAll(keepingCapacity: true)
        }
        colorCache[color] = cg
        return cg
    }

    private func makeShapeNode() -> ShapeNode {
        let layer = CAShapeLayer()
        layer.bounds = .zero
        layer.position = .zero
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        layer.contentsScale = backingScale
        layer.fillColor = nil
        layer.strokeColor = nil
        return ShapeNode(layer: layer)
    }

    private func acquireRootShape(at index: Int) -> ShapeNode {
        while rootShapePool.count <= index {
            rootShapePool.append(makeShapeNode())
        }
        let node = rootShapePool[index]
        if node.layer.isHidden { node.layer.isHidden = false }
        if node.layer.contentsScale != backingScale { node.layer.contentsScale = backingScale }
        return node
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
            mask.fillColor = Self.plainSRGB(.black)
            mask.strokeColor = nil
            mask.contentsScale = backingScale
            host.mask = mask

            if let prev = clipGroup.chain.last {
                prev.host.addSublayer(host)
            }
            clipGroup.chain.append((host: host, mask: mask, lastPath: nil, lastTransform: .identity, lastIsInverse: false, lastMaskIsEvenOdd: false, lastMaskXfIsIdentity: true))
        }

        // Update outer-to-inner mask shapes only when changed.
        let outerBounds = CGRect(
            x: -500,
            y: -500,
            width: canvasSize.width + 1000,
            height: canvasSize.height + 1000
        )
        for (depth, step) in clips.enumerated() {
            var node = clipGroup.chain[depth]
            if node.host.isHidden { node.host.isHidden = false }
            if node.host.contentsScale != backingScale { node.host.contentsScale = backingScale }
            if node.mask.contentsScale != backingScale { node.mask.contentsScale = backingScale }
            let pathChanged = node.lastPath.map { $0 != step.path } ?? true
            let xfChanged = node.lastTransform != step.transform
            let modeChanged = node.lastIsInverse != step.isInverse
            if pathChanged || xfChanged || modeChanged {
                if step.isInverse {
                    // Combine canvas-covering outer rect with transformed hole path under even-odd rule.
                    let hole = CGMutablePath()
                    hole.addRect(outerBounds)
                    hole.addPath(step.path, transform: step.transform)
                    if modeChanged || !node.lastMaskXfIsIdentity {
                        node.mask.setAffineTransform(.identity)
                        node.lastMaskXfIsIdentity = true
                    }
                    if !node.lastMaskIsEvenOdd {
                        node.mask.fillRule = .evenOdd
                        node.lastMaskIsEvenOdd = true
                    }
                    node.mask.path = hole
                } else {
                    if xfChanged || modeChanged || node.lastMaskXfIsIdentity {
                        node.mask.setAffineTransform(step.transform)
                        node.lastMaskXfIsIdentity = false
                    }
                    if node.lastMaskIsEvenOdd {
                        node.mask.fillRule = .nonZero
                        node.lastMaskIsEvenOdd = false
                    }
                    if pathChanged || modeChanged { node.mask.path = step.path }
                }
                node.lastPath = step.path
                node.lastTransform = step.transform
                node.lastIsInverse = step.isInverse
                clipGroup.chain[depth] = node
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

        for (offset, cmd) in slice.enumerated() {
            while clipGroup.shapes.count <= offset {
                clipGroup.shapes.append(makeShapeNode())
            }
            let node = clipGroup.shapes[offset]
            if node.layer.isHidden { node.layer.isHidden = false }
            if node.layer.contentsScale != backingScale { node.layer.contentsScale = backingScale }
            configure(node: node, with: cmd)
        }
        if slice.count < clipGroup.shapes.count {
            for idx in slice.count..<clipGroup.shapes.count where !clipGroup.shapes[idx].layer.isHidden {
                clipGroup.shapes[idx].layer.isHidden = true
            }
        }
        if clipGroup.lastInnerHost !== innerHost || clipGroup.lastChildCount != slice.count {
            var desiredChildren: [CALayer] = []
            desiredChildren.reserveCapacity(slice.count)
            for idx in 0..<slice.count {
                desiredChildren.append(clipGroup.shapes[idx].layer)
            }
            innerHost.sublayers = desiredChildren
            clipGroup.lastInnerHost = innerHost
            clipGroup.lastChildCount = slice.count
        }
    }

    private static func colorsEqual(_ a: CGColor?, _ b: CGColor?) -> Bool {
        if a === b { return true }
        guard let a, let b else { return false }
        return a == b
    }

    private func configure(node: ShapeNode, with cmd: DrawCommand) {
        let shape = node.layer
        let st = node.state
        let first = !st.initialized

        if first || st.path == nil || (st.path! !== cmd.path && st.path! != cmd.path) {
            shape.path = cmd.path
            st.path = cmd.path
        }
        if first || st.transform != cmd.transform {
            shape.setAffineTransform(cmd.transform)
            st.transform = cmd.transform
        }
        if first || abs(st.opacity - cmd.opacity) > 0.001 {
            shape.opacity = cmd.opacity
            st.opacity = cmd.opacity
        }

        let colorChanged = first || st.swiftUIColor != cmd.color
        let cgColor: CGColor? = colorChanged ? resolveCGColor(cmd.color) : st.color
        if cmd.isStroke, let style = cmd.style {
            if first || !st.isStroke {
                shape.fillColor = nil
                st.isStroke = true
                // Ensure strokeColor gets assigned when switching from fill to stroke.
                let resolved = cgColor ?? resolveCGColor(cmd.color)
                shape.strokeColor = resolved
                st.color = resolved
                st.swiftUIColor = cmd.color
            } else if colorChanged, let resolved = cgColor {
                if !Self.colorsEqual(st.color, resolved) {
                    shape.strokeColor = resolved
                }
                st.color = resolved
                st.swiftUIColor = cmd.color
            }
            if first || st.lineWidth != style.lineWidth {
                shape.lineWidth = style.lineWidth
                st.lineWidth = style.lineWidth
            }
            if first || st.miterLimit != style.miterLimit {
                shape.miterLimit = style.miterLimit
                st.miterLimit = style.miterLimit
            }
            if first || st.lineCap != style.lineCap {
                switch style.lineCap {
                case .butt: shape.lineCap = .butt
                case .round: shape.lineCap = .round
                case .square: shape.lineCap = .square
                @unknown default: shape.lineCap = .butt
                }
                st.lineCap = style.lineCap
            }
            if first || st.lineJoin != style.lineJoin {
                switch style.lineJoin {
                case .miter: shape.lineJoin = .miter
                case .round: shape.lineJoin = .round
                case .bevel: shape.lineJoin = .bevel
                @unknown default: shape.lineJoin = .miter
                }
                st.lineJoin = style.lineJoin
            }
            if style.dash.isEmpty {
                if st.dashPattern != nil {
                    shape.lineDashPattern = nil
                    st.dashPattern = nil
                }
                if st.dashPhase != 0 {
                    shape.lineDashPhase = 0
                    st.dashPhase = 0
                }
            } else {
                if st.dashPattern != style.dash {
                    shape.lineDashPattern = style.dash.map { NSNumber(value: Double($0)) }
                    st.dashPattern = style.dash
                }
                if st.dashPhase != style.dashPhase {
                    shape.lineDashPhase = style.dashPhase
                    st.dashPhase = style.dashPhase
                }
            }
        } else {
            if first || st.isStroke {
                shape.strokeColor = nil
                shape.fillRule = .nonZero
                st.isStroke = false
                let resolved = cgColor ?? resolveCGColor(cmd.color)
                shape.fillColor = resolved
                st.color = resolved
                st.swiftUIColor = cmd.color
            } else if colorChanged, let resolved = cgColor {
                if !Self.colorsEqual(st.color, resolved) {
                    shape.fillColor = resolved
                }
                st.color = resolved
                st.swiftUIColor = cmd.color
            }
        }
        st.initialized = true
    }
}

/// Pure AppKit `NSView` rendering VoidCat at full 60fps via pooled native `CAShapeLayer` nodes.
/// Completely bypasses SwiftUI `TimelineView`, `AttributeGraph`, `Canvas`, and RenderBox `RBLayer`.
@MainActor
final class VoidCatVectorLayerView: NSView {
    private final class TailNodeSet {
        let root = CALayer()
        let outline = CAShapeLayer()
        let fill = CAShapeLayer()
        let clipHost = CALayer()
        let clipMask = CAShapeLayer()
        let stripes = CAShapeLayer()
        let tip = CAShapeLayer()
        private var configuredStyle: VoidCatStyle?
        private var configuredScale: CGFloat = 0
        private var configuredColorSpace: CGColorSpace?
        private var lastRootTransform: CGAffineTransform?

        init() {
            root.anchorPoint = .zero
            root.bounds = .zero
            root.position = .zero
            root.masksToBounds = false

            for s in [outline, fill, stripes, tip] {
                s.anchorPoint = .zero
                s.bounds = .zero
                s.position = .zero
                s.fillColor = nil
                s.lineJoin = .round
            }
            outline.lineCap = .round
            fill.lineCap = .round
            stripes.lineCap = .butt
            tip.lineCap = .round

            clipHost.anchorPoint = .zero
            clipHost.bounds = .zero
            clipHost.position = .zero
            clipHost.masksToBounds = false
            clipMask.anchorPoint = .zero
            clipMask.bounds = .zero
            clipMask.position = .zero
            clipMask.fillColor = VoidCatLayerSceneBuilder.plainSRGB(.black)
            clipMask.strokeColor = nil
            clipMask.fillRule = .nonZero
            clipHost.mask = clipMask
            clipHost.addSublayer(stripes)
            clipHost.addSublayer(tip)

            root.addSublayer(outline)
            root.addSublayer(fill)
            root.addSublayer(clipHost)
        }

        func updateTransformOnly(baseTransform: CGAffineTransform, bodyOffset: CGPoint, pivot: CGPoint, swayAngle: CGFloat) {
            var rootXf = baseTransform.translatedBy(x: bodyOffset.x, y: bodyOffset.y)
            if abs(swayAngle) > 0.0001 {
                rootXf = rootXf
                    .translatedBy(x: pivot.x, y: pivot.y)
                    .rotated(by: swayAngle)
                    .translatedBy(x: -pivot.x, y: -pivot.y)
            }
            if lastRootTransform != rootXf {
                root.setAffineTransform(rootXf)
                lastRootTransform = rootXf
            }
        }

        func updateGeometry(geom: VoidCatTailGeometry, style: VoidCatStyle, backingScale: CGFloat, colorSpace: CGColorSpace) {
            let orange = style == .orangeTabby
            if configuredStyle != style || configuredScale != backingScale || configuredColorSpace != colorSpace {
                configuredStyle = style
                configuredScale = backingScale
                configuredColorSpace = colorSpace
                for l in [outline, fill, clipMask, stripes, tip] {
                    l.contentsScale = backingScale
                }
                clipHost.contentsScale = backingScale
                clipMask.fillColor = VoidCatLayerSceneBuilder.plainSRGB(.black, in: colorSpace)
                let tailWidth: CGFloat = 13.5
                if orange {
                    outline.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(OrangeTabby.ink, in: colorSpace)
                    outline.lineWidth = tailWidth + 3.6
                    fill.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(OrangeTabby.fur, in: colorSpace)
                    fill.lineWidth = tailWidth
                    stripes.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(OrangeTabby.stripe, in: colorSpace)
                    stripes.lineWidth = 3.4
                    tip.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(OrangeTabby.cream, in: colorSpace)
                    tip.lineWidth = tailWidth
                    clipHost.isHidden = false
                } else {
                    outline.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(VoidCatFullBodyArtist.blackOutlineStrokeColor, in: colorSpace)
                    outline.lineWidth = tailWidth + VoidCatFullBodyArtist.blackOutlineWidth * 2.0
                    fill.strokeColor = VoidCatLayerSceneBuilder.plainSRGB(.black, in: colorSpace)
                    fill.lineWidth = tailWidth
                    clipHost.isHidden = true
                }
            }

            let path = CGMutablePath()
            path.move(to: geom.root)
            path.addCurve(to: geom.tip, control1: geom.c1, control2: geom.c2)
            outline.path = path
            fill.path = path

            guard orange else { return }

            let tailWidth: CGFloat = 13.5
            clipMask.path = path.copy(strokingWithWidth: tailWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)

            let stripePath = CGMutablePath()
            for t in [CGFloat(0.28), CGFloat(0.46), CGFloat(0.64)] {
                let pt = VoidCatFullBodyArtist.cubicPoint(geom.root, geom.c1, geom.c2, geom.tip, t)
                let ahead = VoidCatFullBodyArtist.cubicPoint(geom.root, geom.c1, geom.c2, geom.tip, min(1, t + 0.02))
                let behind = VoidCatFullBodyArtist.cubicPoint(geom.root, geom.c1, geom.c2, geom.tip, max(0, t - 0.02))
                var tx = ahead.x - behind.x
                var ty = ahead.y - behind.y
                let len = max(0.001, hypot(tx, ty))
                tx /= len
                ty /= len
                let nx = -ty
                let ny = tx
                let reach = tailWidth * 0.72
                stripePath.move(to: CGPoint(x: pt.x + nx * reach, y: pt.y + ny * reach))
                stripePath.addLine(to: CGPoint(x: pt.x - nx * reach, y: pt.y - ny * reach))
            }
            stripes.path = stripePath

            let tipStart: CGFloat = 0.82
            let tipRoot = VoidCatFullBodyArtist.cubicPoint(geom.root, geom.c1, geom.c2, geom.tip, tipStart)
            let tipC1 = VoidCatFullBodyArtist.cubicPoint(geom.root, geom.c1, geom.c2, geom.tip, tipStart + 0.06)
            let tipPath = CGMutablePath()
            tipPath.move(to: tipRoot)
            tipPath.addCurve(to: geom.tip, control1: tipC1, control2: geom.tip)
            tip.path = tipPath
        }
    }

    private final class SleepGlyphSet {
        let root = CALayer()
        private let items: [(group: CALayer, outer: CAShapeLayer, inner: CAShapeLayer)]
        private var configuredStyle: VoidCatStyle?
        private var configuredScale: CGFloat = 0
        private var configuredColorSpace: CGColorSpace?
        private static let unitZPath: CGPath = {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -1, y: -1.08))
            p.addLine(to: CGPoint(x: 1, y: -1.08))
            p.addLine(to: CGPoint(x: -1, y: 1.08))
            p.addLine(to: CGPoint(x: 1, y: 1.08))
            return p
        }()

        init() {
            root.anchorPoint = .zero
            root.bounds = .zero
            root.position = .zero
            root.masksToBounds = false
            root.isHidden = true

            var built: [(group: CALayer, outer: CAShapeLayer, inner: CAShapeLayer)] = []
            for _ in 0..<3 {
                let g = CALayer()
                g.anchorPoint = .zero
                g.bounds = .zero
                g.position = .zero
                g.masksToBounds = false

                let outer = CAShapeLayer()
                let inner = CAShapeLayer()
                for s in [outer, inner] {
                    s.anchorPoint = .zero
                    s.bounds = .zero
                    s.position = .zero
                    s.fillColor = nil
                    s.lineCap = .round
                    s.lineJoin = .round
                    s.path = Self.unitZPath
                }
                // Constant unit-space widths & fixed child opacities: animating `group.opacity`
                // keeps all 6 CAShapeLayers 100% clean (zero `_copyRenderLayer` during sleep!).
                outer.lineWidth = 0.86
                outer.opacity = 0.92
                inner.lineWidth = 0.40
                inner.opacity = 0.98
                g.addSublayer(outer)
                g.addSublayer(inner)
                root.addSublayer(g)
                built.append((g, outer, inner))
            }
            self.items = built
        }

        func update(pose: VoidCatPose, origin: CGPoint, backingScale: CGFloat, colorSpace: CGColorSpace) {
            let sleep = CGFloat(min(max(pose.sleep, 0), 1))
            guard sleep > 0.15 else {
                if !root.isHidden { root.isHidden = true }
                return
            }
            if root.isHidden { root.isHidden = false }

            if configuredStyle != pose.catStyle || configuredScale != backingScale || configuredColorSpace != colorSpace {
                configuredStyle = pose.catStyle
                configuredScale = backingScale
                configuredColorSpace = colorSpace
                let orange = pose.catStyle == .orangeTabby
                let outerColor = orange
                    ? OrangeTabby.ink
                    : Color(red: 0.40, green: 0.22, blue: 0.86)
                let innerColor = orange
                    ? OrangeTabby.cream
                    : Color(red: 0.95, green: 0.92, blue: 1.00)
                let outerCG = VoidCatLayerSceneBuilder.plainSRGB(outerColor, in: colorSpace)
                let innerCG = VoidCatLayerSceneBuilder.plainSRGB(innerColor, in: colorSpace)
                for item in items {
                    item.outer.strokeColor = outerCG
                    item.inner.strokeColor = innerCG
                    item.outer.contentsScale = backingScale
                    item.inner.contentsScale = backingScale
                }
            }

            let t = max(0, min(1, (sleep - 0.15) / 0.40))
            let baseAlpha = Double(t * t * (3 - 2 * t))
            let cycleBase = pose.strainPhase * 0.36
            let flipSign: CGFloat = pose.flipGlyphsX ? -1 : 1

            for i in 0..<3 {
                let item = items[i]
                let p = CGFloat((cycleBase + Double(i) / 3.0).truncatingRemainder(dividingBy: 1.0))
                let fade = Double(sin(p * .pi)) * baseAlpha
                guard fade > 0.03 else {
                    if !item.group.isHidden { item.group.isHidden = true }
                    continue
                }
                if item.group.isHidden { item.group.isHidden = false }

                let driftX = -p * 26.0 + sin(p * .pi * 2.0 + CGFloat(i) * 1.4) * 3.8
                let driftY = -p * 38.0
                let halfW = 3.0 + (5.6 - 3.0) * p
                let tiltRad = CGFloat(sin(Double(p) * .pi * 2.0 + Double(i)) * 9.0 - 7.0) * .pi / 180.0

                item.group.position = CGPoint(x: origin.x + driftX, y: origin.y + driftY)
                let xf = CGAffineTransform(scaleX: flipSign * halfW, y: halfW).rotated(by: tiltRad)
                item.group.setAffineTransform(xf)
                item.group.opacity = Float(fade)
            }
        }
    }

    let rig = VoidCatRigController()
    private let bodyBuilder = VoidCatLayerSceneBuilder()

    private let mirrorLayer = CALayer()
    private let bezelClipLayer = CALayer()
    private let drawLayer = CALayer()
    private let bodyShadowLayer = CALayer()
    private let tailNodes = TailNodeSet()
    private let bodyLayer = CALayer()
    private let sleepGlyphs = SleepGlyphSet()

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

    // Fixed 60fps display scheduler (paused completely during sleep/lock/hidden via `CatPowerState`):
    // `CADisplayLink` on macOS 14+, `Timer` fallback on macOS 13.
    private var displayLinkObject: AnyObject?
    private var fallbackTimer: Timer?
    private var currentCanvasSize: CGSize = CGSize(width: CatPointerTracker.slotWidth, height: CatPointerTracker.slotHeight)
    private struct RenderPoseKey: Equatable {
        let sizeW: Int
        let sizeH: Int
        let edgeSide: VoidEdgeSide
        let itemCount: Int
        let shelfOpen: Bool
        let carried: Bool
        let catStyle: VoidCatStyle
        let visualScaleX: Int
        let emerge: Int
        let pawReach: Int
        let effort: Int
        let pawAimY: Int
        let pawSwat: Int
        let pawSwatArc: Int
        let pawWristCurl: Int
        let swatVFX: Int
        let stalkWiggle: Int
        let pawOpen: Int
        let playfulness: Int
        let strainPhase: Int
        let burpProgress: Int
        let gulpProgress: Int
        let squashX: Int
        let squashY: Int
        let belly: Int
        let headTilt: Int
        let headShiftX: Int
        let headShiftY: Int
        let eyeWide: Int
        let blink: Int
        let purr: Int
        let earPerk: Int
        let earTwitch: Int
        let mouthOpen: Int
        let dragTilt: Int
        let carry: Int
        let carrySwing: Int
        let spineSwing: Int
        let hipSwing: Int
        let frontPawSwing: Int
        let hindLegSwing: Int
        let scruffStretch: Int
        let carryAnchorX: Int
        let carryAnchorY: Int
        let freeFall: Int
        let edgeHide: Int
        let dizzy: Int
        let drowsy: Int
        let sleep: Int
        let emptyDodge: Int
        let pupilX: Int
        let pupilY: Int
        let vortexAngle: Int
        let suctionPhase: Int
        let puffPhase: Int

        init(pose: VoidCatPose, size: CGSize, edgeSide: VoidEdgeSide, itemCount: Int, shelfOpen: Bool, carried: Bool, visualScaleX: CGFloat) {
            func q(_ v: Double, _ step: Double) -> Int { Int((v * step).rounded()) }
            self.sizeW = q(Double(size.width), 2)
            self.sizeH = q(Double(size.height), 2)
            self.edgeSide = edgeSide
            self.itemCount = itemCount
            self.shelfOpen = shelfOpen
            self.carried = carried
            self.catStyle = pose.catStyle
            self.visualScaleX = q(Double(visualScaleX), 500)
            self.emerge = q(pose.emerge, 400)
            self.pawReach = q(pose.pawReach, 400)
            self.effort = q(pose.effort, 300)
            self.pawAimY = q(pose.pawAimY, 300)
            self.pawSwat = q(pose.pawSwat, 300)
            self.pawSwatArc = q(pose.pawSwatArc, 300)
            self.pawWristCurl = q(pose.pawWristCurl, 300)
            self.swatVFX = q(pose.swatVFX, 200)
            self.stalkWiggle = q(pose.stalkWiggle, 200)
            self.pawOpen = q(pose.pawOpen, 200)
            self.playfulness = q(pose.playfulness, 200)
            // Exclude tail-only `tailHunting` so distant-cursor tail wagging never invalidates the 20+ body layers.
            let phaseActive = pose.dizzy > 0.06
                || pose.effort > 0.35
                || pose.playfulness > 0.02
                || pose.stalkWiggle > 0.01
                || pose.freeFall > 0.01
            self.strainPhase = phaseActive ? q(pose.strainPhase, 60) : 0
            self.burpProgress = q(pose.burpProgress, 120)
            self.gulpProgress = q(pose.gulpProgress, 120)
            self.squashX = q(pose.squashX, 400)
            self.squashY = q(pose.squashY, 400)
            self.belly = q(pose.belly, 300)
            self.headTilt = q(pose.headTilt, 20)
            self.headShiftX = q(pose.headShiftX, 10)
            self.headShiftY = q(pose.headShiftY, 10)
            self.eyeWide = q(pose.eyeWide, 300)
            self.blink = pose.sleep > 0.35 ? 0 : q(pose.blink, 200)
            self.purr = q(pose.purr, 200)
            self.earPerk = q(pose.earPerk, 200)
            self.earTwitch = q(pose.earTwitch, 200)
            self.mouthOpen = q(pose.mouthOpen, 300)
            self.dragTilt = q(pose.dragTilt, 20)
            self.carry = q(pose.carry, 400)
            self.carrySwing = q(pose.carrySwing, 200)
            self.spineSwing = q(pose.spineSwing, 200)
            self.hipSwing = q(pose.hipSwing, 200)
            self.frontPawSwing = q(pose.frontPawSwing, 200)
            self.hindLegSwing = q(pose.hindLegSwing, 200)
            self.scruffStretch = q(pose.scruffStretch, 300)
            self.carryAnchorX = carried ? q(pose.carryAnchorX, 2) : 0
            self.carryAnchorY = carried ? q(pose.carryAnchorY, 2) : 0
            self.freeFall = q(pose.freeFall, 200)
            self.edgeHide = q(pose.edgeHide, 300)
            self.dizzy = q(pose.dizzy, 200)
            self.drowsy = q(pose.drowsy, 200)
            self.sleep = q(pose.sleep, 200)
            self.emptyDodge = q(pose.emptyDodge, 300)
            self.pupilX = q(pose.pupilX, 200)
            self.pupilY = q(pose.pupilY, 200)
            let mouthActive = pose.mouthOpen > 0.35
            self.vortexAngle = mouthActive ? q(pose.vortexAngle, 1) : 0
            self.suctionPhase = mouthActive ? q(pose.suctionPhase, 60) : 0
            self.puffPhase = pose.burpProgress > 0.02 ? q(pose.puffPhase, 60) : 0
        }
    }

    private struct TailShapeKey: Equatable {
        let sizeW: Int
        let sizeH: Int
        let catStyle: VoidCatStyle
        let emerge: Int
        let belly: Int
        let dragTilt: Int
        let squashX: Int
        let squashY: Int
        let edgeHide: Int
        let emptyDodge: Int
        let headShiftX: Int
        let headShiftY: Int
        let carry: Int
        let carryAnchorX: Int
        let carryAnchorY: Int
        let carrySwing: Int
        let spineSwing: Int
        let hipSwing: Int
        let tailSwing: Int
        let freeFall: Int
        let tailHunting: Int
        let tailSway: Int
        let strainPhase: Int

        init(pose: VoidCatPose, size: CGSize, carried: Bool, useTransformSway: Bool) {
            func q(_ v: Double, _ step: Double) -> Int { Int((v * step).rounded()) }
            self.sizeW = q(Double(size.width), 2)
            self.sizeH = q(Double(size.height), 2)
            self.catStyle = pose.catStyle
            self.emerge = q(pose.emerge, 400)
            self.belly = q(pose.belly, 300)
            self.dragTilt = q(pose.dragTilt, 20)
            self.squashX = q(pose.squashX, 400)
            self.squashY = q(pose.squashY, 400)
            self.edgeHide = q(pose.edgeHide, 300)
            self.emptyDodge = q(pose.emptyDodge, 300)
            self.headShiftX = q(pose.headShiftX, 10)
            self.headShiftY = q(pose.headShiftY, 10)
            self.carry = q(pose.carry, 400)
            self.carryAnchorX = carried ? q(pose.carryAnchorX, 2) : 0
            self.carryAnchorY = carried ? q(pose.carryAnchorY, 2) : 0
            self.carrySwing = q(pose.carrySwing, 200)
            self.spineSwing = q(pose.spineSwing, 200)
            self.hipSwing = q(pose.hipSwing, 200)
            self.tailSwing = useTransformSway ? 0 : q(pose.tailSwing, 200)
            self.freeFall = q(pose.freeFall, 200)
            // When docked, steady 60fps sway/hunt wag is driven purely via GPU `CALayer.transform`
            // so zero CAShapeLayers rebuild or serialize paths on steady 60fps frames!
            self.tailHunting = useTransformSway ? 0 : q(pose.tailHunting, 200)
            self.tailSway = useTransformSway ? 0 : q(pose.tailSway, 12)
            self.strainPhase = (!useTransformSway && pose.tailHunting > 0.02) ? q(pose.strainPhase, 60) : 0
        }
    }

    private var lastRenderKey: RenderPoseKey?
    private var lastTailKey: TailShapeKey?
    private var lastTailGeom: VoidCatTailGeometry?
    private var lastTailSwayAngle: CGFloat = .nan
    private var lastSleepOrigin: CGPoint = .zero
    private var lastSleepPhase: Double = -1
    private var lastSleepLevel: Double = -1
    private var lastBreathY: CGFloat = 1.0
    private var lastMirrorScaleX: CGFloat = 1.0
    private var lastBadgeAlpha: Float = -1
    private var lastBadgePos: CGPoint = .zero
    private var lastBackingScale: CGFloat = 2.0
    private var activeColorSpace: CGColorSpace = VoidCatLayerSceneBuilder.defaultColorSpace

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

    private func syncDisplayColorSpace() {
        let space = window?.colorSpace?.cgColorSpace
            ?? window?.screen?.colorSpace?.cgColorSpace
            ?? NSScreen.main?.colorSpace?.cgColorSpace
            ?? VoidCatLayerSceneBuilder.defaultColorSpace
        guard space != activeColorSpace else { return }
        activeColorSpace = space
        bodyBuilder.updateColorSpace(space)
        let blackCG = VoidCatLayerSceneBuilder.plainSRGB(.black, in: space)
        bodyShadowLayer.shadowColor = blackCG
        badgeContainer.shadowColor = blackCG
        lastRenderKey = nil
        lastTailKey = nil
        lastTailGeom = nil
        lastTailSwayAngle = .nan
        lastBadgeCount = -1
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastBackingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if window != nil {
            syncDisplayColorSpace()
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
        syncDisplayColorSpace()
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

        bezelClipLayer.masksToBounds = true
        bezelClipLayer.anchorPoint = .zero
        drawLayer.masksToBounds = false
        drawLayer.anchorPoint = CGPoint(x: 0.5, y: 0.56)

        // Explicit `shadowPath` layer behind tail & body eliminates per-frame offscreen alpha blur on `mirrorLayer`.
        bodyShadowLayer.anchorPoint = .zero
        bodyShadowLayer.bounds = .zero
        bodyShadowLayer.position = .zero
        bodyShadowLayer.masksToBounds = false
        bodyShadowLayer.shadowColor = VoidCatLayerSceneBuilder.plainSRGB(.black)
        bodyShadowLayer.shadowOpacity = 0.18
        bodyShadowLayer.shadowRadius = 2.8
        bodyShadowLayer.shadowOffset = CGSize(width: 0, height: 1.5)

        bodyLayer.masksToBounds = false
        bodyLayer.anchorPoint = .zero

        drawLayer.addSublayer(bodyShadowLayer)
        drawLayer.addSublayer(tailNodes.root)
        drawLayer.addSublayer(bodyLayer)
        drawLayer.addSublayer(sleepGlyphs.root)
        bezelClipLayer.addSublayer(drawLayer)
        mirrorLayer.addSublayer(bezelClipLayer)
        root.addSublayer(mirrorLayer)

        // Native crisp rounded item-count badge (sits unflipped above the ears).
        badgeContainer.masksToBounds = false
        badgeContainer.borderWidth = 1.3
        badgeContainer.shadowColor = VoidCatLayerSceneBuilder.plainSRGB(.black)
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
        drawLayer.bounds = CGRect(origin: .zero, size: size)
        drawLayer.position = CGPoint(x: 48 + size.width * 0.5, y: 48 + size.height * 0.56)
        bodyLayer.frame = CGRect(origin: .zero, size: size)
        lastRenderKey = nil
        lastTailKey = nil
        lastTailGeom = nil
        lastTailSwayAngle = .nan
        lastSleepPhase = -1
        lastSleepLevel = -1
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
        let sizeChanged = currentCanvasSize != size
        if sizeChanged {
            updateLayerGeometry(for: size)
        }

        // Split gentle breathing out onto `drawLayer.transform` for docked mode so steady 60fps
        // breathing stays silky without rebuilding/serializing 25+ CAShapeLayer paths every frame.
        let useLayerBreath = !carried && size.width <= 300
        let breathY: CGFloat = useLayerBreath ? CGFloat(1.0 + 0.011 * pose.breath) : 1.0
        if useLayerBreath {
            pose.breath = 0
        }

        let useTransformTailSway = !carried && size.width <= 300 && pose.carry < 0.01
        let tailSwayAngle: CGFloat = {
            guard useTransformTailSway else { return 0 }
            let huntWag = CGFloat(pose.tailHunting) * sin(CGFloat(pose.strainPhase) * 14.0) * 7.5
            return CGFloat(pose.tailSway) * 0.0046 + huntWag * 0.0110
        }()

        let bodyKey = RenderPoseKey(
            pose: pose,
            size: size,
            edgeSide: edgeSide,
            itemCount: itemCount,
            shelfOpen: shelfOpen,
            carried: carried,
            visualScaleX: visualScaleX
        )
        let tailKey = TailShapeKey(pose: pose, size: size, carried: carried, useTransformSway: useTransformTailSway)
        let bodyChanged = sizeChanged || bodyKey != lastRenderKey
        let tailShapeChanged = sizeChanged || tailKey != lastTailKey || lastTailGeom == nil
        let tailAngleChanged = tailShapeChanged || abs(tailSwayAngle - lastTailSwayAngle) > 0.0005
        let breathChanged = abs(breathY - lastBreathY) > 0.0002
        let mirrorChanged = abs(visualScaleX - lastMirrorScaleX) > 0.0005
        let sleepActive = pose.sleep > 0.15
        let sleepChanged = bodyChanged
            || mirrorChanged
            || (sleepActive && (abs(pose.strainPhase - lastSleepPhase) > 0.008 || abs(pose.sleep - lastSleepLevel) > 0.002))
            || (!sleepActive && lastSleepLevel > 0.15)

        if !bodyChanged && !tailShapeChanged && !tailAngleChanged && !breathChanged && !mirrorChanged && !sleepChanged {
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mirrorChanged {
            mirrorLayer.transform = CATransform3DMakeScale(visualScaleX, 1, 1)
            lastMirrorScaleX = visualScaleX
        }
        if breathChanged || sizeChanged {
            drawLayer.transform = useLayerBreath ? CATransform3DMakeScale(1, breathY, 1) : CATransform3DIdentity
            lastBreathY = breathY
        }
        if tailShapeChanged {
            var neutralPose = pose
            if useTransformTailSway {
                neutralPose.tailSway = 0
                neutralPose.tailHunting = 0
            }
            let tailGeom = VoidCatArtist.tailGeometry(pose: neutralPose, size: size)
            tailNodes.updateGeometry(geom: tailGeom, style: catStyle, backingScale: lastBackingScale, colorSpace: activeColorSpace)
            lastTailGeom = tailGeom
            lastTailKey = tailKey
        }
        if tailAngleChanged, let tailGeom = lastTailGeom {
            let pivot = CGPoint(x: tailGeom.root.x - 22, y: tailGeom.root.y + 92)
            tailNodes.updateTransformOnly(
                baseTransform: tailGeom.baseTransform,
                bodyOffset: tailGeom.bodyOffset,
                pivot: pivot,
                swayAngle: tailSwayAngle
            )
            lastTailSwayAngle = tailSwayAngle
        }
        if bodyChanged {
            bodyBuilder.beginFrame(canvasSize: size, backingScale: lastBackingScale)
            var bvc = VoidCatCanvasContext(caLayer: bodyBuilder)
            VoidCatArtist.draw(pose: pose, in: &bvc, size: size, layer: .bodyOnly)
            bodyBuilder.commit(into: bodyLayer)
            bodyShadowLayer.shadowPath = bodyBuilder.shadowPath
            updateBadge(pose: pose, size: size)
            lastSleepOrigin = VoidCatArtist.sleepOrigin(pose: pose, size: size)
            lastRenderKey = bodyKey
        }
        if sleepChanged {
            sleepGlyphs.update(pose: pose, origin: lastSleepOrigin, backingScale: lastBackingScale, colorSpace: activeColorSpace)
            lastSleepPhase = pose.strainPhase
            lastSleepLevel = pose.sleep
        }
        CATransaction.commit()
    }

    private func updateBadge(pose: VoidCatPose, size: CGSize) {
        guard itemCount > 0 && !shelfOpen && !carried else {
            if !badgeContainer.isHidden { badgeContainer.isHidden = true }
            return
        }
        let edgeAlpha = max(0, min(1, 1.0 - (pose.edgeHide - 0.15) / 0.35))
        let dizzyBadgeAlpha = max(0, min(1, 1.0 - pose.dizzy * 1.4))
        let alpha = Float(edgeAlpha * dizzyBadgeAlpha)
        if alpha <= 0.01 {
            if !badgeContainer.isHidden { badgeContainer.isHidden = true }
            return
        }
        if badgeContainer.isHidden { badgeContainer.isHidden = false }
        if abs(alpha - lastBadgeAlpha) > 0.005 {
            badgeContainer.opacity = alpha
            lastBadgeAlpha = alpha
        }

        if itemCount != lastBadgeCount || catStyle != lastBadgeStyle {
            lastBadgeCount = itemCount
            lastBadgeStyle = catStyle
            let isOrange = catStyle == .orangeTabby
            let text = "\(itemCount)"
            badgeText.string = text
            badgeText.foregroundColor = VoidCatLayerSceneBuilder.plainSRGB(isOrange ? OrangeTabby.cream : .white, in: activeColorSpace)
            badgeContainer.backgroundColor = VoidCatLayerSceneBuilder.plainSRGB(isOrange ? OrangeTabby.ink : Color.black.opacity(0.92), in: activeColorSpace)
            badgeContainer.borderColor = VoidCatLayerSceneBuilder.plainSRGB(isOrange ? OrangeTabby.cream : Color.white.opacity(0.95), in: activeColorSpace)

            let baseFont = NSFont.systemFont(ofSize: 11.5, weight: .bold)
            let font = baseFont.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11.5) } ?? baseFont
            let measured = (text as NSString).size(withAttributes: [.font: font])
            let w = max(20, ceil(measured.width) + 12)
            let h: CGFloat = 18
            let badgeRect = CGRect(x: 0, y: 0, width: w, height: h)
            badgeContainer.bounds = badgeRect
            badgeContainer.cornerRadius = h / 2
            badgeContainer.shadowPath = CGPath(roundedRect: badgeRect, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
            badgeText.frame = CGRect(x: 0, y: (h - ceil(measured.height)) / 2 - 0.5, width: w, height: ceil(measured.height) + 1)
        }

        let pos = VoidCatArtist.headTopBadgePosition(pose: pose, size: size, edgeSide: edgeSide)
        // Root layer uses AppKit's default bottom-left origin.
        let targetPos = CGPoint(x: pos.x, y: size.height - pos.y)
        if abs(targetPos.x - lastBadgePos.x) > 0.1 || abs(targetPos.y - lastBadgePos.y) > 0.1 {
            badgeContainer.position = targetPos
            lastBadgePos = targetPos
        }
    }

    private func stopScheduler() {
        if #available(macOS 14.0, *), let link = displayLinkObject as? CADisplayLink {
            link.invalidate()
            displayLinkObject = nil
        }
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    private func syncScheduler(paused: Bool) {
        if paused || window == nil {
            stopScheduler()
            return
        }
        let interval: Double = 1.0 / 60.0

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
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            link.isPaused = false
        } else {
            fallbackTimer?.invalidate()
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.renderFrame(at: Date())
                }
            }
            timer.tolerance = 0.002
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
