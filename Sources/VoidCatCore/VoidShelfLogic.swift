import Foundation

/// Pure, UI-independent shelf rules shared by `VoidStore`, `OrbitMiniatureView`, and `VoidCatTests`.
public enum VoidShelfLogic {
    /// Returns true when a file/image item points to a local path that no longer exists on disk.
    public static func isMissingFile(
        _ item: VoidItem,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        guard item.kind == .file || item.kind == .image, let path = item.filePath else {
            return false
        }
        return !fileExists(path)
    }

    /// Filters out items whose underlying local file has been moved or deleted.
    public static func draggableItems(
        from items: [VoidItem],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [VoidItem] {
        items.filter { !isMissingFile($0, fileExists: fileExists) }
    }

    /// Returns the IDs of all broken-link file/image items.
    public static func missingItemIDs(
        in items: [VoidItem],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [UUID] {
        items.filter { isMissingFile($0, fileExists: fileExists) }.map(\.id)
    }

    /// Promotes an already-stored local file (matched by standardized path) to the front of the list,
    /// preserving its ID and pin state instead of creating a duplicate entry.
    /// Returns `true` if a matching item existed and was promoted.
    @discardableResult
    public static func promoteExistingFilePath(_ standardizedPath: String, in items: inout [VoidItem]) -> Bool {
        guard let existingIndex = items.firstIndex(where: { $0.filePath == standardizedPath }) else {
            return false
        }
        if existingIndex > 0 {
            let existing = items.remove(at: existingIndex)
            items.insert(existing, at: 0)
        }
        return true
    }

    /// Toggles `id` inside `selectedIDs`, ignoring IDs that do not exist in `items`.
    public static func toggleSelection(
        id: UUID,
        in selectedIDs: inout Set<UUID>,
        items: [VoidItem]
    ) {
        guard items.contains(where: { $0.id == id }) else { return }
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    /// Returns selected items preserving shelf display order.
    public static func selectedItems(in items: [VoidItem], selectedIDs: Set<UUID>) -> [VoidItem] {
        guard !selectedIDs.isEmpty else { return [] }
        return items.filter { selectedIDs.contains($0.id) }
    }

    /// Computes the exact ordered drag payload when a user drags `grabbed` from the orbit shelf:
    /// - Missing files produce an empty payload.
    /// - Dragging a selected item when multiple valid items are selected drags ALL valid selected items,
    ///   with `grabbed` placed first so it sits at the top of macOS's `.pile` stack preview.
    /// - Dragging an unselected item drags only that single item.
    public static func dragPayload(
        grabbed: VoidItem,
        selectedIDs: Set<UUID>,
        items: [VoidItem],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [VoidItem] {
        guard !isMissingFile(grabbed, fileExists: fileExists) else { return [] }
        if selectedIDs.contains(grabbed.id) {
            let selectedDraggable = items.filter {
                selectedIDs.contains($0.id) && !isMissingFile($0, fileExists: fileExists)
            }
            if selectedDraggable.count > 1 {
                return [grabbed] + selectedDraggable.filter { $0.id != grabbed.id }
            }
        }
        return [grabbed]
    }

    /// True whenever VoidCat should completely suspend display-link animation and pointer polling
    /// (zero CPU/GPU wakeups while hidden, asleep, display off, or screen locked).
    public static func isPowerPaused(
        panelHidden: Bool,
        systemSleeping: Bool,
        displaySleeping: Bool,
        sessionLocked: Bool
    ) -> Bool {
        panelHidden || systemSleeping || displaySleeping || sessionLocked
    }

    /// True when an empty cat should stay click-through to ordinary desktop clicks and hovers.
    /// External drags are handled before this check; holding ⌥ Option temporarily restores normal interaction.
    public static func shouldAllowEmptyClickThrough(
        autoDodgeWhenEmpty: Bool,
        itemCount: Int,
        shelfOpen: Bool,
        externalDragActive: Bool,
        optionKeyHeld: Bool,
        carryActive: Bool,
        isVerticalDragging: Bool,
        isFreeFalling: Bool,
        holdEdgeHidden: Bool,
        isInternalDrag: Bool,
        capturedMousePress: Bool,
        isTransientActionActive: Bool
    ) -> Bool {
        guard autoDodgeWhenEmpty, itemCount == 0, !shelfOpen else { return false }
        if externalDragActive || optionKeyHeld || carryActive || isVerticalDragging
            || isFreeFalling || holdEdgeHidden || isInternalDrag || capturedMousePress
            || isTransientActionActive {
            return false
        }
        return true
    }

    /// Returns true only when a dropped local GIF lives in an ephemeral temporary/cache/app-container
    /// folder or lacks a `.gif` extension and therefore must be copied into managed `Storage/`.
    /// Ordinary local `.gif` files (Desktop, Downloads, Documents, etc.) are referenced by their
    /// original path—just like local PNGs and PDFs—so dragging them out to Finder moves the original file.
    public static func shouldCopyLocalGIFToStorage(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() != "gif" {
            return true
        }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let ephemeralPrefixes = [
            tempRoot.hasSuffix("/") ? tempRoot : tempRoot + "/",
            "/tmp/",
            "/private/tmp/",
            "/var/folders/",
            "/private/var/folders/"
        ]
        if ephemeralPrefixes.contains(where: { path.hasPrefix($0) }) {
            return true
        }
        if path.contains("/Library/Caches/")
            || path.contains("/Library/Containers/")
            || path.contains("/Library/Group Containers/") {
            return true
        }
        return false
    }
}
