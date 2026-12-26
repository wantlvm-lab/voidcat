import AppKit
import SwiftUI
import VoidCatCore

@MainActor
enum VoidDragCoordinator {
    /// True while a drag originated from inside VoidCat so our own edge panel ignores it.
    static var isInternalDrag = false
}

/// Wraps a SwiftUI view in an AppKit NSDraggingSource so Finder, X, WeChat, Slack, Cursor,
/// and web browsers receive genuine file URLs, images, URLs, or text when dragged out.
struct NativeDragSource<Content: View>: NSViewRepresentable {
    let items: [VoidItem]
    let onDragCompleted: () -> Void
    let onDoubleClick: (() -> Void)?
    @ViewBuilder let content: () -> Content

    init(
        items: [VoidItem],
        onDragCompleted: @escaping () -> Void,
        onDoubleClick: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.items = items
        self.onDragCompleted = onDragCompleted
        self.onDoubleClick = onDoubleClick
        self.content = content
    }

    func makeNSView(context: Context) -> DraggableHostingContainer<Content> {
        let view = DraggableHostingContainer(rootView: content())
        view.items = items
        view.onDragCompleted = onDragCompleted
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DraggableHostingContainer<Content>, context: Context) {
        nsView.update(rootView: content())
        nsView.items = items
        nsView.onDragCompleted = onDragCompleted
        nsView.onDoubleClick = onDoubleClick
    }
}

final class DraggableHostingContainer<Content: View>: NSView, NSDraggingSource {
    var items: [VoidItem] = []
    var onDragCompleted: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private let hostingView: NSHostingView<Content>
    private var mouseDownLocation: NSPoint?
    private var hasStartedDrag = false

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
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
        mouseDownLocation = nil
        hasStartedDrag = false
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
