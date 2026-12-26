import AppKit
import Combine
import SwiftUI
import VoidCatCore

private final class NonActivatingEdgePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class EdgeDropContainerView: NSView {
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onPerformDrop: ((NSPasteboard) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if VoidDragCoordinator.isInternalDrag {
            return []
        }
        onDragEntered?()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if VoidDragCoordinator.isInternalDrag {
            return []
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !VoidDragCoordinator.isInternalDrag
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !VoidDragCoordinator.isInternalDrag else { return false }
        let accepted = onPerformDrop?(sender.draggingPasteboard) ?? false
        onDragExited?()
        return accepted
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }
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
    /// Stacked deck (default) vs horizontal spread; drives the expanded panel width.
    private var layoutStacked: Bool = true
    private var lastAppliedWidth: CGFloat = 0
    private var lastAppliedHeight: CGFloat = 0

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
        // CRITICAL: Prevent NSHostingView from fighting or overriding NSPanel.setFrame
        // (which previously pushed the cat off the right edge of the screen when content resized).
        hostingView.sizingOptions = []
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        self.hostingView = hostingView

        container.onDragEntered = { [weak store] in
            Task { @MainActor in
                store?.isDragTargeted = true
            }
        }
        container.onDragExited = { [weak store] in
            Task { @MainActor in
                store?.isDragTargeted = false
            }
        }
        container.onPerformDrop = { [weak store] pb in
            store?.swallow(pasteboard: pb) ?? false
        }

        panel.contentView = container
        layoutItemCount = store.items.count
        layoutStacked = store.isShelfStacked
        observeStore()
        installOutsideClickMonitor()
        installScrollMonitor()
        frameIsExpanded = store.isShelfOpen
        layoutPanel(expanded: frameIsExpanded, edgeSide: store.settings.edgeSide)
    }

    /// Expanded width hugs the actual number of cards, so 0–2 items never leave a huge invisible
    /// click-blocking strip of transparent panel next to the cat.
    static func expandedWidth(for itemCount: Int, stacked: Bool = true) -> CGFloat {
        EdgeShelfRootView.expandedPanelWidth(for: itemCount, stacked: stacked)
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
        layoutPanel(expanded: frameIsExpanded, edgeSide: store.settings.edgeSide)
        panel.orderFrontRegardless()
    }

    func hide() {
        if store.isShelfOpen {
            store.setShelfOpen(false)
        }
        panel.orderOut(nil)
    }

    private func observeStore() {
        // CRITICAL: @Published emits during willSet; always use the emitted values
        // rather than re-reading store.isShelfOpen / store.settings.edgeSide inside sink.
        Publishers.CombineLatest4(
            store.$isShelfOpen.removeDuplicates(),
            store.$settings.map(\.edgeSide).removeDuplicates(),
            store.$items.map(\.count).removeDuplicates(),
            store.$isShelfStacked.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] isOpen, edgeSide, itemCount, stacked in
            guard let self else { return }
            self.layoutItemCount = itemCount
            self.layoutStacked = stacked
            self.updatePanelLayout(isShelfOpen: isOpen, edgeSide: edgeSide)
        }
        .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.layoutPanel(expanded: self.frameIsExpanded, edgeSide: self.store.settings.edgeSide)
            }
            .store(in: &cancellables)
    }

    private var activeScreen: NSScreen? {
        panel.screen ?? NSScreen.main ?? NSScreen.screens.first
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

    private func layoutPanel(expanded: Bool, edgeSide: VoidEdgeSide) {
        guard let screen = activeScreen else { return }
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
        lastAppliedWidth = targetWidth
        lastAppliedHeight = targetHeight
        if resizeWhileOpen {
            CatPointerTracker.panelFrame = targetFrame
            CatPointerTracker.edgeSide = edgeSide
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetFrame, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.hostingView.frame = self.dropContainer.bounds
                    CatPointerTracker.panelFrame = self.panel.frame
                }
            }
            return
        }
        panel.setFrame(targetFrame, display: true)
        hostingView.frame = dropContainer.bounds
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

    private func moveFreely(delta: CGSize) {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        let anchorHalf = max(expandedHeight, compactHeight) / 2.0
        let newCenterY = min(
            max(frame.midY + delta.height, visible.minY + 12 + anchorHalf),
            visible.maxY - anchorHalf - 12
        )
        let newX = min(
            max(frame.origin.x + delta.width, visible.minX),
            visible.maxX - frame.width
        )
        frame.origin.x = newX
        frame.origin.y = newCenterY - frame.height / 2.0
        panel.setFrame(frame, display: true)
        CatPointerTracker.panelFrame = panel.frame
    }

    private func persistAndSnapToNearestEdge() {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame

        // Determine where the cat slot center sits horizontally to pick left or right edge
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

        // Smooth magnetic snap to the chosen screen edge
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
                self.hostingView.frame = self.dropContainer.bounds
                CatPointerTracker.panelFrame = self.panel.frame
                CatPointerTracker.edgeSide = targetSide
            }
        }
    }
}
