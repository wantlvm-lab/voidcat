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

    public init(
        edgeSide: VoidEdgeSide = .right,
        autoCatchScreenshots: Bool = true,
        soundEnabled: Bool = true,
        verticalRatio: Double = 0.5
    ) {
        self.edgeSide = edgeSide
        self.autoCatchScreenshots = autoCatchScreenshots
        self.soundEnabled = soundEnabled
        self.verticalRatio = verticalRatio
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
