import AppKit
import Foundation
import VoidCatCore

@MainActor
final class VoidStore: ObservableObject {
    @Published var items: [VoidItem] = []
    @Published var settings: VoidSettings
    @Published var isShelfOpen: Bool = false
    @Published var isDragTargeted: Bool = false
    /// Multi-selected item IDs while the shelf is open (toggled via Command+Click).
    @Published var selectedItemIDs: Set<UUID> = []
    /// True while the cat is lifted off the edge and shown as a full scruff-carried body.
    @Published var isCarried: Bool = false
    @Published var isSwallowingPulse: Bool = false
    @Published var toastMessage: String? = nil
    /// Monotonic counter bumped whenever something is swallowed (drives the rig's gulp).
    @Published var swallowTrigger: Int = 0
    /// Monotonic counter bumped whenever the void is cleared (drives the rig's satisfied digest animation).
    @Published var clearTrigger: Int = 0
    @Published var lastSwallowDate: Date? = nil

    let persistence: VoidPersistence
    private let sound = SoundSynthesizer.shared
    private let securityScope = SecurityScopedAccessRegistry()
    private var pulseTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    var onSettingsChanged: ((VoidSettings) -> Void)?

    init(persistence: VoidPersistence = .defaultApplicationSupport()) {
        self.persistence = persistence
        self.settings = persistence.loadSettings()
        CatPointerTracker.soundEnabled = self.settings.soundEnabled
        CatPointerTracker.autoDodgeWhenEmpty = self.settings.autoDodgeWhenEmpty
        var loaded = persistence.loadItems()
        var itemsUpdated = false
        for idx in loaded.indices {
            guard let bookmark = loaded[idx].bookmarkData else { continue }
            if let resolved = securityScope.activateItem(id: loaded[idx].id, bookmarkData: bookmark) {
                let resolvedPath = resolved.url.standardizedFileURL.path
                if loaded[idx].filePath != resolvedPath {
                    loaded[idx].filePath = resolvedPath
                    loaded[idx].title = resolved.url.lastPathComponent
                    itemsUpdated = true
                }
                if let refreshed = resolved.refreshedBookmark {
                    loaded[idx].bookmarkData = refreshed
                    itemsUpdated = true
                }
            }
        }
        self.items = loaded
        if itemsUpdated {
            try? persistence.saveItems(loaded)
        }
        if settings.autoCatchScreenshots {
            activateSavedScreenshotDirectoryIfNeeded()
        }
        persistence.pruneOrphanedStorageFiles(
            referencedPaths: Set(loaded.compactMap(\.filePath)),
            olderThan: 120
        )
    }

    var activeScreenshotDirectoryURL: URL? {
        securityScope.screenshotDirectoryURL
    }

    var authorizedScreenshotFolderName: String? {
        if let url = securityScope.screenshotDirectoryURL {
            return url.lastPathComponent
        }
        if let data = settings.screenshotDirectoryBookmark,
           let resolved = VoidBookmark.resolveBookmark(data) {
            return resolved.url.lastPathComponent
        }
        return nil
    }

    func releaseSecurityScopedResources() {
        securityScope.releaseAll()
    }

    @discardableResult
    private func activateSavedScreenshotDirectoryIfNeeded() -> Bool {
        guard let bookmark = settings.screenshotDirectoryBookmark else { return false }
        guard let resolved = securityScope.activateScreenshotDirectory(bookmarkData: bookmark) else {
            return false
        }
        if let refreshed = resolved.refreshedBookmark {
            settings.screenshotDirectoryBookmark = refreshed
            try? persistence.saveSettings(settings)
        }
        return true
    }

