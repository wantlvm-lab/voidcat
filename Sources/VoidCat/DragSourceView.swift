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
    let onCommandClick: (() -> Void)?
    let onDoubleClick: (() -> Void)?
    let passesThroughTopTrailingActions: Bool
    let useItemPreviews: Bool
    let content: () -> Content

    init(
        items: [VoidItem],
        onDragCompleted: @escaping () -> Void,
        onClick: (() -> Void)? = nil,
        onCommandClick: (() -> Void)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        passesThroughTopTrailingActions: Bool = false,
        useItemPreviews: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.items = items
        self.onDragCompleted = onDragCompleted
        self.onClick = onClick
        self.onCommandClick = onCommandClick
        self.onDoubleClick = onDoubleClick
        self.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        self.useItemPreviews = useItemPreviews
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
                onCommandClick: onCommandClick,
                onDoubleClick: onDoubleClick,
                passesThroughTopTrailingActions: passesThroughTopTrailingActions,
                useItemPreviews: useItemPreviews,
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
    let onCommandClick: (() -> Void)?
    let onDoubleClick: (() -> Void)?
    /// When true, the top-trailing action zone lets clicks pass through to SwiftUI overlay buttons
    /// while the pointer is over the card (the hover action pill lives there).
    let passesThroughTopTrailingActions: Bool
    let useItemPreviews: Bool
    @ViewBuilder let content: () -> Content

    init(
        items: [VoidItem],
        onDragCompleted: @escaping () -> Void,
        onClick: (() -> Void)? = nil,
        onCommandClick: (() -> Void)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        passesThroughTopTrailingActions: Bool = false,
        useItemPreviews: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.items = items
        self.onDragCompleted = onDragCompleted
        self.onClick = onClick
        self.onCommandClick = onCommandClick
        self.onDoubleClick = onDoubleClick
        self.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        self.useItemPreviews = useItemPreviews
        self.content = content
    }

    func makeNSView(context: Context) -> DraggableHostingContainer<Content> {
        let view = DraggableHostingContainer(rootView: content())
        view.items = items
        view.onDragCompleted = onDragCompleted
        view.onClick = onClick
        view.onCommandClick = onCommandClick
        view.onDoubleClick = onDoubleClick
        view.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        view.useItemPreviews = useItemPreviews
        return view
    }

    func updateNSView(_ nsView: DraggableHostingContainer<Content>, context: Context) {
        nsView.update(rootView: content())
        nsView.items = items
        nsView.onDragCompleted = onDragCompleted
        nsView.onClick = onClick
        nsView.onCommandClick = onCommandClick
        nsView.onDoubleClick = onDoubleClick
        nsView.passesThroughTopTrailingActions = passesThroughTopTrailingActions
        nsView.useItemPreviews = useItemPreviews
    }
}

final class DraggableHostingContainer<Content: View>: NSView, NSDraggingSource {
    var items: [VoidItem] = []
    var onDragCompleted: (() -> Void)?
    var onClick: (() -> Void)?
    var onCommandClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var passesThroughTopTrailingActions = false
    var useItemPreviews = false

    /// Top-trailing (or top-leading in RTL) zone reserved for the compact 20×20 hover remove button.
    static var actionZoneSize: NSSize { NSSize(width: 24, height: 24) }
    private var pointerInside = false
    private var hoverTrackingArea: NSTrackingArea?
    private var activeDataProviders: [LazyImagePasteboardProvider] = []

    private let hostingView: NSHostingView<Content>
    private var mouseDownLocation: NSPoint?
    private var mouseDownHadCommand = false
    private var hasStartedDrag = false

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        // Keep the AppKit container fully transparent & unclipped so custom comic outlines/shadows
        // never get clipped into a faint rectangular box inside the transparent edge NSPanel.
        clipsToBounds = false
        wantsLayer = true
        layer?.isOpaque = false
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.clipsToBounds = false
        hostingView.wantsLayer = true
        hostingView.layer?.isOpaque = false
        hostingView.layer?.masksToBounds = false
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
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let zone = NSRect(
            x: isRTL ? bounds.minX : bounds.maxX - Self.actionZoneSize.width,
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
        mouseDownHadCommand = event.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.command)
        hasStartedDrag = false
        if event.clickCount == 2 && !mouseDownHadCommand {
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
        let hadCommand = mouseDownHadCommand
        mouseDownLocation = nil
        mouseDownHadCommand = false
        hasStartedDrag = false
        guard wasClick else { return }
        if hadCommand {
            onCommandClick?()
        } else if event.clickCount == 1 {
            onClick?()
        }
    }

