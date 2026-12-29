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

    if let idx = args.firstIndex(of: "--render-promo"), idx + 1 < args.count {
        let outDir = args[idx + 1]
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        CatPointerTracker.headless = true
        do {
            if args.contains("--v104-update") {
                try UpdateV104PromoRenderer.run(outputDirPath: outDir, arguments: args)
            } else {
                try PromoVideoRenderer.run(outputDirPath: outDir, arguments: args)
            }
            exit(0)
        } catch {
            fputs("Promo video rendering failed: \(error)\n", stderr)
            exit(1)
        }
    }

    if let idx = args.firstIndex(of: "--render-gifs"), idx + 1 < args.count {
        let outDir = args[idx + 1]
        let filter: String? = (idx + 2 < args.count && !args[idx + 2].hasPrefix("--")) ? args[idx + 2] : nil
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        CatPointerTracker.headless = true
        do {
            try CatGIFPackRenderer.run(outputDirPath: outDir, filter: filter)
            exit(0)
        } catch {
            fputs("GIF pack rendering failed: \(error)\n", stderr)
            exit(1)
        }
    }

    fputs("Usage: voidcat-media-tool (--render-snapshots <dir> [--scruff-preview] | --render-gifs <dir> [filter] | --render-promo <dir> [...])\n", stderr)
    exit(2)
}
