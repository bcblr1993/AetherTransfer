import Foundation
import Testing
@testable import AetherTransferCore

@Suite("TransmitV4CoreTests")
struct TransmitV4CoreTests {

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func historyStoreDefaultPathAndMissingOrCorruptLoad() async throws {
        let defaultStore = ConnectionHistoryStore()
        #expect(defaultStore.fileURL.lastPathComponent == "history.json")
        #expect(defaultStore.fileURL.deletingLastPathComponent().lastPathComponent == "AetherTransfer")

        let tempDir = try makeTempDirectory(prefix: "history-missing")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConnectionHistoryStore(directory: tempDir)
        let emptyLoad = await store.load()
        #expect(emptyLoad.isEmpty)

        // Corrupt JSON returns [] cleanly
        try Data("{not valid json".utf8).write(to: store.fileURL)
        let corruptLoad = await store.load()
        #expect(corruptLoad.isEmpty)

        // Symlink history file is rejected cleanly
        let realTarget = tempDir.appendingPathComponent("real.json")
        try Data("[]".utf8).write(to: realTarget)
        try FileManager.default.removeItem(at: store.fileURL)
        try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: realTarget)
        let symlinkLoad = await store.load()
        #expect(symlinkLoad.isEmpty)
    }

    @Test func historyStoreRecordDeduplicatesPersistsAndExcludesSecrets() async throws {
        let tempDir = try makeTempDirectory(prefix: "history-dedup")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConnectionHistoryStore(directory: tempDir)
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let t3 = Date(timeIntervalSince1970: 1_700_000_200)
        let profileID = UUID()

        let first = ConnectionHistoryEntry(
            profileId: profileID,
            name: "Prod Server",
            host: "Files.Example.COM",
            port: 22,
            username: "deploy",
            protocolKind: .sftp,
            remotePath: "/var/www",
            connectedAt: t1,
            colorTag: "blue"
        )
        let otherUser = ConnectionHistoryEntry(
            name: "Readonly Server",
            host: "files.example.com",
            port: 22,
            username: "reader",
            protocolKind: .sftp,
            remotePath: "/srv",
            connectedAt: t2,
            colorTag: nil
        )
        let duplicateLowerHost = ConnectionHistoryEntry(
            profileId: profileID,
            name: "Prod Server Updated",
            host: "files.example.com",
            port: 22,
            username: "deploy",
            protocolKind: .sftp,
            remotePath: "/var/www/releases",
            connectedAt: t3,
            colorTag: "green"
        )

        try await store.record(first)
        try await store.record(otherUser)
        try await store.record(duplicateLowerHost)

        let loaded = await store.load()
        #expect(loaded.count == 2)
        // Newest first
        #expect(loaded[0].host == "files.example.com")
        #expect(loaded[0].username == "deploy")
        #expect(loaded[0].name == "Prod Server Updated")
        #expect(loaded[0].remotePath == "/var/www/releases")
        #expect(loaded[0].connectedAt == t3)
        #expect(loaded[0].colorTag == "green")

        #expect(loaded[1].username == "reader")
        #expect(loaded[1].connectedAt == t2)

        // Verify permissions (0o700 dir, 0o600 file)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // Verify zero secret fields in persisted JSON
        let rawText = String(decoding: try Data(contentsOf: store.fileURL), as: UTF8.self)
        for forbidden in ["password", "passphrase", "sessionToken", "privateKey", "secret", "trustedHostKey"] {
            #expect(!rawText.localizedCaseInsensitiveContains(forbidden))
        }

        // Remove single entry and clear
        try await store.remove(id: loaded[0].id)
        let afterRemove = await store.load()
        #expect(afterRemove.count == 1)
        #expect(afterRemove[0].username == "reader")

        try await store.clear()
        let afterClear = await store.load()
        #expect(afterClear.isEmpty)
    }

    @Test func historyStoreCapsAt100EntriesKeepingNewest() async throws {
        let tempDir = try makeTempDirectory(prefix: "history-cap")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConnectionHistoryStore(directory: tempDir)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 0..<105 {
            let entry = ConnectionHistoryEntry(
                name: "Server \(i)",
                host: "host-\(i).example.com",
                port: 22,
                username: "user",
                protocolKind: .sftp,
                remotePath: "/\(i)",
                connectedAt: baseDate.addingTimeInterval(TimeInterval(i))
            )
            try await store.record(entry)
        }

        let loaded = await store.load()
        #expect(loaded.count == 100)
        #expect(loaded.first?.host == "host-104.example.com")
        #expect(loaded.last?.host == "host-5.example.com")
    }

    @Test func relativeDateLabelFormatting() {
        let previousLang = L10n.currentPreference
        defer { L10n.currentPreference = previousLang }

        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15, minute: 30))!
        let sameDayEarlier = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 8, minute: 0))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let older = calendar.date(byAdding: .day, value: -5, to: now)!

        L10n.currentPreference = .en
        #expect(ConnectionHistoryStore.relativeDateLabel(for: sameDayEarlier, now: now) == "Today")
        #expect(ConnectionHistoryStore.relativeDateLabel(for: yesterday, now: now) == "Yesterday")
        let olderEn = ConnectionHistoryStore.relativeDateLabel(for: older, now: now)
        #expect(!olderEn.isEmpty)
        #expect(olderEn != "Today" && olderEn != "Yesterday")

        L10n.currentPreference = .zhHans
        #expect(ConnectionHistoryStore.relativeDateLabel(for: sameDayEarlier, now: now) == "今天")
        #expect(ConnectionHistoryStore.relativeDateLabel(for: yesterday, now: now) == "昨天")
        let olderZh = ConnectionHistoryStore.relativeDateLabel(for: older, now: now)
        #expect(!olderZh.isEmpty)
        #expect(olderZh != "今天" && olderZh != "昨天")
    }

    @Test func discoveredLocalServerAndBonjourLifecycleSafety() {
        let server = DiscoveredLocalServer(
            name: "Mac Studio",
            host: "192.168.1.25",
            port: 22,
            protocolKind: .sftp,
            serviceType: "_sftp-ssh._tcp"
        )
        #expect(server.id == "_sftp-ssh._tcp::Mac Studio")

        let discovery = BonjourServerDiscovery()
        discovery.stop()
        discovery.start { _ in }
        discovery.start { _ in }
        discovery.stop()
        discovery.stop()
    }

    @Test func cleanupOrphanedZeroByteStagingFiles() async throws {
        let tempRoot = try makeTempDirectory(prefix: "staging-cleanup")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let checkpointDir = tempRoot.appendingPathComponent("checkpoints", isDirectory: true)
        let downloadDir = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: checkpointDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)

        let store = ResumeTransferStore(directory: checkpointDir)
        let endpoint = ResumeEndpoint(host: "example.com", port: 22, username: "alice", protocolKind: .sftp)

        // Active record whose 0-byte staging file MUST be preserved
        let activeID = UUID()
        let activeRecord = ResumeTransferRecord(
            id: activeID,
            direction: .download,
            endpoint: endpoint,
            localPath: downloadDir.appendingPathComponent("active.bin").path,
            remotePath: "/active.bin",
            overwrite: false,
            created: Date(),
            expectedSize: 1024,
            retainedBytes: 0
        )
        try await store.save(activeRecord)
        let activeZeroPart = downloadDir.appendingPathComponent(".aethertransfer-resume-\(activeID.uuidString).part")
        try Data().write(to: activeZeroPart)

        // Orphaned 0-byte staging files MUST be removed
        let orphan1 = downloadDir.appendingPathComponent(".aethertransfer-resume-\(UUID().uuidString).part")
        let orphan2 = downloadDir.appendingPathComponent(".aethertransfer-resume-\(UUID().uuidString).part")
        try Data().write(to: orphan1)
        try Data().write(to: orphan2)

        // Orphaned non-zero staging file MUST be preserved
        let nonZeroOrphan = downloadDir.appendingPathComponent(".aethertransfer-resume-\(UUID().uuidString).part")
        try Data("partial".utf8).write(to: nonZeroOrphan)

        // Unrelated dotfiles MUST be preserved
        let dsStore = downloadDir.appendingPathComponent(".DS_Store")
        let otherDotPart = downloadDir.appendingPathComponent(".other-resume.part")
        let nonUUIDPart = downloadDir.appendingPathComponent(".aethertransfer-resume-not-a-uuid.part")
        try Data().write(to: dsStore)
        try Data().write(to: otherDotPart)
        try Data().write(to: nonUUIDPart)

        // Symlink named like an orphaned 0-byte part file MUST NOT be deleted
        let zeroTarget = downloadDir.appendingPathComponent("regular-zero.txt")
        try Data().write(to: zeroTarget)
        let symlinkPart = downloadDir.appendingPathComponent(".aethertransfer-resume-\(UUID().uuidString).part")
        try FileManager.default.createSymbolicLink(at: symlinkPart, withDestinationURL: zeroTarget)

        let deletedCount = await store.cleanupOrphanedZeroByteStagingFiles(in: downloadDir)
        #expect(deletedCount == 2)

        let fm = FileManager.default
        #expect(!fm.fileExists(atPath: orphan1.path))
        #expect(!fm.fileExists(atPath: orphan2.path))
        #expect(fm.fileExists(atPath: activeZeroPart.path))
        #expect(fm.fileExists(atPath: nonZeroOrphan.path))
        #expect(fm.fileExists(atPath: dsStore.path))
        #expect(fm.fileExists(atPath: otherDotPart.path))
        #expect(fm.fileExists(atPath: nonUUIDPart.path))
        #expect(fm.fileExists(atPath: zeroTarget.path))
        #expect((try? fm.destinationOfSymbolicLink(atPath: symlinkPart.path)) == zeroTarget.path)

        // Non-existent directory returns 0 without error
        let absentDir = tempRoot.appendingPathComponent("does-not-exist", isDirectory: true)
        let absentCount = await store.cleanupOrphanedZeroByteStagingFiles(in: absentDir)
        #expect(absentCount == 0)
    }

    @Test func failedDownloadCleansZeroByteStagingAndCheckpoint() async throws {
        let tempRoot = try makeTempDirectory(prefix: "failed-download-cleanup")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = ResumeTransferStore(directory: tempRoot.appendingPathComponent("store", isDirectory: true))
        let destination = tempRoot.appendingPathComponent("payload.bin")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FailingWebDAVURLProtocol.self]
        let session = URLSession(configuration: config)

        let profile = ServerProfile(
            name: "WebDAV Mock",
            host: "mock.webdav.local",
            port: 80,
            username: "tester",
            protocolKind: .webdav,
            initialPath: "/"
        )
        let client = RemoteClient(profile: profile, credentials: Credentials(password: "pw"), httpSession: session)
        let transfer = try ResumableTransfer(
            direction: .download,
            local: destination,
            remote: "/payload.bin",
            profile: profile,
            overwrite: false,
            store: store
        )

        // Pre-create a 0-byte staging file as if an initial stream opened it before failing
        try Data().write(to: transfer.stagingLocalURL)

        var threw = false
        do {
            try await transfer.run(client: client)
        } catch {
            threw = true
        }
        #expect(threw)
        #expect(!FileManager.default.fileExists(atPath: transfer.stagingLocalURL.path))
        let remainingRecords = try await store.records()
        #expect(remainingRecords.isEmpty)
    }
}

private final class FailingWebDAVURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if request.httpMethod == "PROPFIND" {
            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <D:multistatus xmlns:D="DAV:">
              <D:response>
                <D:href>/</D:href>
                <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
              </D:response>
              <D:response>
                <D:href>/payload.bin</D:href>
                <D:propstat><D:prop><D:getcontentlength>4096</D:getcontentlength></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
              </D:response>
            </D:multistatus>
            """
            let response = HTTPURLResponse(url: url, statusCode: 207, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/xml"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(xml.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        // Fail GET download with 500
        let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