    private func startDragSession(with event: NSEvent) {
        let shouldSynthesizeItemPreviews = useItemPreviews || items.count > 1
        let singleSnapshot = shouldSynthesizeItemPreviews ? nil : makeSnapshotImage()
        let anchor = mouseDownLocation ?? NSPoint(x: bounds.midX, y: bounds.midY)
        var draggingItems: [NSDraggingItem] = []

        let isBatchDrag = items.count > 1
        activeDataProviders.removeAll()
        for (index, item) in items.enumerated() {
            guard let pbItem = makePasteboardItem(for: item, isBatchDrag: isBatchDrag) else { continue }
            let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
            if shouldSynthesizeItemPreviews {
                let (previewImage, previewSize) = Self.makeBatchDragPreview(for: item)
                let stackIndex = CGFloat(min(index, 3))
                let frame = NSRect(
                    x: anchor.x - previewSize.width / 2.0 + stackIndex * 4.0,
                    y: anchor.y - previewSize.height / 2.0 + stackIndex * 4.0,
                    width: previewSize.width,
                    height: previewSize.height
                )
                dragItem.setDraggingFrame(frame, contents: previewImage)
            } else {
                let frame = NSRect(
                    x: 0,
                    y: 0,
                    width: max(bounds.width, 1),
                    height: max(bounds.height, 1)
                )
                dragItem.setDraggingFrame(frame, contents: singleSnapshot)
            }
            draggingItems.append(dragItem)
        }

        guard !draggingItems.isEmpty else { return }
        VoidDragCoordinator.isInternalDrag = true
        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        if draggingItems.count > 1 {
            session.draggingFormation = .pile
        }
    }

    /// Generates a crisp per-item miniature drag preview for multi-item ("Drag All") sessions so macOS
    /// piles the actual photos, file icons, notes, and links instead of stacking copies of the button.
    static func makeBatchDragPreview(for item: VoidItem) -> (NSImage, NSSize) {
        switch item.kind {
        case .image:
            if let url = item.fileURL,
               let thumb = ThumbnailCache.shared.syncThumbnail(for: url, maxPixelSize: 160) {
                let fitted = fittedSize(thumb.aspectSize, maxSide: 64, minSide: 36)
                return (renderRoundedThumbnail(thumb.image, size: fitted), fitted)
            }
            if let url = item.fileURL {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                let size = NSSize(width: 58, height: 58)
                icon.size = size
                return (icon, size)
            }
            return renderFallbackBadge(symbol: "photo", label: item.title)

        case .file:
            if let url = item.fileURL {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                let size = NSSize(width: 58, height: 58)
                icon.size = size
                return (icon, size)
            }
            return renderFallbackBadge(symbol: "doc", label: item.title)

        case .url:
            let size = NSSize(width: 66, height: 48)
            let image = NSImage(size: size, flipped: false) { rect in
                let card = rect.insetBy(dx: 1, dy: 1)
                let path = NSBezierPath(roundedRect: card, xRadius: 9, yRadius: 9)
                NSColor(calibratedWhite: 0.98, alpha: 0.96).setFill()
                path.fill()
                NSColor.black.withAlphaComponent(0.14).setStroke()
                path.lineWidth = 1
                path.stroke()

                if let globe = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold)) {
                    let tinted = NSImage(size: globe.size, flipped: false) { r in
                        globe.draw(in: r)
                        NSColor.systemBlue.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: 8, y: size.height - 22, width: 14, height: 14))
                }

