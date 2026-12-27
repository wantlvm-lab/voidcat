import AppKit
import Foundation
import VoidCatCore

@MainActor
final class VoidStore: ObservableObject {
    @Published var items: [VoidItem] = []
    @Published var settings: VoidSettings
    @Published var isShelfOpen: Bool = false
    /// Expanded shelf layout: true = stacked card deck (default), false = horizontal spread row.
    @Published var isShelfStacked: Bool = true
    @Published var isDragTargeted: Bool = false
    @Published var isSwallowingPulse: Bool = false
    @Published var toastMessage: String? = nil
    /// Monotonic counter bumped whenever something is swallowed (drives the rig's gulp).
    @Published var swallowTrigger: Int = 0
    /// Monotonic counter bumped whenever the void is cleared (drives the rig's satisfied digest animation).
    @Published var clearTrigger: Int = 0
    @Published var lastSwallowDate: Date? = nil

    let persistence: VoidPersistence
    private let sound = SoundSynthesizer()
    private var pulseTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    var onSettingsChanged: ((VoidSettings) -> Void)?

    init(persistence: VoidPersistence = .defaultApplicationSupport()) {
        self.persistence = persistence
        self.settings = persistence.loadSettings()
        self.items = persistence.loadItems()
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
        if isShelfOpen && settings.soundEnabled {
            sound.playSpit()
        }
    }

    func setShelfOpen(_ open: Bool) {
        guard isShelfOpen != open else { return }
        isShelfOpen = open
        if open && settings.soundEnabled {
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

    func toggleAutoCatchScreenshots() {
        settings.autoCatchScreenshots.toggle()
        persistSettings()
    }

    func setAutoCollapse(_ enabled: Bool) {
        guard settings.autoCollapse != enabled else { return }
        settings.autoCollapse = enabled
        persistSettings()
    }

    func setShelfStacked(_ stacked: Bool) {
        guard isShelfStacked != stacked else { return }
        isShelfStacked = stacked
    }

    func toggleShelfStacked() {
        isShelfStacked.toggle()
    }

    func toggleAutoCollapse() {
        setAutoCollapse(!settings.autoCollapse)
    }

    func toggleSound() {
        settings.soundEnabled.toggle()
        persistSettings()
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        persistItems()
    }

    func removeItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if let path = removed.filePath, persistence.isManagedStorageFile(path) {
            try? FileManager.default.removeItem(atPath: path)
        }
        persistItems()
        // Never leave an empty floating box behind when the last item is deleted
        if items.isEmpty {
            isShelfOpen = false
        }
    }

    func clearVoid() {
        let hadItems = !items.isEmpty
        for item in items {
            if let path = item.filePath, persistence.isManagedStorageFile(path) {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        items.removeAll()
        persistItems()
        if hadItems {
            clearTrigger += 1
        }
        isShelfOpen = false
    }

    private var dragOutCollapseTask: Task<Void, Never>?

    func handleDraggedOut(itemIDs: [UUID]) {
        for id in itemIDs {
            if let item = items.first(where: { $0.id == id }), !item.isPinned {
                removeItem(id: id)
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
            swallowFiles(fileURLs)
            return true
        }

        if let pngData = pasteboard.data(forType: .png), let image = NSImage(data: pngData) {
            swallowImage(image, preferredTitle: nil)
            return true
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

    func swallowClipboard() {
        if !swallow(pasteboard: .general) {
            showToast(L10n.t(.clipboardEmpty, language: settings.language))
        }
    }

    func swallowFiles(_ urls: [URL], silentIfDuplicate: Bool = false) {
        var added = 0
        for url in urls {
            let standardized = url.standardizedFileURL.path
            if silentIfDuplicate && items.contains(where: { $0.filePath == standardized }) {
                continue
            }
            let filename = url.lastPathComponent
            let kind: VoidItemKind = ScreenshotMatcher.isImageFilename(filename) ? .image : .file
            let item = VoidItem(
                kind: kind,
                title: filename,
                filePath: standardized
            )
            items.insert(item, at: 0)
            added += 1
        }
        if added > 0 {
            persistItems()
            triggerSwallowFeedback()
        }
    }

    func swallowImage(_ image: NSImage, preferredTitle: String?) {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return
        }
        let id = UUID()
        guard let savedURL = try? persistence.saveStorageFile(data: pngData, fileExtension: "png", id: id) else {
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let title = preferredTitle ?? "Image-\(formatter.string(from: Date())).png"
        let item = VoidItem(
            id: id,
            kind: .image,
            title: title,
            filePath: savedURL.path
        )
        items.insert(item, at: 0)
        persistItems()
        triggerSwallowFeedback()
    }

    func swallowURL(_ url: URL) {
        let title = url.host ?? url.absoluteString
        let item = VoidItem(
            kind: .url,
            title: title,
            urlString: url.absoluteString
        )
        items.insert(item, at: 0)
        persistItems()
        triggerSwallowFeedback()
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
