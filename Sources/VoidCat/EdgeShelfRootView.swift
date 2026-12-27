import AppKit
import SwiftUI
import VoidCatCore

extension Notification.Name {
    /// Posted by EdgePanelController when the mouse wheel scrolls over the open orbit panel.
    static let voidCatOrbitScroll = Notification.Name("VoidCatOrbitScroll")
}

/// UI-only state for the orbiting miniatures (macro-free: plain ObservableObject).
final class OrbitUIState: ObservableObject {
    @Published var hoveredID: UUID? = nil
    /// Index (into store.items) of the first visible miniature when there are more than 6 items.
    @Published var orbitOffset: Int = 0
    /// Bumped on every swallowed item so the newest miniature pops in from the mouth.
    @Published var swallowPop: Int = 0

    func rotate(by delta: Int, count: Int) {
        guard count > OrbitLayout.maxVisible else {
            orbitOffset = 0
            return
        }
        orbitOffset = ((orbitOffset + delta) % count + count) % count
    }

    func clamp(count: Int) {
        if count <= OrbitLayout.maxVisible {
            orbitOffset = 0
        } else {
            orbitOffset = ((orbitOffset % count) + count) % count
        }
    }
}

/// Drives the staggered "spit out of the mouth" entrance and the suck-back on close.
@MainActor
final class OrbitRevealState: ObservableObject {
    /// Headless snapshots (ImageRenderer) never run onAppear, so start fully revealed there.
    @Published var revealed: Bool = CatPointerTracker.headless
    /// Stays true continuously from open through the end of suck-back so SwiftUI never unmounts & remounts orbitLayer on close.
    @Published var layerMounted: Bool = CatPointerTracker.headless
    var suckBackTask: Task<Void, Never>? = nil
}

/// Geometry of the zero-UI orbit (all values in points, SwiftUI coordinates: y grows downward).
enum OrbitLayout {
    static let maxVisible = 6
    static let orbitPanelWidth: CGFloat = 386
    static let orbitPanelHeight: CGFloat = 432
    static let emptyOpenWidth: CGFloat = 200
    static let emptyOpenHeight: CGFloat = 228
    static let catSlotWidth: CGFloat = 200
    static let catSlotHeight: CGFloat = 188
    static let catInset: CGFloat = 100

    /// Angles in degrees, negative = above the cat, 0 = straight toward the open side.
    static func angles(for visibleCount: Int) -> [Double] {
        switch visibleCount {
        case ..<1: return []
        case 1: return [0]
        case 2: return [-26, 26]
        case 3: return [-48, 0, 48]
        case 4: return [-60, -20, 20, 60]
        case 5: return [-68, -34, 0, 34, 68]
        default: return [-72, -43, -14, 14, 43, 72]
        }
    }

    static func radius(for visibleCount: Int) -> CGFloat {
        switch visibleCount {
        case ..<1: return 134
        case 1: return 134
        case 2: return 142
        case 3: return 150
        case 4: return 154
        case 5: return 160
        default: return 164
        }
    }

    /// Playful resting tilt per slot.
    static let tilts: [Double] = [-5, 4, -3, 5, -4, 3]

    static func tilt(slot: Int) -> Double {
        tilts[((slot % tilts.count) + tilts.count) % tilts.count]
    }

    static func catCenter(panelSize: CGSize, isRight: Bool) -> CGPoint {
        CGPoint(
            x: isRight ? panelSize.width - catInset : catInset,
            y: panelSize.height / 2
        )
    }

    /// Approximate screen-space mouth point of the leaning-out cat so items visibly spit out of & suck into its mouth.
    static func mouthPoint(catCenter: CGPoint, isRight: Bool) -> CGPoint {
        CGPoint(
            x: catCenter.x + (isRight ? -10 : 10),
            y: catCenter.y - 5
        )
    }

    static func point(slot: Int, visibleCount: Int, catCenter: CGPoint, isRight: Bool) -> CGPoint {
        let list = angles(for: visibleCount)
        guard slot < list.count else { return catCenter }
        let radians = list[slot] * .pi / 180
        let r = radius(for: visibleCount)
        let dx = CGFloat(cos(radians)) * r
        let dy = CGFloat(sin(radians)) * r
        return CGPoint(x: catCenter.x + (isRight ? -dx : dx), y: catCenter.y + dy)
    }
}

struct EdgeShelfRootView: View {
    @ObservedObject var store: VoidStore
    let onVerticalDrag: (CGFloat) -> Void
    var onFreeDrag: ((CGSize) -> Void)? = nil
    let onVerticalDragEnded: () -> Void

