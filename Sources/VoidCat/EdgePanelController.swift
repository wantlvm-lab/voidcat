import AppKit
import Combine
import SwiftUI
import VoidCatCore

private final class NonActivatingEdgePanel: NSPanel {
    var onMouseDown: (() -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
            onMouseDown?()
        }
        super.sendEvent(event)
    }
}

private final class EdgeDropContainerView: NSView {
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onPerformDrop: ((NSPasteboard) -> Bool)?
    var acceptsPoint: ((CGPoint) -> Bool)?
    var capturesPointer: ((CGPoint) -> Bool)?
    var geometry: (() -> VoidCatInteractionGeometry)?
    weak var contentHostView: NSView?
    var hostEdgeSide: VoidEdgeSide = .right

    static let invariantHostSize = NSSize(
        width: max(VoidCatCarryLayout.panelWidth, OrbitLayout.orbitPanelWidth),
        height: max(VoidCatCarryLayout.panelHeight, OrbitLayout.orbitPanelHeight)
    )

    /// Keeps `NSHostingView` at an invariant 420×432 size anchored flush to the docked edge and
    /// vertically centered on the panel. Resizing `panel` (200×188 ↔ 420×420 ↔ 386×432) never moves
    /// `hostingView` on screen, eliminating the 1-frame top-left stale-layer flash on drag start!
    func hostFrame(for containerSize: NSSize) -> NSRect {
        let hostW = Self.invariantHostSize.width
        let hostH = Self.invariantHostSize.height
        let x: CGFloat
        if containerSize.width >= hostW - 0.5 || hostEdgeSide == .left {
            x = 0
        } else {
            x = containerSize.width - hostW
        }
        let y = (containerSize.height - hostH) / 2.0
        return NSRect(x: x, y: y, width: hostW, height: hostH)
    }

    override func layout() {
        super.layout()
        if let host = contentHostView {
            let target = hostFrame(for: bounds.size)
            if host.frame != target {
                host.frame = target
            }
        }
    }

    private struct SavedItem {
        var frame: NSRect
        var components: [NSDraggingImageComponent]
        var centerOffset: NSPoint
    }

    private var targeted = false
    private var savedItems: [Int: SavedItem] = [:]
    private var savedFormation: NSDraggingFormation?
    private var compositeImages: [Int: NSImage] = [:]
    private var previewViews: [Int: DragThumbnailView] = [:]
    private var previewTimer: Timer?
    private var completedDrop = false
    private var releasedTicks = 0
    private var sequence: Int?

    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    static let supportedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, .URL, .png, .tiff, .string, gifType, .html
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(Self.supportedTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func topPoint(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x - bounds.minX, y: isFlipped ? p.y - bounds.minY : bounds.maxY - p.y)
    }

    private func viewRect(_ r: CGRect) -> NSRect {
        NSRect(
            x: r.minX + bounds.minX,
            y: isFlipped ? r.minY + bounds.minY : bounds.maxY - r.maxY,
            width: r.width,
            height: r.height
        )
    }

    private func location(_ sender: NSDraggingInfo) -> NSPoint {
        convert(sender.draggingLocation, from: nil)
    }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        guard !VoidDragCoordinator.isInternalDrag else { return false }
        return acceptsPoint?(topPoint(location(sender))) ?? false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let capturesPointer = capturesPointer, !capturesPointer(topPoint(local)) {
            return nil
        }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sequence != sender.draggingSequenceNumber {
            clearPreviewState()
            sequence = sender.draggingSequenceNumber
        }
        return updateDrag(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDrag(sender)
    }

    private func updateDrag(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else {
            leaveTarget(sender)
            return []
        }
        if !targeted {
            targeted = true
            onDragEntered?()
        }
        shrinkPreview(sender)
        sender.animatesToDestination = true
        return .copy
    }

    /// Render the original components into one image. On macOS 27, replacing the
    /// dragging contents is what visibly changes the preview; changing only its frame is not enough.
    private func compositeImage(_ components: [NSDraggingImageComponent]) -> NSImage? {
        let union = components.reduce(NSRect.null) { $0.union($1.frame) }
        guard !union.isNull, union.width > 0, union.height > 0,
              union.width.isFinite, union.height.isFinite else { return nil }
        var drawable = false
        for component in components {
            if component.contents is NSImage {
                drawable = true
            } else if let contents = component.contents {
                let object = contents as AnyObject
                if CFGetTypeID(object) == CGImage.typeID { drawable = true }
            }
        }
        guard drawable else { return nil }
        return NSImage(size: union.size, flipped: false) { _ in
            for component in components {
                let rect = component.frame.offsetBy(dx: -union.minX, dy: -union.minY)
                if let image = component.contents as? NSImage {
                    image.draw(in: rect)
                } else if let contents = component.contents {
                    let object = contents as AnyObject
                    if CFGetTypeID(object) == CGImage.typeID {
                        let image = NSImage(cgImage: contents as! CGImage, size: rect.size)
                        image.draw(in: rect)
                    }
                }
            }
            return true
        }
    }

