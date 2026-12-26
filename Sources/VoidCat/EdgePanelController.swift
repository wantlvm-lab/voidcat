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

@MainActor
final class EdgePanelController {
    private let store: VoidStore
    private let panel: NonActivatingEdgePanel
    private let dropContainer: EdgeDropContainerView
    private let hostingView: NSHostingView<EdgeShelfRootView>
    private var cancellables: Set<AnyCancellable> = []

    private let compactWidth: CGFloat = EdgeShelfRootView.compactPanelWidth
    private let expandedWidth: CGFloat = EdgeShelfRootView.expandedPanelWidth
    private let compactHeight: CGFloat = EdgeShelfRootView.compactPanelHeight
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
                self?.moveVertically(deltaY: deltaY)
            },
            onVerticalDragEnded: { [weak self] in
                self?.persistCurrentVerticalRatio()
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
        observeStore()
        layoutPanel(isShelfOpen: store.isShelfOpen, edgeSide: store.settings.edgeSide)
    }

    func show() {
        layoutPanel(isShelfOpen: store.isShelfOpen, edgeSide: store.settings.edgeSide)
        panel.orderFrontRegardless()
    }

    private func observeStore() {
        // CRITICAL: @Published emits during willSet; always use the emitted values
        // rather than re-reading store.isShelfOpen / store.settings.edgeSide inside sink.
        Publishers.CombineLatest(
            store.$isShelfOpen.removeDuplicates(),
            store.$settings.map(\.edgeSide).removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] isOpen, edgeSide in
            self?.layoutPanel(isShelfOpen: isOpen, edgeSide: edgeSide)
        }
        .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.layoutPanel(isShelfOpen: self.store.isShelfOpen, edgeSide: self.store.settings.edgeSide)
            }
            .store(in: &cancellables)
    }

    private var activeScreen: NSScreen? {
        panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func layoutPanel(isShelfOpen: Bool, edgeSide: VoidEdgeSide) {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        let targetWidth = isShelfOpen ? expandedWidth : compactWidth
        let targetHeight = isShelfOpen ? expandedHeight : compactHeight

        let x: CGFloat
        switch edgeSide {
        case .right:
            x = visible.maxX - targetWidth
        case .left:
            x = visible.minX
        }

        let centerY = visible.minY + visible.height * CGFloat(store.settings.verticalRatio)
        let clampedY = min(
            max(centerY - targetHeight / 2.0, visible.minY + 12),
            visible.maxY - targetHeight - 12
        )

        let targetFrame = NSRect(x: x, y: clampedY, width: targetWidth, height: targetHeight)
        panel.setFrame(targetFrame, display: true)
        hostingView.frame = dropContainer.bounds
    }

    private func moveVertically(deltaY: CGFloat) {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        let newY = min(
            max(frame.origin.y - deltaY, visible.minY + 12),
            visible.maxY - frame.height - 12
        )
        frame.origin.y = newY
        panel.setFrame(frame, display: true)
    }

    private func persistCurrentVerticalRatio() {
        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame
        let centerY = panel.frame.midY
        let ratio = Double((centerY - visible.minY) / max(visible.height, 1))
        store.setVerticalRatio(ratio)
    }
}
