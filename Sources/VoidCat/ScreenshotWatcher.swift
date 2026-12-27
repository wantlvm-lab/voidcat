import Foundation
import VoidCatCore

@MainActor
final class ScreenshotWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    private var watchedDirectory: URL?
    private var knownFiles: Set<String> = []
    private var debounceTask: Task<Void, Never>?
    private let onNewScreenshot: @MainActor (URL) -> Void

    init(onNewScreenshot: @escaping @MainActor (URL) -> Void) {
        self.onNewScreenshot = onNewScreenshot
    }

    deinit {
        source?.cancel()
    }

    func updateEnabled(_ enabled: Bool, authorizedDirectory: URL? = nil) {
        if enabled {
            start(authorizedDirectory: authorizedDirectory)
        } else {
            stop()
        }
    }

    func start(authorizedDirectory: URL? = nil) {
        stop()

        let dir: URL
        if let authorizedDirectory {
            dir = authorizedDirectory
        } else if VoidBookmark.isSandboxed {
            // Under Mac App Store App Sandbox, do not read ~/Desktop or com.apple.screencapture
            // without explicit user folder authorization via NSOpenPanel + security-scoped bookmark.
            return
        } else {
            let customLoc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
            dir = ScreenshotMatcher.resolveScreenshotDirectory(
                customLocation: customLoc,
                homeDirectory: FileManager.default.homeDirectoryForCurrentUser
            )
        }
        watchedDirectory = dir

        // Seed existing filenames so we never swallow old Desktop images on startup
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        knownFiles = Set(existing)

        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let queue = DispatchQueue(label: "com.wantlvmlab.voidcat.screenshotwatcher", qos: .utility)
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename],
            queue: queue
        )

        src.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleScan()
            }
        }

        src.setCancelHandler { [fd] in
            close(fd)
        }

        source = src
        src.resume()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        if let src = source {
            src.cancel()
            source = nil
        }
        fileDescriptor = -1
    }

    private func scheduleScan() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            // Wait briefly for macOS to finish flushing the screenshot PNG to disk
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self?.scanForNewScreenshots()
        }
    }

    private func scanForNewScreenshots() {
        guard let dir = watchedDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return
        }

        let currentSet = Set(entries)
        let added = currentSet.subtracting(knownFiles)
        knownFiles = currentSet

        for filename in added.sorted() {
            guard ScreenshotMatcher.isLikelyScreenshot(filename: filename) else { continue }
            let url = dir.appendingPathComponent(filename)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber,
                  size.intValue > 0 else {
                continue
            }
            onNewScreenshot(url)
        }
    }
}
