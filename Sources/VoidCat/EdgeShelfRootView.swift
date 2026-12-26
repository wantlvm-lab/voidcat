import SwiftUI
import VoidCatCore

struct EdgeShelfRootView: View {
    @ObservedObject var store: VoidStore
    let onVerticalDrag: (CGFloat) -> Void
    let onVerticalDragEnded: () -> Void

    @State private var lastDragY: CGFloat? = nil

    static let shelfWidth: CGFloat = 446
    static let compactPanelWidth: CGFloat = 128
    static let compactPanelHeight: CGFloat = 152
    static let expandedPanelWidth: CGFloat = 584
    static let expandedPanelHeight: CGFloat = 216

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if store.settings.edgeSide == .right {
                Spacer(minLength: 0)
                if store.isShelfOpen {
                    shelfTray
                        .layoutPriority(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                }
                mascotInteractiveZone
                    .layoutPriority(2)
            } else {
                mascotInteractiveZone
                    .layoutPriority(2)
                if store.isShelfOpen {
                    shelfTray
                        .layoutPriority(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 4)
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: store.settings.edgeSide == .right ? .trailing : .leading
        )
        .background(Color.clear)
        .animation(.spring(response: 0.30, dampingFraction: 0.80), value: store.isShelfOpen)
    }

    private var mascotInteractiveZone: some View {
        VoidCatMascotView(
            state: store.mascotState,
            edgeSide: store.settings.edgeSide,
            itemCount: store.items.count
        )
        .frame(width: VoidCatMascotView.slotWidth, height: VoidCatMascotView.slotHeight)
        .fixedSize()
        .contentShape(Rectangle())
        .onTapGesture {
            store.toggleShelf()
        }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    let currentY = value.location.y
                    if let prev = lastDragY {
                        let delta = currentY - prev
                        onVerticalDrag(delta)
                    }
                    lastDragY = currentY
                }
                .onEnded { _ in
                    lastDragY = nil
                    onVerticalDragEnded()
                }
        )
        .help("点击吐出/收起次元袋 · 上下拖动可调整停靠位置")
    }

    private var shelfTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top bar: count, Drag All, Paste, Clear, Toast
            HStack(spacing: 8) {
                Text("VoidCat · \(store.items.count)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)

                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.black.opacity(0.85)))
                        .transition(.opacity.combined(with: .scale))
                }

                Spacer(minLength: 4)

                if store.items.count >= 2 {
                    NativeDragSource(
                        items: store.items,
                        onDragCompleted: {
                            store.handleDraggedOut(itemIDs: store.items.map(\.id))
                        }
                    ) {
                        Label("整包拖走", systemImage: "square.stack.3d.up")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                            )
                    }
                    .frame(width: 78, height: 22)
                    .help("按住直接把全部文件整包拖进其他应用")
                }

                Button {
                    store.swallowClipboard()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("吞入剪贴板")

                if !store.items.isEmpty {
                    Button {
                        store.clearVoid()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("清空次元袋")
                }

                Button {
                    store.setShelfOpen(false)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("收起")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            // Cards row or empty hint
            if store.items.isEmpty {
                VStack(spacing: 6) {
                    Text("肚子里空空的")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                    Text("把文件、图片、链接或文字甩到屏幕边缘，我帮你先吞着")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 134)
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.items) { item in
                            ShelfCardView(item: item, store: store)
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .padding(.top, 2)
                }
                .frame(height: 152)
            }
        }
        .frame(width: Self.shelfWidth)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.18), radius: 16, y: 6)
        .padding(.vertical, 8)
    }
}
