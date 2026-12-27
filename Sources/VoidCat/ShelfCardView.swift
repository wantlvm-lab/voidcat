import AppKit
import SwiftUI
import VoidCatCore

/// Zero-UI orbiting miniature: the stored content itself, floating around the cat.
/// No card frame, no toolbar, no metadata labels. Actions live in the right-click menu.
struct OrbitMiniatureView: View {
    let item: VoidItem
    @ObservedObject var store: VoidStore
    var hovered: Bool = false

    static let footprint = CGSize(width: 104, height: 94)

    var body: some View {
        NativeDragSource(
            items: [item],
            onDragCompleted: {
                store.handleDraggedOut(itemIDs: [item.id])
            },
            onClick: {
                handleClick()
            },
            onDoubleClick: {
                CardActions.openItem(item)
            },
            passesThroughTopTrailingActions: hovered
        ) {
            miniature
                .contextMenu {
                    miniatureContextMenu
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
                .offset(x: 5, y: -5)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .fixedSize()
    }

    private func handleClick() {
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

    // MARK: - Image: the picture itself

    private var imageShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    @ViewBuilder
    private var imageMiniature: some View {
        Group {
            if let url = item.fileURL, let nsImage = NSImage(contentsOf: url) {
                let size = fittedImageSize(nsImage.size, maxWidth: 104, maxHeight: 90)
                Group {
                    if !CatPointerTracker.headless && VoidGIF.isGIFFile(url) {
                        AnimatedGIFThumbnail(url: url)
                            .id(url)
                    } else {
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    }
                }
                    .frame(width: size.width, height: size.height)
                    .clipShape(imageShape)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 86, height: 72)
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

    private func fittedImageSize(_ size: NSSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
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
                if let url = item.fileURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(systemName: "doc")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Color.white.opacity(0.9))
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

    // MARK: - Right-click menu

    @ViewBuilder
    private var miniatureContextMenu: some View {
        switch item.kind {
        case .image:
            Button(L10n.t(.open, language: store.settings.language)) { CardActions.openItem(item) }
            Button(L10n.t(.copyImage, language: store.settings.language)) {
                if CardActions.copyImage(for: item) {
                    store.showToast(L10n.t(.copiedImage, language: store.settings.language))
                }
            }
            Button(L10n.t(.recognizeText, language: store.settings.language)) {
                CardActions.runOfflineOCR(for: item) { result in
                    switch result {
                    case .success(let text):
                        store.showToast(L10n.copiedCharacters(text.count, language: store.settings.language))
                    case .failure(let err):
                        if let cardError = err as? CardActionError {
                            switch cardError {
                            case .imageLoadFailed:
                                store.showToast(L10n.t(.imageLoadFailed, language: store.settings.language))
                            case .noTextRecognized:
                                store.showToast(L10n.t(.noTextRecognized, language: store.settings.language))
                            }
                        } else {
                            store.showToast(err.localizedDescription)
                        }
                    }
                }
            }
        case .text:
            Button(L10n.t(.copyText, language: store.settings.language)) {
                if CardActions.copyPlainText(for: item) {
                    store.showToast(L10n.t(.copied, language: store.settings.language))
                }
            }
        case .url:
            Button(L10n.t(.open, language: store.settings.language)) { CardActions.openItem(item) }
            Button(L10n.t(.copyText, language: store.settings.language)) {
                if CardActions.copyPlainText(for: item) {
                    store.showToast(L10n.t(.copiedLink, language: store.settings.language))
                }
            }
        case .file:
            Button(L10n.t(.open, language: store.settings.language)) { CardActions.openItem(item) }
        }

        Divider()

        Button(item.isPinned ? L10n.t(.unpin, language: store.settings.language) : L10n.t(.pin, language: store.settings.language)) {
            store.togglePin(id: item.id)
        }
        Button(L10n.t(.delete, language: store.settings.language)) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                store.removeItem(id: item.id)
            }
        }

        Divider()

        Button(L10n.t(.swallowClipboard, language: store.settings.language)) {
            store.swallowClipboard()
        }
        if !store.items.isEmpty {
            Button(L10n.t(.clearVoid, language: store.settings.language)) {
                store.clearVoid()
            }
        }
    }
}


/// Native animated thumbnail for stored GIF files.
private struct AnimatedGIFThumbnail: NSViewRepresentable {
    let url: URL

    final class PassthroughImageView: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> PassthroughImageView {
        let view = PassthroughImageView()
        view.imageScaling = .scaleAxesIndependently
        view.animates = true
        view.image = NSImage(contentsOf: url)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: PassthroughImageView, context: Context) {
        view.animates = true
    }
}
