import AppKit
import ImageIO
import SwiftUI
import VoidCatCore

/// Lightweight thread-safe thumbnail cache with header-only aspect sizing and async ImageIO downsampling,
/// preventing main-thread full-resolution disk decodes during SwiftUI hover/orbit redraws.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private final class Entry: NSObject {
        let image: NSImage
        let aspectSize: CGSize
        init(image: NSImage, aspectSize: CGSize) {
            self.image = image
            self.aspectSize = aspectSize
        }
    }

    private let cache: NSCache<NSString, Entry> = {
        let c = NSCache<NSString, Entry>()
        c.countLimit = 48
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()
    private let keyLock = NSLock()
    private var pathToKey: [String: NSString] = [:]

    private func cacheKey(for url: URL, allowStat: Bool = true) -> NSString {
        if !allowStat {
            keyLock.lock()
            let existing = pathToKey[url.path]
            keyLock.unlock()
            if let existing { return existing }
        }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(url.path)|\(Int64(mtime * 1000))" as NSString
        keyLock.lock()
        pathToKey[url.path] = key
        keyLock.unlock()
        return key
    }

    /// Reads ONLY the image header dimensions (<0.05ms, zero pixel decoding) so layout frames are instant.
    func headerAspectSize(for url: URL) -> CGSize? {
        if let hit = cache.object(forKey: cacheKey(for: url, allowStat: false)) {
            return hit.aspectSize
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0 else {
            return nil
        }
        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let swapped = orientation >= 5 && orientation <= 8
        return swapped ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    func cachedImage(for url: URL) -> (image: NSImage, aspectSize: CGSize)? {
        guard let hit = cache.object(forKey: cacheKey(for: url)) else { return nil }
        return (hit.image, hit.aspectSize)
    }

    /// Fast synchronous downsampled thumbnail lookup (cache hit first, then ImageIO header-level downsample).
    /// Used when starting a multi-item drag session so real thumbnails appear on frame 0 without full-res decode.
    func syncThumbnail(for url: URL, maxPixelSize: Int = 160) -> (image: NSImage, aspectSize: CGSize)? {
        let key = cacheKey(for: url)
        if let hit = cache.object(forKey: key) {
            return (hit.image, hit.aspectSize)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let aspect = CGSize(width: cgImage.width, height: cgImage.height)
        let nsImage = NSImage(cgImage: cgImage, size: aspect)
        let cost = Int(aspect.width * aspect.height * 4)
        cache.setObject(Entry(image: nsImage, aspectSize: aspect), forKey: key, cost: cost)
        return (nsImage, aspect)
    }

    func loadThumbnail(
        for url: URL,
        maxPixelSize: Int = 240,
        synchronous: Bool = false,
        completion: @escaping @MainActor (NSImage?, CGSize?) -> Void
    ) {
        let key = cacheKey(for: url)
        if let hit = cache.object(forKey: key) {
            Task { @MainActor in completion(hit.image, hit.aspectSize) }
            return
        }

        let decode: @Sendable () -> (NSImage, CGSize)? = {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let aspect = CGSize(width: cgImage.width, height: cgImage.height)
            let nsImage = NSImage(cgImage: cgImage, size: aspect)
            return (nsImage, aspect)
        }

        if synchronous {
            if let (img, aspect) = decode() {
                let cost = Int(aspect.width * aspect.height * 4)
                cache.setObject(Entry(image: img, aspectSize: aspect), forKey: key, cost: cost)
                Task { @MainActor in completion(img, aspect) }
            } else {
                Task { @MainActor in completion(nil, nil) }
            }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let result = decode() else {
                Task { @MainActor in completion(nil, nil) }
                return
            }
            let cost = Int(result.1.width * result.1.height * 4)
            self?.cache.setObject(Entry(image: result.0, aspectSize: result.1), forKey: key, cost: cost)
            Task { @MainActor in completion(result.0, result.1) }
        }
    }
}

/// Macro-free ObservableObject loader backing OrbitMiniatureView's async downsampled thumbnail.
@MainActor
private final class AsyncThumbnailLoader: ObservableObject {
    @Published var image: NSImage?
    @Published var aspectSize: CGSize?
    @Published var isGIF: Bool = false
    private var loadedPath: String?

    func loadIfNeeded(url: URL?, isGIF: Bool) {
        guard let url else {
            image = nil
            aspectSize = nil
            self.isGIF = false
            loadedPath = nil
            return
        }
        guard loadedPath != url.path else { return }
        loadedPath = url.path
        self.isGIF = isGIF

        if isGIF && !CatPointerTracker.headless {
            aspectSize = ThumbnailCache.shared.headerAspectSize(for: url)
            image = nil
            return
        }
        if let hit = ThumbnailCache.shared.cachedImage(for: url) {
            image = hit.image
            aspectSize = hit.aspectSize
            return
        }
        aspectSize = ThumbnailCache.shared.headerAspectSize(for: url)
        let targetPath = url.path
        ThumbnailCache.shared.loadThumbnail(
            for: url,
            synchronous: CatPointerTracker.headless
        ) { [weak self] img, size in
            guard let self, self.loadedPath == targetPath else { return }
            self.image = img
            if let size { self.aspectSize = size }
        }
    }
}

/// Zero-UI orbiting miniature: the stored content itself, floating around the cat.
/// No card frame, no toolbar, no metadata labels. Actions live in the right-click menu.
struct OrbitMiniatureView: View {
    let item: VoidItem
    @ObservedObject var store: VoidStore
    var hovered: Bool = false

    @StateObject private var thumbLoader = AsyncThumbnailLoader()

    static let footprint = CGSize(width: 104, height: 94)

    private var isMissingFile: Bool {
        store.isMissingFile(for: item)
    }

    private var isSelected: Bool {
        store.isSelected(item.id)
    }

    private var dragPayloadItems: [VoidItem] {
        VoidShelfLogic.dragPayload(
            grabbed: item,
            selectedIDs: store.selectedItemIDs,
            items: store.items
        )
    }

    var body: some View {
        let payload = dragPayloadItems
        let payloadIDs = payload.map(\.id)
        NativeDragSource(
            items: payload,
            onDragCompleted: {
                store.handleDraggedOut(itemIDs: payloadIDs)
            },
            onClick: {
                handleClick()
            },
            onCommandClick: {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                    store.toggleSelection(id: item.id)
                }
            },
            onDoubleClick: {
                if !isMissingFile {
                    CardActions.openItem(item)
                }
            },
            passesThroughTopTrailingActions: hovered
        ) {
            miniature
                .opacity(isMissingFile ? 0.56 : 1.0)
                .overlay(alignment: .bottomLeading) {
                    if isMissingFile {
                        missingBadge.offset(x: -3, y: 3)
                    }
                }
                .contextMenu {
                    miniatureContextMenu
                }
        }
        .background {
            if isSelected && item.kind == .file {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 2.5)
                    .padding(item.kind == .file ? -3 : -1)
                    .shadow(color: Color.accentColor.opacity(0.42), radius: 6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                selectedCheckBadge
                    .offset(x: -6, y: -6)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                        store.removeItem(id: item.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(Color.black.opacity(0.68))
                                .overlay(Circle().stroke(Color.white.opacity(0.32), lineWidth: 0.6))
                        )
                        .shadow(color: Color.black.opacity(0.32), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .help(L10n.t(.delete, language: store.settings.language))
                .accessibilityLabel(L10n.t(.delete, language: store.settings.language))
                .offset(x: 5, y: -5)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .fixedSize()
        .onAppear {
            if item.kind == .image, !isMissingFile, let url = item.fileURL {
                thumbLoader.loadIfNeeded(url: url, isGIF: VoidGIF.isGIFFile(url))
            }
        }
        .onChange(of: item.filePath) { _ in
            if item.kind == .image, !isMissingFile, let url = item.fileURL {
                thumbLoader.loadIfNeeded(url: url, isGIF: VoidGIF.isGIFFile(url))
            }
        }
    }

    private func handleClick() {
        if !store.selectedItemIDs.isEmpty {
            if !isSelected {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                    store.clearSelection()
                }
            }
            return
        }
        if isMissingFile {
            store.showToast(L10n.t(.fileMissing, language: store.settings.language))
            return
        }
        switch item.kind {
        case .text:
            if CardActions.copyPlainText(for: item) {
                store.showToast(L10n.t(.copied, language: store.settings.language))
            }
        case .image, .file, .url:
            CardActions.openItem(item)
        }
    }

    @ViewBuilder
    private var miniature: some View {
        switch item.kind {
        case .image:
            imageMiniature
        case .text:
            textMiniature
        case .url:
            urlMiniature
        case .file:
            fileMiniature
        }
    }

    // MARK: - Image: the picture itself (cached & downsampled off main thread)

    private var imageShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    @ViewBuilder
    private var imageMiniature: some View {
        let url = item.fileURL
        let missing = isMissingFile
        let isGIF = !missing && thumbLoader.isGIF
        let cachedSync: (NSImage, CGSize)? = {
            guard !missing, let url else { return nil }
            if let hit = ThumbnailCache.shared.cachedImage(for: url) {
                return hit
            }
            if CatPointerTracker.headless, let img = NSImage(contentsOf: url) {
                return (img, img.size)
            }
            return nil
        }()
        let resolvedImage = thumbLoader.image ?? cachedSync?.0
        let rawAspect = thumbLoader.aspectSize
            ?? cachedSync?.1
            ?? (url.flatMap { !missing ? ThumbnailCache.shared.headerAspectSize(for: $0) : nil })

        Group {
            if !missing, let url, isGIF && !CatPointerTracker.headless {
                let size = fittedImageSize(rawAspect ?? CGSize(width: 96, height: 84), maxWidth: 104, maxHeight: 90)
                AnimatedGIFThumbnail(url: url)
                    .id(url)
                    .frame(width: size.width, height: size.height)
                    .clipShape(imageShape)
            } else if !missing, let nsImage = resolvedImage {
                let size = fittedImageSize(rawAspect ?? nsImage.size, maxWidth: 104, maxHeight: 90)
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipShape(imageShape)
            } else if !missing, let aspect = rawAspect {
                let size = fittedImageSize(aspect, maxWidth: 104, maxHeight: 90)
                Color.black.opacity(0.22)
                    .frame(width: size.width, height: size.height)
                    .clipShape(imageShape)
            } else {
                Image(systemName: missing ? "photo.badge.exclamationmark" : "photo")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 86, height: 72)
                    .background(imageShape.fill(Color.black.opacity(0.32)))
                    .shadow(color: Color.black.opacity(0.45), radius: 2, y: 1)
            }
        }
        .overlay {
            imageShape.strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
        }
        .overlay(alignment: .topLeading) {
            if item.isPinned {
                pinDot.offset(x: -3, y: -3)
            }
        }
        .shadow(color: Color.black.opacity(0.28), radius: 10, y: 4)
        .contentShape(imageShape)
    }

    private func fittedImageSize(_ size: CGSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else {
            return CGSize(width: maxWidth, height: maxHeight)
        }
        let scale = min(maxWidth / size.width, maxHeight / size.height)
        return CGSize(width: max(28, size.width * scale), height: max(24, size.height * scale))
    }

    // MARK: - Text: miniature paper note

    private var textMiniature: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Text(textBody)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(Color(red: 0.16, green: 0.16, blue: 0.18))
            .lineSpacing(1.6)
            .lineLimit(5)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(width: 98, height: 86, alignment: .topLeading)
            .background(shape.fill(Color(red: 0.980, green: 0.976, blue: 0.965)))
            .overlay(shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
            .overlay(alignment: .topTrailing) {
                if item.isPinned {
                    pinDot.offset(x: 3, y: -3)
                }
            }
            .shadow(color: Color.black.opacity(0.26), radius: 9, y: 4)
            .contentShape(shape)
    }

    private var textBody: String {
        (item.textContent ?? item.title).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - URL: miniature link slip

    private var urlMiniature: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text(urlDomain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.14))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(urlPathPreview)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(Color(red: 0.36, green: 0.36, blue: 0.40))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(width: 98, height: 76, alignment: .leading)
        .background(shape.fill(Color(red: 0.97, green: 0.975, blue: 0.985)))
        .overlay(shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            if item.isPinned {
                pinDot.offset(x: 3, y: -3)
            }
        }
        .shadow(color: Color.black.opacity(0.24), radius: 9, y: 4)
        .contentShape(shape)
    }

    private var urlDomain: String {
        if let host = item.webURL?.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return item.title
    }

    private var urlPathPreview: String {
        guard let url = item.webURL else { return item.urlString ?? "" }
        var path = url.path
        if path == "/" { path = "" }
        if let query = url.query, !query.isEmpty { path += "?" + query }
        return path.isEmpty ? (item.urlString ?? urlDomain) : path
    }

    // MARK: - File: native Finder icon + one-line name

    private var fileMiniature: some View {
        VStack(spacing: 2) {
            Group {
                if !isMissingFile, let url = item.fileURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(systemName: isMissingFile ? "doc.badge.ellipsis" : "doc")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Color.white.opacity(0.85))
                }
            }
            .frame(width: 64, height: 64)
            .shadow(color: Color.black.opacity(0.28), radius: 5, y: 2)
            .overlay(alignment: .topLeading) {
                if item.isPinned {
                    pinDot.offset(x: -2, y: -2)
                }
            }

            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .shadow(color: Color.black.opacity(0.75), radius: 1.2, y: 0.5)
                .shadow(color: Color.black.opacity(0.45), radius: 3, y: 1)
                .frame(width: 98)
        }
        .frame(width: 100)
        .contentShape(Rectangle())
    }

    private var pinDot: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(Color.white)
            .rotationEffect(.degrees(45))
            .frame(width: 12, height: 12)
            .background(Circle().fill(Color.accentColor))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.25), radius: 1.5, y: 0.5)
    }

    private var selectedCheckBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9.5, weight: .heavy))
            .foregroundStyle(Color.white)
            .frame(width: 19, height: 19)
            .background(Circle().fill(Color.accentColor))
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
            .shadow(color: Color.black.opacity(0.32), radius: 2.5, y: 1)
    }

    private var missingBadge: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 16, height: 16)
            .background(Circle().fill(Color(red: 0.90, green: 0.45, blue: 0.14)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 0.8))
            .shadow(color: Color.black.opacity(0.32), radius: 2, y: 1)
            .help(L10n.t(.fileMissing, language: store.settings.language))
    }

    // MARK: - Right-click menu

    @ViewBuilder
    private var miniatureContextMenu: some View {
        let lang = store.settings.language

        if isSelected && store.selectedItemIDs.count >= 2 {
            Button("\(L10n.t(.deleteSelected, language: lang)) (\(store.selectedItemIDs.count))") {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    store.removeSelectedItems()
                }
            }
            Button(L10n.t(.clearSelection, language: lang)) {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                    store.clearSelection()
                }
            }
            Divider()
        }

        if isMissingFile {
            Button(L10n.t(.delete, language: lang)) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    store.removeItem(id: item.id)
                }
            }
            if store.hasMissingFiles {
                Button(L10n.t(.cleanMissing, language: lang)) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        store.removeMissingFiles()
                    }
                }
            }
        } else {
            switch item.kind {
            case .image:
                if let url = item.fileURL {
                    Button(L10n.t(.quickLook, language: lang)) {
                        QuickLookPreviewer.shared.preview(url: url)
                    }
                }
                Button(L10n.t(.open, language: lang)) { CardActions.openItem(item) }
                Button(L10n.t(.copyImage, language: lang)) {
                    if CardActions.copyImage(for: item) {
                        store.showToast(L10n.t(.copiedImage, language: lang))
                    }
                }
                if let url = item.fileURL, !VoidGIF.isGIFFile(url) {
                    Button(L10n.t(.compressJPEG, language: lang)) {
                        CardActions.compressToJPEGAsync(for: item) { res in
                            if let res {
                                store.showToast(
                                    L10n.compressedJPEG(
                                        old: CardActions.formatByteSize(res.oldBytes),
                                        new: CardActions.formatByteSize(res.newBytes),
                                        language: lang
                                    )
                                )
                            } else {
                                store.showToast(L10n.t(.imageLoadFailed, language: lang))
                            }
                        }
                    }
                }
                Button(L10n.t(.recognizeText, language: lang)) {
                    CardActions.runOfflineOCR(for: item) { result in
                        switch result {
                        case .success(let text):
                            store.showToast(L10n.copiedCharacters(text.count, language: lang))
                        case .failure(let err):
                            if let cardError = err as? CardActionError {
                                switch cardError {
                                case .imageLoadFailed:
                                    store.showToast(L10n.t(.imageLoadFailed, language: lang))
                                case .noTextRecognized:
                                    store.showToast(L10n.t(.noTextRecognized, language: lang))
                                }
                            } else {
                                store.showToast(err.localizedDescription)
                            }
                        }
                    }
                }
                if let url = item.fileURL {
                    Button(L10n.t(.revealInFinder, language: lang)) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            case .text:
                Button(L10n.t(.copyText, language: lang)) {
                    if CardActions.copyPlainText(for: item) {
                        store.showToast(L10n.t(.copied, language: lang))
                    }
                }
            case .url:
                Button(L10n.t(.open, language: lang)) { CardActions.openItem(item) }
                Button(L10n.t(.copyText, language: lang)) {
                    if CardActions.copyPlainText(for: item) {
                        store.showToast(L10n.t(.copiedLink, language: lang))
                    }
                }
            case .file:
                if let url = item.fileURL {
                    Button(L10n.t(.quickLook, language: lang)) {
                        QuickLookPreviewer.shared.preview(url: url)
                    }
                }
                Button(L10n.t(.open, language: lang)) { CardActions.openItem(item) }
                if let url = item.fileURL {
                    Button(L10n.t(.revealInFinder, language: lang)) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }

            Divider()

            Button(item.isPinned ? L10n.t(.unpin, language: lang) : L10n.t(.pin, language: lang)) {
                store.togglePin(id: item.id)
            }
            Button(L10n.t(.delete, language: lang)) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    store.removeItem(id: item.id)
                }
            }
            if store.hasMissingFiles {
                Button(L10n.t(.cleanMissing, language: lang)) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        store.removeMissingFiles()
                    }
                }
            }
        }

        Divider()

        Button(L10n.t(.swallowClipboard, language: lang)) {
            store.swallowClipboard()
        }
        if !store.items.isEmpty {
            Button(L10n.t(.clearVoid, language: lang)) {
                store.clearVoid()
            }
        }
    }
}

