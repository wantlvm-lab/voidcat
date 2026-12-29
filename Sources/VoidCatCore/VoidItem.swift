import Foundation

public enum VoidItemKind: String, Codable, Sendable, Equatable {
    case file
    case image
    case url
    case text
}

public enum VoidEdgeSide: String, Codable, Sendable, Equatable, CaseIterable {
    case right
    case left
}

public struct VoidItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let kind: VoidItemKind
    public var title: String
    public var filePath: String?
    public var textContent: String?
    public var urlString: String?
    public var isPinned: Bool
    public let createdAt: Date
    /// Optional security-scoped bookmark data so local file/image references remain readable
    /// across app relaunches inside the Mac App Store App Sandbox.
    public var bookmarkData: Data?

    public init(
        id: UUID = UUID(),
        kind: VoidItemKind,
        title: String,
        filePath: String? = nil,
        textContent: String? = nil,
        urlString: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        bookmarkData: Data? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.filePath = filePath
        self.textContent = textContent
        self.urlString = urlString
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.bookmarkData = bookmarkData
    }

    public var fileURL: URL? {
        guard let filePath else { return nil }
        return URL(fileURLWithPath: filePath)
    }

    public var webURL: URL? {
        guard let urlString else { return nil }
        return URL(string: urlString)
    }

    public var subtitle: String {
        switch kind {
        case .file:
            return fileURL?.pathExtension.uppercased().nilIfEmpty ?? "FILE"
        case .image:
            return fileURL?.pathExtension.uppercased().nilIfEmpty ?? "IMAGE"
        case .url:
            return webURL?.host ?? "LINK"
        case .text:
            let count = textContent?.count ?? 0
            return "\(count) chars"
        }
    }
}

public enum VoidLanguage: String, Codable, CaseIterable, Equatable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case es = "es"
    case fr = "fr"
    case de = "de"
    case pt = "pt"
    case ru = "ru"
    case it = "it"
    case ar = "ar"

    /// Name shown in the language picker, written in that language itself.
    public var nativeName: String {
        switch self {
        case .system: return "System"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .pt: return "Português"
        case .ru: return "Русский"
        case .it: return "Italiano"
        case .ar: return "العربية"
        }
    }

    /// The concrete language to render. `.system` follows the first supported macOS preferred language.
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> VoidLanguage {
        guard self == .system else { return self }
        for identifier in preferredLanguages {
            if let match = VoidLanguage.match(identifier: identifier) {
                return match
            }
        }
        return .en
    }

    static func match(identifier: String) -> VoidLanguage? {
        let id = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        let parts = id.split(separator: "-").map(String.init)
        guard let primary = parts.first else { return nil }
        if primary == "zh" {
            let traditional = parts.contains("hant")
                || parts.contains("tw")
                || parts.contains("hk")
                || parts.contains("mo")
            return traditional ? .zhHant : .zhHans
        }
        switch primary {
        case "en": return .en
        case "ja": return .ja
        case "ko": return .ko
        case "es": return .es
        case "fr": return .fr
        case "de": return .de
        case "pt": return .pt
        case "ru": return .ru
        case "it": return .it
        case "ar": return .ar
        default: return nil
        }
    }
}

public enum VoidCatStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case classicBlack
    case orangeTabby
}

