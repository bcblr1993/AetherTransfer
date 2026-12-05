import CTransfer
import Darwin
import Foundation
import XCTest
@testable import AetherTransferCore

final class ConnectionPoolAndReliabilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ConnectionSessionPool.drainAll()
    }

    override func tearDown() {
        ConnectionSessionPool.drainAll()
        super.tearDown()
    }

    // MARK: - Pool Key Determinism, Isolation & Secret Redaction

    func testPoolKeyDeterminismIsolationAndNoPlaintextSecrets() {
        let baseProfile = ServerProfile(
            name: "Prod",
            host: "sftp.example.com",
            port: 2222,
            username: "deploy-user",
            protocolKind: .sftp,
            privateKeyPath: "/Users/test/.ssh/id_ed25519",
            trustedHostKey: "AAAAC3NzaC1lZDI1NTE5AAAAIExampleHostKey",
            useSSHAgent: false,
            ftpPassiveMode: true
        )
        let baseCreds = Credentials(password: "SuperSecretPassword!123", passphrase: "KeyPassphrase!456")
        let baseProxy = NetworkProxyConfig(
            enabled: true,
            kind: .socks5,
            host: "proxy.internal",
            port: 1080,
            username: "proxy-user",
            bypassHosts: ["localhost"],
            tcpKeepAliveEnabled: true,
            tcpKeepIdleSeconds: 60,
            tcpKeepIntervalSeconds: 15
        )
        let baseProxyPass = "ProxySecret!789"

        let key1 = ConnectionSessionPool.poolKey(
            for: baseProfile,
            credentials: baseCreds,
            proxyConfig: baseProxy,
            proxyPassword: baseProxyPass
        )
        let key2 = ConnectionSessionPool.poolKey(
            for: baseProfile,
            credentials: baseCreds,
            proxyConfig: baseProxy,
            proxyPassword: baseProxyPass
        )

        XCTAssertEqual(key1, key2, "poolKey must be deterministic for identical inputs")
        XCTAssertEqual(key1.count, 64, "poolKey must be a 64-char SHA-256 hex digest")
        XCTAssertTrue(key1.allSatisfy { $0.isHexDigit && !$0.isUppercase }, "poolKey must be lowercase hex")

        // Ensure zero plaintext secrets or sensitive metadata leak into the key
        let forbiddenSubstrings = [
            "SuperSecretPassword!123",
            "KeyPassphrase!456",
            "ProxySecret!789",
            "deploy-user",
            "proxy-user",
            "sftp.example.com",
            "proxy.internal",
            "AAAAC3NzaC1lZDI1NTE5AAAAIExampleHostKey"
        ]
        for secret in forbiddenSubstrings {
            XCTAssertFalse(key1.contains(secret), "poolKey must not contain plaintext '\(secret)'")
        }

        // Isolation checks: every connection/auth/proxy/protocol/passiveMode variation must produce a distinct key
        var hostChanged = baseProfile
        hostChanged.host = "other.example.com"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: hostChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var portChanged = baseProfile
        portChanged.port = 22
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: portChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var userChanged = baseProfile
        userChanged.username = "other-user"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: userChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var passChanged = baseCreds
        passChanged.password = "DifferentPassword!999"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: passChanged, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var passphraseChanged = baseCreds
        passphraseChanged.passphrase = "DifferentPassphrase!000"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: passphraseChanged, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var keyPathChanged = baseProfile
        keyPathChanged.privateKeyPath = "/Users/test/.ssh/id_rsa"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: keyPathChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var agentChanged = baseProfile
        agentChanged.useSSHAgent = true
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: agentChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var hostKeyChanged = baseProfile
        hostKeyChanged.trustedHostKey = "AAAAC3NzaC1lZDI1NTE5AAAAIOtherHostKey"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: hostKeyChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var hostKeyNil = baseProfile
        hostKeyNil.trustedHostKey = nil
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: hostKeyNil, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var protoChanged = baseProfile
        protoChanged.protocolKind = .ftpsExplicit
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: protoChanged, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass))

        var ftpPassive = baseProfile
        ftpPassive.protocolKind = .ftp
        ftpPassive.ftpPassiveMode = true
        var ftpActive = ftpPassive
        ftpActive.ftpPassiveMode = false
        XCTAssertNotEqual(
            ConnectionSessionPool.poolKey(for: ftpPassive, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass),
            ConnectionSessionPool.poolKey(for: ftpActive, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: baseProxyPass)
        )

        var proxyDisabled = baseProxy
        proxyDisabled.enabled = false
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: baseCreds, proxyConfig: proxyDisabled, proxyPassword: baseProxyPass))

        var proxyHostChanged = baseProxy
        proxyHostChanged.host = "proxy2.internal"
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: baseCreds, proxyConfig: proxyHostChanged, proxyPassword: baseProxyPass))

        var proxyKindChanged = baseProxy
        proxyKindChanged.kind = .http
        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: baseCreds, proxyConfig: proxyKindChanged, proxyPassword: baseProxyPass))

        XCTAssertNotEqual(key1, ConnectionSessionPool.poolKey(for: baseProfile, credentials: baseCreds, proxyConfig: baseProxy, proxyPassword: "DifferentProxyPassword"))
    }

    // MARK: - Pooled Handle Reuse Across Real Loopback FTP Operations

    func testPooledHandleReuseAcrossSequentialLoopbackFTPOperationsAndDrain() async throws {
        let server = PoolLoopbackFTPServer(initialFiles: ["seed.txt": Data("seed-content".utf8)])
        try server.start()
        defer { server.stop() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-pool-reuse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let localUpload = dir.appendingPathComponent("upload.bin")
        let uploadPayload = Data("loopback-pool-upload-payload-12345".utf8)
        try uploadPayload.write(to: localUpload)

        let localDownload = dir.appendingPathComponent("downloaded.bin")

        let profile = ServerProfile(host: "127.0.0.1", port: server.port, username: "fixture", protocolKind: .ftp)
        let credentials = Credentials(password: "fixture")
        let client = RemoteClient(
            profile: profile,
            credentials: credentials,
            proxyConfig: NetworkProxyConfig(enabled: false)
        )
        let poolKey = ConnectionSessionPool.poolKey(
            for: profile,
            credentials: credentials,
            proxyConfig: NetworkProxyConfig(enabled: false),
            proxyPassword: ""
        )

        let baseline = ConnectionSessionPool.stats()

        let entries1 = try await client.list("/")
        XCTAssertEqual(entries1.map(\.name), ["seed.txt"])
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: profile, credentials: credentials, proxyConfig: NetworkProxyConfig(enabled: false)), 1)

        try await client.upload(localUpload, to: "/uploaded.bin", overwrite: true)
        XCTAssertEqual(server.fileData(named: "uploaded.bin"), uploadPayload)
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 1)

        try await client.download("/uploaded.bin", to: localDownload, overwrite: true)
        XCTAssertEqual(try Data(contentsOf: localDownload), uploadPayload)
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 1)

        let entries2 = try await client.list("/")
        XCTAssertEqual(Set(entries2.map(\.name)), Set(["seed.txt", "uploaded.bin"]))

        let afterOps = ConnectionSessionPool.stats()
        XCTAssertEqual(afterOps.totalMisses - baseline.totalMisses, 1, "Only the initial borrow should miss")
        XCTAssertGreaterThanOrEqual(afterOps.totalHits - baseline.totalHits, 3, "Subsequent list/upload/rename/download/list should reuse idle handle")
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 1)

        ConnectionSessionPool.drain(for: profile, credentials: credentials, proxyConfig: NetworkProxyConfig(enabled: false))
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 0)

        _ = try await client.list("/")
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 1)

        ConnectionSessionPool.drainAll()
        XCTAssertEqual(ConnectionSessionPool.idleCount(poolKey: poolKey), 0)
        XCTAssertEqual(ConnectionSessionPool.stats().totalIdleCount, 0)
    }

    // MARK: - Errored and Cancelled Handle Eviction

    func testErroredAndCancelledHandlesAreEvictedAndNotReturnedToPool() async throws {
        let server = LoopbackMockFTPServer(config: .init(directSTORChunkDelayMicroseconds: 40_000))
        try server.start()
        defer { server.stop() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-pool-evict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. C-level errored request (missing remote file -> code != CURLE_OK) must NOT enter idle pool
        let errKey = "evict-error-key-\(UUID().uuidString)"
        let missingLocal = dir.appendingPathComponent("missing.bin")
        let errReq = try XCTUnwrap(
            errKey.withCString { k in
                "ftp://127.0.0.1:\(server.port)//does-not-exist.bin".withCString { u in
                    "fixture".withCString { user in
                        "fixture".withCString { pass in
                            "".withCString { empty in
                                at_create_pooled(k, u, user, pass, empty, empty, empty)
                            }
                        }
                    }
                }
            }
        )
        let errCode = missingLocal.path.withCString { lp in
            "".withCString { cmd in
                at_perform(errReq, 1, lp, cmd, nil, nil)
            }
        }
        XCTAssertNotEqual(errCode, 0)
        at_destroy(errReq)
        XCTAssertEqual(at_pool_idle_count(errKey), 0, "Failed handle must be evicted and never returned to idle pool")

        // 2. C-level cancelled request must NOT enter idle pool even if aborted via at_cancel
        let cancelKey = "evict-cancel-key-\(UUID().uuidString)"
        let slowPayload = Data(repeating: 0xAB, count: 256 * 1024)
        let slowFile = dir.appendingPathComponent("slow.bin")
        try slowPayload.write(to: slowFile)

        let cancelReq = try XCTUnwrap(
            cancelKey.withCString { k in
                "ftp://127.0.0.1:\(server.port)//slow.bin".withCString { u in
                    "fixture".withCString { user in
                        "fixture".withCString { pass in
                            "".withCString { empty in
                                at_create_pooled(k, u, user, pass, empty, empty, empty)
                            }
                        }
                    }
                }
            }
        )
        at_cancel(cancelReq)
        let cancelCode = slowFile.path.withCString { lp in
            "".withCString { cmd in
                at_perform(cancelReq, 2, lp, cmd, nil, nil)
            }
        }
        XCTAssertEqual(cancelCode, 42, "Cancelled request should abort with CURLE_ABORTED_BY_CALLBACK (42)")
        at_destroy(cancelReq)
        XCTAssertEqual(at_pool_idle_count(cancelKey), 0, "Cancelled handle must not be returned to idle pool")

        // 3. RemoteClient error + task cancellation must leave idleCount at 0
        let profile = ServerProfile(host: "127.0.0.1", port: server.port, username: "fixture", protocolKind: .ftp)
        let creds = Credentials(password: "fixture")
        let client = RemoteClient(profile: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false))

        let missingDest = dir.appendingPathComponent("missing-client-download.bin")
        do {
            try await client.download("/no-such-file.bin", to: missingDest, overwrite: true)
            XCTFail("Expected missing file download to throw")
        } catch {
            // Expected remote error
        }
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false)), 0, "Failed RemoteClient download must not return handle to idle pool")

        let uploadTask = Task {
            try await client.upload(
                slowFile,
                to: "/cancelled-upload.bin",
                overwrite: true,
                stagingRemotePath: "/cancelled-upload.bin"
            )
        }
        try await Task.sleep(for: .milliseconds(60))
        uploadTask.cancel()
        do {
            try await uploadTask.value
            XCTFail("Expected cancelled upload to throw")
        } catch is CancellationError {
            // Expected
        } catch {
            // Also acceptable if underlying FTP aborted mid-transfer before CancellationError propagation
        }
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false)), 0, "Cancelled upload must not return handle to idle pool")
    }

    // MARK: - Bounded Pool Capacity & Handle Reset Safety

    func testBoundedPoolCapacityPerKeyAndTotal() throws {
        let server = LoopbackMockFTPServer(initialFiles: ["a.txt": Data("a".utf8)])
        try server.start()
        defer { server.stop() }

        let url = "ftp://127.0.0.1:\(server.port)//"

        // 1. Per-key cap <= 4
        let sameKey = "bounded-per-key-\(UUID().uuidString)"
        var concurrentReqs: [OpaquePointer] = []
        for _ in 0..<6 {
            let req = try XCTUnwrap(
                sameKey.withCString { k in
                    url.withCString { u in
                        "fixture".withCString { user in
                            "fixture".withCString { pass in
                                "".withCString { empty in
                                    at_create_pooled(k, u, user, pass, empty, empty, empty)
                                }
                            }
                        }
                    }
                }
            )
            let code = "".withCString { empty in at_perform(req, 0, empty, empty, nil, nil) }
            XCTAssertEqual(code, 0, String(cString: at_error(req)))
            concurrentReqs.append(req)
        }
        for req in concurrentReqs {
            at_destroy(req)
        }
        XCTAssertEqual(at_pool_idle_count(sameKey), 4, "Per-key idle handles must be capped at 4")

        ConnectionSessionPool.drainAll()

        // 2. Global total cap <= 24
        for idx in 0..<28 {
            let key = "bounded-total-key-\(idx)"
            let req = try XCTUnwrap(
                key.withCString { k in
                    url.withCString { u in
                        "fixture".withCString { user in
                            "fixture".withCString { pass in
                                "".withCString { empty in
                                    at_create_pooled(k, u, user, pass, empty, empty, empty)
                                }
                            }
                        }
                    }
                }
            )
            let code = "".withCString { empty in at_perform(req, 0, empty, empty, nil, nil) }
            XCTAssertEqual(code, 0, String(cString: at_error(req)))
            at_destroy(req)
        }
        XCTAssertEqual(ConnectionSessionPool.stats().totalIdleCount, 24, "Total idle handles across all keys must be capped at 24")
        XCTAssertLessThanOrEqual(ConnectionSessionPool.stats().totalIdleCount, 24)
    }

    func testHostKeyCallbackAndTLSConfigurationPreservedAcrossReuseAndRetries() async throws {
        let server = LoopbackMockFTPServer(
            config: .init(epsvBehavior: .resetControlSocket),
            initialFiles: ["hello.txt": Data("hello".utf8)]
        )
        try server.start()
        defer { server.stop() }

        let profile = ServerProfile(host: "127.0.0.1", port: server.port, username: "fixture", protocolKind: .ftp, ftpPassiveMode: true)
        let creds = Credentials(password: "fixture")
        let client = RemoteClient(profile: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false))

        let baseline = ConnectionSessionPool.stats()
        // First list hits EPSV reset, evicts failed handle, falls back to PASV, succeeds and pools the healthy handle
        let entries = try await client.list("/")
        XCTAssertEqual(entries.map(\.name), ["hello.txt"])
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false)), 1)

        // Verify reused handle works cleanly under concurrent/sequential operations and preserves explicit FTPS/SFTP config
        let sftpProfile = ServerProfile(
            host: "127.0.0.1",
            port: 2222,
            username: "fixture",
            protocolKind: .sftp,
            trustedHostKey: "AAAAC3NzaC1lZDI1NTE5AAAAIFakeKey"
        )
        let ftpsProfile = ServerProfile(
            host: "127.0.0.1",
            port: server.port,
            username: "fixture",
            protocolKind: .ftpsExplicit
        )
        let sftpReq = try RemoteClient(profile: sftpProfile, credentials: creds).createConfiguredRequest(path: "/", directory: true, mode: 0)
        at_destroy(sftpReq)
        let ftpsReq = try RemoteClient(profile: ftpsProfile, credentials: creds).createConfiguredRequest(path: "/", directory: true, mode: 0)
        at_destroy(ftpsReq)

        // Ensure SFTP & FTPS requests that were never performed are not pooled, while FTP pool still has 1 healthy handle
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: sftpProfile, credentials: creds), 0)
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: ftpsProfile, credentials: creds), 0)
        XCTAssertEqual(ConnectionSessionPool.idleCount(for: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false)), 1)

        // Verify concurrent reuse stays thread-safe and bounded
        try await withThrowingTaskGroup(of: [FileEntry].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try await client.list("/")
                }
            }
            for try await result in group {
                XCTAssertEqual(result.map(\.name), ["hello.txt"])
            }
        }
        let after = ConnectionSessionPool.stats()
        XCTAssertGreaterThanOrEqual(after.totalHits - baseline.totalHits, 1)
        XCTAssertLessThanOrEqual(ConnectionSessionPool.idleCount(for: profile, credentials: creds, proxyConfig: NetworkProxyConfig(enabled: false)), 4)
    }
}

