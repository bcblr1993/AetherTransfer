import Combine
import Foundation

public typealias SyncCompareMode = SyncComparisonRule

extension SyncOptions: Codable, Hashable {
    private enum CodingKeys: String, CodingKey {
        case timeOffsetSeconds
        case modifiedWithinSeconds
        case followSymlinks
        case simulateOnly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            timeOffsetSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .timeOffsetSeconds) ?? 0,
            modifiedWithinSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .modifiedWithinSeconds),
            followSymlinks: try container.decodeIfPresent(Bool.self, forKey: .followSymlinks) ?? false,
            simulateOnly: try container.decodeIfPresent(Bool.self, forKey: .simulateOnly) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(timeOffsetSeconds, forKey: .timeOffsetSeconds)
        try container.encodeIfPresent(modifiedWithinSeconds, forKey: .modifiedWithinSeconds)
        try container.encode(followSymlinks, forKey: .followSymlinks)
        try container.encode(simulateOnly, forKey: .simulateOnly)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(timeOffsetSeconds)
        hasher.combine(modifiedWithinSeconds)
        hasher.combine(followSymlinks)
        hasher.combine(simulateOnly)
    }
}

/// Non-secret saved folder-sync preset referencing a favorite server by UUID.
public struct SyncPreset: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var favoriteServerID: UUID
    public var localPath: String
    public var remotePath: String
    public var direction: SyncDirection
    public var compareMode: SyncCompareMode
    public var deleteOrphans: Bool
    public var options: SyncOptions

    public init(
        id: UUID = UUID(),
        name: String,
        favoriteServerID: UUID,
        localPath: String,
        remotePath: String,
        direction: SyncDirection = .localToRemote,
        compareMode: SyncCompareMode = .sizeAndDate,
        deleteOrphans: Bool = false,
        options: SyncOptions = SyncOptions()
    ) {
        self.id = id
        self.name = name
        self.favoriteServerID = favoriteServerID
        self.localPath = localPath
        self.remotePath = remotePath
        self.direction = direction
        self.compareMode = compareMode
        self.deleteOrphans = deleteOrphans
        self.options = options
    }
}

/// Persists non-secret `SyncPreset` records as JSON in `UserDefaults`.
@MainActor
public final class SyncPresetStore: ObservableObject {
    public static let defaultStorageKey = "com.aethernative.AetherTransfer.v7.syncPresets"
    public static let shared = SyncPresetStore()

    private let userDefaults: UserDefaults
    public let storageKey: String

    @Published public private(set) var presets: [SyncPreset] = []

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SyncPresetStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.presets = Self.loadPresets(from: userDefaults, key: storageKey)
    }

    public convenience init(
        suiteName: String?,
        storageKey: String = SyncPresetStore.defaultStorageKey
    ) {
        let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        self.init(userDefaults: defaults, storageKey: storageKey)
    }

    @discardableResult
    public func add(_ preset: SyncPreset) -> SyncPreset {
        if let existingIndex = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[existingIndex] = preset
        } else {
            presets.append(preset)
        }
        persist()
        return preset
    }

    public func update(_ preset: SyncPreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[index] = preset
        persist()
    }

    public func delete(id: UUID) {
        let originalCount = presets.count
        presets.removeAll { $0.id == id }
        if presets.count != originalCount {
            persist()
        }
    }

    public func delete(_ preset: SyncPreset) {
        delete(id: preset.id)
    }

    public func preset(id: UUID) -> SyncPreset? {
        presets.first { $0.id == id }
    }

    public func clear() {
        presets.removeAll()
        userDefaults.removeObject(forKey: storageKey)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) {
            userDefaults.set(data, forKey: storageKey)
        }
    }

    private static func loadPresets(from userDefaults: UserDefaults, key: String) -> [SyncPreset] {
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SyncPreset].self, from: data) else {
            return []
        }
        return decoded
    }
}