    private func transparentImage() -> NSImage {
        NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }
    }

    override func updateDraggingItemsForDrag(_ sender: NSDraggingInfo?) {
        guard let sender = sender, accepts(sender) else { return }
        shrinkPreview(sender)
        if !completedDrop {
            let cursor = location(sender)
            enumerate(sender) { [self] item, index in
                guard savedItems[index] != nil else { return }
                item.setDraggingFrame(
                    NSRect(x: cursor.x, y: cursor.y, width: 1, height: 1),
                    contents: transparentImage()
                )
            }
        }
    }

    private func enumerate(_ sender: NSDraggingInfo, _ body: @escaping (NSDraggingItem, Int) -> Void) {
        sender.enumerateDraggingItems(
            options: [],
            for: self,
            classes: [NSPasteboardItem.self],
            searchOptions: [:]
        ) { item, index, _ in
            body(item, index)
        }
    }

    /// macOS 27 centers replacement dragging images on the cursor. Hide that image
    /// and draw the original content as a small, noninteractive thumbnail beside the mouth.
    private func shrinkPreview(_ sender: NSDraggingInfo) {
        guard let geo = geometry?(), !completedDrop else { return }
        let cursor = location(sender)
        if savedFormation == nil {
            savedFormation = sender.draggingFormation
        }
        enumerate(sender) { [self] item, index in
            if savedItems[index] == nil {
                let components = item.imageComponents ?? []
                var frame = item.draggingFrame
                if frame.width <= 0 || frame.height <= 0 || !frame.width.isFinite || !frame.height.isFinite {
                    let union = components.reduce(NSRect.null) { $0.union($1.frame) }
                    if !union.isNull, union.width > 0, union.height > 0 {
                        frame = NSRect(origin: frame.origin, size: union.size)
                    } else {
                        frame = NSRect(origin: frame.origin, size: NSSize(width: 40, height: 40))
                    }
                }
                savedItems[index] = SavedItem(
                    frame: frame,
                    components: components,
                    centerOffset: NSPoint(x: frame.midX - cursor.x, y: frame.midY - cursor.y)
                )
                let union = components.reduce(NSRect.null) { $0.union($1.frame) }
                if let image = compositeImage(components) {
                    compositeImages[index] = image
                    savedItems[index]?.frame.size = union.size
                } else {
                    compositeImages[index] = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                }
                item.setDraggingFrame(
                    NSRect(x: cursor.x, y: cursor.y, width: 1, height: 1),
                    contents: transparentImage()
                )
            }
            guard let saved = savedItems[index],
                  let image = compositeImages[index],
                  let top = geo.thumbnailFrame(original: saved.frame.size, index: index) else { return }
            guard index < 3 else { return }
            let target = viewRect(top)
            if let view = previewViews[index] {
                view.frame = target
            } else {
                let view = DragThumbnailView(frame: target)
                view.image = image
                view.imageScaling = .scaleProportionallyUpOrDown
                view.wantsLayer = true
                view.layer?.cornerRadius = 4
                view.layer?.masksToBounds = true
                view.layer?.borderWidth = 1
                view.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
                addSubview(view, positioned: .above, relativeTo: nil)
                previewViews[index] = view
            }
        }
        if !savedItems.isEmpty && sender.draggingFormation != .none {
            sender.draggingFormation = .none
        }
        if previewTimer == nil && !savedItems.isEmpty {
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshPreviewOverlay()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
            previewTimer = timer
        }
    }

    private func refreshPreviewOverlay() {
        guard !completedDrop else { return }
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            releasedTicks += 1
            // Allow the destination to receive the drop before removing a cancelled preview.
            if releasedTicks >= 8 { leaveTarget(nil) }
            return
        }
        releasedTicks = 0
        guard let geo = geometry?() else { return }
        for (index, view) in previewViews {
            if let saved = savedItems[index],
               let top = geo.thumbnailFrame(original: saved.frame.size, index: index) {
                view.frame = viewRect(top)
            }
        }
    }

    private func restorePreview(_ sender: NSDraggingInfo?) {
        if let sender = sender, !savedItems.isEmpty {
            let cursor = location(sender)
            enumerate(sender) { [self] item, index in
                guard let saved = savedItems[index] else { return }
                let components = saved.components
                let union = components.reduce(NSRect.null) { $0.union($1.frame) }
                let size = union.isNull || union.width <= 0 || union.height <= 0
                    ? saved.frame.size : union.size
                item.draggingFrame = NSRect(
                    x: cursor.x + saved.centerOffset.x - size.width / 2,
                    y: cursor.y + saved.centerOffset.y - size.height / 2,
                    width: size.width,
                    height: size.height
                )
                item.imageComponentsProvider = { components }
            }
            if let formation = savedFormation {
                sender.draggingFormation = formation
            }
            sender.animatesToDestination = false
        }
        clearPreviewState()
    }

    private func clearPreviewState() {
        previewTimer?.invalidate()
        previewTimer = nil
        for view in previewViews.values {
            view.removeFromSuperview()
        }
        previewViews.removeAll()
        savedItems.removeAll()
        compositeImages.removeAll()
        savedFormation = nil
        completedDrop = false
        releasedTicks = 0
    }

    private func leaveTarget(_ sender: NSDraggingInfo?) {
        if !completedDrop {
            restorePreview(sender)
        }
        if targeted {
            targeted = false
            onDragExited?()
        }
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        leaveTarget(sender)
        sequence = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts(sender) else {
            leaveTarget(sender)
            return false
        }
        sender.animatesToDestination = true
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts(sender) else {
            leaveTarget(sender)
            return false
        }
        let accepted = onPerformDrop?(sender.draggingPasteboard) ?? false
        if accepted {
            sender.animatesToDestination = true
            previewTimer?.invalidate()
            previewTimer = nil
            if let geo = geometry?() {
                let mouth = geo.panelPoint(geo.mouth)
                let views = previewViews
                previewViews.removeAll()
                enumerate(sender) { [self] item, index in
                    guard let size = VoidCatInteractionGeometry.thumbnailSize(
                        for: savedItems[index]?.frame.size ?? NSSize(width: 8, height: 8), maxSide: 8
                    ) else { return }
                    let rect = viewRect(CGRect(
                        x: mouth.x - size.width / 2,
                        y: mouth.y - size.height / 2,
                        width: size.width,
                        height: size.height
                    ))
                    item.setDraggingFrame(rect, contents: transparentImage())
                }
                let destination = views.mapValues { view -> NSRect in
                    let size = VoidCatInteractionGeometry.thumbnailSize(for: view.frame.size, maxSide: 8)
                        ?? NSSize(width: 8, height: 8)
                    return viewRect(CGRect(
                        x: mouth.x - size.width / 2,
                        y: mouth.y - size.height / 2,
                        width: size.width,
                        height: size.height
                    ))
                }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    for (index, view) in views {
                        if let rect = destination[index] { view.animator().frame = rect }
                        view.animator().alphaValue = 0
                    }
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        for view in views.values { view.removeFromSuperview() }
                    }
                })
            }
            completedDrop = true
            if targeted {
                targeted = false
                onDragExited?()
            }
        } else {
            leaveTarget(sender)
        }
        return accepted
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if targeted {
            targeted = false
            onDragExited?()
        }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if targeted {
            targeted = false
            onDragExited?()
        }
        clearPreviewState()
        sequence = nil
    }
}

private final class DragThumbnailView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

enum EdgeDropTypes {
    static let supported: [NSPasteboard.PasteboardType] = [
        .fileURL, .URL, .png, .tiff, .string,
        NSPasteboard.PasteboardType("com.compuserve.gif"), .html
    ]
}

/// Owns a global NSEvent monitor and removes it when released (kept out of the @MainActor class
/// so cleanup can safely happen from `deinit`).
private final class GlobalEventMonitorBox {
    var token: Any?

    deinit {
        if let token {
            NSEvent.removeMonitor(token)
        }
    }
}

@MainActor
final class EdgePanelController {
    private let store: VoidStore
    private let panel: NonActivatingEdgePanel
    private let dropContainer: EdgeDropContainerView
    private var hostingView: NSHostingView<EdgeShelfRootView>!
    private var cancellables: Set<AnyCancellable> = []
    private var pointerTimer: Timer?
    private var pointerTimerHz: Double = 0
    private var lastPointerLocation: NSPoint = .zero
    private var lastOptionKeyHeld: Bool = false
    private var lastPointerActivityAt: TimeInterval = Date.timeIntervalSinceReferenceDate
    private let pressMonitor = GlobalEventMonitorBox()
    private var capturedMousePress = false
    /// Whether the panel currently has the expanded frame (may lag behind isShelfOpen while closing).
    private var frameIsExpanded = false
    private var pendingShrink: DispatchWorkItem?
    private let closeAnimationDuration: TimeInterval = 0.46
    private let outsideClickMonitor = GlobalEventMonitorBox()
    private let scrollMonitor = GlobalEventMonitorBox()
    /// Accumulated scroll delta for the orbit carousel (trackpads send many small deltas).
    private var scrollAccumulator: CGFloat = 0
    /// Item count used for the current expanded width (kept in sync from the emitted publisher values).
    private var layoutItemCount: Int = 0
    private var lastAppliedWidth: CGFloat = 0
    private var lastAppliedHeight: CGFloat = 0
    /// Tracks whichever display the cat is currently docked on (supports seamless multi-monitor dragging!).
    private var currentDockScreen: NSScreen?

    private let compactWidth: CGFloat = EdgeShelfRootView.compactPanelWidth
    private let compactHeight: CGFloat = EdgeShelfRootView.compactPanelHeight
    /// Tallest expanded height (orbit with items, 360pt): used to keep the cat clear of screen edges.
    private let expandedHeight: CGFloat = EdgeShelfRootView.expandedPanelHeight

