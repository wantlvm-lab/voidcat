import AppKit
import SwiftUI
import VoidCatCore

struct ShelfCardView: View {
    let item: VoidItem
    @ObservedObject var store: VoidStore
    @State private var isHovered = false
    @State private var isRunningOCR = false

    var body: some View {
        VStack(spacing: 0) {
            // Draggable preview & title region
            NativeDragSource(
                items: [item],
                onDragCompleted: {
                    store.handleDraggedOut(itemIDs: [item.id])
                },
                onDoubleClick: {
                    CardActions.openItem(item)
                }
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    previewContent
                        .frame(width: 112, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(item.subtitle)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 5)
                .frame(width: 128, alignment: .leading)
                .contentShape(Rectangle())
            }
            .frame(width: 128, height: 112)

            Divider()
                .opacity(0.35)

            // Quick 1-click action toolbar
            HStack(spacing: 2) {
                quickActions
                Spacer(minLength: 0)
                actionButton(
                    icon: item.isPinned ? "pin.fill" : "pin",
                    help: item.isPinned ? "取消固定" : "固定（拖出后保留）",
                    tint: item.isPinned ? .orange : .secondary
                ) {
                    store.togglePin(id: item.id)
                }
                actionButton(icon: "xmark", help: "移除", tint: .secondary) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        store.removeItem(id: item.id)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(width: 128)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(
                            item.isPinned
                                ? Color.orange.opacity(0.55)
                                : Color.primary.opacity(isHovered ? 0.22 : 0.10),
                            lineWidth: item.isPinned ? 1.3 : 1.0
                        )
                )
        )
        .shadow(color: Color.black.opacity(isHovered ? 0.18 : 0.10), radius: isHovered ? 8 : 4, y: 3)
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch item.kind {
        case .image:
            if let url = item.fileURL, let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholderBadge(systemName: "photo", color: .blue)
            }
        case .file:
            if let url = item.fileURL {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                ZStack {
                    Color.primary.opacity(0.05)
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                }
            } else {
                placeholderBadge(systemName: "doc", color: .gray)
            }
        case .url:
            ZStack {
                Color.blue.opacity(0.08)
                VStack(spacing: 4) {
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(.blue)
                    Text(item.webURL?.host ?? "URL")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            }
        case .text:
            ZStack(alignment: .topLeading) {
                Color.primary.opacity(0.05)
                Text(item.textContent ?? item.title)
                    .font(.system(size: 10))
                    .foregroundColor(.primary)
                    .lineLimit(4)
                    .padding(6)
            }
        }
    }

    private func placeholderBadge(systemName: String, color: Color) -> some View {
        ZStack {
            color.opacity(0.10)
            Image(systemName: systemName)
                .font(.system(size: 24))
                .foregroundColor(color)
        }
    }

    @ViewBuilder
    private var quickActions: some View {
        switch item.kind {
        case .image:
            actionButton(icon: "doc.on.doc", help: "复制图片") {
                if CardActions.copyImage(for: item) {
                    store.showToast("已复制图片")
                }
            }
            actionButton(
                icon: isRunningOCR ? "hourglass" : "text.viewfinder",
                help: "离线 OCR 提字"
            ) {
                guard !isRunningOCR else { return }
                isRunningOCR = true
                CardActions.runOfflineOCR(for: item) { result in
                    isRunningOCR = false
                    switch result {
                    case .success(let text):
                        store.showToast("OCR 已复制 \(text.count) 字")
                    case .failure(let err):
                        store.showToast(err.localizedDescription)
                    }
                }
            }
            actionButton(icon: "arrow.down.right.and.arrow.up.left", help: "压缩为 JPEG") {
                if let res = CardActions.compressToJPEG(for: item, persistence: store.persistence) {
                    store.swallowFiles([res.url], silentIfDuplicate: true)
                    store.showToast(
                        "JPEG \(CardActions.formatByteSize(res.oldBytes)) → \(CardActions.formatByteSize(res.newBytes))"
                    )
                } else {
                    store.showToast("压缩失败")
                }
            }
            actionButton(icon: "eye", help: "预览图片") {
                CardActions.openItem(item)
            }

        case .text:
            actionButton(icon: "doc.on.doc", help: "复制纯文本") {
                if CardActions.copyPlainText(for: item) {
                    store.showToast("已复制纯文本")
                }
            }

        case .url:
            actionButton(icon: "doc.on.doc", help: "复制链接") {
                if CardActions.copyPlainText(for: item) {
                    store.showToast("已复制链接")
                }
            }
            actionButton(icon: "safari", help: "在浏览器打开") {
                CardActions.openItem(item)
            }

        case .file:
            actionButton(icon: "eye", help: "打开文件") {
                CardActions.openItem(item)
            }
            actionButton(icon: "doc.on.doc", help: "复制路径") {
                if CardActions.copyPlainText(for: item) {
                    store.showToast("已复制路径")
                }
            }
        }
    }

    private func actionButton(
        icon: String,
        help: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