    @discardableResult
    func requestScreenshotDirectoryAccess() -> Bool {
        let lang = settings.language
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = securityScope.screenshotDirectoryURL
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        panel.message = L10n.t(.chooseScreenshotFolderMessage, language: lang)
        panel.prompt = L10n.t(.authorizeFolderPrompt, language: lang)

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return false
        }
        guard let bookmark = VoidBookmark.makeBookmark(for: chosenURL) else {
            return false
        }
        settings.screenshotDirectoryBookmark = bookmark
        _ = securityScope.activateScreenshotDirectory(bookmarkData: bookmark)
        persistSettings()
        return true
    }

    var mascotState: VoidCatMascotState {
        if isDragTargeted || isSwallowingPulse {
            return .swallowing
        }
        if isShelfOpen {
            return .spitting
        }
        return .idle
    }

    func toggleShelf() {
        isShelfOpen.toggle()
        if !isShelfOpen {
            selectedItemIDs.removeAll()
        } else if settings.soundEnabled {
            sound.playSpit()
        }
    }

    func setShelfOpen(_ open: Bool) {
        guard isShelfOpen != open else { return }
        isShelfOpen = open
        if !open {
            selectedItemIDs.removeAll()
        } else if settings.soundEnabled {
            sound.playSpit()
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }

    private func triggerSwallowFeedback() {
        swallowTrigger += 1
        lastSwallowDate = Date()
        pulseTask?.cancel()
        isSwallowingPulse = true
        if settings.soundEnabled {
            sound.playSwallow()
        }
        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            if !Task.isCancelled {
                self?.isSwallowingPulse = false
            }
        }
    }

    private func persistItems() {
        try? persistence.saveItems(items)
    }

    private func persistSettings() {
        CatPointerTracker.soundEnabled = settings.soundEnabled
        CatPointerTracker.autoDodgeWhenEmpty = settings.autoDodgeWhenEmpty
        try? persistence.saveSettings(settings)
        onSettingsChanged?(settings)
    }

    func setLanguage(_ language: VoidLanguage) {
        guard settings.language != language else { return }
        settings.language = language
        persistSettings()
    }

    func setCatStyle(_ style: VoidCatStyle) {
        guard settings.catStyle != style else { return }
        settings.catStyle = style
        persistSettings()
    }

    func setSoundEnabled(_ enabled: Bool) {
        guard settings.soundEnabled != enabled else { return }
        settings.soundEnabled = enabled
        persistSettings()
    }

    func setAutoCatchScreenshots(_ enabled: Bool) {
        guard settings.autoCatchScreenshots != enabled else { return }
        settings.autoCatchScreenshots = enabled
        if enabled {
            let activated = activateSavedScreenshotDirectoryIfNeeded()
            if VoidBookmark.isSandboxed && !activated && !CatPointerTracker.headless {
                if !requestScreenshotDirectoryAccess() {
                    showToast(L10n.t(.screenshotClipboardOnly, language: settings.language))
                }
            }
        } else {
            securityScope.releaseScreenshotDirectory()
        }
        persistSettings()
    }

    /// Opens the Settings window. Wired by AppDelegate.
    var onOpenSettings: (() -> Void)?

    func setEdgeSide(_ side: VoidEdgeSide) {
        guard settings.edgeSide != side else { return }
        settings.edgeSide = side
        persistSettings()
    }

    func setVerticalRatio(_ ratio: Double) {
        let clamped = min(max(ratio, 0.08), 0.92)
        settings.verticalRatio = clamped
        persistSettings()
    }

    func setDockScreenID(_ displayID: UInt32?) {
        guard settings.preferredDisplayID != displayID else { return }
        settings.preferredDisplayID = displayID
        persistSettings()
    }

    func toggleAutoCatchScreenshots() {
        setAutoCatchScreenshots(!settings.autoCatchScreenshots)
    }

    func setAutoCollapse(_ enabled: Bool) {
        guard settings.autoCollapse != enabled else { return }
        settings.autoCollapse = enabled
        persistSettings()
    }

    func setAutoDodgeWhenEmpty(_ enabled: Bool) {
        guard settings.autoDodgeWhenEmpty != enabled else { return }
        settings.autoDodgeWhenEmpty = enabled
        persistSettings()
    }

    var shouldShowOnboarding: Bool {
        !settings.hasCompletedOnboarding
    }

    func markOnboardingCompleted() {
        guard !settings.hasCompletedOnboarding else { return }
        settings.hasCompletedOnboarding = true
        persistSettings()
    }

    func toggleAutoCollapse() {
        setAutoCollapse(!settings.autoCollapse)
    }

    func toggleSound() {
        settings.soundEnabled.toggle()
        persistSettings()
    }

    func isMissingFile(for item: VoidItem) -> Bool {
        VoidShelfLogic.isMissingFile(item)
    }

    var hasMissingFiles: Bool {
        !VoidShelfLogic.missingItemIDs(in: items).isEmpty
    }

    var draggableItems: [VoidItem] {
        VoidShelfLogic.draggableItems(from: items)
    }

    func isSelected(_ id: UUID) -> Bool {
        selectedItemIDs.contains(id)
    }

    func toggleSelection(id: UUID) {
        VoidShelfLogic.toggleSelection(id: id, in: &selectedItemIDs, items: items)
    }

    func clearSelection() {
        guard !selectedItemIDs.isEmpty else { return }
        selectedItemIDs.removeAll()
    }

    var selectedItems: [VoidItem] {
        VoidShelfLogic.selectedItems(in: items, selectedIDs: selectedItemIDs)
    }

    var selectedDraggableItems: [VoidItem] {
        VoidShelfLogic.draggableItems(from: selectedItems)
    }

    func removeSelectedItems() {
        let ids = selectedItems.map(\.id)
        guard !ids.isEmpty else { return }
        selectedItemIDs.removeAll()
        removeItems(ids: ids, deleteManagedFileImmediately: true)
    }

    func removeMissingFiles() {
        let missingIDs = VoidShelfLogic.missingItemIDs(in: items)
        removeItems(ids: missingIDs, deleteManagedFileImmediately: true)
    }

    func removeItems(ids: [UUID], deleteManagedFileImmediately: Bool = true) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }
        var removedAny = false
        var remaining: [VoidItem] = []
        remaining.reserveCapacity(items.count)
        for item in items {
            if idSet.contains(item.id) {
                removedAny = true
                selectedItemIDs.remove(item.id)
                securityScope.releaseItem(id: item.id)
                if let path = item.filePath, persistence.isManagedStorageFile(path) {
                    if deleteManagedFileImmediately {
                        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
                        deferredCleanupTasks[standardized]?.cancel()
                        deferredCleanupTasks[standardized] = nil
                        try? FileManager.default.removeItem(atPath: standardized)
                    } else {
                        scheduleManagedFileCleanup(path: path)
                    }
                }
            } else {
                remaining.append(item)
            }
        }
        guard removedAny else { return }
        items = remaining
        persistItems()
        if items.isEmpty {
            isShelfOpen = false
        }
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        persistItems()
    }

    /// Grace window before unlinking a dragged-out managed storage file so asynchronous receivers
    /// (Electron apps, browsers, chat clients, Finder copies) can finish reading the dropped `.fileURL`.
    nonisolated static let dragOutFileCleanupDelay: TimeInterval = 30.0

    func removeItem(id: UUID, deleteManagedFileImmediately: Bool = true) {
        selectedItemIDs.remove(id)
        securityScope.releaseItem(id: id)
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if let path = removed.filePath, persistence.isManagedStorageFile(path) {
            if deleteManagedFileImmediately {
                let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
                deferredCleanupTasks[standardized]?.cancel()
                deferredCleanupTasks[standardized] = nil
                try? FileManager.default.removeItem(atPath: standardized)
            } else {
                scheduleManagedFileCleanup(path: path)
            }
        }
        persistItems()
        // Never leave an empty floating box behind when the last item is deleted
        if items.isEmpty {
            isShelfOpen = false
        }
    }

    private func scheduleManagedFileCleanup(path: String, delay: TimeInterval = dragOutFileCleanupDelay) {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        deferredCleanupTasks[standardized]?.cancel()
        deferredCleanupTasks[standardized] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.deferredCleanupTasks[standardized] = nil
            let stillReferenced = self.items.contains {
                guard let existing = $0.filePath else { return false }
                return URL(fileURLWithPath: existing).standardizedFileURL.path == standardized
            }
            guard !stillReferenced, self.persistence.isManagedStorageFile(standardized) else { return }
            try? FileManager.default.removeItem(atPath: standardized)
        }
    }

    func clearVoid() {
        for task in gifTasks.values { task.cancel() }
        gifTasks.removeAll()
        let hadItems = !items.isEmpty
        for item in items {
            if let path = item.filePath, persistence.isManagedStorageFile(path) {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        items.removeAll()
        selectedItemIDs.removeAll()
        securityScope.releaseAllItems()
        persistItems()
        if hadItems {
            clearTrigger += 1
            if settings.soundEnabled {
                sound.playDigest()
            }
        }
        isShelfOpen = false
    }

    private var dragOutCollapseTask: Task<Void, Never>?
    private var gifTasks: [UUID: Task<Void, Never>] = [:]
    private var deferredCleanupTasks: [String: Task<Void, Never>] = [:]

    func handleDraggedOut(itemIDs: [UUID]) {
        selectedItemIDs.subtract(itemIDs)
        for id in itemIDs {
            if let item = items.first(where: { $0.id == id }), !item.isPinned {
                // Keep the managed file readable on disk briefly after NSDraggingSession finishes
                // because Electron/browser/chat receivers read dropped file URLs asynchronously.
                removeItem(id: id, deleteManagedFileImmediately: false)
            }
        }
        // Dragging an item out cleanly tucks the shelf back into VoidCat (when auto-collapse is on).
        guard settings.autoCollapse, isShelfOpen else { return }
        dragOutCollapseTask?.cancel()
        dragOutCollapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            self.dragOutCollapseTask = nil
            guard self.settings.autoCollapse else { return }
            self.setShelfOpen(false)
        }
    }

    // MARK: - Swallowing Inputs

    @discardableResult
    func swallow(pasteboard: NSPasteboard) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
           !fileURLs.isEmpty {
            // A browser may attach a temporary static preview alongside the original animation.
            if fileURLs.count == 1, !VoidGIF.isGIFFile(fileURLs[0]),
               let raw = Self.rawGIFData(from: pasteboard) {
                let ext = fileURLs[0].pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "tif", "tiff", "webp", ""].contains(ext) {
                    return swallowGIF(raw)
                }
            }
            // Some browsers attach a temporary still image together with the animated web URL.
            if fileURLs.count == 1, !VoidGIF.isGIFFile(fileURLs[0]) {
                let file = fileURLs[0].resolvingSymlinksInPath()
                let ext = file.pathExtension.lowercased()
                let path = file.path
                let temporaryRoots = [
                    FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
                    "/tmp/", "/private/tmp/", "/private/var/folders/"
                ]
                if ["png", "jpg", "jpeg", "jfif", "tif", "tiff", "webp", ""].contains(ext),
                   temporaryRoots.contains(where: { path.hasPrefix($0) }) || path.contains("/Library/Caches/"),
                   let source = animatedSource(from: pasteboard),
                   case .remote = source {
                    let fallback = try? Data(contentsOf: file)
                    if swallowAnimated(source, fallbackImage: fallback) { return true }
                }
            }
            swallowFiles(fileURLs)
            return true
        }

        if let source = animatedSource(from: pasteboard) {
            let fallback = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
            if swallowAnimated(source, fallbackImage: fallback) {
                return true
            }
        }

        if let pngData = pasteboard.data(forType: .png), !pngData.isEmpty {
            if swallowPNGData(pngData, preferredTitle: nil) {
                return true
            }
        }
        if let tiffData = pasteboard.data(forType: .tiff), let image = NSImage(data: tiffData) {
            swallowImage(image, preferredTitle: nil)
            return true
        }
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let first = images.first {
            swallowImage(first, preferredTitle: nil)
            return true
        }

        if let urlString = pasteboard.string(forType: .URL),
           let url = TextCleaner.parseWebURL(urlString) {
            swallowURL(url)
            return true
        }

        if let text = pasteboard.string(forType: .string) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let url = TextCleaner.parseWebURL(trimmed) {
                    swallowURL(url)
                } else {
                    swallowText(trimmed)
                }
                return true
            }
        }

        return false
    }

    // MARK: - Animated GIF input

    private static let gifPasteboardType = NSPasteboard.PasteboardType("com.compuserve.gif")

    static func rawGIFData(from pasteboard: NSPasteboard) -> Data? {
        let preferred: [NSPasteboard.PasteboardType] = [
            gifPasteboardType,
            NSPasteboard.PasteboardType("image/gif"),
            NSPasteboard.PasteboardType("GIFf"),
            NSPasteboard.PasteboardType("GIF89a"),
            .png, .tiff,
            NSPasteboard.PasteboardType("public.image")
        ]
        for item in pasteboard.pasteboardItems ?? [] {
            for type in preferred where item.types.contains(type) {
                if let data = item.data(forType: type), VoidGIF.isGIF(data) {
                    return data
                }
            }
        }
        for type in preferred {
            if let data = pasteboard.data(forType: type), VoidGIF.isGIF(data) {
                return data
            }
        }

        // Safari can include the original image as a web archive subresource.
        let archiveType = NSPasteboard.PasteboardType("com.apple.webarchive")
        if pasteboard.types?.contains(archiveType) == true,
           let data = pasteboard.data(forType: archiveType),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let archive = plist as? [String: Any] {
            var resources: [[String: Any]] = []
            if let main = archive["WebMainResource"] as? [String: Any] { resources.append(main) }
            resources.append(contentsOf: archive["WebSubresources"] as? [[String: Any]] ?? [])
            let gifs = resources.compactMap { resource -> Data? in
                guard let bytes = resource["WebResourceData"] as? Data, VoidGIF.isGIF(bytes) else { return nil }
                return bytes
            }
            if gifs.count == 1 { return gifs[0] }
        }
        return nil
    }

    private func htmlString(from pasteboard: NSPasteboard) -> String? {
        if let data = pasteboard.data(forType: .html) {
            if let text = String(data: data, encoding: .utf8) { return text }
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        return pasteboard.string(forType: .html)
    }

    private func animatedSource(from pasteboard: NSPasteboard) -> VoidGIF.Source? {
        if let raw = Self.rawGIFData(from: pasteboard) {
            return .data(raw)
        }

        var urls: [String] = []
        if let url = pasteboard.string(forType: .URL) { urls.append(url) }
        for item in pasteboard.pasteboardItems ?? [] {
            if let url = item.string(forType: .URL), !urls.contains(url) { urls.append(url) }
        }
        for value in urls {
            if let source = VoidGIF.source(for: value) { return source }
        }

        let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let source = VoidGIF.source(for: text), !text.isEmpty {
            return source
        }

        if text.count <= 160, let html = htmlString(from: pasteboard) {
            let base = urls.compactMap { TextCleaner.parseWebURL($0) }.first
            if let source = VoidGIF.source(fromHTML: html, baseURL: base) {
                return source
            }
        }

        // Safari drags may expose the original media URL or HTML fragment inside a webarchive.
        let archiveType = NSPasteboard.PasteboardType("com.apple.webarchive")
        if pasteboard.types?.contains(archiveType) == true,
           let data = pasteboard.data(forType: archiveType),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let archive = plist as? [String: Any] {
            var resources: [[String: Any]] = []
            if let main = archive["WebMainResource"] as? [String: Any] { resources.append(main) }
            resources.append(contentsOf: archive["WebSubresources"] as? [[String: Any]] ?? [])
            for resource in resources {
                if let urlStr = resource["WebResourceURL"] as? String,
                   let source = VoidGIF.source(for: urlStr) {
                    return source
                }
            }
            if let main = archive["WebMainResource"] as? [String: Any],
               let htmlData = main["WebResourceData"] as? Data,
               let html = String(data: htmlData, encoding: .utf8) {
                let base = (main["WebResourceURL"] as? String).flatMap(URL.init(string:))
                if let source = VoidGIF.source(fromHTML: html, baseURL: base) {
                    return source
                }
            }
        }
        return nil
    }

    @discardableResult
    func swallowGIF(_ data: Data, preferredTitle: String? = nil, feedback: Bool = true) -> Bool {
        let id = UUID()
        guard let url = try? VoidGIF.save(data, persistence: persistence, id: id) else { return false }
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let title = preferredTitle ?? "GIF-\(formatter.string(from: Date())).gif"
        items.insert(VoidItem(id: id, kind: .image, title: title, filePath: url.path), at: 0)
        persistItems()
        if feedback { triggerSwallowFeedback() }
        return true
    }

    private func swallowAnimated(_ source: VoidGIF.Source, fallbackImage: Data? = nil) -> Bool {
        switch source {
        case .data(let data):
            return swallowGIF(data)
        case .remote(let url):
            let id = UUID()
            triggerSwallowFeedback()
            gifTasks[id] = Task { @MainActor [weak self] in
                do {
                    let data = try await VoidGIF.loadRemote(url)
                    guard let self = self, !Task.isCancelled else { return }
                    self.gifTasks[id] = nil
                    let base = url.deletingPathExtension().lastPathComponent
                    let title = base.isEmpty ? nil : base + ".gif"
                    if !self.swallowGIF(data, preferredTitle: title, feedback: false) {
                        self.saveURLItem(url, feedback: false)
                    }
                } catch {
                    guard let self = self, !Task.isCancelled else { return }
                    self.gifTasks[id] = nil
                    // Keep the content if the network or conversion fails (without double-playing swallow feedback).
                    if let fallbackImage = fallbackImage, let image = NSImage(data: fallbackImage) {
                        self.swallowImage(image, preferredTitle: nil, feedback: false)
                    } else {
                        self.saveURLItem(url, feedback: false)
                    }
                    self.showToast(L10n.t(.imageLoadFailed, language: self.settings.language))
                }
            }
            return true
        }
    }

    func swallowClipboard() {
        if !swallow(pasteboard: .general) {
            showToast(L10n.t(.clipboardEmpty, language: settings.language))
        }
    }

    func swallowFiles(_ urls: [URL], silentIfDuplicate: Bool = false) {
        var added = 0
        var promoted = 0
        for url in urls {
            let standardized = url.standardizedFileURL.path
            if items.contains(where: { $0.filePath == standardized }) {
                if silentIfDuplicate { continue }
                VoidShelfLogic.promoteExistingFilePath(standardized, in: &items)
                promoted += 1
                continue
            }
            let filename = url.lastPathComponent
            let isManaged = persistence.isManagedStorageFile(standardized)
            if VoidGIF.isGIFFile(url) {
                if !isManaged && VoidShelfLogic.shouldCopyLocalGIFToStorage(url) {
                    let id = UUID()
                    if let saved = try? VoidGIF.saveFile(url, persistence: persistence, id: id) {
                        let title = url.pathExtension.lowercased() == "gif"
                            ? filename
                            : url.deletingPathExtension().lastPathComponent + ".gif"
                        items.insert(VoidItem(id: id, kind: .image, title: title, filePath: saved.path), at: 0)
                        added += 1
                        continue
                    }
                }
                let bookmark = isManaged ? nil : VoidBookmark.makeBookmark(for: url)
                items.insert(VoidItem(kind: .image, title: filename, filePath: standardized, bookmarkData: bookmark), at: 0)
                added += 1
                continue
            }
            let kind: VoidItemKind = ScreenshotMatcher.isImageFilename(filename) ? .image : .file
            let bookmark = isManaged ? nil : VoidBookmark.makeBookmark(for: url)
            let item = VoidItem(
                kind: kind,
                title: filename,
                filePath: standardized,
                bookmarkData: bookmark
            )
            items.insert(item, at: 0)
            added += 1
        }
        if added > 0 {
            persistItems()
            triggerSwallowFeedback()
        } else if promoted > 0 {
            persistItems()
            showToast(L10n.t(.movedToTop, language: settings.language))
        }
    }

    func swallowImage(_ image: NSImage, preferredTitle: String?, feedback: Bool = true) {
        guard let tiffData = image.tiffRepresentation else { return }
        let id = UUID()
        let persistence = self.persistence
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let title = preferredTitle ?? "Image-\(formatter.string(from: Date())).png"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let bitmap = NSBitmapImageRep(data: tiffData),
                  let pngData = bitmap.representation(using: .png, properties: [:]),
                  let savedURL = try? persistence.saveStorageFile(data: pngData, fileExtension: "png", id: id) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let item = VoidItem(id: id, kind: .image, title: title, filePath: savedURL.path)
                self.items.insert(item, at: 0)
                self.persistItems()
                if feedback { self.triggerSwallowFeedback() }
            }
        }
    }

    /// Saves already-encoded PNG bytes straight to managed storage without redundant TIFF round-tripping.
    func swallowPNGData(_ pngData: Data, preferredTitle: String? = nil, feedback: Bool = true) -> Bool {
        guard !pngData.isEmpty else { return false }
        let id = UUID()
        guard let savedURL = try? persistence.saveStorageFile(data: pngData, fileExtension: "png", id: id) else {
            return false
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let title = preferredTitle ?? "Image-\(formatter.string(from: Date())).png"
        let item = VoidItem(id: id, kind: .image, title: title, filePath: savedURL.path)
        items.insert(item, at: 0)
        persistItems()
        if feedback { triggerSwallowFeedback() }
        return true
    }

    func swallowURL(_ url: URL) {
        if VoidGIF.isRemoteGIF(url), swallowAnimated(.remote(url)) {
            return
        }
        saveURLItem(url)
    }

    private func saveURLItem(_ url: URL, feedback: Bool = true) {
        let title = url.host ?? url.absoluteString
        let item = VoidItem(
            kind: .url,
            title: title,
            urlString: url.absoluteString
        )
        items.insert(item, at: 0)
        persistItems()
        if feedback { triggerSwallowFeedback() }
    }

    func swallowText(_ text: String) {
        let cleaned = TextCleaner.cleanPlainText(text)
        guard !cleaned.isEmpty else { return }
        let title = TextCleaner.makeSnippetTitle(cleaned)
        let item = VoidItem(
            kind: .text,
            title: title,
            textContent: cleaned
        )
        items.insert(item, at: 0)
        persistItems()
        triggerSwallowFeedback()
    }
}
