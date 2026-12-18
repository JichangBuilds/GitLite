import Foundation

public struct PersistedAppState: Codable, Sendable {
    public var repositories: [RepositoryItem]
    public var preferences: AppPreferences
    public var lastSelectedRepositoryPath: String?

    public init(
        repositories: [RepositoryItem] = [],
        preferences: AppPreferences = AppPreferences(),
        lastSelectedRepositoryPath: String? = nil
    ) {
        self.repositories = repositories
        self.preferences = preferences
        self.lastSelectedRepositoryPath = lastSelectedRepositoryPath
    }
}

public final class RepositoryStore: Sendable {
    public let configURL: URL

    public init(configURL: URL? = nil) {
        if let configURL {
            self.configURL = configURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.configURL = appSupport
                .appendingPathComponent("GitLite", isDirectory: true)
                .appendingPathComponent("config.json")
        }
    }

    public func load() -> PersistedAppState {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return PersistedAppState()
        }
        do {
            let data = try Data(contentsOf: configURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(PersistedAppState.self, from: data)
        } catch {
            return PersistedAppState()
        }
    }

    public func save(_ state: PersistedAppState) throws {
        let dir = configURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: configURL, options: .atomic)
    }
}
