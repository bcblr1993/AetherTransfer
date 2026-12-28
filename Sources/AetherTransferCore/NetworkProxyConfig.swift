import CFNetwork
import CTransfer
import Foundation
import Security

public enum ProxyKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case http
    case https
    case socks4
    case socks5
    case socks5h

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .http:
            return "HTTP"
        case .https:
            return "HTTPS"
        case .socks4:
            return "SOCKS4"
        case .socks5:
            return "SOCKS5"
        case .socks5h:
            return L10n.tr("SOCKS5h（远程 DNS）", "SOCKS5h (Remote DNS)")
        }
    }

    public var defaultPort: Int {
        switch self {
        case .http:
            return 8080
        case .https:
            return 8443
        case .socks4, .socks5, .socks5h:
            return 1080
        }
    }

    internal var curlProxyType: ct_proxy_type_t {
        switch self {
        case .http:
            return CT_PROXY_HTTP
        case .https:
            return CT_PROXY_HTTPS
        case .socks4:
            return CT_PROXY_SOCKS4
        case .socks5:
            return CT_PROXY_SOCKS5
        case .socks5h:
            return CT_PROXY_SOCKS5_HOSTNAME
        }
    }
}

public struct NetworkProxyConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var kind: ProxyKind
    public var host: String
    public var port: Int
    public var username: String
    public var bypassHosts: [String]
    public var tcpKeepAliveEnabled: Bool
    public var tcpKeepIdleSeconds: Int
    public var tcpKeepIntervalSeconds: Int

    public init(
        enabled: Bool = false,
        kind: ProxyKind = .http,
        host: String = "",
        port: Int = 8080,
        username: String = "",
        bypassHosts: [String] = [],
        tcpKeepAliveEnabled: Bool = true,
        tcpKeepIdleSeconds: Int = 60,
        tcpKeepIntervalSeconds: Int = 15
    ) {
        self.enabled = enabled
        self.kind = kind
        self.host = host
        self.port = port
        self.username = username
        self.bypassHosts = bypassHosts
        self.tcpKeepAliveEnabled = tcpKeepAliveEnabled
        self.tcpKeepIdleSeconds = tcpKeepIdleSeconds
        self.tcpKeepIntervalSeconds = tcpKeepIntervalSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case kind
        case host
        case port
        case username
        case bypassHosts
        case tcpKeepAliveEnabled
        case tcpKeepIdleSeconds
        case tcpKeepIntervalSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let decodedKind = try container.decodeIfPresent(ProxyKind.self, forKey: .kind) ?? .http
        self.kind = decodedKind
        self.host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        self.port = try container.decodeIfPresent(Int.self, forKey: .port) ?? decodedKind.defaultPort
        self.username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.bypassHosts = try container.decodeIfPresent([String].self, forKey: .bypassHosts) ?? []
        self.tcpKeepAliveEnabled = try container.decodeIfPresent(Bool.self, forKey: .tcpKeepAliveEnabled) ?? true
        self.tcpKeepIdleSeconds = try container.decodeIfPresent(Int.self, forKey: .tcpKeepIdleSeconds) ?? 60
        self.tcpKeepIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .tcpKeepIntervalSeconds) ?? 15
    }

    public var trimmedHost: String {
        let singleLine = Self.sanitizeSingleLine(host)
        guard !singleLine.isEmpty else { return "" }
        guard !singleLine.unicodeScalars.contains(where: {
            $0 == "@" || $0 == "/" || $0 == "?" || $0 == "#" || CharacterSet.whitespacesAndNewlines.contains($0)
        }) else {
            return ""
        }
        return singleLine
    }

    public var trimmedUsername: String {
        Self.sanitizeSingleLine(username)
    }

    public var effectivePort: Int {
        (1...65535).contains(port) ? port : kind.defaultPort
    }

    public var cleanedBypassHosts: [String] {
        bypassHosts
            .flatMap { $0.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.unicodeScalars.contains("\0") }
    }

    public var curlNoProxyValue: String? {
        let cleaned = cleanedBypassHosts
        return cleaned.isEmpty ? nil : cleaned.joined(separator: ",")
    }

    public var isProxyActive: Bool {
        enabled && !trimmedHost.isEmpty
    }

    public var clampedKeepIdleSeconds: Int {
        max(1, min(3600, tcpKeepIdleSeconds))
    }

    public var clampedKeepIntervalSeconds: Int {
        max(1, min(600, tcpKeepIntervalSeconds))
    }

    public var redactedSummary: String {
        let proxySummary: String
        if isProxyActive {
            var parts = ["Proxy: \(kind.rawValue)://\(trimmedHost):\(effectivePort)"]
            let bypassCount = cleanedBypassHosts.count
            if bypassCount > 0 {
                parts.append("bypass=\(bypassCount)")
            }
            if !trimmedUsername.isEmpty {
                parts.append("auth=configured")
            }
            proxySummary = parts.joined(separator: ", ")
        } else {
            proxySummary = "Proxy: disabled"
        }

        let keepAliveSummary = tcpKeepAliveEnabled
            ? "keepalive=on(\(clampedKeepIdleSeconds)s/\(clampedKeepIntervalSeconds)s)"
            : "keepalive=off"

        return TranscriptRedactor.sanitize("\(proxySummary) | \(keepAliveSummary)")
    }

    public func urlSessionProxyDictionary(password: String? = nil) -> [AnyHashable: Any]? {
        guard isProxyActive else { return nil }

        let targetHost = trimmedHost
        let targetPort = effectivePort
        var dictionary: [AnyHashable: Any] = [:]

        switch kind {
        case .http, .https:
            dictionary[kCFNetworkProxiesHTTPEnable as String] = 1
            dictionary[kCFNetworkProxiesHTTPProxy as String] = targetHost
            dictionary[kCFNetworkProxiesHTTPPort as String] = targetPort
            dictionary[kCFNetworkProxiesHTTPSEnable as String] = 1
            dictionary[kCFNetworkProxiesHTTPSProxy as String] = targetHost
            dictionary[kCFNetworkProxiesHTTPSPort as String] = targetPort
        case .socks4, .socks5, .socks5h:
            dictionary[kCFNetworkProxiesSOCKSEnable as String] = 1
            dictionary[kCFNetworkProxiesSOCKSProxy as String] = targetHost
            dictionary[kCFNetworkProxiesSOCKSPort as String] = targetPort
        }

        let bypass = cleanedBypassHosts
        if !bypass.isEmpty {
            dictionary[kCFNetworkProxiesExceptionsList as String] = bypass
        }

        let user = trimmedUsername
        if !user.isEmpty {
            dictionary[kCFProxyUsernameKey as String] = user
            if let password, !password.isEmpty {
                dictionary[kCFProxyPasswordKey as String] = password
            }
        }

        return dictionary
    }

    public func makeURLSessionConfiguration(password: String? = nil) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        if let proxyDictionary = urlSessionProxyDictionary(password: password) {
            configuration.connectionProxyDictionary = proxyDictionary
        }
        return configuration
    }

    private static func sanitizeSingleLine(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\r" || $0 == "\n" }) else {
            return ""
        }
        return trimmed
    }
}