    init(store: VoidStore) {
        self.store = store

        let initialRect = NSRect(x: 0, y: 0, width: compactWidth, height: compactHeight)
        let panel = NonActivatingEdgePanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        self.panel = panel

        let container = EdgeDropContainerView(frame: initialRect)
        container.autoresizingMask = [.width, .height]
        self.dropContainer = container

        let rootView = EdgeShelfRootView(
            store: store,
            onVerticalDrag: { [weak self] deltaY in
                CatPointerTracker.noteVerticalDrag(deltaY: deltaY)
                self?.moveVertically(deltaY: deltaY)
            },
            onFreeDrag: { [weak self] delta in
                CatPointerTracker.noteVerticalDrag(deltaY: -delta.height)
                self?.moveFreely(delta: delta)
            },
            onVerticalDragEnded: { [weak self] in
                CatPointerTracker.endVerticalDrag()
                self?.persistAndSnapToNearestEdge()
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        // CRITICAL: Prevent NSHostingView from fighting or overriding NSPanel.setFrame, and keep it at an
        // invariant 420×432 frame anchored to the docked edge so window resizes never flash a stale layer!
        hostingView.sizingOptions = []
        container.hostEdgeSide = store.settings.edgeSide
        hostingView.frame = container.hostFrame(for: container.bounds.size)
        hostingView.autoresizingMask = []
        container.addSubview(hostingView)
        container.contentHostView = hostingView
        self.hostingView = hostingView

        container.onDragEntered = { [weak store] in
            if store?.isDragTargeted == false { store?.isDragTargeted = true }
        }
        container.onDragExited = { [weak store] in
            if store?.isDragTargeted == true { store?.isDragTargeted = false }
        }
        container.acceptsPoint = { [weak self] point in
            guard let self = self else { return false }
            return CatPointerTracker.acceptsDrop(point, panelSize: self.dropContainer.bounds.size)
        }
        container.geometry = { [weak self] in
            guard let self = self else {
                return VoidCatInteractionGeometry(panelSize: .zero, edgeSide: .right)
            }
            return CatPointerTracker.geometry(panelSize: self.dropContainer.bounds.size)
        }
        container.capturesPointer = { [weak self] point in
            guard let self = self else { return true }
            if self.capturedMousePress { return true }
            return self.shouldCapturePointer(at: point)
        }
        panel.onMouseDown = { [weak self] in
            self?.capturedMousePress = true
        }
        container.onPerformDrop = { [weak store] pb in
            store?.swallow(pasteboard: pb) ?? false
        }

        panel.contentView = container
        layoutItemCount = store.items.count
        currentDockScreen = Self.screen(forDisplayID: store.settings.preferredDisplayID)
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen = currentDockScreen {
            CatPointerTracker.currentScreenWidth = max(600.0, Double(screen.frame.width))
        }
        observeStore()
        observePowerNotifications()
        installOutsideClickMonitor()
        installScrollMonitor()
        frameIsExpanded = store.isShelfOpen
        layoutPanel(expanded: frameIsExpanded, edgeSide: store.settings.edgeSide)
        installPointerTracking()
    }

    private func installPointerTracking() {
        pressMonitor.token = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { _ in
            MainActor.assumeIsolated {
                CatPointerTracker.beginPointerPress()
            }
        }
        lastPointerLocation = NSEvent.mouseLocation
        syncPointerTimer()
        updatePointerPassthrough()
    }

    /// Dynamically adapts pointer-passthrough timer frequency to system/cat power state:
    /// - Hidden / display asleep / system asleep / screen locked: 0 Hz (timer completely invalidated).
    /// - Cat in deep idle sleep (18s+ cursor stillness): 8 Hz.
    /// - Stationary mouse (1.5s+ without movement/buttons/Option): 12 Hz.
    /// - Active desktop usage: 60 Hz with coalescing tolerance.
    private func syncPointerTimer() {
        let power = CatPowerState.shared
        let now = Date.timeIntervalSinceReferenceDate
        let stationary = (now - lastPointerActivityAt) >= 1.5
        let targetHz: Double
        if power.isRenderPaused {
            targetHz = 0
        } else if power.isCatDeepSleeping && !store.isShelfOpen && !dragSessionActive && !CatPointerTracker.carryActive {
            targetHz = 8.0
        } else if stationary && !store.isShelfOpen && !dragSessionActive && !CatPointerTracker.carryActive && !capturedMousePress {
            targetHz = 12.0
        } else {
            targetHz = 60.0
        }
        guard targetHz != pointerTimerHz else { return }
        pointerTimer?.invalidate()
        pointerTimer = nil
        pointerTimerHz = targetHz
        guard targetHz > 0 else { return }

        let interval = 1.0 / targetHz
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updatePointerPassthrough()
            }
        }
        timer.tolerance = targetHz >= 60.0 ? 0.004 : 0.025
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        pointerTimer = timer
    }

    private func observePowerNotifications() {
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()

        ws.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSystemSleeping = true }
            .store(in: &cancellables)

