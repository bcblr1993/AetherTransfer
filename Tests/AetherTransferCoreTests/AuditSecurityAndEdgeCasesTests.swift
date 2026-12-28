import CTransfer
import Darwin
import Foundation
import XCTest
@testable import AetherTransferCore

// MARK: - Mock URLProtocol for HTTP/Cloud Transport Error-Path Matrix

private final class AuditMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]

    static func register(
        token: String,
        handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    ) {
        lock.lock()
        handlers[token] = handler
        lock.unlock()
    }

    static func unregister(token: String) {
        lock.lock()
        handlers.removeValue(forKey: token)
        lock.unlock()
    }

    static func makeSession(token: String) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditMockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Audit-Mock-Token": token]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let token = request.value(forHTTPHeaderField: "X-Audit-Mock-Token") ?? ""
        Self.lock.lock()
        let handler = Self.handlers[token]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Comprehensive Audit, Security & Edge-Case Tests

final class AuditSecurityAndEdgeCasesTests: XCTestCase {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: 1. CTransfer NULL & Boundary Safety

    func testCTransferNullPointerAndBoundaryGuards() throws {
        // NULL pointer accessors must never crash
        at_cancel(nil)
        XCTAssertEqual(String(cString: at_error(nil)), "")
        XCTAssertEqual(String(cString: at_result(nil)), "")
        XCTAssertEqual(String(cString: at_host_key(nil)), "")
        XCTAssertEqual(at_file_size(nil), -1)
        XCTAssertEqual(at_file_time(nil), -1)
        XCTAssertNotEqual(at_set_ca_bundle(nil, "/tmp/ca.pem"), 0)
        XCTAssertNotEqual(at_set_ssh_agent(nil, 1), 0)
        XCTAssertNotEqual(at_set_speed_limit(nil, 100), 0)
        XCTAssertNotEqual(at_transfer_window(nil, 0, -1, -1), 0)
        XCTAssertNotEqual(at_perform(nil, 0, "", "", nil, nil), 0)
        XCTAssertNotEqual(at_perform_raw(nil, "SYST"), 0)
        at_pool_drain_key(nil)
        at_pool_drain_key("")
        XCTAssertEqual(at_pool_idle_count(""), 0)

        let req = try XCTUnwrap(at_create("ftp://127.0.0.1:21//", "user", "pass", "", "", ""))
        defer { at_destroy(req) }

        // Validation guards on valid handle
        XCTAssertNotEqual(at_set_ca_bundle(req, nil), 0)
        XCTAssertNotEqual(at_set_ca_bundle(req, ""), 0)
        XCTAssertNotEqual(at_set_speed_limit(req, -1), 0)
        XCTAssertEqual(at_set_speed_limit(req, 0), 0)
        XCTAssertNotEqual(at_transfer_window(req, -1, -1, -1), 0)
        XCTAssertNotEqual(at_transfer_window(req, 100, 50, 200), 0)
        XCTAssertNotEqual(at_transfer_window(req, 250, -1, 200), 0)
        XCTAssertEqual(at_transfer_window(req, 10, 20, 100), 0)

        // NULL local path / NULL commands in at_perform must return error, not crash
        XCTAssertNotEqual(at_perform(req, 1, nil, "", nil, nil), 0)
        XCTAssertNotEqual(at_perform(req, 2, nil, "", nil, nil), 0)
        XCTAssertNotEqual(at_perform(req, 3, "", nil, nil, nil), 0)
        XCTAssertNotEqual(at_perform(req, 3, "", "", nil, nil), 0)

        // Proxy options validation
        XCTAssertNotEqual(at_set_proxy_options(req, nil), 0)
        var badHostProxy = ct_proxy_options_t(
            enabled: 1, type: CT_PROXY_HTTP, host: nil, port: 8080,
            username: nil, password: nil, no_proxy: nil,
            tcp_keepalive_enabled: 0, tcp_keepidle_seconds: 0, tcp_keepintvl_seconds: 0
        )
        XCTAssertNotEqual(at_set_proxy_options(req, &badHostProxy), 0)

        "proxy.local".withCString { hostPtr in
            var badPortProxy = ct_proxy_options_t(
                enabled: 1, type: CT_PROXY_SOCKS5, host: hostPtr, port: 70000,
                username: nil, password: nil, no_proxy: nil,
                tcp_keepalive_enabled: 1, tcp_keepidle_seconds: 60, tcp_keepintvl_seconds: 15
            )
            XCTAssertNotEqual(at_set_proxy_options(req, &badPortProxy), 0)

            var badTypeProxy = ct_proxy_options_t(
                enabled: 1, type: ct_proxy_type_t(rawValue: 99), host: hostPtr, port: 1080,
                username: nil, password: nil, no_proxy: nil,
                tcp_keepalive_enabled: 1, tcp_keepidle_seconds: 60, tcp_keepintvl_seconds: 15
            )
            XCTAssertNotEqual(at_set_proxy_options(req, &badTypeProxy), 0)
        }
    }

    // MARK: 2. RemoteClient Command Injection & Unsupported Protocol Guards

    func testRemoteClientMkdirRemoveValidateControlCharactersAndRawCommandRejectsHTTP() async {
        let ftpProfile = ServerProfile(host: "127.0.0.1", port: 21, username: "u", protocolKind: .ftp)
        let ftpClient = RemoteClient(profile: ftpProfile, credentials: Credentials(password: "p"))

        for injected in ["/ok\r\nDELE /victim", "/ok\nRMD /victim", "/ok\0bad"] {
            do {
                try await ftpClient.mkdir(injected)
                XCTFail("mkdir must reject injected path: \(injected)")
            } catch TransferError.invalidPath {
            } catch {
                XCTFail("Expected invalidPath, got \(error)")
            }

            do {
                try await ftpClient.remove(injected, directory: false)
                XCTFail("remove must reject injected path: \(injected)")
            } catch TransferError.invalidPath {
            } catch {
                XCTFail("Expected invalidPath, got \(error)")
            }
        }

        // HTTP protocols must reject sendRawCommand
        let s3Profile = ServerProfile(host: "s3.example.com", port: 443, username: "AKIA", protocolKind: .s3, s3Bucket: "bkt")
        let s3Client = RemoteClient(profile: s3Profile, credentials: Credentials(password: "sec"))
        do {
            _ = try await s3Client.sendRawCommand("SYST")
            XCTFail("S3 must reject sendRawCommand")
        } catch TransferError.remote {
        } catch {
            XCTFail("Expected TransferError.remote, got \(error)")
        }

        // FTP must reject updateMetadata
        do {
            try await ftpClient.updateMetadata("/file.txt", metadata: RemoteObjectMetadata(contentType: "text/plain"))
            XCTFail("FTP must reject updateMetadata")
        } catch TransferError.remote {
        } catch {
            XCTFail("Expected TransferError.remote, got \(error)")
        }
    }

    // MARK: 3. LocalFileCommit Security & Edge Cases

