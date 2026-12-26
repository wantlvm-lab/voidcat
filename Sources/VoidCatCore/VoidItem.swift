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

    public init(
        id: UUID = UUID(),
        kind: VoidItemKind,
        title: String,
        filePath: String? = nil,
        textContent: String? = nil,
        urlString: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.filePath = filePath
        self.textContent = textContent
        self.urlString = urlString
        self.isPinned = isPinned
        self.createdAt = createdAt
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

public struct VoidSettings: Codable, Sendable, Equatable {
    public var edgeSide: VoidEdgeSide
    public var autoCatchScreenshots: Bool
    public var soundEnabled: Bool
    public var verticalRatio: Double
    /// When true, the open shelf tucks back into VoidCat after a click outside the panel
    /// or after an item is dragged out. When false, the shelf stays open until closed manually.
    public var autoCollapse: Bool

    public init(
        edgeSide: VoidEdgeSide = .left,
        autoCatchScreenshots: Bool = false,
        soundEnabled: Bool = true,
        verticalRatio: Double = 0.5,
        autoCollapse: Bool = true
    ) {
        self.edgeSide = edgeSide
        self.autoCatchScreenshots = autoCatchScreenshots
        self.soundEnabled = soundEnabled
        self.verticalRatio = verticalRatio
        self.autoCollapse = autoCollapse
    }

    private enum CodingKeys: String, CodingKey {
        case edgeSide
        case autoCatchScreenshots
        case soundEnabled
        case verticalRatio
        case autoCollapse
    }

    /// Backwards compatible: settings saved by older builds lack newer keys and fall back to defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        edgeSide = try container.decodeIfPresent(VoidEdgeSide.self, forKey: .edgeSide) ?? .left
        autoCatchScreenshots = try container.decodeIfPresent(Bool.self, forKey: .autoCatchScreenshots) ?? false
        soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        verticalRatio = try container.decodeIfPresent(Double.self, forKey: .verticalRatio) ?? 0.5
        autoCollapse = try container.decodeIfPresent(Bool.self, forKey: .autoCollapse) ?? true
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