        ws.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSystemSleeping = false }
            .store(in: &cancellables)

        ws.publisher(for: NSWorkspace.screensDidSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isDisplaySleeping = true }
            .store(in: &cancellables)

        ws.publisher(for: NSWorkspace.screensDidWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isDisplaySleeping = false }
            .store(in: &cancellables)

        ws.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSessionLocked = true }
            .store(in: &cancellables)

        ws.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSessionLocked = false }
            .store(in: &cancellables)

        dist.publisher(for: Notification.Name("com.apple.screenIsLocked"))
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSessionLocked = true }
            .store(in: &cancellables)

        dist.publisher(for: Notification.Name("com.apple.screenIsUnlocked"))
            .receive(on: DispatchQueue.main)
            .sink { _ in CatPowerState.shared.isSessionLocked = false }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            CatPowerState.shared.$isRenderPaused.removeDuplicates(),
            CatPowerState.shared.$isCatDeepSleeping.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] paused, _ in
            guard let self else { return }
            self.syncPointerTimer()
            if !paused {
                self.updatePointerPassthrough()
            }
        }
        .store(in: &cancellables)
    }

    private func shouldCapturePointer(at point: CGPoint) -> Bool {
        let size = dropContainer.bounds.size
        if CatPointerTracker.externalDragActive &&
            CatPointerTracker.acceptsDrop(point, panelSize: size) {
            return true
        }
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        if VoidShelfLogic.shouldAllowEmptyClickThrough(
            autoDodgeWhenEmpty: store.settings.autoDodgeWhenEmpty,
            itemCount: store.items.count,
            shelfOpen: store.isShelfOpen,
            externalDragActive: CatPointerTracker.externalDragActive || store.isDragTargeted,
            optionKeyHeld: optionHeld,
            carryActive: CatPointerTracker.carryActive || store.isCarried,
            isVerticalDragging: CatPointerTracker.isVerticalDragging,
            isFreeFalling: CatPointerTracker.isFreeFalling,
            holdEdgeHidden: CatPointerTracker.holdEdgeHidden,
            isInternalDrag: VoidDragCoordinator.isInternalDrag,
            capturedMousePress: capturedMousePress,
            isTransientActionActive: store.isSwallowingPulse || CatPointerTracker.isTransientRigAction
        ) {
            return false
        }
        let geo = CatPointerTracker.geometry(panelSize: size)
        let pose = CatPointerTracker.currentPose
        if geo.containsCat(point, pawReach: pose.pawReach, pawAimY: pose.pawAimY, pawSwatArc: pose.pawSwatArc) {
            return true
        }
        guard store.isShelfOpen, !store.items.isEmpty else { return false }
        let isRight = store.settings.edgeSide == .right
        let center = OrbitLayout.catCenter(panelSize: size, isRight: isRight)
        let count = min(store.items.count, OrbitLayout.maxVisible)
        for slot in 0..<count {
            let c = OrbitLayout.point(slot: slot, visibleCount: count, catCenter: center, isRight: isRight)
            // Include the hovered scale and the small remove button.
            let rect = CGRect(x: c.x - 74, y: c.y - 72, width: 154, height: 144)
            if rect.contains(point) { return true }
        }
        let hasSelection = !store.selectedItemIDs.isEmpty
        let hasPrimaryDrag = hasSelection ? !store.selectedDraggableItems.isEmpty : store.draggableItems.count >= 2
        let hasPager = store.items.count > OrbitLayout.maxVisible
        let pillX = center.x + (isRight ? (hasSelection ? 36 : 32) : (hasSelection ? -36 : -32))
        let pillY = center.y + (hasPrimaryDrag ? 105 : 96)
        let pillWidth: CGFloat = hasSelection ? 236 : 224
        let pillHeight: CGFloat = (hasPrimaryDrag ? 78 : 48) + (hasPager ? 28 : 0)
        return CGRect(x: pillX - pillWidth / 2, y: pillY - 36, width: pillWidth, height: pillHeight).contains(point)
    }

    private func updatePointerPassthrough() {
        let mouse = NSEvent.mouseLocation
        let buttons = NSEvent.pressedMouseButtons
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        let movedOrPressed = mouse != lastPointerLocation || buttons != 0 || optionHeld != lastOptionKeyHeld
        if movedOrPressed {
            lastPointerActivityAt = Date.timeIntervalSinceReferenceDate
            if pointerTimerHz < 60.0 {
                // Wake pointer polling straight back to 60Hz the moment the user moves, clicks, or holds ⌥.
                if CatPowerState.shared.isCatDeepSleeping {
                    CatPowerState.shared.isCatDeepSleeping = false
                }
                syncPointerTimer()
            }
        } else if pointerTimerHz >= 60.0 {
            syncPointerTimer()
        }
        lastPointerLocation = mouse
        lastOptionKeyHeld = optionHeld

        CatPointerTracker.refreshDragDetection()
        if buttons == 0 { capturedMousePress = false }

        let frame = panel.frame
        let point = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
        let capture: Bool
        if CatPointerTracker.isFreeFalling || CatPointerTracker.holdEdgeHidden || carrySnapWork != nil {
            capture = false
        } else if capturedMousePress || CatPointerTracker.isVerticalDragging {
            capture = true
        } else if frame.contains(mouse) {
            capture = shouldCapturePointer(at: point)
        } else {
            capture = false
        }
        if panel.ignoresMouseEvents == capture {
            panel.ignoresMouseEvents = !capture
        }
    }

    /// Expanded width hugs the actual number of cards, so 0–2 items never leave a huge invisible
    /// click-blocking strip of transparent panel next to the cat.
    static func expandedWidth(for itemCount: Int) -> CGFloat {
        EdgeShelfRootView.expandedPanelWidth(for: itemCount)
    }

    private var currentExpandedWidth: CGFloat {
        EdgeShelfRootView.expandedPanelSize(for: layoutItemCount).width
    }

    private var currentExpandedHeight: CGFloat {
        EdgeShelfRootView.expandedPanelSize(for: layoutItemCount).height
    }

    // MARK: - Click outside → auto-collapse

    private func installOutsideClickMonitor() {
        // Global monitors only see events delivered to OTHER apps, i.e. clicks on the desktop or other windows.
        outsideClickMonitor.token = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleOutsideMouseDown()
            }
        }
    }

    private func handleOutsideMouseDown() {
        guard store.isShelfOpen, store.settings.autoCollapse else { return }
        // Never collapse while an item is being dragged out of the shelf.
        guard !VoidDragCoordinator.isInternalDrag else { return }
        let location = NSEvent.mouseLocation
        // Small tolerance so clicks right on the panel border don't count as outside.
        let frame = panel.frame.insetBy(dx: -2, dy: -2)
        guard !frame.contains(location) else { return }
        store.setShelfOpen(false)
    }

    // MARK: - Scroll wheel → rotate the orbit carousel (more than 6 items)

    private func installScrollMonitor() {
        scrollMonitor.token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleScrollWheel(event)
            }
            return event
        }
    }

    private func handleScrollWheel(_ event: NSEvent) {
        guard store.isShelfOpen, store.items.count > OrbitLayout.maxVisible else { return }
        guard event.window === panel else { return }
        if event.phase == .began {
            scrollAccumulator = 0
        }
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 24 : 1
        scrollAccumulator += delta
        var moves = 0
        while scrollAccumulator >= step {
            scrollAccumulator -= step
            moves += 1
        }
        while scrollAccumulator <= -step {
            scrollAccumulator += step
            moves -= 1
        }
        guard moves != 0 else { return }
        NotificationCenter.default.post(
            name: .voidCatOrbitScroll,
            object: nil,
            userInfo: ["delta": moves]
        )
    }

    var isHidden: Bool {
        !panel.isVisible
    }

    func show() {
        CatPointerTracker.isPanelHidden = false
        cancelFreeFall(restoreAlpha: true)
        syncPointerTimer()
        layoutPanel(expanded: frameIsExpanded, edgeSide: store.settings.edgeSide)
        updatePointerPassthrough()
        panel.orderFrontRegardless()
    }

    func hide() {
        CatPointerTracker.isPanelHidden = true
        cancelFreeFall(restoreAlpha: true)
        syncPointerTimer()
        if store.isShelfOpen {
            store.setShelfOpen(false)
        }
        panel.orderOut(nil)
    }

    private func observeStore() {
        // CRITICAL: @Published emits during willSet; always use the emitted values
        // rather than re-reading store.isShelfOpen / store.settings.edgeSide inside sink.
        Publishers.CombineLatest3(
            store.$isShelfOpen.removeDuplicates(),
            store.$settings.map(\.edgeSide).removeDuplicates(),
            store.$items.map(\.count).removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] isOpen, edgeSide, itemCount in
            guard let self else { return }
            self.layoutItemCount = itemCount
            self.updatePanelLayout(isShelfOpen: isOpen, edgeSide: edgeSide)
        }
        .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if let docked = self.currentDockScreen, !NSScreen.screens.contains(docked) {
                    self.currentDockScreen = NSScreen.main ?? NSScreen.screens.first
                }
                self.layoutPanel(expanded: self.frameIsExpanded, edgeSide: self.store.settings.edgeSide)
            }
            .store(in: &cancellables)
    }

    private static func displayID(for screen: NSScreen) -> UInt32? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return num.uint32Value
    }

    private static func screen(forDisplayID displayID: UInt32?) -> NSScreen? {
        guard let displayID else { return nil }
        return NSScreen.screens.first { Self.displayID(for: $0) == displayID }
    }

    private var activeScreen: NSScreen? {
        if let docked = currentDockScreen, NSScreen.screens.contains(docked) {
            return docked
        }
        return Self.screen(forDisplayID: store.settings.preferredDisplayID)
            ?? panel.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func screenContaining(_ point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    /// Returns true if another display touches `side` of `screen` so dragging across multi-monitor
    /// boundaries isn't blocked by an internal screen edge!
    private func hasAdjacentScreen(on side: VoidEdgeSide, of screen: NSScreen) -> Bool {
        let f = screen.frame
        for other in NSScreen.screens where other !== screen {
            let of = other.frame
            let verticalOverlap = min(f.maxY, of.maxY) - max(f.minY, of.minY)
            guard verticalOverlap > 40 else { continue }
            switch side {
            case .left:
                if abs(of.maxX - f.minX) <= 6 { return true }
            case .right:
                if abs(of.minX - f.maxX) <= 6 { return true }
            }
        }
        return false
    }

    /// Open/close sequencing:
    /// - Opening: expand the panel frame FIRST (instant, docked edge locked) so the cat stepping out and
    ///   the cards shooting from its mouth have room to animate without clipping.
    /// - Closing: keep the expanded frame for ~0.32s while cards suck back in and the cat retreats,
    ///   then shrink. Reopening within that window cancels the pending shrink.
    private func updatePanelLayout(isShelfOpen: Bool, edgeSide: VoidEdgeSide) {
        if isShelfOpen {
            pendingShrink?.cancel()
            pendingShrink = nil
            // If user opened the shelf right during re-emergence, ensure the panel is visible & unhidden.
            if CatPointerTracker.holdEdgeHidden {
                cancelFreeFall(restoreAlpha: true)
            }
            frameIsExpanded = true
            layoutPanel(expanded: true, edgeSide: edgeSide)
        } else if frameIsExpanded {
            // Edge side may change while the close animation is still running: follow it now.
            if CatPointerTracker.edgeSide != edgeSide {
                layoutPanel(expanded: true, edgeSide: edgeSide)
            }
            pendingShrink?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingShrink = nil
                guard !self.store.isShelfOpen else { return }
                self.frameIsExpanded = false
                self.layoutPanel(expanded: false, edgeSide: self.store.settings.edgeSide)
            }
            pendingShrink = work
            DispatchQueue.main.asyncAfter(deadline: .now() + closeAnimationDuration, execute: work)
        } else {
            layoutPanel(expanded: false, edgeSide: edgeSide)
        }
    }

    /// Atomically sets the panel frame AND synchronizes `dropContainer` / `hostingView` inside a
    /// disabled-actions `CATransaction` so `hostingView` stays locked at the exact same screen rect
    /// across panel size changes (zero 1-frame top-left stale-layer flash!).
    private func applyPanelFrame(_ targetFrame: NSRect, edgeSide: VoidEdgeSide? = nil, display: Bool = true) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if let side = edgeSide {
            dropContainer.hostEdgeSide = side
        }
        panel.setFrame(targetFrame, display: false)
        let localBounds = NSRect(origin: .zero, size: targetFrame.size)
        if dropContainer.frame != localBounds {
            dropContainer.frame = localBounds
        }
        let targetHostFrame = dropContainer.hostFrame(for: dropContainer.bounds.size)
        if hostingView.frame != targetHostFrame {
            hostingView.frame = targetHostFrame
        }
        hostingView.layoutSubtreeIfNeeded()
        if display {
            panel.displayIfNeeded()
        }
    }

    private func layoutPanel(expanded: Bool, edgeSide: VoidEdgeSide, on explicitScreen: NSScreen? = nil) {
        guard let screen = explicitScreen ?? activeScreen else { return }
        if CatPointerTracker.carryActive || store.isCarried { return }
        let visible = screen.visibleFrame
        let targetWidth = expanded ? currentExpandedWidth : compactWidth
        let targetHeight = expanded ? currentExpandedHeight : compactHeight

        let x: CGFloat
        switch edgeSide {
        case .right:
            x = visible.maxX - targetWidth
        case .left:
            x = visible.minX
        }

        // Keep the cat's vertical center at the SAME screen Y for every panel size:
        // clamp the cat center so even the tallest (expanded) panel stays on screen.
        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        let desiredCenter = visible.minY + visible.height * CGFloat(store.settings.verticalRatio)
        let catCenterY = min(
            max(desiredCenter, visible.minY + 12 + anchorHalf),
            visible.maxY - anchorHalf - 12
        )
        let y = catCenterY - targetHeight / 2.0

        let targetFrame = NSRect(x: x, y: y, width: targetWidth, height: targetHeight)
        // Adding/removing items while the shelf is open: smoothly resize, anchored to the docked edge
        // (left stays flush at visible.minX, right stays flush at visible.maxX).
        // Only animate between two EXPANDED widths (item added/removed while open); opening from the
        // compact frame must stay instant so the spit-out animation has room.
        let resizeWhileOpen = expanded
            && frameIsExpanded
            && lastAppliedWidth > compactWidth + 1
            && (abs(lastAppliedWidth - targetWidth) > 0.5 || abs(lastAppliedHeight - targetHeight) > 0.5)
            && panel.isVisible
            && panel.alphaValue > 0.01
        lastAppliedWidth = targetWidth
        lastAppliedHeight = targetHeight
        CatPointerTracker.currentScreenWidth = max(600.0, Double(screen.frame.width))
        if resizeWhileOpen {
            dropContainer.hostEdgeSide = edgeSide
            CatPointerTracker.panelFrame = targetFrame
            CatPointerTracker.edgeSide = edgeSide
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetFrame, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, !CatPointerTracker.carryActive, !self.store.isCarried else { return }
                    self.hostingView.frame = self.dropContainer.hostFrame(for: self.dropContainer.bounds.size)
                    self.hostingView.layoutSubtreeIfNeeded()
                    CatPointerTracker.panelFrame = self.panel.frame
                }
            }
            return
        }
        applyPanelFrame(targetFrame, edgeSide: edgeSide, display: true)
        CatPointerTracker.panelFrame = panel.frame
        CatPointerTracker.edgeSide = edgeSide
    }

    private func moveVertically(deltaY: CGFloat) {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        // Clamp the cat center using the expanded half-height so opening never shifts the cat.
        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        let center = min(
            max(frame.midY - deltaY, visible.minY + 12 + anchorHalf),
            visible.maxY - anchorHalf - 12
        )
        frame.origin.y = center - frame.height / 2.0
        panel.setFrame(frame, display: true)
        CatPointerTracker.panelFrame = panel.frame
    }

    private var dragSessionActive = false
    private var dragStartEdge: VoidEdgeSide = .left
    private var currentCarrySide: VoidEdgeSide = .left
    private var hasCrossedMidDuringDrag = false
    private var hasReachedFullCarry = false
    private var dragStartMouse: NSPoint = .zero
    private var dragStartScruffScreen: NSPoint = .zero
    private var dragDockedCanvasScruffY: CGFloat = 195
    private var dragDockedScruffInset: CGFloat = 14
    private var dragMaxCarry: Double = 0
    private var lastCarryMouse: NSPoint?
    private var lastCarryTime: TimeInterval = 0
    private var carryReleaseWork: DispatchWorkItem?
    private var carrySnapWork: DispatchWorkItem?
    private var freeFallTimer: Timer?
    private var freeFallReemergeWork: DispatchWorkItem?
    private var freeFallVelocityY: CGFloat = 0
    private var freeFallLastTick: TimeInterval = 0
    private var freeFallScreen: NSScreen?
    /// Monotonic token invalidated on every new drag, drop, or cancel so stale animation completions never collide.
    private var dragAnimationToken: Int = 0

    /// Horizontal distance from either left/right screen bezel within which releasing triggers
    /// the smooth edge-snap return; releasing further out in open desktop air drops the cat vertically!
    private static let edgeSnapThreshold: CGFloat = 160.0

    /// Canonical scruff inset from screen bezel & canvas Y at resting docked peek (`emerge = 0.36`).
    private func canonicalDockedScruffMetrics() -> (insetFromEdge: CGFloat, canvasY: CGFloat) {
        var restingPose = VoidCatPose(emerge: 0.36)
        restingPose.belly = CatPointerTracker.currentPose.belly
        restingPose.carry = 0
        let slotHead = VoidCatArtist.dockedHeadPoint(pose: restingPose)
        let skel0 = VoidCatBodySkeleton.build(pose: restingPose)
        let slotScruff = CGPoint(
            x: slotHead.x + (skel0.scruff.x - skel0.headCenter.x),
            y: slotHead.y + (skel0.scruff.y - skel0.headCenter.y)
        )
        let inset = CatPointerTracker.slotWidth - slotScruff.x
        let canvasY = (VoidCatCarryLayout.panelHeight - CatPointerTracker.slotHeight) / 2.0 + slotScruff.y
        return (inset, canvasY)
    }

    private func cancelFreeFall(restoreAlpha: Bool = true) {
        dragAnimationToken += 1
        carrySnapWork?.cancel()
        carrySnapWork = nil
        freeFallTimer?.invalidate()
        freeFallTimer = nil
        freeFallReemergeWork?.cancel()
        freeFallReemergeWork = nil
        freeFallScreen = nil
        CatPointerTracker.isFreeFalling = false
        CatPointerTracker.freeFallProgress = 0
        CatPointerTracker.holdEdgeHidden = false
        if restoreAlpha {
            panel.alphaValue = 1.0
        }
    }

    private func moveFreely(delta: CGSize) {
        let mouse = NSEvent.mouseLocation
        let targetScreen = dragSessionActive
            ? (screenContaining(mouse) ?? currentDockScreen ?? activeScreen)
            : (activeScreen ?? screenContaining(mouse))
        guard let screen = targetScreen else { return }
        if dragSessionActive {
            currentDockScreen = screen
        CatPointerTracker.currentScreenWidth = max(600.0, Double(screen.frame.width))
        store.setDockScreenID(Self.displayID(for: screen))
        }
        let visible = screen.visibleFrame
        carryReleaseWork?.cancel()
        carryReleaseWork = nil
        cancelFreeFall(restoreAlpha: true)

        if !dragSessionActive {
            currentDockScreen = screen
        CatPointerTracker.currentScreenWidth = max(600.0, Double(screen.frame.width))
        store.setDockScreenID(Self.displayID(for: screen))
            beginUnifiedDrag(in: visible)
        }
        updateUnifiedDrag(in: visible, screen: screen)
    }

    private func beginUnifiedDrag(in visible: NSRect) {
        dragSessionActive = true
        dragStartEdge = store.settings.edgeSide
        currentCarrySide = dragStartEdge
        hasCrossedMidDuringDrag = false
        hasReachedFullCarry = false
        dragMaxCarry = 0

        let mouse = NSEvent.mouseLocation
        dragStartMouse = mouse

        // Compute the cat's exact on-screen scruff coordinate in the current docked frame
        // so expanding to the 420×420 drag canvas produces a 0.0pt jump.
        var dockedPose = CatPointerTracker.currentPose
        dockedPose.carry = 0
        let slotHead = VoidCatArtist.dockedHeadPoint(pose: dockedPose)
        let skel0 = VoidCatBodySkeleton.build(pose: dockedPose)
        let slotScruff = CGPoint(
            x: slotHead.x + (skel0.scruff.x - skel0.headCenter.x),
            y: slotHead.y + (skel0.scruff.y - skel0.headCenter.y)
        )
        let scruffInsetFromEdge = CatPointerTracker.slotWidth - slotScruff.x
        let catCenterY = panel.frame.midY
        let scruffScreenX: CGFloat = dragStartEdge == .right
            ? (visible.maxX - scruffInsetFromEdge)
            : (visible.minX + scruffInsetFromEdge)
        let scruffScreenY: CGFloat = catCenterY + CatPointerTracker.slotHeight / 2.0 - slotScruff.y
        dragStartScruffScreen = NSPoint(x: scruffScreenX, y: scruffScreenY)

        let canonicalDocked = canonicalDockedScruffMetrics()
        dragDockedScruffInset = canonicalDocked.insetFromEdge

        let panelW = VoidCatCarryLayout.panelWidth
        let panelH = VoidCatCarryLayout.panelHeight
        let panelX = dragStartEdge == .right ? (visible.maxX - panelW) : visible.minX
        let panelY = catCenterY - panelH / 2.0
        let canonicalScruffX = panelW - scruffInsetFromEdge
        let canonicalScruffY = (panelH - CatPointerTracker.slotHeight) / 2.0 + slotScruff.y
        dragDockedCanvasScruffY = canonicalScruffY

        CatPointerTracker.carryFacingSide = dragStartEdge
        CatPointerTracker.carryAnchorSnapOverride = nil
        CatPointerTracker.carryCanvasScruff = CGPoint(x: canonicalScruffX, y: canonicalScruffY)
        CatPointerTracker.carryTarget = 0
        CatPointerTracker.carryVelocityX = 0
        CatPointerTracker.carryVelocityY = 0
        CatPointerTracker.carryVelocityTime = Date().timeIntervalSinceReferenceDate
        CatPointerTracker.carryActive = true
        lastCarryMouse = mouse
        lastCarryTime = Date().timeIntervalSinceReferenceDate
        if !store.isCarried { store.isCarried = true }

        let frame = NSRect(x: panelX, y: panelY, width: panelW, height: panelH)
        applyPanelFrame(frame, edgeSide: dragStartEdge, display: true)
        CatPointerTracker.panelFrame = panel.frame
    }

    private func updateUnifiedDrag(in visible: NSRect, screen: NSScreen) {
        let mouse = NSEvent.mouseLocation
        let now = Date().timeIntervalSinceReferenceDate
        if let last = lastCarryMouse {
            let dt = max(1.0 / 120.0, now - lastCarryTime)
            let vx = (mouse.x - last.x) / CGFloat(dt)
            let vy = (mouse.y - last.y) / CGFloat(dt)
            CatPointerTracker.carryVelocityX = CatPointerTracker.carryVelocityX * 0.55 + vx * 0.45
            CatPointerTracker.carryVelocityY = CatPointerTracker.carryVelocityY * 0.55 + vy * 0.45
            CatPointerTracker.carryVelocityTime = now
        }
        lastCarryMouse = mouse
        lastCarryTime = now

        let hasLeftNeighbor = hasAdjacentScreen(on: .left, of: screen)
        let hasRightNeighbor = hasAdjacentScreen(on: .right, of: screen)
        let hasNeighborOnStartSide = dragStartEdge == .left ? hasLeftNeighbor : hasRightNeighbor
        let pullDeltaX: CGFloat = hasNeighborOnStartSide
            ? abs(mouse.x - dragStartMouse.x)
            : (dragStartEdge == .left ? max(0, mouse.x - dragStartMouse.x) : max(0, dragStartMouse.x - mouse.x))
        // Small 10pt deadzone lets users slide the cat vertically along the starting edge without pulling it off;
        // pulling further continuously ramps carry 0 → 1 as the full body emerges from behind the bezel!
        var carryT = min(1.0, max(0.0, Double((pullDeltaX - 10.0) / 112.0)))
        if carryT >= 0.99 { hasReachedFullCarry = true }

        // Smoothly ease cursor grab offset down to 0 so by full lift the cursor pinches right on the scruff.
        let initialSmoothCarry = carryT * carryT * (3.0 - 2.0 * carryT)
        let offsetKeep: CGFloat = (hasReachedFullCarry || hasCrossedMidDuringDrag)
            ? 0
            : CGFloat(1.0 - initialSmoothCarry)
        let grabOffsetX = dragStartMouse.x - dragStartScruffScreen.x
        let grabOffsetY = dragStartMouse.y - dragStartScruffScreen.y

        var desiredX = mouse.x - grabOffsetX * offsetKeep
        var desiredY = mouse.y - grabOffsetY * offsetKeep

        // Only turn around once deliberately carried close to an OUTER screen bezel
        // (~225pt from the opposite edge, just outside the 210pt panel clamp so scruff stays centered
        // at x = 210 with 0.0pt drift, leaving the vast middle ~70% of the screen flip-free for shaking/dragging
        // and allowing smooth multi-monitor crossings over internal display seams!).
        let flipMargin = min(225.0, visible.width * 0.22)
        if hasReachedFullCarry || carryT > 0.65 {
            if currentCarrySide == .left && !hasRightNeighbor && desiredX > visible.maxX - flipMargin {
                currentCarrySide = .right
                hasCrossedMidDuringDrag = true
                CatPointerTracker.carryFacingSide = .right
            } else if currentCarrySide == .right && !hasLeftNeighbor && desiredX < visible.minX + flipMargin {
                currentCarrySide = .left
                hasCrossedMidDuringDrag = true
                CatPointerTracker.carryFacingSide = .left
            }
        }

        // Once crossed to the opposite outer bezel, approaching that bezel symmetrically eases carry 1 → 0
        // so the cat begins tilting horizontal and tucking behind the opposite edge as you bring it home!
        if hasCrossedMidDuringDrag {
            let currentEdgeIsOuter = currentCarrySide == .right ? !hasRightNeighbor : !hasLeftNeighbor
            if currentEdgeIsOuter {
                let distToCurrentEdge: CGFloat = currentCarrySide == .right
                    ? max(0, visible.maxX - desiredX)
                    : max(0, desiredX - visible.minX)
                carryT = min(1.0, max(0.0, Double((distToCurrentEdge - dragDockedScruffInset - 8.0) / 112.0)))
            } else {
                carryT = 1.0
            }
        }
        dragMaxCarry = max(dragMaxCarry, carryT)
        CatPointerTracker.carryTarget = carryT

        // Once the cat is actually pulled off the screen edge, cleanly collapse any open shelf so
        // it can never re-emerge with an expanded orbit trapped inside a compact 200×188 panel!
        if carryT >= 0.05 && (store.isShelfOpen || frameIsExpanded) {
            pendingShrink?.cancel()
            pendingShrink = nil
            frameIsExpanded = false
            if store.isShelfOpen {
                store.setShelfOpen(false)
            }
        }

        // Never push the cat deeper behind an OUTER bezel than its docked rest position,
        // while allowing seamless crossing over internal multi-monitor boundaries!
        if !hasCrossedMidDuringDrag {
            if dragStartEdge == .right {
                if !hasRightNeighbor { desiredX = min(desiredX, dragStartScruffScreen.x) }
                if !hasLeftNeighbor { desiredX = max(desiredX, visible.minX + dragDockedScruffInset) }
            } else {
                if !hasLeftNeighbor { desiredX = max(desiredX, dragStartScruffScreen.x) }
                if !hasRightNeighbor { desiredX = min(desiredX, visible.maxX - dragDockedScruffInset) }
            }
        } else {
            if !hasLeftNeighbor { desiredX = max(desiredX, visible.minX + dragDockedScruffInset) }
            if !hasRightNeighbor { desiredX = min(desiredX, visible.maxX - dragDockedScruffInset) }
        }

        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        if carryT < 0.05 && !hasCrossedMidDuringDrag {
            desiredY = min(
                max(desiredY, visible.minY + 12 + anchorHalf),
                visible.maxY - anchorHalf - 12
            )
        }

        let panelW = VoidCatCarryLayout.panelWidth
        let panelH = VoidCatCarryLayout.panelHeight
        let centerScruffX = VoidCatCarryLayout.scruff.x

        // Symmetric panel clamping against OUTER bezels; across internal multi-monitor seams,
        // let the panel glide freely centered on the scruff so the cat passes cleanly into the next display!
        let minPanelX = hasLeftNeighbor ? -CGFloat.greatestFiniteMagnitude : visible.minX
        let maxPanelX = hasRightNeighbor ? CGFloat.greatestFiniteMagnitude : max(visible.minX, visible.maxX - panelW)
        let panelX = min(max(desiredX - centerScruffX, minPanelX), maxPanelX)
        let visualScruffXInPanel = desiredX - panelX
        let canvasScruffX = currentCarrySide == .left
            ? (panelW - visualScruffXInPanel)
            : visualScruffXInPanel

        let smoothCarry = carryT * carryT * (3.0 - 2.0 * carryT)
        let dockedCanvasY = hasCrossedMidDuringDrag
            ? canonicalDockedScruffMetrics().canvasY
            : dragDockedCanvasScruffY
        let canvasScruffY = dockedCanvasY
            + (VoidCatCarryLayout.scruff.y - dockedCanvasY) * CGFloat(smoothCarry)
        let panelY = desiredY + canvasScruffY - panelH

        CatPointerTracker.carryCanvasScruff = CGPoint(x: canvasScruffX, y: canvasScruffY)
        let frame = NSRect(x: panelX, y: panelY, width: panelW, height: panelH)
        applyPanelFrame(frame, edgeSide: currentCarrySide, display: true)
        CatPointerTracker.panelFrame = panel.frame
    }

    private func finishUnifiedDragAndSnap() {
        let releaseScreen = screenContaining(NSEvent.mouseLocation) ?? currentDockScreen ?? activeScreen
        guard let screen = releaseScreen else {
            dragSessionActive = false
            CatPointerTracker.carryActive = false
            CatPointerTracker.carryTarget = 0
            store.isCarried = false
            return
        }
        currentDockScreen = screen
        CatPointerTracker.currentScreenWidth = max(600.0, Double(screen.frame.width))
        store.setDockScreenID(Self.displayID(for: screen))
        let visible = screen.visibleFrame
        let releaseVelY = CatPointerTracker.carryVelocityY
        dragSessionActive = false
        CatPointerTracker.carryVelocityX = 0
        CatPointerTracker.carryVelocityY = 0
        lastCarryMouse = nil
        carryReleaseWork?.cancel()
        carryReleaseWork = nil

        let panelW = VoidCatCarryLayout.panelWidth
        let panelH = VoidCatCarryLayout.panelHeight
        let livePose = CatPointerTracker.currentPose
        let curAnchorX = CGFloat(livePose.carryAnchorX)
        let curAnchorY = CGFloat(livePose.carryAnchorY)
        let curScaleX = CGFloat(livePose.facingScaleX)
        let visualScruffX = panelW / 2.0 + curScaleX * (curAnchorX - panelW / 2.0)
        let scruffScreenX = panel.frame.minX + visualScruffX
        let scruffScreenY = panel.frame.maxY - curAnchorY

        let distToLeft = max(0, scruffScreenX - visible.minX)
        let distToRight = max(0, visible.maxX - scruffScreenX)
        let nearestEdgeDist = min(distToLeft, distToRight)
        let targetSide: VoidEdgeSide = distToLeft <= distToRight ? .left : .right

        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        let clampedCenterY = min(
            max(scruffScreenY, visible.minY + 12 + anchorHalf),
            visible.maxY - anchorHalf - 12
        )
        let ratio = Double((clampedCenterY - visible.minY) / max(visible.height, 1))

        // Pure vertical edge slide with no pull-out: restore docked panel immediately with zero stutter.
        if dragMaxCarry < 0.05 && targetSide == dragStartEdge {
            store.setVerticalRatio(ratio)
            store.setEdgeSide(targetSide)
            CatPointerTracker.edgeSide = targetSide
            CatPointerTracker.carryTarget = 0
            CatPointerTracker.carryActive = false
            store.isCarried = false
            frameIsExpanded = store.isShelfOpen
            layoutPanel(expanded: store.isShelfOpen, edgeSide: targetSide, on: screen)
            return
        }

        // Released out in open desktop air (not near either left or right screen bezel):
        // drop vertically under gravity until it vanishes off the bottom, then pop back out from the side!
        if nearestEdgeDist > Self.edgeSnapThreshold && dragMaxCarry >= 0.35 {
            // Preserve current facing while plummeting (zero mid-air flip on drop).
            CatPointerTracker.carryFacingSide = currentCarrySide
            startFreeFallDrop(
                screen: screen,
                targetSide: targetSide,
                targetVerticalRatio: ratio,
                initialVelocityY: releaseVelY
            )
            return
        }

        // Released near a screen edge (same side OR opposite side!):
        // Keep the cat facing the target side seamlessly via facingScaleX (no 1-frame flip!),
        // snap panel X flush with the target bezel with 0.0pt visual teleport via carryAnchorSnapOverride,
        // and let the 60fps springs curl the cat horizontal and glide smoothly into its docked slot!
        dragAnimationToken += 1
        let snapToken = dragAnimationToken
        freeFallScreen = screen
        currentCarrySide = targetSide
        CatPointerTracker.carryFacingSide = targetSide

        let dockedMetrics = canonicalDockedScruffMetrics()
        let targetDockedAnchor = CGPoint(
            x: panelW - dockedMetrics.insetFromEdge,
            y: dockedMetrics.canvasY
        )

        let snapPanelX: CGFloat = targetSide == .left ? visible.minX : (visible.maxX - panelW)
        let finalSnapY = clampedCenterY - panelH / 2.0
        let startSnapY = panel.frame.origin.y
        let startSnapFrame = NSRect(x: snapPanelX, y: startSnapY, width: panelW, height: panelH)
        let finalSnapFrame = NSRect(x: snapPanelX, y: finalSnapY, width: panelW, height: panelH)

        let visualXInSnap = scruffScreenX - snapPanelX
        let startCanonicalX = targetSide == .left ? (panelW - visualXInSnap) : visualXInSnap
        let startCanvasY = startSnapFrame.maxY - scruffScreenY

        applyPanelFrame(startSnapFrame, edgeSide: targetSide, display: true)
        CatPointerTracker.panelFrame = panel.frame
        CatPointerTracker.carryAnchorSnapOverride = CGPoint(x: startCanonicalX, y: startCanvasY)
        CatPointerTracker.carryTarget = 0
        CatPointerTracker.carryCanvasScruff = targetDockedAnchor

        if abs(finalSnapY - startSnapY) > 0.5 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.30
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(finalSnapFrame, display: true)
            }
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.dragSessionActive, snapToken == self.dragAnimationToken else { return }
            self.carrySnapWork = nil
            let targetScreen = self.freeFallScreen
            self.freeFallScreen = nil
            self.store.setVerticalRatio(ratio)
            self.store.setEdgeSide(targetSide)
            CatPointerTracker.edgeSide = targetSide
            CatPointerTracker.carryActive = false
            self.store.isCarried = false
            let shouldExpand = self.store.isShelfOpen
            self.frameIsExpanded = shouldExpand
            self.layoutPanel(expanded: shouldExpand, edgeSide: targetSide, on: targetScreen)
            self.updatePointerPassthrough()
        }
        carrySnapWork = work
        panel.ignoresMouseEvents = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: work)
    }

    private func startFreeFallDrop(
        screen: NSScreen,
        targetSide: VoidEdgeSide,
        targetVerticalRatio: Double,
        initialVelocityY: CGFloat
    ) {
        cancelFreeFall(restoreAlpha: true)
        let fallToken = dragAnimationToken
        freeFallScreen = screen
        pendingShrink?.cancel()
        pendingShrink = nil
        frameIsExpanded = false
        if store.isShelfOpen {
            store.setShelfOpen(false)
        }
        CatPointerTracker.isFreeFalling = true
        CatPointerTracker.freeFallProgress = 0
        CatPointerTracker.carryTarget = 1.0
        panel.ignoresMouseEvents = true
        if store.settings.soundEnabled {
            SoundSynthesizer.shared.playFall()
        }

        // Crisp initial drop velocity: tiny comedic apex if flicked up, immediate drop if let go still/down.
        freeFallVelocityY = initialVelocityY > 90
            ? min(150, initialVelocityY * 0.16)
            : min(-140, max(-420, initialVelocityY * 0.35))
        freeFallLastTick = Date().timeIntervalSinceReferenceDate

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepFreeFall(
                    fallToken: fallToken,
                    targetSide: targetSide,
                    targetVerticalRatio: targetVerticalRatio
                )
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        freeFallTimer = timer
    }

    private func stepFreeFall(
        fallToken: Int,
        targetSide: VoidEdgeSide,
        targetVerticalRatio: Double
    ) {
        guard CatPointerTracker.isFreeFalling,
              !dragSessionActive,
              fallToken == dragAnimationToken,
              let screen = freeFallScreen ?? activeScreen else {
            cancelFreeFall(restoreAlpha: true)
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        let dt = CGFloat(min(max(now - freeFallLastTick, 1.0 / 120.0), 1.0 / 24.0))
        freeFallLastTick = now

        // Pure vertical gravity acceleration (zero horizontal drift).
        freeFallVelocityY -= 3800.0 * dt
        var frame = panel.frame
        frame.origin.y += freeFallVelocityY * dt
        panel.setFrame(frame, display: true)
        CatPointerTracker.panelFrame = frame
        CatPointerTracker.freeFallProgress = Double(min(1.0, abs(freeFallVelocityY) / 1400.0))

        // Cat's ear tips sit ~24pt below frame.maxY; fade smoothly across the final 56pt at the display bottom
        // so it disappears cleanly even if a secondary monitor sits directly beneath this display.
        let screenBottomY = screen.frame.minY
        let earTopY = frame.maxY - 24.0
        if earTopY < screenBottomY + 56.0 {
            let remaining = max(0.0, (earTopY - screenBottomY) / 56.0)
            panel.alphaValue = remaining
        }

        if earTopY <= screenBottomY {
            finishFreeFallAndReemerge(
                screen: screen,
                fallToken: fallToken,
                targetSide: targetSide,
                targetVerticalRatio: targetVerticalRatio
            )
        }
    }

    private func finishFreeFallAndReemerge(
        screen: NSScreen,
        fallToken: Int,
        targetSide: VoidEdgeSide,
        targetVerticalRatio: Double
    ) {
        freeFallTimer?.invalidate()
        freeFallTimer = nil
        freeFallScreen = screen

        // Phase 2: Completely vanished into the void while we silently reposition behind the target side edge.
        // Ensure shelf is closed BEFORE clearing isCarried so orbitLayer never mounts inside the compact frame!
        panel.alphaValue = 0.0
        pendingShrink?.cancel()
        pendingShrink = nil
        frameIsExpanded = false
        if store.isShelfOpen {
            store.setShelfOpen(false)
        }
        CatPointerTracker.isFreeFalling = false
        CatPointerTracker.freeFallProgress = 0
        CatPointerTracker.holdEdgeHidden = true
        CatPointerTracker.carryActive = false
        CatPointerTracker.carryTarget = 0
        store.isCarried = false

        store.setVerticalRatio(targetVerticalRatio)
        store.setEdgeSide(targetSide)
        CatPointerTracker.edgeSide = targetSide
        layoutPanel(expanded: false, edgeSide: targetSide, on: screen)

        // Phase 3: After a short comedic beat, pop freshly back out from behind the side screen edge!
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  !self.dragSessionActive,
                  !self.store.isCarried,
                  fallToken == self.dragAnimationToken else { return }
            self.freeFallReemergeWork = nil
            let targetScreen = self.freeFallScreen
            self.freeFallScreen = nil
            CatPointerTracker.holdEdgeHidden = false
            CatPointerTracker.reemergeToken += 1
            // Re-sync panel frame in case shelf state or screen bounds shifted during the void pause.
            let shouldExpand = self.store.isShelfOpen
            self.frameIsExpanded = shouldExpand
            self.layoutPanel(expanded: shouldExpand, edgeSide: self.store.settings.edgeSide, on: targetScreen)
            self.panel.alphaValue = 1.0
            self.updatePointerPassthrough()
        }
        freeFallReemergeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func persistAndSnapToNearestEdge() {
        if dragSessionActive || CatPointerTracker.carryActive || store.isCarried {
            finishUnifiedDragAndSnap()
            return
        }
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame

        let catCenterX: CGFloat
        if store.settings.edgeSide == .right {
            catCenterX = frame.maxX - CatPointerTracker.slotWidth / 2.0
        } else {
            catCenterX = frame.minX + CatPointerTracker.slotWidth / 2.0
        }
        let targetSide: VoidEdgeSide = catCenterX < visible.midX ? .left : .right

        let centerY = frame.midY
        let ratio = Double((centerY - visible.minY) / max(visible.height, 1))
        store.setVerticalRatio(ratio)
        store.setEdgeSide(targetSide)

        let targetWidth = frameIsExpanded ? currentExpandedWidth : compactWidth
        let targetHeight = frameIsExpanded ? currentExpandedHeight : compactHeight
        let snapX: CGFloat = targetSide == .left ? visible.minX : (visible.maxX - targetWidth)
        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        let clampedCenterY = min(
            max(centerY, visible.minY + 12 + anchorHalf),
            visible.maxY - anchorHalf - 12
        )
        let targetFrame = NSRect(
            x: snapX,
            y: clampedCenterY - targetHeight / 2.0,
            width: targetWidth,
            height: targetHeight
        )
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(targetFrame, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.dropContainer.hostEdgeSide = targetSide
                self.hostingView.frame = self.dropContainer.hostFrame(for: self.dropContainer.bounds.size)
                CatPointerTracker.panelFrame = self.panel.frame
                CatPointerTracker.edgeSide = targetSide
            }
        }
    }
}
