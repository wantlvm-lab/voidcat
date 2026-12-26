import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    if let idx = args.firstIndex(of: "--render-snapshots"), idx + 1 < args.count {
        let outDir = args[idx + 1]
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        CatPointerTracker.headless = true
        do {
            try SnapshotRenderer.renderAll(to: outDir)
            exit(0)
        } catch {
            fputs("Snapshot rendering failed: \(error)\n", stderr)
            exit(1)
        }
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