    private final class DragState {
        var startMouse: NSPoint? = nil
        var lastMouse: NSPoint? = nil
        var didDrag = false
    }
    private let dragState = DragState()
    @StateObject private var orbit = OrbitUIState()
    @StateObject private var reveal = OrbitRevealState()
    @StateObject private var emptyHint = EmptyHintState()

    static let compactPanelWidth: CGFloat = 200
    static let compactPanelHeight: CGFloat = 228
    /// Upper bound of the expanded panel (orbit with items).
    static let expandedPanelWidth: CGFloat = OrbitLayout.orbitPanelWidth
    static let expandedPanelHeight: CGFloat = OrbitLayout.orbitPanelHeight

    /// Expanded panel size: 386×432 orbit when there are items, 200×220 (cat + floating "空") when empty.
    static func expandedPanelSize(for itemCount: Int) -> CGSize {
        if itemCount < 1 {
            return CGSize(width: OrbitLayout.emptyOpenWidth, height: OrbitLayout.emptyOpenHeight)
        }
        return CGSize(width: OrbitLayout.orbitPanelWidth, height: OrbitLayout.orbitPanelHeight)
    }

    static func expandedPanelWidth(for itemCount: Int) -> CGFloat {
        expandedPanelSize(for: itemCount).width
    }

    static func expandedPanelHeight(for itemCount: Int) -> CGFloat {
        expandedPanelSize(for: itemCount).height
    }