public enum AutomationAction: Equatable, Sendable {
    case syncPreset(UUID)
    case sync(favoriteQuery: String, localPath: String?, remotePath: String?, direction: SyncDirection?, simulateOnly: Bool)
    case browse(favoriteQuery: String, remotePath: String)
    case search(favoriteQuery: String?, query: String)
    case download(favoriteQuery: String, remotePath: String, localPath: String?)
    case connectFavorite(String)
}

public enum AutomationURLRouterError: Error, LocalizedError, Equatable, Sendable {
    case urlContainsCredentials
    case forbiddenQueryKey(String)
    case invalidPresetID(String)
    case missingParameter(String)
    case invalidRemotePath
    case invalidLocalPath
    case invalidDirection(String)
    case invalidBooleanParameter(name: String, value: String)

    public var errorDescription: String? {
        switch self {
        case .urlContainsCredentials:
            return L10n.tr(
                "出于安全原因，自动化 URL 不得包含用户名或密码。",
                "Automation URLs must not contain embedded user credentials."
            )
        case .forbiddenQueryKey(let key):
            return L10n.tr(
                "出于安全原因，自动化 URL 禁止包含敏感参数：\(key)",
                "Automation URLs must not contain sensitive query parameter: \(key)"
            )
        case .invalidPresetID(let raw):
            return L10n.tr(
                "无效的同步预设 ID：\(raw)",
                "Invalid sync preset ID: \(raw)"
            )
        case .missingParameter(let name):
            return L10n.tr(
                "自动化 URL 缺少必需参数：\(name)",
                "Automation URL is missing required parameter: \(name)"
            )
        case .invalidRemotePath:
            return L10n.tr(
                "自动化 URL 中的远程路径不合法。",
                "Invalid remote path in automation URL."
            )
        case .invalidLocalPath:
            return L10n.tr(
                "自动化 URL 中的本地路径不合法。",
                "Invalid local path in automation URL."
            )
        case .invalidDirection(let raw):
            return L10n.tr(
                "无效的同步方向：\(raw)",
                "Invalid sync direction: \(raw)"
            )
        case .invalidBooleanParameter(let name, let value):
            return L10n.tr(
                "参数 \(name) 的布尔值无效：\(value)",
                "Invalid boolean value for \(name): \(value)"
            )
        }
    }
}

/// Parses and constructs `aethertransfer://` automation URLs for Shortcuts and deep links.
public enum AutomationURLRouter: Sendable {
    public static let forbiddenQueryKeys: Set<String> = [
        "password",
        "passphrase",
        "secret",
        "token",
        "key",
        "aws_secret_access_key"
    ]

    private static let extraRedactedQueryKeys: Set<String> = [
        "access_token",
        "secret_key",
        "private_key",
        "aws_access_key_id",
        "aws_session_token",
        "sig",
        "sas_token",
        "x-amz-signature",
        "x-amz-security-token",
        "x-auth-token",
        "x-auth-key",
        "client_secret",
        "api_key",
        "refresh_token",
        "session_token"
    ]

    private static let allForbiddenQueryKeys: Set<String> = forbiddenQueryKeys.union(extraRedactedQueryKeys)

    private static let supportedRoutes: Set<String> = [
        "sync",
        "browse",
        "search",
        "download",
        "connect"
    ]

