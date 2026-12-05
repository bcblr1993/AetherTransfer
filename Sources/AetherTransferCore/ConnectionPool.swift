import CryptoKit
import CTransfer
import Foundation

/// Snapshot of libcurl session pool hit, miss, and idle handle counts.
public struct ConnectionPoolStats: Sendable, Equatable {
    public let totalHits: Int64
    public let totalMisses: Int64
    public let totalIdleCount: Int

    public init(totalHits: Int64, totalMisses: Int64, totalIdleCount: Int) {
        self.totalHits = totalHits
        self.totalMisses = totalMisses
        self.totalIdleCount = totalIdleCount
    }
}

/// Thread-safe Swift facade over the `CTransfer` persistent libcurl session pool.
public enum ConnectionSessionPool {
    /// Computes an opaque, non-secret SHA-256 hex digest identifying a compatible session pool bucket.
    public static func poolKey(
        for profile: ServerProfile,
        credentials: Credentials,
        proxyConfig: NetworkProxyConfig? = nil,
        proxyPassword: String? = nil
    ) -> String {
        let effectiveProxy = proxyConfig ?? NetworkProxyConfig()
        let proxyActive = effectiveProxy.isProxyActive

        var hasher = SHA256()
        let fields: [String] = [
            profile.protocolKind.rawValue,
            profile.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            String(profile.port),
            profile.username,
            credentials.password,
            profile.privateKeyPath,
            credentials.passphrase,
            profile.useSSHAgent ? "1" : "0",
            profile.trustedHostKey ?? "",
            profile.ftpPassiveMode ? "1" : "0",
            proxyActive ? "1" : "0",
            proxyActive ? effectiveProxy.kind.rawValue : "",
            proxyActive ? effectiveProxy.trimmedHost.lowercased() : "",
            proxyActive ? String(effectiveProxy.effectivePort) : "0",
            proxyActive ? effectiveProxy.trimmedUsername : "",
            proxyActive ? (proxyPassword ?? "") : "",
            proxyActive ? (effectiveProxy.curlNoProxyValue ?? "") : "",
            effectiveProxy.tcpKeepAliveEnabled ? "1" : "0",
            String(effectiveProxy.clampedKeepIdleSeconds),
            String(effectiveProxy.clampedKeepIntervalSeconds)
        ]

        for field in fields {
            let utf8 = Array(field.utf8)
            var length = UInt64(utf8.count).littleEndian
            withUnsafeBytes(of: &length) { hasher.update(bufferPointer: $0) }
            hasher.update(data: utf8)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Drains idle pooled handles matching the given profile, credentials, and proxy settings.
    public static func drain(
        for profile: ServerProfile,
        credentials: Credentials = Credentials(),
        proxyConfig: NetworkProxyConfig? = nil,
        proxyPassword: String? = nil
    ) {
        let key = poolKey(
            for: profile,
            credentials: credentials,
            proxyConfig: proxyConfig,
            proxyPassword: proxyPassword
        )
        drain(poolKey: key)
    }

    /// Drains idle pooled handles for a precomputed `poolKey`.
    public static func drain(poolKey: String) {
        guard !poolKey.isEmpty else { return }
        poolKey.withCString { at_pool_drain_key($0) }
    }

    /// Drains all idle handles across every pool bucket.
    public static func drainAll() {
        at_pool_drain_all()
    }

    /// Returns the number of unexpired idle handles matching the given connection parameters.
    public static func idleCount(
        for profile: ServerProfile,
        credentials: Credentials = Credentials(),
        proxyConfig: NetworkProxyConfig? = nil,
        proxyPassword: String? = nil
    ) -> Int {
        let key = poolKey(
            for: profile,
            credentials: credentials,
            proxyConfig: proxyConfig,
            proxyPassword: proxyPassword
        )
        return idleCount(poolKey: key)
    }

    /// Returns the number of unexpired idle handles for a precomputed `poolKey`.
    public static func idleCount(poolKey: String) -> Int {
        guard !poolKey.isEmpty else { return 0 }
        return Int(poolKey.withCString { at_pool_idle_count($0) })
    }

    /// Returns cumulative pool hit/miss counters and current total idle handle count.
    public static func stats() -> ConnectionPoolStats {
        ConnectionPoolStats(
            totalHits: at_pool_total_hits(),
            totalMisses: at_pool_total_misses(),
            totalIdleCount: Int(at_pool_idle_count(nil))
        )
    }
}