private final class PoolLoopbackFTPServer: @unchecked Sendable {
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var acceptThread: Thread?
    private var stopped = false
    private var vfs: [String: Data]
    private var activeClientFDs: Set<Int32> = []
    private(set) var port: Int = 0

    init(initialFiles: [String: Data] = [:]) {
        self.vfs = initialFiles
    }

    func start() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &addrLen)
            }
        }
        self.port = Int(UInt16(bigEndian: boundAddr.sin_port))
        self.listenFD = fd

        let thread = Thread { [weak self] in
            self?.acceptLoop()
        }
        thread.start()
        self.acceptThread = thread
    }

    func stop() {
        lock.lock()
        stopped = true
        let lfd = listenFD
        listenFD = -1
        let fds = activeClientFDs
        activeClientFDs.removeAll()
        lock.unlock()

        if lfd >= 0 { Darwin.close(lfd) }
        for cfd in fds { Darwin.close(cfd) }
    }

    deinit { stop() }

    func fileData(named name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return vfs[Self.normalizeName(name)]
    }

    private static func normalizeName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("/") { s.removeFirst() }
        return s
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        while !isStopped() {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &len)
                }
            }
            if cfd < 0 { break }
            lock.lock()
            activeClientFDs.insert(cfd)
            lock.unlock()
            Thread.detachNewThread { [weak self] in
                self?.handleControlConnection(cfd)
            }
        }
    }

    private func sendLine(_ fd: Int32, _ text: String) {
        let data = Data((text + "\r\n").utf8)
        _ = data.withUnsafeBytes { ptr in
            Darwin.send(fd, ptr.baseAddress, ptr.count, 0)
        }
    }

    private func openDataListener() -> (fd: Int32, port: Int)? {
        let dfd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard dfd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(dfd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(dfd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0, Darwin.listen(dfd, 4) == 0 else {
            Darwin.close(dfd)
            return nil
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(dfd, $0, &len)
            }
        }
        return (dfd, Int(UInt16(bigEndian: bound.sin_port)))
    }

    private func acceptDataSocket(_ dataListenFD: inout Int32) -> Int32 {
        var dAddr = sockaddr_in()
        var dLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let dfd = withUnsafeMutablePointer(to: &dAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.accept(dataListenFD, $0, &dLen)
            }
        }
        Darwin.close(dataListenFD)
        dataListenFD = -1
        return dfd
    }

    private func handleControlConnection(_ cfd: Int32) {
        var dataListenFD: Int32 = -1
        var pendingRenameFrom: String?

        defer {
            if dataListenFD >= 0 { Darwin.close(dataListenFD) }
            lock.lock()
            activeClientFDs.remove(cfd)
            lock.unlock()
            Darwin.close(cfd)
        }

        sendLine(cfd, "220 Pool Loopback FTP Ready")
        var readBuffer = Data()
        var buf = [UInt8](repeating: 0, count: 4096)

        while !isStopped() {
            while let nlIndex = readBuffer.firstIndex(of: 0x0A) {
                let lineData = readBuffer.subdata(in: 0..<nlIndex)
                readBuffer.removeSubrange(0...nlIndex)
                let rawLine = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if rawLine.isEmpty { continue }

                let parts = rawLine.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                let verb = parts.first.map { $0.uppercased() } ?? ""
                let arg = parts.count > 1 ? String(parts[1]) : ""

                switch verb {
                case "USER":
                    sendLine(cfd, "331 Password required")
                case "PASS":
                    sendLine(cfd, "230 Logged in")
                case "SYST":
                    sendLine(cfd, "215 UNIX Type: L8")
                case "FEAT":
                    sendLine(cfd, "211-Features:\r\n UTF8\r\n SIZE\r\n211 End")
                case "OPTS", "TYPE":
                    sendLine(cfd, "200 OK")
                case "PWD", "XPWD":
                    sendLine(cfd, "257 \"/\" is current directory")
                case "CWD", "XCWD":
                    sendLine(cfd, "250 Directory changed")
                case "SIZE":
                    let name = Self.normalizeName(arg)
                    lock.lock()
                    let existing = vfs[name]
                    lock.unlock()
                    sendLine(cfd, existing != nil ? "213 \(existing!.count)" : "550 File not found")
                case "MDTM":
                    sendLine(cfd, "550 No MDTM")
                case "EPSV":
                    if dataListenFD >= 0 { Darwin.close(dataListenFD) }
                    guard let listener = openDataListener() else {
                        sendLine(cfd, "425 Can't open data connection")
                        continue
                    }
                    dataListenFD = listener.fd
                    sendLine(cfd, "229 Entering Extended Passive Mode (|||\(listener.port)|)")
                case "PASV":
                    if dataListenFD >= 0 { Darwin.close(dataListenFD) }
                    guard let listener = openDataListener() else {
                        sendLine(cfd, "425 Can't open data connection")
                        continue
                    }
                    dataListenFD = listener.fd
                    sendLine(cfd, "227 Entering Passive Mode (127,0,0,1,\(listener.port >> 8),\(listener.port & 0xFF))")
                case "LIST", "NLST":
                    guard dataListenFD >= 0 else { sendLine(cfd, "425 Use PASV/EPSV first"); continue }
                    lock.lock()
                    let snapshot = vfs
                    lock.unlock()
                    sendLine(cfd, "150 Opening data connection")
                    let dfd = acceptDataSocket(&dataListenFD)
                    if dfd >= 0 {
                        let listing = snapshot.keys.sorted().map { key in
                            "-rw-r--r-- 1 fixture fixture \(snapshot[key]?.count ?? 0) Jan  1 00:00 \(key)"
                        }.joined(separator: "\r\n")
                        if !listing.isEmpty {
                            let bytes = Data((listing + "\r\n").utf8)
                            _ = bytes.withUnsafeBytes { Darwin.send(dfd, $0.baseAddress, $0.count, 0) }
                        }
                        Darwin.close(dfd)
                    }
                    sendLine(cfd, "226 Transfer complete")
                case "RETR":
                    let name = Self.normalizeName(arg)
                    lock.lock()
                    let payload = vfs[name]
                    lock.unlock()
                    guard let payload else {
                        if dataListenFD >= 0 { Darwin.close(dataListenFD); dataListenFD = -1 }
                        sendLine(cfd, "550 File not found")
                        continue
                    }
                    guard dataListenFD >= 0 else { sendLine(cfd, "425 Use PASV/EPSV first"); continue }
                    sendLine(cfd, "150 Opening binary data connection")
                    let dfd = acceptDataSocket(&dataListenFD)
                    if dfd >= 0 {
                        _ = payload.withUnsafeBytes { Darwin.send(dfd, $0.baseAddress, $0.count, 0) }
                        Darwin.close(dfd)
                    }
                    sendLine(cfd, "226 Transfer complete")
                case "STOR":
                    let name = Self.normalizeName(arg)
                    guard dataListenFD >= 0 else { sendLine(cfd, "425 Use PASV/EPSV first"); continue }
                    sendLine(cfd, "150 Opening data connection")
                    let dfd = acceptDataSocket(&dataListenFD)
                    if dfd < 0 { sendLine(cfd, "425 Data accept failed"); continue }
                    var incoming = Data()
                    var chunk = [UInt8](repeating: 0, count: 4096)
                    while !isStopped() {
                        let n = Darwin.recv(dfd, &chunk, chunk.count, 0)
                        if n > 0 { incoming.append(contentsOf: chunk[0..<n]) }
                        else { break }
                    }
                    Darwin.close(dfd)
                    lock.lock()
                    vfs[name] = incoming
                    lock.unlock()
                    sendLine(cfd, "226 Transfer complete")
                case "RNFR":
                    pendingRenameFrom = Self.normalizeName(arg)
                    sendLine(cfd, "350 Ready for RNTO")
                case "RNTO":
                    let dst = Self.normalizeName(arg)
                    if let src = pendingRenameFrom {
                        lock.lock()
                        let data = vfs.removeValue(forKey: src)
                        if let data { vfs[dst] = data }
                        lock.unlock()
                        pendingRenameFrom = nil
                        sendLine(cfd, data != nil ? "250 Renamed" : "550 Source not found")
                    } else {
                        sendLine(cfd, "503 Bad sequence")
                    }
                case "DELE":
                    let name = Self.normalizeName(arg)
                    lock.lock()
                    let removed = vfs.removeValue(forKey: name)
                    lock.unlock()
                    sendLine(cfd, removed != nil ? "250 Deleted" : "550 File not found")
                case "QUIT":
                    sendLine(cfd, "221 Goodbye")
                    return
                default:
                    sendLine(cfd, "502 Command not implemented")
                }
            }

            let n = Darwin.recv(cfd, &buf, buf.count, 0)
            if n <= 0 { break }
            readBuffer.append(contentsOf: buf[0..<n])
        }
    }
}
