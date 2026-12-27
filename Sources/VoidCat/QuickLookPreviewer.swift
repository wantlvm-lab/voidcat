import AppKit
import QuickLookUI

/// Native macOS Quick Look previewer (`QLPreviewPanel`) usable from both the right-click menu
/// and pressing Space while hovering an orbiting item.
@MainActor
final class QuickLookPreviewer: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPreviewer()

    private var previewURLs: [NSURL] = []
    private var hostWindow: QuickLookHostWindow?

    func preview(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        previewURLs = [url as NSURL]

        let window = hostWindow ?? makeHostWindow()
        hostWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        if let panel = QLPreviewPanel.shared() {
            if panel.isVisible {
                panel.reloadData()
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.makeKeyAndOrderFront(nil)
            }
        }
    }

    func togglePreview(url: URL) {
        if let panel = QLPreviewPanel.shared(), panel.isVisible,
           previewURLs.first?.path == url.path {
            panel.orderOut(nil)
            return
        }
        preview(url: url)
    }

    private func makeHostWindow() -> QuickLookHostWindow {
        let win = QuickLookHostWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.alphaValue = 0.0
        win.isReleasedWhenClosed = false
        win.previewOwner = self
        return win
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < previewURLs.count else { return nil }
            return previewURLs[index]
        }
    }
}

private final class QuickLookHostWindow: NSWindow {
    weak var previewOwner: QuickLookPreviewer?

    override var canBecomeKey: Bool { true }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = previewOwner
        panel.delegate = previewOwner
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}
