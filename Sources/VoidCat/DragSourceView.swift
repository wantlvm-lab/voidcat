import AppKit
import SwiftUI
import VoidCatCore

@MainActor
enum VoidDragCoordinator {
    /// True while a drag originated from inside VoidCat so our own edge panel ignores it.
    static var isInternalDrag = false
}

/// Drag source wrapper. In headless snapshot mode (ImageRenderer cannot draw NSViewRepresentable and
/// would show a yellow placeholder), the SwiftUI content is rendered directly so snapshots show the
/// real miniature images, paper notes and file icons.
struct NativeDragSource<Content: View>: View {
    let items: [VoidItem]
    let onDragCompleted: () -> Void
    let onClick: (() -> Void)?
    let onDoubleClick: (() -> Void)?
    let passesThroughTopTrailingActions: Bool
    let content: () -> Content

    init(
        items: [VoidItem],
        onDragCompleted: @escaping () -> Void,
        onClick: (() -> Void)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        passesThroughTopTrailingActions: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.items = items
        self.onDragCompleted = onDragCompleted
        self.onClick = onClick
        self.onDoubleClick = onDoubleClick
        self.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        self.content = content
    }

    var body: some View {
        if CatPointerTracker.headless {
            content()
        } else {
            NativeDragSourceRepresentable(
                items: items,
                onDragCompleted: onDragCompleted,
                onClick: onClick,
                onDoubleClick: onDoubleClick,
                passesThroughTopTrailingActions: passesThroughTopTrailingActions,
                content: content
            )
        }
    }
}

/// Wraps a SwiftUI view in an AppKit NSDraggingSource so Finder, X, WeChat, Slack, Cursor,
/// and web browsers receive genuine file URLs, images, URLs, or text when dragged out.
struct NativeDragSourceRepresentable<Content: View>: NSViewRepresentable {
    let items: [VoidItem]
    let onDragCompleted: () -> Void
    let onClick: (() -> Void)?
    let onDoubleClick: (() -> Void)?
    /// When true, the top-trailing action zone lets clicks pass through to SwiftUI overlay buttons
    /// while the pointer is over the card (the hover action pill lives there).
    let passesThroughTopTrailingActions: Bool
    @ViewBuilder let content: () -> Content

    init(
        items: [VoidItem],
        onDragCompleted: @escaping () -> Void,
        onClick: (() -> Void)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        passesThroughTopTrailingActions: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.items = items
        self.onDragCompleted = onDragCompleted
        self.onClick = onClick
        self.onDoubleClick = onDoubleClick
        self.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        self.content = content
    }

    func makeNSView(context: Context) -> DraggableHostingContainer<Content> {
        let view = DraggableHostingContainer(rootView: content())
        view.items = items
        view.onDragCompleted = onDragCompleted
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        return view
    }

    func updateNSView(_ nsView: DraggableHostingContainer<Content>, context: Context) {
        nsView.update(rootView: content())
        nsView.items = items
        nsView.onDragCompleted = onDragCompleted
        nsView.onClick = onClick
        nsView.onDoubleClick = onDoubleClick
        nsView.passesThroughTopTrailingActions = passesThroughTopTrailingActions
    }
}

final class DraggableHostingContainer<Content: View>: NSView, NSDraggingSource {
    var items: [VoidItem] = []
    var onDragCompleted: (() -> Void)?
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var passesThroughTopTrailingActions = false

    /// Top-trailing zone (in points) reserved for the hover action pill.
    /// Matches ShelfCardView's hover action capsule: image cards show 4 buttons (22pt each,
    /// 2pt spacing, 3pt padding) inset 6pt from the top-trailing corner, plus a little slack.
    /// Width 4*22 + 3*2 + 2*3 + 6 + 8 = 110, height 22 + 2*3 + 6 + 8 = 42.
    static var actionZoneSize: NSSize { NSSize(width: 24, height: 24) }
    private var pointerInside = false
    private var hoverTrackingArea: NSTrackingArea?

