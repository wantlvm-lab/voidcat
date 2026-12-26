import AppKit
import SwiftUI
import VoidCatCore

/// Headless macOS SwiftUI ImageRenderer snapshot utility invoked via `VoidCat --render-snapshots <dir>`.
/// Renders 4 states of EdgeShelfRootView at 2x scale onto a split Light + Dark macOS backdrop
/// so CI visually verifies VoidCat visibility, positioning, and layout in every state.
@MainActor
enum SnapshotRenderer {
    static func renderAll(to outputDirPath: String) throws {
        let outputDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCatSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let persistence = VoidPersistence(baseDirectory: tempBase)
        let store = VoidStore(persistence: persistence)
        store.settings.soundEnabled = false

        // 1. Idle & Empty
        store.isShelfOpen = false
        store.isDragTargeted = false
        store.isSwallowingPulse = false
        try renderSnapshot(
            store: store,
            label: "01 Idle Empty (Right Edge)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("01_idle_empty.png")
        )

        // 2. Swallowing first item
        store.swallowText("Hello VoidCat! Swallowing first clipboard item.")
        store.isDragTargeted = true
        try renderSnapshot(
            store: store,
            label: "02 Swallowing (1st Item)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("02_swallowing.png")
        )

        // 3. Shelf Open with multiple items
        store.isDragTargeted = false
        store.isSwallowingPulse = false
        if let url = URL(string: "https://github.com/wantlvm-lab/voidcat") {
            store.swallowURL(url)
        }
        store.isSwallowingPulse = false
        store.isShelfOpen = true
        try renderSnapshot(
            store: store,
            label: "03 Shelf Open (2 Items)",
            panelSize: CGSize(
                width: EdgeShelfRootView.expandedPanelWidth,
                height: EdgeShelfRootView.expandedPanelHeight
            ),
            to: outputDir.appendingPathComponent("03_open_with_items.png")
        )

        // 4. After deleting all items (must auto-collapse cleanly back to peeking cat, NO empty box!)
        for id in store.items.map(\.id) {
            store.removeItem(id: id)
        }
        store.isSwallowingPulse = false
        assert(!store.isShelfOpen, "Shelf must auto-collapse when last item is deleted")
        try renderSnapshot(
            store: store,
            label: "04 After Delete Empty (Auto-Collapsed)",
            panelSize: CGSize(
                width: EdgeShelfRootView.compactPanelWidth,
                height: EdgeShelfRootView.compactPanelHeight
            ),
            to: outputDir.appendingPathComponent("04_after_delete_empty.png")
        )
    }

    private static func renderSnapshot(
        store: VoidStore,
        label: String,
        panelSize: CGSize,
        to fileURL: URL
    ) throws {
        let view = SnapshotStageView(store: store, label: label, panelSize: panelSize)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0

        guard let cgImage = renderer.cgImage else {
            throw NSError(
                domain: "VoidCat.SnapshotRenderer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to render CGImage for \(label)"]
            )
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "VoidCat.SnapshotRenderer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(label)"]
            )
        }
        try pngData.write(to: fileURL, options: .atomic)
    }
}

private struct SnapshotStageView: View {
    @ObservedObject var store: VoidStore
    let label: String
    let panelSize: CGSize

    var body: some View {
        let stageWidth = max(panelSize.width + 48, 360)
        let stageHeight = panelSize.height + 56

        ZStack(alignment: .trailing) {
            // Split Light (top) + Dark (bottom) macOS desktop backdrop to verify contrast on both
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(red: 0.94, green: 0.95, blue: 0.97), Color(red: 0.87, green: 0.89, blue: 0.93)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.11, blue: 0.14), Color(red: 0.05, green: 0.06, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            // Label badge in top-left
            VStack {
                HStack {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.black.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.85)))
                        .padding(10)
                    Spacer()
                }
                Spacer()
            }

            // Simulated screen right edge + EdgeShelfRootView flush against it
            EdgeShelfRootView(
                store: store,
                onVerticalDrag: { _ in },
                onVerticalDragEnded: {}
            )
            .frame(width: panelSize.width, height: panelSize.height)
            .overlay(
                Rectangle()
                    .fill(Color.red.opacity(0.35))
                    .frame(width: 2),
                alignment: .trailing
            )
        }
        .frame(width: stageWidth, height: stageHeight)
    }
}
