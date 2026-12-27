import Foundation

/// macOS App Sandbox & Security-Scoped Bookmark helpers (Foundation-only so `VoidCatCoreTests`
/// can verify bookmark persistence, stale refresh, and moved-file tracking directly).
public enum VoidBookmark {
    /// True when the current process is executing inside a macOS App Sandbox container.
    public static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    public struct Resolved: Sendable {
        public let url: URL
        public let refreshedBookmark: Data?
    }

    /// Creates an app-scoped security-scoped bookmark for a user-selected or dropped local URL.
    /// Falls back to read-only security scope when the target resides on a read-only volume.
    public static func makeBookmark(for url: URL) -> Data? {
        guard url.isFileURL else { return nil }
        if let rw = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            return rw
        }
        return try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// Resolves a stored security-scoped bookmark without triggering any OS UI dialogs.
    /// When the bookmark is stale (for example after the user renamed or moved the file),
    /// returns a freshly generated replacement bookmark if available.
    public static func resolveBookmark(_ data: Data) -> Resolved? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        let refreshed = isStale ? makeBookmark(for: url) : nil
        return Resolved(url: url, refreshedBookmark: refreshed)
    }
}

/// Balances every `startAccessingSecurityScopedResource()` with a matching
/// `stopAccessingSecurityScopedResource()` so VoidCat never leaks kernel sandbox extensions.
@MainActor
public final class SecurityScopedAccessRegistry {
    private var activeItemURLs: [UUID: URL] = [:]
    private var activeScreenshotDirectoryURL: URL?

    public init() {}

    public var screenshotDirectoryURL: URL? {
        activeScreenshotDirectoryURL
    }

    public var activeItemCount: Int {
        activeItemURLs.count
    }

    /// Resolves and starts security-scoped access for a stored item's bookmark.
    /// Returns the resolved URL (and refreshed bookmark if stale) when resolution succeeds.
    public func activateItem(id: UUID, bookmarkData: Data) -> VoidBookmark.Resolved? {
        releaseItem(id: id)
        guard let resolved = VoidBookmark.resolveBookmark(bookmarkData) else {
            return nil
        }
        if resolved.url.startAccessingSecurityScopedResource() {
            activeItemURLs[id] = resolved.url
        }
        return resolved
    }

    public func releaseItem(id: UUID) {
        if let url = activeItemURLs.removeValue(forKey: id) {
            url.stopAccessingSecurityScopedResource()
        }
    }

    public func releaseAllItems() {
        for url in activeItemURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeItemURLs.removeAll()
    }

    /// Resolves and starts security-scoped access for the user-authorized screenshot directory.
    public func activateScreenshotDirectory(bookmarkData: Data) -> VoidBookmark.Resolved? {
        releaseScreenshotDirectory()
        guard let resolved = VoidBookmark.resolveBookmark(bookmarkData) else {
            return nil
        }
        if resolved.url.startAccessingSecurityScopedResource() {
            activeScreenshotDirectoryURL = resolved.url
        }
        return resolved
    }

    public func releaseScreenshotDirectory() {
        if let url = activeScreenshotDirectoryURL {
            url.stopAccessingSecurityScopedResource()
            activeScreenshotDirectoryURL = nil
        }
    }

    public func releaseAll() {
        releaseAllItems()
        releaseScreenshotDirectory()
    }
}