    private var isRight: Bool { store.settings.edgeSide == .right }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let carried = store.isCarried
            let catCenter = carried
                ? CGPoint(x: size.width / 2, y: size.height / 2)
                : OrbitLayout.catCenter(panelSize: size, isRight: isRight)
            ZStack(alignment: .topLeading) {
                Color.clear

                if !carried && !CatPointerTracker.holdEdgeHidden && !store.items.isEmpty && reveal.layerMounted {
                    orbitLayer(catCenter: catCenter)
                        .zIndex(reveal.revealed ? 10 : 1)
                }

                mascotInteractiveZone
                    .zIndex(5)
                    .frame(
                        width: carried ? VoidCatCarryLayout.canvasWidth : OrbitLayout.catSlotWidth,
                        height: carried ? VoidCatCarryLayout.canvasHeight : OrbitLayout.catSlotHeight
                    )
                    .alignmentGuide(.leading) { d in d[HorizontalAlignment.center] - catCenter.x }
                    .alignmentGuide(.top) { d in d[VerticalAlignment.center] - catCenter.y }

                if !carried {
                    floatingLabels(catCenter: catCenter)
                }

                if !carried && !CatPointerTracker.holdEdgeHidden && store.isShelfOpen && !store.items.isEmpty && reveal.revealed {
                    actionPills(catCenter: catCenter)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .background(Color.clear)
        .onAppear {
            reveal.layerMounted = store.isShelfOpen
            reveal.revealed = store.isShelfOpen
            if store.isShelfOpen && store.items.isEmpty {
                scheduleEmptyHint()
            }
        }
        .onChange(of: store.isShelfOpen) { open in
            handleShelfOpenChange(open)
        }
        .onChange(of: store.items.count) { count in
            orbit.clamp(count: count)
            if count > 0 {
                emptyHint.cancel()
            }
        }
        .onChange(of: store.swallowTrigger) { _ in
            // Newest item is inserted at index 0: show it and pop it out of the mouth.
            orbit.orbitOffset = 0
            orbit.swallowPop += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .voidCatOrbitScroll)) { note in
            guard store.isShelfOpen, let delta = note.userInfo?["delta"] as? Int else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                orbit.rotate(by: delta, count: store.items.count)
            }
        }
    }

    // MARK: - Open / close choreography

    private func handleShelfOpenChange(_ open: Bool) {
        if open {
            reveal.suckBackTask?.cancel()
            orbit.orbitOffset = 0
            if store.items.isEmpty {
                scheduleEmptyHint()
            }
            guard !CatPointerTracker.headless else {
                reveal.layerMounted = true
                reveal.revealed = true
                return
            }
            reveal.revealed = false
            reveal.layerMounted = true
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) {
                    reveal.revealed = true
                }
            }
        } else {
            emptyHint.cancel()
            reveal.suckBackTask?.cancel()
            guard !CatPointerTracker.headless,
                  !store.items.isEmpty,
                  !store.isCarried,
                  !CatPointerTracker.carryActive,
                  !CatPointerTracker.isFreeFalling,
                  !CatPointerTracker.holdEdgeHidden else {
                reveal.revealed = false
                reveal.layerMounted = false
                return
            }
            // Keep layerMounted == true continuously while miniatures smoothly fly into the mouth,
            // then unmount cleanly at 340ms (120ms BEFORE EdgePanelController shrinks the panel at 460ms).
            withAnimation(.easeIn(duration: 0.22)) {
                reveal.revealed = false
            }
            reveal.suckBackTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 340_000_000)
                guard !Task.isCancelled else { return }
                reveal.layerMounted = false
            }
        }
    }

    /// Empty bag: float a delicate "空" above the ears for ~1.1s, then tuck everything away.
    private func scheduleEmptyHint() {
        emptyHint.show()
        guard !CatPointerTracker.headless else { return }
        emptyHint.dismissTask?.cancel()
        emptyHint.dismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            guard store.isShelfOpen, store.items.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                emptyHint.visible = false
            }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            if store.isShelfOpen && store.items.isEmpty {
                store.setShelfOpen(false)
            }
        }
    }

    // MARK: - Cat (click toggles, drag moves, right-click opens the native menu)

    private var mascotInteractiveZone: some View {
        VoidCatMascotView(
            state: store.mascotState,
            edgeSide: store.settings.edgeSide,
            itemCount: store.items.count,
            shelfOpen: store.isShelfOpen,
            dragTargeted: store.isDragTargeted,
            swallowPulse: store.isSwallowingPulse,
            swallowTrigger: store.swallowTrigger,
            clearTrigger: store.clearTrigger,
            catStyle: store.settings.catStyle,
            carried: store.isCarried
        )
        .frame(
            width: store.isCarried ? VoidCatCarryLayout.canvasWidth : VoidCatMascotView.slotWidth,
            height: store.isCarried ? VoidCatCarryLayout.canvasHeight : VoidCatMascotView.slotHeight
        )
        .fixedSize()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation
                    if dragState.startMouse == nil {
                        dragState.startMouse = mouse
                        dragState.lastMouse = mouse
                        dragState.didDrag = false
                    }
                    if let start = dragState.startMouse,
                       hypot(mouse.x - start.x, mouse.y - start.y) > 6 {
                        dragState.didDrag = true
                    }
                    if dragState.didDrag, let prev = dragState.lastMouse {
                        let dx = mouse.x - prev.x
                        let dy = mouse.y - prev.y
                        if let free = onFreeDrag {
                            free(CGSize(width: dx, height: dy))
                        } else {
                            onVerticalDrag(-dy)
                        }
                    }
                    dragState.lastMouse = mouse
                }
                .onEnded { _ in
                    let wasDrag = dragState.didDrag
                    dragState.startMouse = nil
                    dragState.lastMouse = nil
                    dragState.didDrag = false
                    if wasDrag {
                        onVerticalDragEnded()
                    } else if !CatPointerTracker.isFreeFalling && !CatPointerTracker.holdEdgeHidden {
                        store.toggleShelf()
                    }
                }
        )
        .contextMenu {
            catContextMenu
        }
        .help(L10n.t(.catTooltip, language: store.settings.language))
    }

    @ViewBuilder
    private var catContextMenu: some View {
        let language = store.settings.language
        Button(L10n.t(.swallowClipboard, language: language)) {
            store.swallowClipboard()
        }
        if !store.items.isEmpty {
            Button(L10n.t(.clearVoid, language: language)) {
                store.clearVoid()
            }
        }
        Divider()
        Toggle(L10n.t(.autoCollapse, language: language), isOn: Binding(
            get: { store.settings.autoCollapse },
            set: { store.setAutoCollapse($0) }
        ))
        Toggle(L10n.t(.autoCatch, language: language), isOn: Binding(
            get: { store.settings.autoCatchScreenshots },
            set: { store.setAutoCatchScreenshots($0) }
        ))
        Divider()
        Button {
            store.setEdgeSide(.left)
        } label: {
            if store.settings.edgeSide == .left {
                Label(L10n.t(.dockLeft, language: language), systemImage: "checkmark")
            } else {
                Text(L10n.t(.dockLeft, language: language))
            }
        }
        Button {
            store.setEdgeSide(.right)
        } label: {
            if store.settings.edgeSide == .right {
                Label(L10n.t(.dockRight, language: language), systemImage: "checkmark")
            } else {
                Text(L10n.t(.dockRight, language: language))
            }
        }
        Divider()
        Button(L10n.t(.settingsItem, language: language)) {
            store.onOpenSettings?()
        }
        Button(L10n.t(.collapse, language: language)) {
            store.setShelfOpen(false)
        }
        .disabled(!store.isShelfOpen)
    }

    // MARK: - Orbit

    private struct OrbitEntry: Identifiable {
        let slot: Int
        let item: VoidItem
        var id: UUID { item.id }
    }

    private func visibleEntries() -> [OrbitEntry] {
        let items = store.items
        let count = items.count
        guard count > 0 else { return [] }
        let visible = min(OrbitLayout.maxVisible, count)
        let start = count > OrbitLayout.maxVisible ? ((orbit.orbitOffset % count) + count) % count : 0
        return (0..<visible).map { slot in
            OrbitEntry(slot: slot, item: items[(start + slot) % count])
        }
    }

    private func orbitLayer(catCenter: CGPoint) -> some View {
        let entries = visibleEntries()
        let visibleCount = entries.count
        let revealed = reveal.revealed
        return ZStack(alignment: .topLeading) {
            // Invisible full-size anchor so the alignment guides are measured from the panel origin.
            Color.clear
            ForEach(entries) { entry in
                orbitItem(
                    entry: entry,
                    visibleCount: visibleCount,
                    catCenter: catCenter,
                    revealed: revealed
                )
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.80), value: store.items.map(\.id))
        .animation(.spring(response: 0.32, dampingFraction: 0.80), value: orbit.orbitOffset)
        .allowsHitTesting(revealed)
    }

    private func orbitItem(
        entry: OrbitEntry,
        visibleCount: Int,
        catCenter: CGPoint,
        revealed: Bool
    ) -> some View {
        let target = OrbitLayout.point(slot: entry.slot, visibleCount: visibleCount, catCenter: catCenter, isRight: isRight)
        let mouth = OrbitLayout.mouthPoint(catCenter: catCenter, isRight: isRight)
        let hovered = orbit.hoveredID == entry.item.id && revealed
        let selected = store.isSelected(entry.item.id)
        let position = revealed ? target : mouth
        let scale: CGFloat = revealed ? (hovered ? 1.32 : 1.0) : 0.08
        let tilt: Double = revealed && !hovered ? OrbitLayout.tilt(slot: entry.slot) : 0
        let delay = revealed
            ? Double(entry.slot) * 0.042
            : Double(max(0, visibleCount - 1 - entry.slot)) * 0.030

        return OrbitMiniatureView(item: entry.item, store: store, hovered: hovered)
            .rotationEffect(.degrees(tilt))
            .scaleEffect(scale)
            .opacity(revealed ? 1 : 0)
            .shadow(
                color: Color.black.opacity(hovered ? 0.30 : 0),
                radius: hovered ? 16 : 0,
                y: hovered ? 8 : 0
            )
            .alignmentGuide(.leading) { d in d[HorizontalAlignment.center] - position.x }
            .alignmentGuide(.top) { d in d[VerticalAlignment.center] - position.y }
            .zIndex(hovered ? 100 : (selected ? 20 + Double(OrbitLayout.maxVisible - entry.slot) : Double(OrbitLayout.maxVisible - entry.slot)))
            .onHover { inside in
                withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                    if inside {
                        orbit.hoveredID = entry.item.id
                    } else if orbit.hoveredID == entry.item.id {
                        orbit.hoveredID = nil
                    }
                }
            }
            .animation(
                revealed
                    ? .spring(response: 0.38, dampingFraction: 0.72).delay(delay)
                    : .easeIn(duration: 0.22).delay(delay),
                value: revealed
            )
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: hovered)
    }

    // MARK: - Frameless floating labels ("空" and toasts) above the cat's ears

    @ViewBuilder
    private func floatingLabels(catCenter: CGPoint) -> some View {
        let labelY = catCenter.y - OrbitLayout.catSlotHeight / 2 - 4
        ZStack {
            if store.isShelfOpen && store.items.isEmpty && (emptyHint.visible || CatPointerTracker.headless) {
                floatingText(L10n.t(.empty, language: store.settings.language))
                    .transition(.opacity.combined(with: .offset(y: 4)))
            } else if let toast = store.toastMessage {
                toastPill(toast)
                    .transition(.opacity.combined(with: .offset(y: 4)))
            }
        }
        .position(x: catCenter.x, y: max(14, labelY))
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: store.toastMessage)
        .animation(.easeOut(duration: 0.2), value: emptyHint.visible)
    }

    /// Compact floating action controls beneath the open cat:
    /// - "拖出全部" (batch native drag-out when >= 2 valid items) + "清空"
    /// - Subtle pagination pill (`1–6 / N` + dots) only when > 6 items are stored so scroll-wheel discovery is effortless.
    private func actionPills(catCenter: CGPoint) -> some View {
        let language = store.settings.language
        let hasSelection = !store.selectedItemIDs.isEmpty
        let selectedDraggable = store.selectedDraggableItems
        let draggable = store.draggableItems
        let showPrimaryDrag = hasSelection ? !selectedDraggable.isEmpty : draggable.count >= 2
        let showPager = store.items.count > OrbitLayout.maxVisible
        let pillX = catCenter.x + (isRight ? (hasSelection ? 38 : 32) : (hasSelection ? -38 : -32))
        let pillY = catCenter.y + (showPrimaryDrag ? 104 : 96)

        return VStack(spacing: 5) {
            if hasSelection {
                if !selectedDraggable.isEmpty {
                    let ids = selectedDraggable.map(\.id)
                    NativeDragSource(
                        items: selectedDraggable,
                        onDragCompleted: {
                            store.handleDraggedOut(itemIDs: ids)
                        },
                        useItemPreviews: true
                    ) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(L10n.t(.dragSelectedShort, language: language)) (\(selectedDraggable.count))")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.white.opacity(0.95))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(Color.accentColor.opacity(0.88))
                                .overlay(Capsule().stroke(Color.white.opacity(0.36), lineWidth: 0.8))
                        )
                        .shadow(color: Color.black.opacity(0.26), radius: 4, y: 1.5)
                    }
                    .fixedSize()
                    .help(L10n.t(.dragSelectedHelp, language: language))
                }

                HStack(spacing: 4) {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            store.removeSelectedItems()
                        }
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .semibold))
                            Text(L10n.t(.delete, language: language))
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(.white.opacity(0.92))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.68))
                                .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                        )
                        .shadow(color: Color.black.opacity(0.25), radius: 4, y: 1.5)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            store.clearSelection()
                        }
                    } label: {
                        Text(L10n.t(.cancelSelectionShort, language: language))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.90))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color.black.opacity(0.56))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                            )
                            .shadow(color: Color.black.opacity(0.22), radius: 3.5, y: 1.2)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                if draggable.count >= 2 {
                    let ids = draggable.map(\.id)
                    NativeDragSource(
                        items: draggable,
                        onDragCompleted: {
                            store.handleDraggedOut(itemIDs: ids)
                        },
                        useItemPreviews: true
                    ) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(L10n.t(.dragAllShort, language: language)) (\(draggable.count))")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.white.opacity(0.95))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(Color.accentColor.opacity(0.84))
                                .overlay(Capsule().stroke(Color.white.opacity(0.32), lineWidth: 0.8))
                        )
                        .shadow(color: Color.black.opacity(0.26), radius: 4, y: 1.5)
                    }
                    .fixedSize()
                    .help(L10n.t(.dragAllHelp, language: language))
                }

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        store.clearVoid()
                        store.setShelfOpen(false)
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.t(.clearShort, language: language))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.92))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.68))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 4, y: 1.5)
                }
                .buttonStyle(.plain)
                .help(L10n.t(.clearHelp, language: language))
            }

            if showPager {
                let total = store.items.count
                let startIdx = ((orbit.orbitOffset % total) + total) % total
                let dotCount = min(total, 10)
                let activeDot = total <= 10 ? startIdx : Int((Double(startIdx) / Double(total)) * Double(dotCount))
                HStack(spacing: 3.5) {
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.75))
                    HStack(spacing: 2.5) {
                        ForEach(0..<dotCount, id: \.self) { idx in
                            Circle()
                                .fill(Color.white.opacity(idx == activeDot ? 0.95 : 0.35))
                                .frame(width: idx == activeDot ? 4.5 : 3.2, height: idx == activeDot ? 4.5 : 3.2)
                        }
                    }
                    Text("\(startIdx + 1)/\(total)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.54))
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.6))
                )
                .allowsHitTesting(false)
            }
        }
        .position(x: pillX, y: pillY)
        .zIndex(90)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    private func floatingText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.95))
            .lineLimit(1)
            .fixedSize()
            .shadow(color: Color.black.opacity(0.55), radius: 1.5, y: 0.5)
            .shadow(color: Color.black.opacity(0.35), radius: 4, y: 1)
    }

    private func toastPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.96))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.76))
                    .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.7))
            )
            .shadow(color: Color.black.opacity(0.28), radius: 4, y: 1.5)
            .frame(maxWidth: 184)
    }
}

/// Visibility of the frameless "空" hint (macro-free).
@MainActor
final class EmptyHintState: ObservableObject {
    @Published var visible: Bool = false
    var dismissTask: Task<Void, Never>? = nil

    func show() {
        visible = true
    }

    func cancel() {
        dismissTask?.cancel()
        dismissTask = nil
        visible = false
    }
}
