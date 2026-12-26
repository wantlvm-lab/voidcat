import Foundation

public struct VoidPersistence: Sendable {
    public let baseDirectory: URL
    public let metadataURL: URL
    public let storageDirectory: URL
    public let settingsURL: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
        self.metadataURL = baseDirectory.appendingPathComponent("items.json")
        self.storageDirectory = baseDirectory.appendingPathComponent("Storage", isDirectory: true)
        self.settingsURL = baseDirectory.appendingPathComponent("settings.json")
    }

    public static func defaultApplicationSupport() -> VoidPersistence {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("VoidCat", isDirectory: true)
        return VoidPersistence(baseDirectory: dir)
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
    }

    public func loadItems() -> [VoidItem] {
        guard let data = try? Data(contentsOf: metadataURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([VoidItem].self, from: data)) ?? []
    }

    public func saveItems(_ items: [VoidItem]) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        try data.write(to: metadataURL, options: .atomic)
    }

    public func loadSettings() -> VoidSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? JSONDecoder().decode(VoidSettings.self, from: data) else {
            return VoidSettings()
        }
        return decoded
    }

    public func saveSettings(_ settings: VoidSettings) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: settingsURL, options: .atomic)
    }

    public func saveStorageFile(data: Data, fileExtension: String, id: UUID = UUID()) throws -> URL {
        try ensureDirectories()
        let cleanExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let filename = cleanExt.isEmpty ? id.uuidString : "\(id.uuidString).\(cleanExt)"
        let url = storageDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func isManagedStorageFile(_ path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let storagePath = storageDirectory.standardizedFileURL.path
        return standardized.hasPrefix(storagePath + "/")
    }
}