    func testLocalFileCommitStripsSpecialModeBitsRejectsSymlinkStagingAndExternalStagingDir() throws {
        let dir = try makeTempDir("aether-commit-sec")
        let unrelatedDir = try makeTempDir("aether-commit-other")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: unrelatedDir)
        }

        // 1. Reject staging outside destination directory
        let externalStaging = unrelatedDir.appendingPathComponent("part")
        try Data("abc".utf8).write(to: externalStaging)
        let target = dir.appendingPathComponent("out.bin")
        XCTAssertThrowsError(try LocalFileCommit.commitSync(externalStaging, to: target, overwrite: true)) { err in
            guard case TransferError.remote = err else {
                XCTFail("Expected TransferError.remote, got \(err)")
                return
            }
        }

        // 2. Reject staging symlink
        let realFile = dir.appendingPathComponent("real")
        try Data("secret".utf8).write(to: realFile)
        let symlinkStaging = dir.appendingPathComponent("sym.part")
        try FileManager.default.createSymbolicLink(at: symlinkStaging, withDestinationURL: realFile)
        XCTAssertThrowsError(try LocalFileCommit.commitSync(symlinkStaging, to: target, overwrite: true)) { err in
            guard case TransferError.conflict = err else {
                XCTFail("Expected TransferError.conflict for symlink staging, got \(err)")
                return
            }
        }

        // 3. Reject overwriting an existing directory
        let targetDir = dir.appendingPathComponent("subdir")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let validStaging = dir.appendingPathComponent("valid.part")
        try Data("hello".utf8).write(to: validStaging)
        XCTAssertThrowsError(try LocalFileCommit.commitSync(validStaging, to: targetDir, overwrite: true)) { err in
            guard case TransferError.conflict = err else {
                XCTFail("Expected TransferError.conflict for directory target, got \(err)")
                return
            }
        }

        // 4. Strip sticky bit (0o1755 -> 0o0755) when preserving permissions
        let stickyTarget = dir.appendingPathComponent("sticky.bin")
        try Data("old".utf8).write(to: stickyTarget)
        try FileManager.default.setAttributes([.posixPermissions: 0o1640], ofItemAtPath: stickyTarget.path)
        let staging2 = dir.appendingPathComponent("sticky.part")
        try Data("new".utf8).write(to: staging2)
        try LocalFileCommit.commitSync(staging2, to: stickyTarget, overwrite: true)
        let finalPerms = (try FileManager.default.attributesOfItem(atPath: stickyTarget.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(finalPerms, 0o0640, "Special bits (sticky/suid/sgid) must be stripped on commit")

        // 5. Allow 1-level child subdir staging
        let childStageDir = dir.appendingPathComponent(".staging")
        try FileManager.default.createDirectory(at: childStageDir, withIntermediateDirectories: true)
        let childStageFile = childStageDir.appendingPathComponent("nested.part")
        try Data("nested".utf8).write(to: childStageFile)
        let nestedDest = dir.appendingPathComponent("nested.bin")
        try LocalFileCommit.commitSync(childStageFile, to: nestedDest, overwrite: false)
        XCTAssertEqual(try Data(contentsOf: nestedDest), Data("nested".utf8))
    }

    // MARK: 4. ResumableTransfer 0-Byte, Conflict-Name, Discard & Validation

    func testResumableTransferZeroByteDownloadAndUploadAndKeepBothConflictCheck() async throws {
        let dir = try makeTempDir("aether-resume-zero")
        defer { try? FileManager.default.removeItem(at: dir) }

        let token = UUID().uuidString
        let session = AuditMockURLProtocol.makeSession(token: token)
        defer {
            AuditMockURLProtocol.unregister(token: token)
            session.invalidateAndCancel()
        }

        // Simple in-memory WebDAV state for deterministic 0-byte & Keep-Both tests
        final class MemDAV: @unchecked Sendable {
            let lock = NSLock()
            var files: [String: Data] = [
                "/empty.txt": Data(),
                "/existing.txt": Data("already-there".utf8)
            ]
        }
        let state = MemDAV()

        AuditMockURLProtocol.register(token: token) { request in
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            let path = url.path

            if method == "PROPFIND" {
                state.lock.lock()
                let snapshot = state.files
                state.lock.unlock()
                var items = "<D:response><D:href>/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
                for (k, v) in snapshot.sorted(by: { $0.key < $1.key }) {
                    let encoded = k.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? k
                    items += "<D:response><D:href>\(encoded)</D:href><D:propstat><D:prop><D:getcontentlength>\(v.count)</D:getcontentlength><D:getlastmodified>Mon, 01 Jan 2026 00:00:00 GMT</D:getlastmodified><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
                }
                let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">\(items)</D:multistatus>"
                let resp = HTTPURLResponse(url: url, statusCode: 207, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/xml"])!
                return (resp, Data(xml.utf8))
            }

            if method == "GET" {
                state.lock.lock()
                let data = state.files[path]
                state.lock.unlock()
                guard let data else {
                    return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "\(data.count)"])!
                return (resp, data)
            }

            if method == "PUT" {
                var body = Data()
                if let direct = request.httpBody {
                    body = direct
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    while true {
                        let read = stream.read(&buf, maxLength: buf.count)
                        if read > 0 {
                            body.append(buf, count: read)
                        } else if read == 0 {
                            break
                        } else {
                            break
                        }
                    }
                }
                state.lock.lock()
                state.files[path] = body
                state.lock.unlock()
                return (HTTPURLResponse(url: url, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }

            if method == "MOVE" {
                let dstHeader = request.value(forHTTPHeaderField: "Destination") ?? ""
                let dstPath = URL(string: dstHeader)?.path ?? ""
                state.lock.lock()
                let data = state.files.removeValue(forKey: path)
                if let data { state.files[dstPath] = data }
                state.lock.unlock()
                return (HTTPURLResponse(url: url, statusCode: data != nil ? 201 : 404, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }

            if method == "DELETE" {
                state.lock.lock()
                state.files.removeValue(forKey: path)
                state.lock.unlock()
                return (HTTPURLResponse(url: url, statusCode: 204, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }

            return (HTTPURLResponse(url: url, statusCode: 405, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }

        let profile = ServerProfile(host: "dav.local", port: 80, username: "u", protocolKind: .webdav)
        let client = RemoteClient(profile: profile, credentials: Credentials(password: "p"), httpSession: session)
        let store = ResumeTransferStore(directory: dir.appendingPathComponent("journal"))

        // 1. 0-byte download must actually create the local 0-byte file
        let zeroDest = dir.appendingPathComponent("empty-dl.txt")
        let dlZero = try ResumableTransfer(direction: .download, local: zeroDest, remote: "/empty.txt", profile: profile, overwrite: false, store: store)
        try await dlZero.run(client: client)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zeroDest.path), "0-byte download must create local file")
        XCTAssertEqual(try Data(contentsOf: zeroDest), Data())

        // 2. 0-byte upload must actually upload and create remote 0-byte file
        let zeroSrc = dir.appendingPathComponent("empty-up.txt")
        try Data().write(to: zeroSrc)
        let upZero = try ResumableTransfer(direction: .upload, local: zeroSrc, remote: "/uploaded-empty.txt", profile: profile, overwrite: false, store: store)
        try await upZero.run(client: client)
        let uploadedEmpty = state.lock.withLock { state.files["/uploaded-empty.txt"] }
        XCTAssertEqual(uploadedEmpty, Data(), "0-byte upload must create empty file on remote")

        // 3. Keep-Both upload: local filename matches existing remote file, but remote target is renamed
        let localSameName = dir.appendingPathComponent("existing.txt")
        try Data("new-copy".utf8).write(to: localSameName)
        let keepBothUp = try ResumableTransfer(
            direction: .upload,
            local: localSameName,
            remote: "/existing (1).txt",
            profile: profile,
            overwrite: false,
            store: store
        )
        try await keepBothUp.run(client: client)
        let keepBothRemote = state.lock.withLock { state.files["/existing (1).txt"] }
        XCTAssertEqual(keepBothRemote, Data("new-copy".utf8))

        // 4. Upload sourceChanged detection
        let modSrc = dir.appendingPathComponent("mod.txt")
        try Data("version-1".utf8).write(to: modSrc)
        let fp1 = try await ResumeIO.fingerprint(modSrc)
        var rec = ResumeTransferRecord(
            id: UUID(),
            direction: .upload,
            endpoint: ResumeEndpoint(profile),
            localPath: modSrc.path,
            remotePath: "/mod.txt",
            overwrite: true,
            created: Date(),
            expectedSize: fp1.size,
            retainedBytes: 0,
            sourceLocal: fp1
        )
        try await store.save(rec)
        try Data("version-2-changed".utf8).write(to: modSrc)
        do {
            try await ResumableTransfer(restoring: rec, store: store).run(client: client)
            XCTFail("Modified local upload source must throw sourceChanged")
        } catch ResumeTransferError.sourceChanged {
        }

        // 5. discard removes local staging & checkpoint record
        let discardTask = ResumableTransfer(restoring: rec, store: store)
        try Data("partial".utf8).write(to: discardTask.stagingLocalURL)
        try await discardTask.discard(client: client)
        XCTAssertFalse(FileManager.default.fileExists(atPath: discardTask.stagingLocalURL.path))
        let remainingRecords = try await store.records()
        XCTAssertTrue(remainingRecords.isEmpty)

        // 6. RemoteFileVersion ETag validation
        XCTAssertThrowsError(try RemoteFileVersion(size: 10, etag: "unquoted").validate())
        XCTAssertThrowsError(try RemoteFileVersion(size: 10, etag: "\"bad\"quote\"").validate())
        XCTAssertNoThrow(try RemoteFileVersion(size: 10, etag: "\"valid-etag-123\"").validate())
        _ = rec
        rec.expectedSize = 1
    }

    // MARK: 5. ArchiveHelper Pipe-Deadlock, Wildcard Filename & Empty Source

    func testArchiveHelperHandlesLargeEntryCountWildcardNameAndEmptySource() async throws {
        let dir = try makeTempDir("aether-archive-audit")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Empty source must throw ArchiveError.emptySource
        let emptyOut = dir.appendingPathComponent("empty.zip")
        XCTAssertThrowsError(try ArchiveHelper.createZip(from: [], destinationZipURL: emptyOut)) { err in
            guard case ArchiveError.emptySource = err else {
                XCTFail("Expected ArchiveError.emptySource, got \(err)")
                return
            }
        }

        // 2. Archive with >800 entries (>64 KiB unzip -Z output) must NOT deadlock
        let manyDir = dir.appendingPathComponent("many_files")
        try FileManager.default.createDirectory(at: manyDir, withIntermediateDirectories: true)
        for i in 0..<850 {
            let f = manyDir.appendingPathComponent(String(format: "long_filename_entry_for_pipe_buffer_test_%04d.txt", i))
            try Data("x".utf8).write(to: f)
        }
        // Use wildcard-like brackets in archive filename to verify unzip glob escaping!
        let bracketZip = dir.appendingPathComponent("report[2026].zip")
        try ArchiveHelper.createZip(from: [manyDir], destinationZipURL: bracketZip)

        // Also place a decoy file that unescaped `report[2026].zip` would match (`report2.zip`)
        let decoySrc = dir.appendingPathComponent("decoy.txt")
        try Data("decoy".utf8).write(to: decoySrc)
        let decoyZip = dir.appendingPathComponent("report2.zip")
        try ArchiveHelper.createZip(from: [decoySrc], destinationZipURL: decoyZip)

        let extractDest = dir.appendingPathComponent("extracted")
        let topLevel = try await ArchiveHelper.extractZip(at: bracketZip, to: extractDest)
        XCTAssertEqual(topLevel.map(\.lastPathComponent), ["many_files"])
        let extractedFiles = try FileManager.default.contentsOfDirectory(atPath: extractDest.appendingPathComponent("many_files").path)
        XCTAssertEqual(extractedFiles.count, 850)

        // 3. Overwriting existing destination zip must succeed atomically
        let overwriteZip = dir.appendingPathComponent("existing.zip")
        try Data("old-archive".utf8).write(to: overwriteZip)
        let singleDir = dir.appendingPathComponent("single_pkg")
        try FileManager.default.createDirectory(at: singleDir, withIntermediateDirectories: true)
        try Data("decoy".utf8).write(to: singleDir.appendingPathComponent("decoy.txt"))
        try ArchiveHelper.createZip(from: [singleDir], destinationZipURL: overwriteZip)
        let extract2 = dir.appendingPathComponent("extracted2")
        let top2 = try await ArchiveHelper.extractZip(at: overwriteZip, to: extract2)
        XCTAssertEqual(top2.map(\.lastPathComponent), ["single_pkg"])
        XCTAssertEqual(try Data(contentsOf: extract2.appendingPathComponent("single_pkg/decoy.txt")), Data("decoy".utf8))
    }

    // MARK: 6. EncryptedProfileSync Tampering, Version & Empty Password

    func testEncryptedProfileSyncRejectsTamperingEmptyPasswordAndInvalidEnvelope() throws {
        let profiles = [
            ServerProfile(name: "S1", host: "s1.example.com", username: "u1", protocolKind: .sftp)
        ]

        // Empty password rejected on encrypt & decrypt
        XCTAssertThrowsError(try EncryptedProfileSync.encrypt(profiles: profiles, masterPassword: "")) { err in
            guard case EncryptedProfileSyncError.emptyPassword = err else {
                XCTFail("Expected emptyPassword, got \(err)")
                return
            }
        }

        let vault1 = try EncryptedProfileSync.encrypt(profiles: profiles, masterPassword: "Strong!Password")
        let vault2 = try EncryptedProfileSync.encrypt(profiles: profiles, masterPassword: "Strong!Password")
        XCTAssertNotEqual(vault1, vault2, "Fresh random salt and nonce must produce distinct ciphertexts")

        XCTAssertThrowsError(try EncryptedProfileSync.decrypt(vaultData: vault1, masterPassword: "")) { err in
            guard case EncryptedProfileSyncError.emptyPassword = err else {
                XCTFail("Expected emptyPassword, got \(err)")
                return
            }
        }

        // Wrong password -> decryptionFailed
        XCTAssertThrowsError(try EncryptedProfileSync.decrypt(vaultData: vault1, masterPassword: "WrongPassword")) { err in
            guard case EncryptedProfileSyncError.decryptionFailed = err else {
                XCTFail("Expected decryptionFailed, got \(err)")
                return
            }
        }

        // Flip a byte in ciphertext -> decryptionFailed
        let env = try JSONDecoder().decode(EncryptedVaultEnvelope.self, from: vault1)
        var ct = try XCTUnwrap(Data(base64Encoded: env.ciphertextBase64))
        ct[0] ^= 0xFF
        let tamperedCT = EncryptedVaultEnvelope(
            magic: env.magic, version: env.version, kdfSaltBase64: env.kdfSaltBase64,
            nonceBase64: env.nonceBase64, ciphertextBase64: ct.base64EncodedString(), tagBase64: env.tagBase64
        )
        let tamperedCTData = try JSONEncoder().encode(tamperedCT)
        XCTAssertThrowsError(try EncryptedProfileSync.decrypt(vaultData: tamperedCTData, masterPassword: "Strong!Password")) { err in
            guard case EncryptedProfileSyncError.decryptionFailed = err else {
                XCTFail("Expected decryptionFailed for tampered ciphertext, got \(err)")
                return
            }
        }

        // Wrong version -> invalidVaultFormat
        let wrongVer = EncryptedVaultEnvelope(
            magic: env.magic, version: 2, kdfSaltBase64: env.kdfSaltBase64,
            nonceBase64: env.nonceBase64, ciphertextBase64: env.ciphertextBase64, tagBase64: env.tagBase64
        )
        XCTAssertThrowsError(try EncryptedProfileSync.decrypt(vaultData: try JSONEncoder().encode(wrongVer), masterPassword: "Strong!Password")) { err in
            guard case EncryptedProfileSyncError.invalidVaultFormat = err else {
                XCTFail("Expected invalidVaultFormat for unsupported version, got \(err)")
                return
            }
        }

        // Empty salt -> invalidVaultFormat
        let emptySalt = EncryptedVaultEnvelope(
            magic: env.magic, version: 1, kdfSaltBase64: "",
            nonceBase64: env.nonceBase64, ciphertextBase64: env.ciphertextBase64, tagBase64: env.tagBase64
        )
        XCTAssertThrowsError(try EncryptedProfileSync.decrypt(vaultData: try JSONEncoder().encode(emptySalt), masterPassword: "Strong!Password")) { err in
            guard case EncryptedProfileSyncError.invalidVaultFormat = err else {
                XCTFail("Expected invalidVaultFormat for empty salt, got \(err)")
                return
            }
        }

        // Empty profiles list round-trip
        let emptyVault = try EncryptedProfileSync.encrypt(profiles: [], masterPassword: "pw")
        XCTAssertEqual(try EncryptedProfileSync.decrypt(vaultData: emptyVault, masterPassword: "pw"), [])
        _ = env
    }

    // MARK: 7. SyncEngine, SyncNavigation & DragPathHelper Prefix & Ordering

    func testPrefixBoundaryIsolationAcrossSyncEngineSyncNavigationAndDragHelper() {
        // SyncNavigationManager sibling prefix isolation
        var nav = SyncNavigationManager(localRoot: "/Users/alice/app", remoteRoot: "/var/www", isEnabled: true)
        XCTAssertNil(nav.remotePathForLocalNavigation(to: "/Users/alice/app2"))
        XCTAssertNil(nav.remotePathForLocalNavigation(to: "/Users/alice/app-backup/sub"))
        XCTAssertEqual(nav.remotePathForLocalNavigation(to: "/Users/alice/app"), "/var/www")
        XCTAssertEqual(nav.remotePathForLocalNavigation(to: "/Users/alice/app/src"), "/var/www/src")

        XCTAssertNil(nav.localPathForRemoteNavigation(to: "/var/www2"))
        XCTAssertNil(nav.localPathForRemoteNavigation(to: "/var/www-old/a.txt"))
        XCTAssertEqual(nav.localPathForRemoteNavigation(to: "/var/www/img"), "/Users/alice/app/img")

        nav.updateRoots(localRoot: "", remoteRoot: "/")
        XCTAssertNil(nav.remotePathForLocalNavigation(to: "/Users/alice/app"))
        XCTAssertNil(nav.localPathForRemoteNavigation(to: "/foo"))

        // DragPathHelper sibling & unrelated path isolation
        XCTAssertNil(DragPathHelper.relativeSubpath(base: "/dir", child: "/dir2/a.txt"))
        XCTAssertNil(DragPathHelper.relativeSubpath(base: "/a", child: "/b/c.txt"))
        XCTAssertEqual(DragPathHelper.relativeSubpath(base: "/dir", child: "/dir/sub/a.txt"), "sub/a.txt")
        XCTAssertEqual(DragPathHelper.relativeSubpath(base: "/", child: "/a/b.txt"), "a/b.txt")

        // SyncEngine sibling prefix isolation & deepest-first deletion order
        let localRoot = URL(fileURLWithPath: "/local/app")
        let remoteFiles: [FileEntry] = [
            FileEntry(name: "secret.txt", path: "/var/www-backup/secret.txt", isDirectory: false, size: 10),
            FileEntry(name: "orphanDir", path: "/var/www/orphanDir", isDirectory: true, size: 0),
            FileEntry(name: "sub", path: "/var/www/orphanDir/sub", isDirectory: true, size: 0),
            FileEntry(name: "deep.txt", path: "/var/www/orphanDir/sub/deep.txt", isDirectory: false, size: 20),
            FileEntry(name: "top.txt", path: "/var/www/orphanDir/top.txt", isDirectory: false, size: 15)
        ]

        let plan = SyncEngine.generatePlan(
            localRoot: localRoot,
            localFiles: [],
            remoteRoot: "/var/www",
            remoteFiles: remoteFiles,
            direction: .localToRemote,
            deleteOrphans: true
        )
        // Sibling path `/var/www-backup/secret.txt` must NEVER appear
        XCTAssertFalse(plan.items.contains(where: { $0.relativePath.contains("backup") }))
        // Deletions must be ordered deepest-first so children are deleted before parent directories
        let deletePaths = plan.deleteItems.map(\.relativePath)
        XCTAssertEqual(deletePaths.first, "orphanDir/sub/deep.txt")
        XCTAssertEqual(deletePaths.last, "orphanDir")

        // Remote-to-local deleteOrphans produces .deleteLocal deepest-first
        let localOrphans: [LocalFileItem] = [
            LocalFileItem(relativePath: "old", fileURL: localRoot.appendingPathComponent("old"), isDirectory: true, size: 0),
            LocalFileItem(relativePath: "old/leaf.txt", fileURL: localRoot.appendingPathComponent("old/leaf.txt"), isDirectory: false, size: 5)
        ]
        let downPlan = SyncEngine.generatePlan(
            localRoot: localRoot,
            localFiles: localOrphans,
            remoteRoot: "/var/www",
            remoteFiles: [],
            direction: .remoteToLocal,
            rule: .sizeOnly,
            deleteOrphans: true
        )
        XCTAssertEqual(downPlan.deleteItems.map(\.actionType), [.deleteLocal, .deleteLocal])
        XCTAssertEqual(downPlan.deleteItems.map(\.relativePath), ["old/leaf.txt", "old"])
        XCTAssertTrue(downPlan.exportReportMarkdown().contains("old/leaf.txt"))
    }

    // MARK: 8. TransferQueue cancelAll, formatETA, Redaction & Dynamic Concurrency

    func testTransferQueueCancelAllFormatETARedactionAndConcurrency() async throws {
        // formatETA edge cases
        XCTAssertEqual(TransferQueueManager.formatETA(nil), "--")
        XCTAssertEqual(TransferQueueManager.formatETA(.nan), "--")
        XCTAssertEqual(TransferQueueManager.formatETA(.infinity), "--")
        XCTAssertEqual(TransferQueueManager.formatETA(-5), "--")
        XCTAssertEqual(TransferQueueManager.formatETA(0), "0s")
        XCTAssertEqual(TransferQueueManager.formatETA(42.1), "43s")
        XCTAssertEqual(TransferQueueManager.formatETA(125), "2m 05s")
        XCTAssertEqual(TransferQueueManager.formatETA(3661), "1h 01m")

        // setMaxConcurrentTransfers clamps 0 -> 1
        let queue = TransferQueueManager(maxConcurrentTransfers: 0)
        XCTAssertEqual(queue.maxConcurrentTransfers, 1)

        // Error message redaction on failure
        struct LeakError: LocalizedError {
            var errorDescription: String? { "Failed https://alice:SuperSecret99@host.example/file Authorization: Bearer tok123" }
        }
        let failDone = expectation(description: "failDone")
        let failID = queue.enqueue(name: "leak.bin", direction: .upload, operation: { _ in
            throw LeakError()
        }, onFinish: { state, err in
            XCTAssertEqual(state, .failed)
            XCTAssertFalse(err?.contains("SuperSecret99") ?? true)
            XCTAssertFalse(err?.contains("tok123") ?? true)
            failDone.fulfill()
        })
        await fulfillment(of: [failDone], timeout: 2.0)
        let failedItem = queue.items.first(where: { $0.id == failID })
        XCTAssertFalse(failedItem?.error?.contains("SuperSecret99") ?? true)

        // cancelAll cancels running + queued and fires queued finish handler
        let started = expectation(description: "started")
        let runningCancelled = expectation(description: "runningCancelled")
        let queuedCancelled = expectation(description: "queuedCancelled")

        _ = queue.enqueue(name: "running.bin", direction: .download, operation: { _ in
            started.fulfill()
            while true {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(20))
            }
        }, onFinish: { state, _ in
            XCTAssertEqual(state, .cancelled)
            runningCancelled.fulfill()
        })

        let queuedID = queue.enqueue(name: "queued.bin", direction: .download, operation: { _ in
            XCTFail("Queued task must not run after cancelAll")
        }, onFinish: { state, _ in
            XCTAssertEqual(state, .cancelled)
            queuedCancelled.fulfill()
        })

        await fulfillment(of: [started], timeout: 2.0)
        queue.cancelAll()
        await fulfillment(of: [runningCancelled, queuedCancelled], timeout: 2.0)
        XCTAssertEqual(queue.items.first(where: { $0.id == queuedID })?.state, .cancelled)
    }

    // MARK: 9. WebDAV Double-Decode, Cloud Error Matrix & AWS STS Errors

    func testWebDAVPercentEncodingPreservationAndCloudErrorPaths() async throws {
        // WebDAV PROPFIND must NOT double-decode literal `%25` (`100%25.txt` -> href `/100%2525.txt`)
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
          <D:response>
            <D:href>/100%2525.txt</D:href>
            <D:propstat><D:prop><D:getcontentlength>42</D:getcontentlength><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
          <D:response>
            <D:href>https://dav.example.com/hello%20world.txt</D:href>
            <D:propstat><D:prop><D:getcontentlength>12</D:getcontentlength><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
        </D:multistatus>
        """
        let entries = try WebDAVClient.parsePropfindXML(Data(xml.utf8), requestedPath: "/")
        XCTAssertEqual(entries.map(\.name), ["100%25.txt", "hello world.txt"])

        // WebDAV upload with offset > 0 throws uploadRestartRequired
        let davProfile = ServerProfile(host: "dav.local", port: 80, username: "u", protocolKind: .webdav)
        let davClient = WebDAVClient(profile: davProfile, credentials: Credentials(password: "p"))
        do {
            try await davClient.upload(URL(fileURLWithPath: "/tmp/nonexistent"), to: "/a.txt", overwrite: true, offset: 512)
            XCTFail("WebDAV upload with offset > 0 must throw uploadRestartRequired")
        } catch ResumeTransferError.uploadRestartRequired {
        }

        // Mock HTTP 403 error propagation across S3, Azure, Swift, and STS
        let token = UUID().uuidString
        let session = AuditMockURLProtocol.makeSession(token: token)
        defer {
            AuditMockURLProtocol.unregister(token: token)
            session.invalidateAndCancel()
        }
        AuditMockURLProtocol.register(token: token) { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, Data("AccessDenied token=SecretSTSToken".utf8))
        }

        let s3 = S3Client(
            profile: ServerProfile(host: "s3.local", port: 443, username: "AKIA", protocolKind: .s3, s3Bucket: "bkt", s3PathStyle: true),
            credentials: Credentials(password: "sec"),
            session: session
        )
        do {
            _ = try await s3.list("/")
            XCTFail("Expected S3 HTTP 403 error")
        } catch TransferError.remote(let msg) {
            XCTAssertTrue(msg.contains("403"))
        }

        // AWSSTSClient: missing MFA token & insecure HTTP endpoint & 403 error redaction
        let sts = AWSSTSClient()
        let mfaProfile = ServerProfile(
            host: "s3.amazonaws.com", port: 443, username: "AKIA", protocolKind: .s3,
            s3Bucket: "bkt", s3IAMRoleARN: "arn:aws:iam::123456789012:role/Test",
            s3MFASerial: "arn:aws:iam::123456789012:mfa/user"
        )
        do {
            _ = try await sts.assumeRole(profile: mfaProfile, credentials: Credentials(password: "sec"), mfaTokenCode: nil, session: session)
            XCTFail("Missing MFA token must fail")
        } catch TransferError.remote {
        }

        let httpSTSProfile = ServerProfile(
            host: "s3.amazonaws.com", port: 443, username: "AKIA", protocolKind: .s3,
            s3Bucket: "bkt", s3IAMRoleARN: "arn:aws:iam::123456789012:role/Test",
            s3STSEndpoint: "http://insecure.local"
        )
        do {
            _ = try await sts.assumeRole(profile: httpSTSProfile, credentials: Credentials(password: "sec"), session: session)
            XCTFail("Plaintext http:// STS endpoint must fail")
        } catch TransferError.invalidConnection {
        }

        let validSTSProfile = ServerProfile(
            host: "s3.amazonaws.com", port: 443, username: "AKIA", protocolKind: .s3,
            s3Bucket: "bkt", s3IAMRoleARN: "arn:aws:iam::123456789012:role/Test",
            s3STSEndpoint: "https://sts.local"
        )
        do {
            _ = try await sts.assumeRole(profile: validSTSProfile, credentials: Credentials(password: "sec"), session: session)
            XCTFail("HTTP 403 STS response must fail")
        } catch TransferError.remote(let msg) {
            XCTAssertTrue(msg.contains("403"))
            XCTAssertFalse(msg.contains("SecretSTSToken"))
        }
    }

    // MARK: 10. Core Utilities: Permissions, DirectoryListing, TextFileHelper, FileRules, BatchRenamer, Transcript, Droplet, Importers, CertificateInspector, L10n

    func testCoreUtilitiesSecurityAndBoundaryEdgeCases() async throws {
        // 1. POSIXPermissions zero-padded octalString
        let p000 = POSIXPermissions()
        XCTAssertEqual(p000.octalString, "0000")
        XCTAssertEqual(POSIXPermissions(fromOctalString: p000.octalString), p000)

        let p007 = POSIXPermissions(others: PermissionTriad(read: true, write: true, execute: true))
        XCTAssertEqual(p007.octalString, "0007")
        XCTAssertEqual(POSIXPermissions(fromOctalString: p007.octalString), p007)

        let p075 = POSIXPermissions(
            group: PermissionTriad(read: true, write: true, execute: true),
            others: PermissionTriad(read: true, write: false, execute: true)
        )
        XCTAssertEqual(p075.octalString, "0075")
        XCTAssertEqual(POSIXPermissions(fromOctalString: p075.octalString), p075)

        // 2. DirectoryListing.parse handles CRLF, TOTAL, special devices/sockets/FIFOs, ACL bits, day-first dates
        let rawListing = [
            "TOTAL 24",
            "drwxr-xr-x+ 2 root wheel 64 7 Oct 2025 folder",
            "crw-rw-rw-  1 root wheel 3, 2 Jan  1 2025 null",
            "prw-r--r--  1 root wheel 0 Jan  1 2025 myfifo",
            "srwxrwxrwx  1 root wheel 0 Jan  1 2025 mysock",
            "-rw-r--r--@ 1 501 20 128 Jan 15 10:30 notes.txt",
            "lrwxr-xr-x  1 root wheel 10 Jan 15 2025 link -> a -> b"
        ].joined(separator: "\r\n")
        let parsed = try DirectoryListing.parse(rawListing, parent: "/")
        XCTAssertEqual(parsed.map(\.name), ["folder", "link -> a", "notes.txt"])
        XCTAssertEqual(parsed.first(where: { $0.name == "notes.txt" })?.size, 128)

        // 3. TextFileHelper UTF-8 1024-byte multi-byte split boundary (Chinese chars = 3 bytes each; 1024 % 3 == 1)
        let chineseText = String(repeating: "中文测试", count: 200) // 2400 bytes UTF-8
        XCTAssertTrue(TextFileHelper.isProbablyTextData(Data(chineseText.utf8)))
        XCTAssertTrue(TextFileHelper.isTextFileName("Dockerfile"))
        XCTAssertTrue(TextFileHelper.isTextFileName("Makefile"))
        XCTAssertTrue(TextFileHelper.isTextFileName("README"))
        XCTAssertTrue(TextFileHelper.isTextFileName("CONFIG.JSON"))
        XCTAssertFalse(TextFileHelper.isProbablyTextData(Data([0x41, 0x00, 0x42])))

        // 4. FileRulesStore.matchesAny respects `name` even when `relativePath` is empty
        let dsRule = SkipRule(name: "DS", predicates: [RulePredicate(field: .name, op: .is, value: ".DS_Store")])
        XCTAssertTrue(FileRulesStore.matchesAny(rules: [dsRule], name: ".DS_Store", relativePath: ""))
        XCTAssertTrue(FileRulesStore.matchesAny(rules: [dsRule], name: ".DS_Store", relativePath: "/"))

        // 5. BatchRenamer rejects invalid names / path traversal and safely clamps huge/negative padding
        let traversalPlan = BatchRenamer(rule: .addPrefix("../")).plan(for: ["a.txt"])
        XCTAssertTrue(traversalPlan[0].hasError)
        let emptyNamePlan = BatchRenamer(rule: .replace(find: "a.txt", replaceWith: "")).plan(for: ["a.txt"])
        XCTAssertTrue(emptyNamePlan[0].hasError)
        let hugePaddingPlan = BatchRenamer(rule: .sequence(format: "img_{N}", start: 1, padding: 999999)).plan(for: ["x.jpg"])
        XCTAssertEqual(hugePaddingPlan[0].newName, "img_00000000000000000001.jpg")
        let negPaddingPlan = BatchRenamer(rule: .sequence(format: "img_{N}", start: 5, padding: -3)).plan(for: ["x.jpg"])
        XCTAssertEqual(negPaddingPlan[0].newName, "img_5.jpg")

        // 6. TranscriptRedactor redacts X-Subject-Token and JSON Proxy-Authorization
        let rawLog = #"{"Proxy-Authorization": "Basic dXNlcjpwYXNz"} X-Subject-Token: keystone-secret-token"#
        let redacted = TranscriptRedactor.sanitize(rawLog)
        XCTAssertFalse(redacted.contains("dXNlcjpwYXNz"))
        XCTAssertFalse(redacted.contains("keystone-secret-token"))

        // 7. AetherURLCommandError all cases & parseOpenRequest
        XCTAssertThrowsError(try AetherURLCommand.parse(URL(string: "http://example.com")!)) { err in
            XCTAssertEqual(err as? AetherURLCommandError, .unsupportedScheme("http"))
        }
        XCTAssertThrowsError(try AetherURLCommand.parse(URL(string: "aethertransfer://unknown")!)) { err in
            XCTAssertEqual(err as? AetherURLCommandError, .invalidAction("unknown"))
        }
        XCTAssertThrowsError(try AetherURLCommand.parse(URL(string: "aethertransfer://connect?profileId=not-a-uuid")!)) { err in
            XCTAssertEqual(err as? AetherURLCommandError, .missingOrInvalidProfileId)
        }
        XCTAssertThrowsError(try AetherURLCommand.parse(URL(string: "sftp:///no-host")!)) { err in
            XCTAssertEqual(err as? AetherURLCommandError, .missingHost)
        }
        let pid = UUID()
        let openCmd = try AetherURLCommand.parseOpenRequest(
            urls: [URL(fileURLWithPath: "/tmp/a.txt"), URL(string: "aethertransfer://upload?profileId=\(pid.uuidString)&remotePath=/up")!],
            savedProfiles: []
        )
        XCTAssertEqual(openCmd, .upload(profileId: pid, remotePath: "/up", localURLs: [URL(fileURLWithPath: "/tmp/a.txt")]))

        // 8. BookmarkImporter unsupported & malformed errors
        let dir = try makeTempDir("aether-importer-err")
        defer { try? FileManager.default.removeItem(at: dir) }
        let unknownFile = dir.appendingPathComponent("notes.xyz")
        try Data("random binary-ish text".utf8).write(to: unknownFile)
        XCTAssertThrowsError(try BookmarkImporter.importFromFile(at: unknownFile)) { err in
            guard case BookmarkImporterError.unsupportedFormat = err else {
                XCTFail("Expected unsupportedFormat, got \(err)")
                return
            }
        }
        XCTAssertThrowsError(try BookmarkImporter.importFileZillaXML(data: Data("<Other/>".utf8))) { err in
            guard case BookmarkImporterError.malformedData = err else {
                XCTFail("Expected malformedData, got \(err)")
                return
            }
        }

        // 9. CertificateInspector non-TLS protocols & invalid host
        let unpinnedSFTP = try await CertificateInspector.inspect(profile: ServerProfile(host: "ssh.local", port: 22, username: "u", protocolKind: .sftp))
        XCTAssertTrue(unpinnedSFTP.isSSH)
        XCTAssertFalse(unpinnedSFTP.isTrusted)

        let davCert = try await CertificateInspector.inspect(profile: ServerProfile(host: "dav.local", port: 80, username: "u", protocolKind: .webdav))
        XCTAssertFalse(davCert.isTLS)
        XCTAssertFalse(davCert.isSSH)

        let explicitFTPS = try await CertificateInspector.inspect(profile: ServerProfile(host: "ftp.local", port: 21, username: "u", protocolKind: .ftpsExplicit))
        XCTAssertTrue(explicitFTPS.isTLS)

        do {
            _ = try await CertificateInspector.inspect(profile: ServerProfile(host: "", port: 443, username: "u", protocolKind: .ftps))
            XCTFail("Empty host TLS inspection must throw invalidConnection")
        } catch TransferError.invalidConnection {
        }

        // 10. TerminalIntegration shell escaping & ExternalEditorManager cleanup
        let trickyProfile = ServerProfile(host: "example.com", port: 2222, username: "o'malley", protocolKind: .sftp, privateKeyPath: "/Users/a b/id'ed25519")
        let sshCmd = TerminalIntegration.sshCommand(for: trickyProfile)
        XCTAssertTrue(sshCmd.contains("ssh -p 2222"))
        XCTAssertTrue(sshCmd.contains("'o'\\''malley@example.com'"))
        XCTAssertTrue(sshCmd.contains("-i '/Users/a b/id'\\''ed25519'"))

        let editorMgr = ExternalEditorManager(stagingRootDirectory: dir.appendingPathComponent("ext-edit"))
        let sessDir = editorMgr.stagingRootDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sessDir, withIntermediateDirectories: true)
        let sessFile = sessDir.appendingPathComponent("edit.txt")
        try Data("v1".utf8).write(to: sessFile)
        let sess = try editorMgr.registerSession(entryName: "edit.txt", remotePath: "/edit.txt", localFileURL: sessFile, profile: trickyProfile)
        XCTAssertEqual(editorMgr.activeSessions().count, 1)
        editorMgr.removeSession(id: sess.id)
        XCTAssertEqual(editorMgr.activeSessions().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sessDir.path))
        editorMgr.clearAll()

        // 11. Localization helpers & localized kind sorting
        let savedLang = L10n.currentPreference
        defer { L10n.currentPreference = savedLang }

        L10n.currentPreference = .en
        XCTAssertEqual(L10n.count(1, zhUnit: "项", enSingular: "item"), "1 item")
        XCTAssertEqual(L10n.count(3, zhUnit: "项", enSingular: "item"), "3 items")
        XCTAssertEqual(L10n.itemsCount(1), "1 item")
        XCTAssertEqual(L10n.formatDateTime(nil), "—")
        XCTAssertFalse(L10n.formatByteCount(-100).contains("-"))
        XCTAssertEqual(TransferError.invalidPath.errorDescription, "Invalid filename or path.")

        let files = [
            FileEntry(name: "a.png", path: "/a.png", isDirectory: false),   // Image
            FileEntry(name: "b.zip", path: "/b.zip", isDirectory: false)    // Archive
        ]
        let sortedEn = FileEntry.sorted(files, by: .kind, ascending: true, foldersFirst: false)
        XCTAssertEqual(sortedEn.map(\.name), ["b.zip", "a.png"]) // Archive < Image

        L10n.currentPreference = .zhHans
        XCTAssertEqual(L10n.itemsCount(2), "2 项")
        XCTAssertEqual(TransferError.invalidPath.errorDescription, "文件名或路径不合法。")

        // 12. FileDiffEngine rejects symlink targets cleanly
        let realText = dir.appendingPathComponent("real.txt")
        try Data("hello\n".utf8).write(to: realText)
        let symText = dir.appendingPathComponent("sym.txt")
        try FileManager.default.createSymbolicLink(at: symText, withDestinationURL: realText)
        do {
            _ = try await FileDiffEngine.diff(leftURL: symText, rightURL: realText)
            XCTFail("Symlink input must be rejected by FileDiffEngine")
        } catch FileDiffError.unreadableFile {
        }
    }

    // MARK: 11. Wave-2 P1 Hardening: Partial Digest, Busy Guard, Proxy, Automation, AutoUpdater & Cache

    func testWave2P1HardeningInvariants() async throws {
        // 1. NetworkProxyConfig host validation & multi-session cache isolation
        let badHosts = [
            "user:secret@proxy.local",
            "proxy.local/path",
            "proxy.local?foo=bar",
            "proxy.local#frag",
            "proxy local",
            "proxy.local\r\nEvil: 1"
        ]
        for host in badHosts {
            let cfg = NetworkProxyConfig(enabled: true, kind: .http, host: host, port: 8080)
            XCTAssertEqual(cfg.trimmedHost, "", "Host '\(host)' must be rejected")
            XCTAssertFalse(cfg.isProxyActive)
            XCTAssertFalse(cfg.redactedSummary.contains("secret"))
        }
        let goodProxyA = NetworkProxyConfig(enabled: true, kind: .http, host: "proxy-a.local", port: 8080)
        let goodProxyB = NetworkProxyConfig(enabled: true, kind: .socks5, host: "proxy-b.local", port: 1080)
        XCTAssertEqual(goodProxyA.trimmedHost, "proxy-a.local")
        let sessA1 = ProxyURLSessionFactory.shared.session(for: goodProxyA, password: "")
        let sessB = ProxyURLSessionFactory.shared.session(for: goodProxyB, password: "")
        let sessA2 = ProxyURLSessionFactory.shared.session(for: goodProxyA, password: "")
        XCTAssertTrue(sessA1 === sessA2, "Session A must remain cached when another tab uses Proxy B")
        XCTAssertFalse(sessA1 === sessB)

        // 2. AutomationURLRouter blocks extended secret keys, bad local paths, and redacts fragments
        for forbiddenKey in ["access_token", "sas_token", "aws_session_token", "client_secret", "api_key", "refresh_token", "session_token"] {
            let url = URL(string: "aethertransfer://browse?favorite=prod&remote=/&\(forbiddenKey)=superSecretVal")!
            XCTAssertThrowsError(try AutomationURLRouter.parse(url)) { err in
                XCTAssertEqual(err as? AutomationURLRouterError, .forbiddenQueryKey(forbiddenKey))
            }
            let redacted = AutomationURLRouter.redactedURLString(url)
            XCTAssertFalse(redacted.contains("superSecretVal"), "Redacted URL must hide \(forbiddenKey)")
        }
        let relLocalURL = URL(string: "aethertransfer://download?favorite=prod&remote=/a.txt&local=relative/path")!
        XCTAssertThrowsError(try AutomationURLRouter.parse(relLocalURL)) { err in
            XCTAssertEqual(err as? AutomationURLRouterError, .invalidLocalPath)
        }
        let travLocalURL = URL(string: "aethertransfer://sync?favorite=prod&local=/tmp/../etc/passwd&remote=/")!
        XCTAssertThrowsError(try AutomationURLRouter.parse(travLocalURL)) { err in
            XCTAssertEqual(err as? AutomationURLRouterError, .invalidLocalPath)
        }
        let fragSecretURL = URL(string: "aethertransfer://browse?favorite=prod&remote=/#password=TopSecret123")!
        let redactedFrag = AutomationURLRouter.redactedURLString(fragSecretURL)
        XCTAssertFalse(redactedFrag.contains("TopSecret123"))

        // 3. AutoUpdater.parseGitHubReleaseManifest prefers .zip SHA-256 over .dmg SHA-256 in body
        let dmgHash = String(repeating: "a", count: 64)
        let zipHash = String(repeating: "b", count: 64)
        let ghJSON = """
        {
          "tag_name": "v1.0.1",
          "published_at": "2026-12-28T00:00:00Z",
          "body": "SHA-256 Checksums:\\n\(dmgHash)  AetherTransfer-1.0.1-arm64.dmg\\n\(zipHash)  AetherTransfer-1.0.1-arm64.zip",
          "assets": [
            {
              "name": "AetherTransfer-1.0.1-arm64.dmg",
              "browser_download_url": "https://example.com/AetherTransfer-1.0.1-arm64.dmg",
              "size": 10000000
            },
            {
              "name": "AetherTransfer-1.0.1-arm64.zip",
              "browser_download_url": "https://example.com/AetherTransfer-1.0.1-arm64.zip",
              "size": 9000000
            }
          ]
        }
        """
        let manifest = try AutoUpdater.parseGitHubReleaseManifest(from: Data(ghJSON.utf8))
        XCTAssertEqual(manifest.latest.sha256, zipHash)

        // 4. DirectoryListingCache ttl == 0 short-circuit & TypeAheadMatcher multi-char stability
        let zeroTTLCache = DirectoryListingCache(maxEntries: 8, ttl: 0)
        zeroTTLCache.store([FileEntry(name: "a.txt", path: "/a.txt", isDirectory: false)], for: UUID(), path: "/")
        XCTAssertEqual(zeroTTLCache.count, 0)

        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_760_000_000)
        }
        let clock = Clock()
        let matcher = TypeAheadMatcher(timeout: 1.0, nowProvider: { clock.now })
        let items = ["alpha.txt", "Café.txt", "catalog.pdf"]
        // Typing 'c' selects Café.txt (index 1); typing 'a' immediately with selection at 1 stays on Café.txt (1), not catalog.pdf (2)
        let idx1 = matcher.matchIndex(forInput: "c", in: items, currentSelectionIndex: 0)
        XCTAssertEqual(idx1, 1)
        clock.now = clock.now.addingTimeInterval(0.2)
        let idx2 = matcher.matchIndex(forInput: "a", in: items, currentSelectionIndex: idx1)
        XCTAssertEqual(idx2, 1)
        clock.now = clock.now.addingTimeInterval(0.2)
        let idx3 = matcher.matchIndex(forInput: "t", in: items, currentSelectionIndex: idx2)
        XCTAssertEqual(idx3, 2)

        // 5. ResumableTransfer partialDigest corruption check & concurrent busy guard
        let dir = try makeTempDir("aether-resume-p1")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ResumeTransferStore(directory: dir.appendingPathComponent("store"))

        let token = "resume-p1-\(UUID().uuidString)"
        let payload = Data(repeating: 0x41, count: 4096)
        final class SlowGate: @unchecked Sendable {
            let entered = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var blockNextGET = false
        }
        let gate = SlowGate()

        AuditMockURLProtocol.register(token: token) { req in
            let url = req.url ?? URL(string: "http://resume-p1.local/")!
            if req.httpMethod == "PROPFIND" {
                let xml = """
                <?xml version="1.0" encoding="utf-8"?>
                <d:multistatus xmlns:d="DAV:">
                  <d:response>
                    <d:href>/</d:href>
                    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                  </d:response>
                  <d:response>
                    <d:href>/blob.bin</d:href>
                    <d:propstat><d:prop><d:getcontentlength>\(payload.count)</d:getcontentlength><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                  </d:response>
                </d:multistatus>
                """
                return (HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: ["Content-Type": "application/xml"])!, Data(xml.utf8))
            }
            if req.httpMethod == "GET" {
                let shouldBlock = gate.lock.withLock { () -> Bool in
                    if gate.blockNextGET {
                        gate.blockNextGET = false
                        return true
                    }
                    return false
                }
                if shouldBlock {
                    gate.entered.signal()
                    _ = gate.release.wait(timeout: .now() + 5)
                }
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "\(payload.count)"])!, payload)
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { AuditMockURLProtocol.unregister(token: token) }

        let profile = ServerProfile(host: "resume-p1.local", port: 80, username: "u", protocolKind: .webdav)
        let client = RemoteClient(
            profile: profile,
            credentials: Credentials(password: "p"),
            httpSession: AuditMockURLProtocol.makeSession(token: token)
        )

        // 5a. Partial digest mismatch must throw ResumeTransferError.sourceChanged
        let destCorrupt = dir.appendingPathComponent("corrupt.bin")
        let expectedDigest = Data(repeating: 0xAA, count: 32)
        let recCorrupt = ResumeTransferRecord(
            id: UUID(),
            direction: .download,
            endpoint: ResumeEndpoint(profile),
            localPath: destCorrupt.path,
            remotePath: "/blob.bin",
            overwrite: true,
            created: Date(),
            expectedSize: Int64(payload.count),
            retainedBytes: 512,
            sourceRemote: RemoteFileVersion(size: Int64(payload.count)),
            partialDigest: expectedDigest
        )
        let corruptTask = ResumableTransfer(restoring: recCorrupt, store: store)
        try Data(repeating: 0x42, count: 512).write(to: corruptTask.stagingLocalURL)
        do {
            try await corruptTask.run(client: client)
            XCTFail("Corrupted partial staging file must throw ResumeTransferError.sourceChanged")
        } catch ResumeTransferError.sourceChanged {
        }

        // 5b. Concurrent run() on the same ResumableTransfer must throw ResumeTransferError.busy
        let destBusy = dir.appendingPathComponent("busy.bin")
        let busyTask = try ResumableTransfer(direction: .download, local: destBusy, remote: "/blob.bin", profile: profile, overwrite: true, store: store)
        gate.lock.withLock { gate.blockNextGET = true }
        let firstRun = Task {
            try await busyTask.run(client: client)
        }
        XCTAssertEqual(gate.entered.wait(timeout: .now() + 5), .success)
        do {
            try await busyTask.run(client: client)
            XCTFail("Concurrent run() must throw ResumeTransferError.busy")
        } catch ResumeTransferError.busy {
        }
        gate.release.signal()
        try await firstRun.value
        XCTAssertEqual(try Data(contentsOf: destBusy), payload)
    }
}