    private let hostingView: NSHostingView<Content>
    private var mouseDownLocation: NSPoint?
    private var hasStartedDrag = false

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        // Keep the AppKit container fully transparent so the Liquid Glass background drawn by the
        // SwiftUI parent (behind this representable) and the card content stay crisp and unobscured.
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.wantsLayer = true
        hostingView.layer?.isOpaque = false
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(rootView: Content) {
        hostingView.rootView = rootView
    }

    override var isOpaque: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard passesThroughTopTrailingActions, pointerInside, !hasStartedDrag else {
            return super.hitTest(point)
        }
        let local = convert(point, from: superview)
        let zone = NSRect(
            x: bounds.maxX - Self.actionZoneSize.width,
            y: isFlipped ? bounds.minY : bounds.maxY - Self.actionZoneSize.height,
            width: Self.actionZoneSize.width,
            height: Self.actionZoneSize.height
        )
        if zone.contains(local) {
            // Let the SwiftUI hover action buttons (drawn by the parent hosting view) receive the click.
            return nil
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        hasStartedDrag = false
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !hasStartedDrag, !items.isEmpty else { return }
        let current = convert(event.locationInWindow, from: nil)
        if let start = mouseDownLocation {
            let dist = hypot(current.x - start.x, current.y - start.y)
            guard dist >= 4 else { return }
        }
        hasStartedDrag = true
        startDragSession(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let wasClick = !hasStartedDrag && mouseDownLocation != nil
        mouseDownLocation = nil
        hasStartedDrag = false
        if wasClick && event.clickCount == 1 {
            onClick?()
        }
    }

    private func startDragSession(with event: NSEvent) {
        let snapshot = makeSnapshotImage()
        var draggingItems: [NSDraggingItem] = []

        for (index, item) in items.enumerated() {
            guard let pbItem = makePasteboardItem(for: item) else { continue }
            let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
            let offset = CGFloat(min(index, 4)) * 5.0
            let frame = NSRect(
                x: offset,
                y: offset,
                width: max(bounds.width, 80),
                height: max(bounds.height, 60)
            )
            dragItem.setDraggingFrame(frame, contents: snapshot)
            draggingItems.append(dragItem)
        }

        guard !draggingItems.isEmpty else { return }
        VoidDragCoordinator.isInternalDrag = true
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    private func makePasteboardItem(for item: VoidItem) -> NSPasteboardItem? {
        let pb = NSPasteboardItem()
        switch item.kind {
        case .file:
            guard let url = item.fileURL else { return nil }
            pb.setString(url.absoluteString, forType: .fileURL)
            pb.setString(url.path, forType: .string)
            return pb
        case .image:
            guard let url = item.fileURL else { return nil }
            pb.setString(url.absoluteString, forType: .fileURL)
            if let data = try? Data(contentsOf: url) {
                if VoidGIF.isGIF(data) {
                    // Export the original animation; a static TIFF could be chosen by the receiver.
                    pb.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
                    return pb
                }
                if url.pathExtension.lowercased() == "png" {
                    pb.setData(data, forType: .png)
                }
                if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                    pb.setData(tiff, forType: .tiff)
                }
            }
            return pb
        case .url:
            guard let urlStr = item.urlString else { return nil }
            pb.setString(urlStr, forType: .URL)
            pb.setString(urlStr, forType: .string)
            return pb
        case .text:
            let text = item.textContent ?? item.title
            pb.setString(text, forType: .string)
            return pb
        }
    }

    private func makeSnapshotImage() -> NSImage {
        let rep = bitmapImageRepForCachingDisplay(in: bounds)
        let image = NSImage(size: bounds.size)
        if let rep {
            cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        return image
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        return context == .outsideApplication ? [.copy, .move, .link] : .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        VoidDragCoordinator.isInternalDrag = false
        if operation != [] {
            onDragCompleted?()
        }
    }
}