/// Bounded thread-safe cache for animated GIF `NSImage` instances so reopening the shelf
/// avoids re-reading & re-decoding multi-MB GIFs on the main thread.
private final class GIFImageCache: @unchecked Sendable {
    static let shared = GIFImageCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 12
        c.totalCostLimit = 36 * 1024 * 1024
        return c
    }()

    private func cacheKey(for url: URL) -> NSString {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        return "\(url.path)|\(Int64(mtime * 1000))" as NSString
    }

    func cachedGIF(for url: URL) -> NSImage? {
        cache.object(forKey: cacheKey(for: url))
    }

    func loadGIF(for url: URL, completion: @escaping @MainActor (NSImage?) -> Void) {
        let key = cacheKey(for: url)
        if let hit = cache.object(forKey: key) {
            Task { @MainActor in completion(hit) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  let image = NSImage(data: data) else {
                Task { @MainActor in completion(nil) }
                return
            }
            self?.cache.setObject(image, forKey: key, cost: max(data.count, 1))
            Task { @MainActor in completion(image) }
        }
    }
}

/// Native animated thumbnail for stored GIF files: loads asynchronously off the main thread
/// with an instant first-frame thumbnail fallback, caches decoded GIFs, and stops animation on unmount.
private struct AnimatedGIFThumbnail: NSViewRepresentable {
    let url: URL
    @ObservedObject private var powerState = CatPowerState.shared