public struct VoidSettings: Codable, Sendable, Equatable {
    public var edgeSide: VoidEdgeSide
    public var autoCatchScreenshots: Bool
    public var soundEnabled: Bool
    public var verticalRatio: Double
    /// When true, the open shelf tucks back into VoidCat after a click outside the panel
    /// or after an item is dragged out. When false, the shelf stays open until closed manually.
    public var autoCollapse: Bool
    /// UI language. `.system` follows macOS preferred languages.
    public var language: VoidLanguage
    /// Visual skin of the desktop cat. Existing installs keep the original black cat.
    public var catStyle: VoidCatStyle
    /// Optional security-scoped bookmark for the user-authorized screenshot folder (used under App Sandbox).
    public var screenshotDirectoryBookmark: Data?
    /// True once the one-time first-launch welcome sheet has been dismissed (defaults to `false` on fresh install,
    /// while legacy `settings.json` files decode as `true` so existing users are never re-prompted).
    public var hasCompletedOnboarding: Bool
    /// When true, an empty cat stays tucked close to the screen edge and shyly ducks aside as a
    /// translucent click-through silhouette on normal hover (external drags and ⌥ Option override).
    public var autoDodgeWhenEmpty: Bool
    /// Optional CGDirectDisplayID of the monitor where the cat was last docked (multi-display persistence).
    public var preferredDisplayID: UInt32?

    /// Default vertical dock position in AppKit screen ratio (0 = bottom, 1 = top).
    /// 0.42 sits just slightly below vertical center with comfortable clearance above the Dock when expanded.
    public static let defaultVerticalRatio: Double = 0.42

    public init(
        edgeSide: VoidEdgeSide = .left,
        autoCatchScreenshots: Bool = false,
        soundEnabled: Bool = true,
        verticalRatio: Double = VoidSettings.defaultVerticalRatio,
        autoCollapse: Bool = true,
        language: VoidLanguage = .system,
        catStyle: VoidCatStyle = .classicBlack,
        screenshotDirectoryBookmark: Data? = nil,
        hasCompletedOnboarding: Bool = false,
        autoDodgeWhenEmpty: Bool = true,
        preferredDisplayID: UInt32? = nil
    ) {
        self.edgeSide = edgeSide
        self.autoCatchScreenshots = autoCatchScreenshots
        self.soundEnabled = soundEnabled
        self.verticalRatio = verticalRatio
        self.autoCollapse = autoCollapse
        self.language = language
        self.catStyle = catStyle
        self.screenshotDirectoryBookmark = screenshotDirectoryBookmark
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.autoDodgeWhenEmpty = autoDodgeWhenEmpty
        self.preferredDisplayID = preferredDisplayID
    }

    private enum CodingKeys: String, CodingKey {
        case edgeSide
        case autoCatchScreenshots
        case soundEnabled
        case verticalRatio
        case autoCollapse
        case language
        case catStyle
        case screenshotDirectoryBookmark
        case hasCompletedOnboarding
        case autoDodgeWhenEmpty
        case preferredDisplayID
    }

    /// Backwards compatible: settings saved by older builds lack newer keys and fall back to defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        edgeSide = try container.decodeIfPresent(VoidEdgeSide.self, forKey: .edgeSide) ?? .left
        autoCatchScreenshots = try container.decodeIfPresent(Bool.self, forKey: .autoCatchScreenshots) ?? false
        soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        verticalRatio = try container.decodeIfPresent(Double.self, forKey: .verticalRatio) ?? VoidSettings.defaultVerticalRatio
        autoCollapse = try container.decodeIfPresent(Bool.self, forKey: .autoCollapse) ?? true
        // Unknown future language codes must not wipe the rest of the settings.
        if let raw = try? container.decodeIfPresent(String.self, forKey: .language),
           let parsed = VoidLanguage(rawValue: raw) {
            language = parsed
        } else {
            language = .system
        }
        if let raw = try? container.decodeIfPresent(String.self, forKey: .catStyle),
           let parsed = VoidCatStyle(rawValue: raw) {
            catStyle = parsed
        } else {
            catStyle = .classicBlack
        }
        screenshotDirectoryBookmark = try? container.decodeIfPresent(Data.self, forKey: .screenshotDirectoryBookmark)
        hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? true
        autoDodgeWhenEmpty = try container.decodeIfPresent(Bool.self, forKey: .autoDodgeWhenEmpty) ?? true
        preferredDisplayID = try container.decodeIfPresent(UInt32.self, forKey: .preferredDisplayID)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