                let host = item.webURL?.host ?? item.title
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 8.5, weight: .semibold),
                    .foregroundColor: NSColor.black.withAlphaComponent(0.84),
                    .paragraphStyle: style
                ]
                (host as NSString).draw(
                    with: NSRect(x: 6, y: 9, width: size.width - 12, height: 13),
                    options: [.truncatesLastVisibleLine],
                    attributes: attrs
                )
                return true
            }
            return (image, size)

        case .text:
            let size = NSSize(width: 64, height: 54)
            let image = NSImage(size: size, flipped: false) { rect in
                let card = rect.insetBy(dx: 1, dy: 1)
                let path = NSBezierPath(roundedRect: card, xRadius: 8, yRadius: 8)
                NSColor(calibratedRed: 0.985, green: 0.978, blue: 0.952, alpha: 0.98).setFill()
                path.fill()
                NSColor.black.withAlphaComponent(0.14).setStroke()
                path.lineWidth = 1
                path.stroke()

                let snippet = String((item.textContent ?? item.title).prefix(60))
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 8.5, weight: .regular),
                    .foregroundColor: NSColor.black.withAlphaComponent(0.80),
                    .paragraphStyle: style
                ]
                (snippet as NSString).draw(
                    in: NSRect(x: 7, y: 6, width: size.width - 14, height: size.height - 13),
                    withAttributes: attrs
                )
                return true
            }
            return (image, size)
        }
    }

    private static func fittedSize(_ aspect: CGSize, maxSide: CGFloat, minSide: CGFloat) -> NSSize {
        guard aspect.width > 0, aspect.height > 0 else { return NSSize(width: 56, height: 56) }
        let scale = maxSide / max(aspect.width, aspect.height)
        let w = max(minSide, min(maxSide, aspect.width * scale))
        let h = max(minSide, min(maxSide, aspect.height * scale))
        return NSSize(width: w.rounded(), height: h.rounded())
    }

    private static func renderRoundedThumbnail(_ source: NSImage, size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(roundedRect: inset, xRadius: 8, yRadius: 8)
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            // Aspect-fill inside the rounded card so thin images never show blank letterbox bars
            let srcSize = source.size
            if srcSize.width > 0 && srcSize.height > 0 {
                let scale = max(inset.width / srcSize.width, inset.height / srcSize.height)
                let drawW = srcSize.width * scale
                let drawH = srcSize.height * scale
                let drawRect = NSRect(
                    x: inset.midX - drawW / 2,
                    y: inset.midY - drawH / 2,
                    width: drawW,
                    height: drawH
                )
                source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            } else {
                source.draw(in: inset)
            }
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 1.25
            path.stroke()
            return true
        }
    }

    private static func renderFallbackBadge(symbol: String, label: String) -> (NSImage, NSSize) {
        let size = NSSize(width: 56, height: 56)
        let image = NSImage(size: size, flipped: false) { rect in
            let card = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
            NSColor(calibratedWhite: 0.96, alpha: 0.96).setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.14).setStroke()
            path.lineWidth = 1
            path.stroke()
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: 22, weight: .regular)) {
                img.draw(in: NSRect(x: (size.width - 24) / 2, y: (size.height - 24) / 2, width: 24, height: 24))
            }
            return true
        }
        return (image, size)
    }

    private func makePasteboardItem(for item: VoidItem, isBatchDrag: Bool) -> NSPasteboardItem? {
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
            // Multi-item drags write file URLs directly so large Retina screenshots never freeze
            // the main thread encoding hundreds of megabytes of uncompressed TIFFs upfront.
            if !isBatchDrag {
                let provider = LazyImagePasteboardProvider(url: url)
                activeDataProviders.append(provider)
                if VoidGIF.isGIFFile(url) {
                    pb.setDataProvider(provider, forTypes: [LazyImagePasteboardProvider.gifType])
                } else {
                    var types: [NSPasteboard.PasteboardType] = [.tiff]
                    if url.pathExtension.lowercased() == "png" {
                        types.insert(.png, at: 0)
                    }
                    pb.setDataProvider(provider, forTypes: types)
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
        activeDataProviders.removeAll()
        VoidDragCoordinator.isInternalDrag = false
        if operation != [] {
            onDragCompleted?()
        }
    }
}

/// Supplies image bytes lazily only when the drop receiver explicitly requests `.tiff` / `.png` / `.gif`,
/// keeping `mouseDragged` instantaneous and avoiding large upfront uncompressed TIFF allocations.
private final class LazyImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    let url: URL

    init(url: URL) {
        self.url = url
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let data = try? Data(contentsOf: url) else { return }
        if type == Self.gifType {
            if VoidGIF.isGIF(data) {
                item.setData(data, forType: type)
            }
            return
        }
        if type == .png {
            if url.pathExtension.lowercased() == "png" {
                item.setData(data, forType: .png)
            } else if let img = NSImage(data: data),
                      let tiff = img.tiffRepresentation,
                      let bitmap = NSBitmapImageRep(data: tiff),
                      let png = bitmap.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
            return
        }
        if type == .tiff {
            if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
        }
    }
}