    public static func parse(_ url: URL) throws -> AutomationAction? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)

        if url.user != nil || url.password != nil ||
            components?.user != nil || components?.password != nil ||
            components?.percentEncodedUser != nil || components?.percentEncodedPassword != nil {
            throw AutomationURLRouterError.urlContainsCredentials
        }

        let queryItems = components?.queryItems ?? []
        for item in queryItems {
            let normalizedName = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if allForbiddenQueryKeys.contains(normalizedName) {
                throw AutomationURLRouterError.forbiddenQueryKey(item.name)
            }
        }

        guard let components,
              let scheme = components.scheme?.lowercased(),
              scheme == "aethertransfer" else {
            return nil
        }

        let route = resolveRoute(components: components)
        guard supportedRoutes.contains(route) else {
            return nil
        }

        switch route {
        case "sync":
            return try parseSyncAction(queryItems: queryItems)
        case "browse":
            return try parseBrowseAction(queryItems: queryItems)
        case "search":
            return try parseSearchAction(queryItems: queryItems)
        case "download":
            return try parseDownloadAction(queryItems: queryItems)
        case "connect":
            return try parseConnectAction(queryItems: queryItems)
        default:
            return nil
        }
    }

    public static func redactedURLString(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return TranscriptRedactor.sanitize(url.absoluteString)
        }

        components.user = nil
        components.password = nil
        if let fragment = components.fragment, !fragment.isEmpty {
            let sanitizedFragment = TranscriptRedactor.sanitize(fragment)
            components.fragment = sanitizedFragment
        }

        if let items = components.queryItems, !items.isEmpty {
            let redactedMarker = "__AETHER_REDACTED__"
            var didRedactQuery = false
            components.queryItems = items.map { item in
                let normalized = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if allForbiddenQueryKeys.contains(normalized) {
                    didRedactQuery = true
                    return URLQueryItem(name: item.name, value: redactedMarker)
                }
                return item
            }
            if let rendered = components.string {
                let replaced = didRedactQuery
                    ? rendered.replacingOccurrences(of: redactedMarker, with: "[REDACTED]")
                    : rendered
                return TranscriptRedactor.sanitize(replaced)
            }
        }

        return TranscriptRedactor.sanitize(components.string ?? url.absoluteString)
    }

    public static func automationURL(forPreset preset: SyncPreset) -> URL {
        var components = URLComponents()
        components.scheme = "aethertransfer"
        components.host = "sync"
        components.queryItems = [
            URLQueryItem(name: "preset", value: preset.id.uuidString)
        ]
        return components.url ?? URL(string: "aethertransfer://sync?preset=\(preset.id.uuidString)")!
    }

    public static func automationURL(forServer profile: ServerProfile) -> URL {
        var components = URLComponents()
        components.scheme = "aethertransfer"
        components.host = "connect"
        components.queryItems = [
            URLQueryItem(name: "favorite", value: profile.id.uuidString)
        ]
        return components.url ?? URL(string: "aethertransfer://connect?favorite=\(profile.id.uuidString)")!
    }

    // MARK: - Private Route Parsers

    private static func resolveRoute(components: URLComponents) -> String {
        if let host = components.host, !host.isEmpty {
            return host.lowercased()
        }
        let firstSegment = components.path.split(separator: "/", omittingEmptySubsequences: true).first
        return (firstSegment.map(String.init) ?? "").lowercased()
    }

    private static func parseSyncAction(queryItems: [URLQueryItem]) throws -> AutomationAction {
        if let presetRaw = queryValue(in: queryItems, keys: ["preset", "presetid", "preset_id"]) {
            guard let presetID = UUID(uuidString: presetRaw) else {
                throw AutomationURLRouterError.invalidPresetID(presetRaw)
            }
            return .syncPreset(presetID)
        }

        guard let favorite = queryValue(in: queryItems, keys: ["favorite", "favoritequery", "server", "profile", "profileid"]) else {
            throw AutomationURLRouterError.missingParameter("favorite")
        }

        let localPath = try optionalValidatedLocalPath(in: queryItems, keys: ["local", "localpath"])
        let remotePath = try optionalNormalizedRemotePath(in: queryItems, keys: ["remote", "remotepath", "path"])
        let direction = try parseDirection(in: queryItems)
        let simulateOnly = try parseBool(in: queryItems, keys: ["simulate", "simulateonly", "dryrun"], defaultValue: false)

        return .sync(
            favoriteQuery: favorite,
            localPath: localPath,
            remotePath: remotePath,
            direction: direction,
            simulateOnly: simulateOnly
        )
    }

    private static func parseBrowseAction(queryItems: [URLQueryItem]) throws -> AutomationAction {
        guard let favorite = queryValue(in: queryItems, keys: ["favorite", "favoritequery", "server", "profile", "profileid"]) else {
            throw AutomationURLRouterError.missingParameter("favorite")
        }
        let remotePath = try optionalNormalizedRemotePath(in: queryItems, keys: ["remote", "remotepath", "path"]) ?? "/"
        return .browse(favoriteQuery: favorite, remotePath: remotePath)
    }

    private static func parseSearchAction(queryItems: [URLQueryItem]) throws -> AutomationAction {
        guard let query = queryValue(in: queryItems, keys: ["query", "q"]) else {
            throw AutomationURLRouterError.missingParameter("query")
        }
        let favorite = queryValue(in: queryItems, keys: ["favorite", "favoritequery", "server", "profile", "profileid"])
        return .search(favoriteQuery: favorite, query: query)
    }

    private static func parseDownloadAction(queryItems: [URLQueryItem]) throws -> AutomationAction {
        guard let favorite = queryValue(in: queryItems, keys: ["favorite", "favoritequery", "server", "profile", "profileid"]) else {
            throw AutomationURLRouterError.missingParameter("favorite")
        }
        guard let remotePath = try optionalNormalizedRemotePath(in: queryItems, keys: ["remote", "remotepath", "path"]) else {
            throw AutomationURLRouterError.missingParameter("remote")
        }
        let localPath = try optionalValidatedLocalPath(in: queryItems, keys: ["local", "localpath"])
        return .download(favoriteQuery: favorite, remotePath: remotePath, localPath: localPath)
    }

    private static func parseConnectAction(queryItems: [URLQueryItem]) throws -> AutomationAction {
        guard let favorite = queryValue(in: queryItems, keys: ["favorite", "favoritequery", "server", "name", "profile", "profileid", "id", "query"]) else {
            throw AutomationURLRouterError.missingParameter("favorite")
        }
        return .connectFavorite(favorite)
    }

    private static func queryValue(in items: [URLQueryItem], keys: [String]) -> String? {
        for key in keys {
            if let match = items.first(where: { $0.name.lowercased() == key }),
               let value = match.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func optionalValidatedLocalPath(in items: [URLQueryItem], keys: [String]) throws -> String? {
        guard let raw = queryValue(in: items, keys: keys) else {
            return nil
        }
        guard raw.hasPrefix("/"),
              !raw.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\r" || $0 == "\n" }),
              !raw.split(separator: "/").contains("..") else {
            throw AutomationURLRouterError.invalidLocalPath
        }
        return raw
    }

    private static func optionalNormalizedRemotePath(in items: [URLQueryItem], keys: [String]) throws -> String? {
        guard let raw = queryValue(in: items, keys: keys) else {
            return nil
        }
        do {
            try RemotePath.validate(raw)
            return RemotePath.normalize(raw)
        } catch {
            throw AutomationURLRouterError.invalidRemotePath
        }
    }

    private static func parseDirection(in items: [URLQueryItem]) throws -> SyncDirection? {
        guard let raw = queryValue(in: items, keys: ["direction"]) else {
            return nil
        }
        if let exact = SyncDirection(rawValue: raw) {
            return exact
        }
        switch raw.lowercased() {
        case "upload", "localtoremote", "local_to_remote", "local-to-remote", "up":
            return .localToRemote
        case "download", "remotetolocal", "remote_to_local", "remote-to-local", "down":
            return .remoteToLocal
        case "bidirectional", "both", "twoway", "two_way", "two-way", "mirror":
            return .bidirectional
        default:
            throw AutomationURLRouterError.invalidDirection(raw)
        }
    }

    private static func parseBool(in items: [URLQueryItem], keys: [String], defaultValue: Bool) throws -> Bool {
        for key in keys {
            guard let match = items.first(where: { $0.name.lowercased() == key }),
                  let raw = match.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                continue
            }
            switch raw.lowercased() {
            case "1", "true", "yes", "y":
                return true
            case "0", "false", "no", "n":
                return false
            default:
                throw AutomationURLRouterError.invalidBooleanParameter(name: match.name, value: raw)
            }
        }
        return defaultValue
    }
}