private final class ProxyDefaultsBox: @unchecked Sendable {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }
}

public final class NetworkProxyStore: @unchecked Sendable {
    public static let defaultStorageKey = "com.aethernative.AetherTransfer.networkProxyConfig"
    public static let shared = NetworkProxyStore()

    private let lock = NSLock()
    private let defaultsBox: ProxyDefaultsBox
    public let storageKey: String

    public init(
        suiteName: String? = nil,
        storageKey: String = NetworkProxyStore.defaultStorageKey
    ) {
        let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? UserDefaults.standard
        self.defaultsBox = ProxyDefaultsBox(defaults)
        self.storageKey = storageKey
    }

    public init(
        userDefaults: UserDefaults,
        storageKey: String = NetworkProxyStore.defaultStorageKey
    ) {
        self.defaultsBox = ProxyDefaultsBox(userDefaults)
        self.storageKey = storageKey
    }

    public func load() -> NetworkProxyConfig {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaultsBox.defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(NetworkProxyConfig.self, from: data) else {
            return NetworkProxyConfig()
        }
        return decoded
    }

    public func save(_ config: NetworkProxyConfig) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(config)
        lock.lock()
        defaultsBox.defaults.set(data, forKey: storageKey)
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        defaultsBox.defaults.removeObject(forKey: storageKey)
        lock.unlock()
    }
}

public enum ProxyCredentialStore {
    public static let service = "com.aethertransfer.proxy"
    public static let defaultAccount = "default"

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public static func save(_ password: String, account: String = defaultAccount) throws {
        let baseQuery = query(account: account)
        if password.isEmpty {
            let status = SecItemDelete(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw TransferError.keychain(status)
            }
            return
        }

        let attributes: [String: Any] = [
            kSecValueData as String: Data(password.utf8)
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = baseQuery
            insert.merge(attributes) { _, new in new }
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw TransferError.keychain(status)
        }
    }

    public static func load(account: String = defaultAccount) throws -> String {
        var searchQuery = query(account: account)
        searchQuery[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(searchQuery as CFDictionary, &result)
        if status == errSecItemNotFound {
            return ""
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw TransferError.keychain(status)
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func delete(account: String = defaultAccount) throws {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TransferError.keychain(status)
        }
    }
}

internal final class ProxyURLSessionFactory: @unchecked Sendable {
    static let shared = ProxyURLSessionFactory()
    private static let maxCachedSessions = 4

    private struct CacheKey: Hashable {
        let kind: ProxyKind
        let host: String
        let port: Int
        let username: String
        let bypassHosts: [String]
        let password: String
    }

    private let lock = NSLock()
    private var sessions: [CacheKey: URLSession] = [:]
    private var accessOrder: [CacheKey] = []

    func session(for config: NetworkProxyConfig, password: String) -> URLSession {
        guard config.isProxyActive else {
            return .shared
        }

        let key = CacheKey(
            kind: config.kind,
            host: config.trimmedHost,
            port: config.effectivePort,
            username: config.trimmedUsername,
            bypassHosts: config.cleanedBypassHosts,
            password: password
        )
        var evicted: [URLSession] = []
        let active: URLSession = lock.withLock {
            if let existing = sessions[key] {
                accessOrder.removeAll { $0 == key }
                accessOrder.append(key)
                return existing
            }
            let created = URLSession(configuration: config.makeURLSessionConfiguration(password: password))
            sessions[key] = created
            accessOrder.append(key)
            while accessOrder.count > Self.maxCachedSessions {
                let oldest = accessOrder.removeFirst()
                if let removed = sessions.removeValue(forKey: oldest) {
                    evicted.append(removed)
                }
            }
            return created
        }
        for stale in evicted {
            stale.finishTasksAndInvalidate()
        }
        return active
    }
}
