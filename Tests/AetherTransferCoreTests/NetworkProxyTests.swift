import CFNetwork
import CTransfer
import Foundation
import XCTest
@testable import AetherTransferCore

final class NetworkProxyTests: XCTestCase {
    func testProxyConfigCodableExcludesPlaintextPassword() throws {
        XCTAssertEqual(ProxyKind.allCases, [.http, .https, .socks4, .socks5, .socks5h])

        let config = NetworkProxyConfig(
            enabled: true,
            kind: .socks5h,
            host: "proxy.internal.example",
            port: 1080,
            username: "proxyuser",
            bypassHosts: ["localhost", "127.0.0.1", "*.local"],
            tcpKeepAliveEnabled: true,
            tcpKeepIdleSeconds: 45,
            tcpKeepIntervalSeconds: 10
        )

        let data = try JSONEncoder().encode(config)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.lowercased().contains("password"))

        let decoded = try JSONDecoder().decode(NetworkProxyConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    func testNetworkProxyStorePersistsAndResetsInIsolatedUserDefaults() throws {
        let suiteName = "com.aethertransfer.tests.proxy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = NetworkProxyStore(userDefaults: defaults)
        let initial = store.load()
        XCTAssertFalse(initial.enabled)
        XCTAssertTrue(initial.tcpKeepAliveEnabled)

        let updated = NetworkProxyConfig(
            enabled: true,
            kind: .https,
            host: "secure-proxy.example.com",
            port: 8443,
            username: "alice",
            bypassHosts: ["10.0.0.0/8", ".corp.local"],
            tcpKeepAliveEnabled: false,
            tcpKeepIdleSeconds: 90,
            tcpKeepIntervalSeconds: 20
        )
        try store.save(updated)
        XCTAssertEqual(store.load(), updated)

        store.reset()
        XCTAssertEqual(store.load(), NetworkProxyConfig())
    }

    func testProxyCredentialStoreKeychainLifecycle() throws {
        let account = "test.\(UUID().uuidString)"
        defer { try? ProxyCredentialStore.delete(account: account) }

        XCTAssertEqual(ProxyCredentialStore.service, "com.aethertransfer.proxy")

        do {
            try ProxyCredentialStore.save("p@ss-测试-1", account: account)
        } catch TransferError.keychain(let status) {
            throw XCTSkip("Keychain unavailable (\(status))")
        }

        XCTAssertEqual(try ProxyCredentialStore.load(account: account), "p@ss-测试-1")

        try ProxyCredentialStore.save("p@ss-2", account: account)
        XCTAssertEqual(try ProxyCredentialStore.load(account: account), "p@ss-2")

        try ProxyCredentialStore.save("", account: account)
        XCTAssertEqual(try ProxyCredentialStore.load(account: account), "")

        try ProxyCredentialStore.save("p@ss-3", account: account)
        try ProxyCredentialStore.delete(account: account)
        XCTAssertEqual(try ProxyCredentialStore.load(account: account), "")
    }

    func testURLSessionProxyDictionaryAndRedactedSummary() {
        let disabled = NetworkProxyConfig(
            enabled: false,
            kind: .http,
            host: "proxy.example.com",
            port: 8080,
            username: "secret-user"
        )
        XCTAssertNil(disabled.urlSessionProxyDictionary(password: "secret-pass"))
        XCTAssertFalse(disabled.redactedSummary.contains("secret-user"))
        XCTAssertFalse(disabled.redactedSummary.contains("secret-pass"))

        let httpConfig = NetworkProxyConfig(
            enabled: true,
            kind: .http,
            host: "proxy.example.com",
            port: 3128,
            username: "secret-user",
            bypassHosts: ["localhost, 127.0.0.1", " *.local "],
            tcpKeepAliveEnabled: true,
            tcpKeepIdleSeconds: 60,
            tcpKeepIntervalSeconds: 15
        )
        let httpDict = httpConfig.urlSessionProxyDictionary(password: "secret-pass")
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPEnable as String] as? Int, 1)
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPProxy as String] as? String, "proxy.example.com")
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPPort as String] as? Int, 3128)
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPSEnable as String] as? Int, 1)
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPSProxy as String] as? String, "proxy.example.com")
        XCTAssertEqual(httpDict?[kCFNetworkProxiesHTTPSPort as String] as? Int, 3128)
        XCTAssertEqual(httpDict?[kCFNetworkProxiesExceptionsList as String] as? [String], ["localhost", "127.0.0.1", "*.local"])
        XCTAssertEqual(httpDict?[kCFProxyUsernameKey as String] as? String, "secret-user")
        XCTAssertEqual(httpDict?[kCFProxyPasswordKey as String] as? String, "secret-pass")

        let summary = httpConfig.redactedSummary
        XCTAssertTrue(summary.contains("http://proxy.example.com:3128"))
        XCTAssertFalse(summary.contains("secret-user"))
        XCTAssertFalse(summary.contains("secret-pass"))

        let socksConfig = NetworkProxyConfig(
            enabled: true,
            kind: .socks5h,
            host: "127.0.0.1",
            port: 1080
        )
        let socksDict = socksConfig.urlSessionProxyDictionary(password: nil)
        XCTAssertEqual(socksDict?[kCFNetworkProxiesSOCKSEnable as String] as? Int, 1)
        XCTAssertEqual(socksDict?[kCFNetworkProxiesSOCKSProxy as String] as? String, "127.0.0.1")
        XCTAssertEqual(socksDict?[kCFNetworkProxiesSOCKSPort as String] as? Int, 1080)
        XCTAssertNil(socksDict?[kCFProxyPasswordKey as String])
    }

    func testCTransferSetProxyOptionsAllTypesAndValidation() throws {
        let req = try XCTUnwrap(at_create("sftp://example.com:22/", "alice", "secret", "", "", ""))
        defer { at_destroy(req) }

        let proxyTypes: [ct_proxy_type_t] = [
            CT_PROXY_HTTP,
            CT_PROXY_HTTPS,
            CT_PROXY_SOCKS4,
            CT_PROXY_SOCKS5,
            CT_PROXY_SOCKS5_HOSTNAME
        ]

        for proxyType in proxyTypes {
            let result: Int32 = "127.0.0.1".withCString { hostPtr in
                "proxyuser".withCString { userPtr in
                    "proxypass".withCString { passPtr in
                        "localhost,127.0.0.1".withCString { noProxyPtr in
                            var opts = ct_proxy_options_t(
                                enabled: 1,
                                type: proxyType,
                                host: hostPtr,
                                port: 1080,
                                username: userPtr,
                                password: passPtr,
                                no_proxy: noProxyPtr,
                                tcp_keepalive_enabled: 1,
                                tcp_keepidle_seconds: 45,
                                tcp_keepintvl_seconds: 15
                            )
                            return at_set_proxy_options(req, &opts)
                        }
                    }
                }
            }
            XCTAssertEqual(result, 0)
        }

        // Disabled proxy with keep-alive disabled should also succeed.
        var disabledOpts = ct_proxy_options_t(
            enabled: 0,
            type: CT_PROXY_HTTP,
            host: nil,
            port: 0,
            username: nil,
            password: nil,
            no_proxy: nil,
            tcp_keepalive_enabled: 0,
            tcp_keepidle_seconds: 0,
            tcp_keepintvl_seconds: 0
        )
        XCTAssertEqual(at_set_proxy_options(req, &disabledOpts), 0)

        // Enabled proxy without host must fail cleanly.
        let missingHostResult = "".withCString { emptyPtr in
            var badOpts = ct_proxy_options_t(
                enabled: 1,
                type: CT_PROXY_SOCKS5,
                host: emptyPtr,
                port: 1080,
                username: nil,
                password: nil,
                no_proxy: nil,
                tcp_keepalive_enabled: 1,
                tcp_keepidle_seconds: 60,
                tcp_keepintvl_seconds: 15
            )
            return at_set_proxy_options(req, &badOpts)
        }
        XCTAssertNotEqual(missingHostResult, 0)
    }

    func testRemoteClientConfiguresProxyAndRedactsErrorSecrets() throws {
        let profile = ServerProfile(
            name: "Test SFTP",
            host: "sftp.example.com",
            port: 22,
            username: "alice",
            protocolKind: .sftp
        )
        let proxyConfig = NetworkProxyConfig(
            enabled: true,
            kind: .socks5h,
            host: "127.0.0.1",
            port: 1080,
            username: "proxy-alice",
            bypassHosts: ["localhost"],
            tcpKeepAliveEnabled: true,
            tcpKeepIdleSeconds: 30,
            tcpKeepIntervalSeconds: 10
        )
        let client = RemoteClient(
            profile: profile,
            credentials: Credentials(password: "target-pass"),
            proxyConfig: proxyConfig,
            proxyPassword: "SuperSecretProxyPassword!"
        )

        let reqPtr = try client.createConfiguredRequest(path: "/", directory: true, mode: 0)
        at_destroy(reqPtr)

        let rawError = "Proxy auth failed for http://proxy-alice:SuperSecretProxyPassword!@127.0.0.1:1080 with SuperSecretProxyPassword!"
        let sanitized = RemoteClient.sanitizeErrorMessage(rawError, proxyPassword: "SuperSecretProxyPassword!")
        XCTAssertFalse(sanitized.contains("SuperSecretProxyPassword!"))
        XCTAssertTrue(sanitized.contains("***") || sanitized.contains("[REDACTED]"))
    }
}
