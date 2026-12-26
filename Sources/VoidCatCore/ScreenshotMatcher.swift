import Foundation

public enum ScreenshotMatcher {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "webp", "tiff"
    ]

    public static let screenshotPrefixes: [String] = [
        "screenshot",
        "screen shot",
        "截屏",
        "屏幕快照",
        "cleanshot",
        "shottr",
        "xnapper"
    ]

    public static func isImageFilename(_ filename: String) -> Bool {
        guard !filename.hasPrefix(".") else { return false }
        let ext = (filename as NSString).pathExtension.lowercased()
        return imageExtensions.contains(ext)
    }

    public static func isLikelyScreenshot(filename: String) -> Bool {
        guard isImageFilename(filename) else { return false }
        let lower = filename.lowercased()
        return screenshotPrefixes.contains { lower.hasPrefix($0) }
    }

    public static func resolveScreenshotDirectory(customLocation: String?, homeDirectory: URL) -> URL {
        if let raw = customLocation?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw.hasPrefix("~/") {
                let relative = String(raw.dropFirst(2))
                return homeDirectory.appendingPathComponent(relative, isDirectory: true)
            }
            if raw == "~" {
                return homeDirectory
            }
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return homeDirectory.appendingPathComponent("Desktop", isDirectory: true)
    }
}
