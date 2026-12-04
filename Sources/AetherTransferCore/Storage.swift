import Foundation
import Security

public struct ProfileStore: Sendable {
    public let file: URL
    public init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AetherTransfer/servers.json")
    }
    public func load() throws -> [ServerProfile] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([ServerProfile].self, from: Data(contentsOf: file))
    }
    public func save(_ profiles: [ServerProfile]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profiles).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

public enum CredentialStore {
    private static func query(_ id: UUID, kind: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.aethernative.AetherTransfer",
         kSecAttrAccount as String: "\(id.uuidString).\(kind)"]
    }
    public static func save(_ value: String, id: UUID, kind: String = "password") throws {
        let q = query(id, kind: kind)
        if value.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw TransferError.keychain(status) }
            return
        }
        let attrs = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var insert = q; insert.merge(attrs) { _, new in new }
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TransferError.keychain(status) }
    }
    public static func load(id: UUID, kind: String = "password") throws -> String {
        var q = query(id, kind: kind); q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data else { throw TransferError.keychain(status) }
        return String(decoding: data, as: UTF8.self)
    }
    /// 记住凭据时写入（空值会删除对应条目）；不记住时删除已有条目，避免留下用不到的旧密码。
    public static func store(_ credentials: Credentials, id: UUID, remember: Bool) throws {
        try save(remember ? credentials.password : "", id: id)
        try save(remember ? credentials.passphrase : "", id: id, kind: "passphrase")
        try save(remember ? credentials.sessionToken : "", id: id, kind: "sessionToken")
    }
    public static func loadCredentials(id: UUID) throws -> Credentials {
        Credentials(
            password: try load(id: id),
            passphrase: try load(id: id, kind: "passphrase"),
            sessionToken: try load(id: id, kind: "sessionToken")
        )
    }
}

public struct CustomPlaceItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    public var isRemote: Bool
    public var profileId: UUID?
    public var systemImage: String

    public init(
        id: UUID = UUID(),
        name: String,
        path: String,
        isRemote: Bool = false,
        profileId: UUID? = nil,
        systemImage: String = "folder.fill"
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.isRemote = isRemote
        self.profileId = profileId
        self.systemImage = systemImage
    }
}

public struct CustomPlacesStore: Sendable {
    public let file: URL

    public init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AetherTransfer/places.json")
    }

    public func load() throws -> [CustomPlaceItem] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([CustomPlaceItem].self, from: Data(contentsOf: file))
    }

    public func save(_ places: [CustomPlaceItem]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(places).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// Manages persisted custom server bookmark folders and folder-level rename/delete operations.
public enum ServerFolderManager: Sendable {
    public static let defaultFoldersKey = "com.aethernative.AetherTransfer.customServerFolders"

    public static func normalizedFolderName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "未分组", trimmed != "Ungrouped" else {
            return nil
        }
        return trimmed
    }

    public static func loadFolders(
        defaults: UserDefaults = .standard,
        key: String = defaultFoldersKey
    ) -> [String] {
        let stored = defaults.stringArray(forKey: key) ?? []
        return sanitizedFolders(stored)
    }

    public static func saveFolders(
        _ folders: [String],
        defaults: UserDefaults = .standard,
        key: String = defaultFoldersKey
    ) {
        defaults.set(sanitizedFolders(folders), forKey: key)
    }

    @discardableResult
    public static func addFolder(_ rawName: String, folders: inout [String]) -> String? {
        guard let clean = normalizedFolderName(rawName) else { return nil }
        if !folders.contains(clean) {
            folders.append(clean)
        }
        folders = sanitizedFolders(folders)
        return clean
    }

    @discardableResult
    public static func renameFolder(
        from oldName: String,
        to rawNewName: String,
        folders: inout [String],
        profiles: inout [ServerProfile]
    ) -> Bool {
        guard let cleanOld = normalizedFolderName(oldName),
              let cleanNew = normalizedFolderName(rawNewName),
              cleanOld != cleanNew else {
            return false
        }
        var changed = false
        if let existingIndex = folders.firstIndex(of: cleanOld) {
            folders.remove(at: existingIndex)
            changed = true
        }
        if !folders.contains(cleanNew) {
            folders.append(cleanNew)
        }
        folders = sanitizedFolders(folders)

        for idx in profiles.indices {
            if profiles[idx].group.trimmingCharacters(in: .whitespacesAndNewlines) == cleanOld {
                profiles[idx].group = cleanNew
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    public static func deleteFolder(
        _ folderName: String,
        folders: inout [String],
        profiles: inout [ServerProfile]
    ) -> Bool {
        guard let clean = normalizedFolderName(folderName) else { return false }
        var changed = false
        let originalCount = folders.count
        folders.removeAll { $0 == clean }
        if folders.count != originalCount {
            changed = true
        }
        for idx in profiles.indices {
            if profiles[idx].group.trimmingCharacters(in: .whitespacesAndNewlines) == clean {
                profiles[idx].group = ""
                changed = true
            }
        }
        folders = sanitizedFolders(folders)
        return changed
    }

    public static func mergedGroups(
        profiles: [ServerProfile],
        customFolders: [String],
        includeEmptyCustomFolders: Bool
    ) -> (named: [ServerProfileGroup], ungrouped: [ServerProfile]) {
        let grouped = ServerProfile.grouped(profiles)
        var byName: [String: [ServerProfile]] = [:]
        var ungrouped: [ServerProfile] = []
        for group in grouped {
            if group.groupName == "未分组" {
                ungrouped.append(contentsOf: group.profiles)
            } else {
                byName[group.groupName] = group.profiles
            }
        }
        if includeEmptyCustomFolders {
            for folder in sanitizedFolders(customFolders) where byName[folder] == nil {
                byName[folder] = []
            }
        }
        let sortedNames = byName.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        let named = sortedNames.map { ServerProfileGroup(groupName: $0, profiles: byName[$0] ?? []) }
        return (named, ungrouped)
    }

    private static func sanitizedFolders(_ rawList: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in rawList {
            guard let clean = normalizedFolderName(item), !seen.contains(clean) else { continue }
            seen.insert(clean)
            result.append(clean)
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Persists the last-used Quick Connect transfer protocol in UserDefaults.
public enum QuickConnectPreferences: Sendable {
    public static let lastProtocolKey = "com.aethernative.AetherTransfer.lastQuickConnectProtocol"

    public static func loadLastProtocol(defaults: UserDefaults = .standard) -> TransferProtocol {
        guard let raw = defaults.string(forKey: lastProtocolKey),
              let parsed = TransferProtocol(rawValue: raw) else {
            return .sftp
        }
        return parsed
    }

    public static func saveLastProtocol(
        _ protocolKind: TransferProtocol,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(protocolKind.rawValue, forKey: lastProtocolKey)
    }
}