    final class PassthroughImageView: NSImageView {
        var loadedPath: String?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> PassthroughImageView {
        let view = PassthroughImageView()
        view.imageScaling = .scaleAxesIndependently
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        loadIfNeeded(into: view)
        return view
    }

    func updateNSView(_ view: PassthroughImageView, context: Context) {
        loadIfNeeded(into: view)
        let shouldAnimate = !powerState.isRenderPaused
        if view.animates != shouldAnimate {
            view.animates = shouldAnimate
        }
    }

    static func dismantleNSView(_ view: PassthroughImageView, coordinator: ()) {
        view.animates = false
        view.image = nil
        view.loadedPath = nil
    }

    private func loadIfNeeded(into view: PassthroughImageView) {
        let targetPath = url.path
        guard view.loadedPath != targetPath else { return }
        view.loadedPath = targetPath

        if let cached = GIFImageCache.shared.cachedGIF(for: url) {
            view.image = cached
            view.animates = !CatPowerState.shared.isRenderPaused
            return
        }

        // Show an immediate downsampled first-frame preview so large GIFs never flash blank.
        if let firstFrame = ThumbnailCache.shared.cachedImage(for: url)?.image {
            view.image = firstFrame
            view.animates = false
        } else {
            ThumbnailCache.shared.loadThumbnail(for: url, maxPixelSize: 200) { [weak view] thumb, _ in
                guard let view, view.loadedPath == targetPath, view.image == nil else { return }
                view.image = thumb
            }
        }

        GIFImageCache.shared.loadGIF(for: url) { [weak view] gifImage in
            guard let view, view.loadedPath == targetPath, let gifImage else { return }
            view.image = gifImage
            view.animates = !CatPowerState.shared.isRenderPaused
        }
    }
}
