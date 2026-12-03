import Foundation
import Testing
@testable import AetherTransferCore

@Suite("Transmit v0.7.0 WebURLMapper, SyncPresets & AutomationURLRouter")
struct TransmitV7AutomationTests {

    // MARK: - WebURLMapper

    @Test("WebURLMapper maps siteURL, strips initialPath, and handles trailing slashes")
    func webURLMapperBasicAndTrailingSlashes() {
        let profileNoSlash = ServerProfile(
            name: "Web",
            host: "sftp.example.com",
            protocolKind: .sftp,
            initialPath: "/var/www/html",
            siteURL: "https://cdn.example.com"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/html/assets/app.js", profile: profileNoSlash)?.absoluteString
                == "https://cdn.example.com/assets/app.js"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/html/assets/", profile: profileNoSlash)?.absoluteString
                == "https://cdn.example.com/assets/"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/html", profile: profileNoSlash)?.absoluteString
                == "https://cdn.example.com/"
        )

        let profileSubpathTrailingSlash = ServerProfile(
            name: "Blog",
            host: "sftp.example.com",
            protocolKind: .sftp,
            initialPath: "/var/www/blog/",
            siteURL: "https://example.com/blog/"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/blog/2026/post.html", profile: profileSubpathTrailingSlash)?.absoluteString
                == "https://example.com/blog/2026/post.html"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/blog/", profile: profileSubpathTrailingSlash)?.absoluteString
                == "https://example.com/blog/"
        )

        let profileSubpathNoTrailingSlash = ServerProfile(
            name: "Docs",
            host: "sftp.example.com",
            protocolKind: .sftp,
            initialPath: "/srv/docs",
            siteURL: "https://example.com/docs"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/srv/docs", profile: profileSubpathNoTrailingSlash)?.absoluteString
                == "https://example.com/docs"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/srv/docs/", profile: profileSubpathNoTrailingSlash)?.absoluteString
                == "https://example.com/docs/"
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/srv/docs/guide.md", profile: profileSubpathNoTrailingSlash)?.absoluteString
                == "https://example.com/docs/guide.md"
        )
    }

    @Test("WebURLMapper respects initialPath boundaries, normalizes segments, and encodes spaces/Unicode")
    func webURLMapperNormalizationAndEncoding() {
        let profile = ServerProfile(
            name: "Unicode CDN",
            host: "sftp.example.com",
            protocolKind: .sftp,
            initialPath: "/var/www",
            siteURL: "http://example.com:8080/static"
        )

        // Boundary check: /var/www2 is NOT beneath /var/www
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www2/index.html", profile: profile)?.absoluteString
                == "http://example.com:8080/static/var/www2/index.html"
        )

        // Normalize dot segments and redundant slashes
        #expect(
            WebURLMapper.webURL(forRemotePath: "/var/www/a/../b//./hello world.txt", profile: profile)?.absoluteString
                == "http://example.com:8080/static/b/hello%20world.txt"
        )

        // Unicode, spaces, #, ?, % in path components
        let mapped = WebURLMapper.webURL(
            forRemotePath: "/var/www/中文 目录/report 100% #1?.pdf",
            profile: profile
        )
        #expect(mapped != nil)
        #expect(mapped?.scheme == "http")
        #expect(mapped?.host == "example.com")
        #expect(mapped?.port == 8080)
        #expect(mapped?.absoluteString == "http://example.com:8080/static/%E4%B8%AD%E6%96%87%20%E7%9B%AE%E5%BD%95/report%20100%25%20%231%3F.pdf")
    }

    @Test("WebURLMapper strictly rejects unsafe schemes, empty hosts, and URL userinfo")
    func webURLMapperSecurityRejections() {
        let unsafeSiteURLs = [
            "javascript:alert(1)",
            "JAVASCRIPT:alert(document.cookie)",
            "file:///etc/passwd",
            "data:text/html,<script>alert(1)</script>",
            "ftp://example.com/files",
            "https://",
            "https:///only-path",
            "https://user@example.com/web",
            "https://user:secret@example.com/web",
            "https://:secret@example.com/web",
            "https://@example.com/web",
            "not a valid url"
        ]

        for badURL in unsafeSiteURLs {
            let profile = ServerProfile(
                name: "Unsafe",
                host: "dav.example.com",
                protocolKind: .webdavs,
                initialPath: "/",
                siteURL: badURL
            )
            #expect(WebURLMapper.webURL(forRemotePath: "/index.html", profile: profile) == nil, "Expected nil for siteURL: \(badURL)")
        }

        // Control characters in remotePath are rejected
        let validProfile = ServerProfile(name: "Valid", host: "example.com", protocolKind: .sftp, siteURL: "https://example.com")
        #expect(WebURLMapper.webURL(forRemotePath: "/bad\npath", profile: validProfile) == nil)
        #expect(WebURLMapper.webURL(forRemotePath: "/bad\0path", profile: validProfile) == nil)
    }

    @Test("WebURLMapper constructs safe WebDAV/WebDAVS fallback URLs when siteURL is empty")
    func webURLMapperWebDAVFallback() {
        let davDefaultPort = ServerProfile(
            name: "DAV",
            host: "dav.example.com",
            port: 80,
            username: "alice",
            protocolKind: .webdav,
            initialPath: "/dav",
            siteURL: ""
        )
        let davURL = WebURLMapper.webURL(forRemotePath: "/dav/my docs/note.txt", profile: davDefaultPort)
        #expect(davURL?.absoluteString == "http://dav.example.com/dav/my%20docs/note.txt")
        #expect(davURL?.user == nil)
        #expect(davURL?.password == nil)

        let davCustomPort = ServerProfile(
            name: "DAV Custom",
            host: "dav.example.com",
            port: 8080,
            username: "alice",
            protocolKind: .webdav,
            initialPath: "/dav",
            siteURL: ""
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/dav/folder/", profile: davCustomPort)?.absoluteString
                == "http://dav.example.com:8080/dav/folder/"
        )

        let davsDefaultPort = ServerProfile(
            name: "DAVS",
            host: "secure.example.com",
            port: 443,
            username: "bob",
            protocolKind: .webdavs,
            initialPath: "/",
            siteURL: ""
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/报告/summary.pdf", profile: davsDefaultPort)?.absoluteString
                == "https://secure.example.com/%E6%8A%A5%E5%91%8A/summary.pdf"
        )

        let davsCustomPort = ServerProfile(
            name: "DAVS Custom",
            host: "secure.example.com",
            port: 8443,
            username: "bob",
            protocolKind: .webdavs,
            initialPath: "/",
            siteURL: ""
        )
        #expect(
            WebURLMapper.webURL(forRemotePath: "/files/a.txt", profile: davsCustomPort)?.absoluteString
                == "https://secure.example.com:8443/files/a.txt"
        )

        // Non-WebDAV protocols without siteURL return nil
        let sftpNoSite = ServerProfile(name: "SFTP", host: "sftp.example.com", protocolKind: .sftp, siteURL: "")
        #expect(WebURLMapper.webURL(forRemotePath: "/var/www/index.html", profile: sftpNoSite) == nil)

        // Embedded userinfo in host is rejected
        let spoofingDav = ServerProfile(name: "Spoof", host: "user:pass@dav.example.com", protocolKind: .webdavs, siteURL: "")
        #expect(WebURLMapper.webURL(forRemotePath: "/a.txt", profile: spoofingDav) == nil)
    }

    // MARK: - SyncPreset & SyncPresetStore

    @Test("SyncPreset encodes cleanly as JSON without secrets and persists in SyncPresetStore")
    @MainActor
    func syncPresetStorePersistence() throws {
        let suiteName = "com.aethernative.AetherTransfer.tests.v7.presets.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let serverID = UUID()
        let presetID = UUID()
        let initialPreset = SyncPreset(
            id: presetID,
            name: "Deploy Production",
            favoriteServerID: serverID,
            localPath: "/Users/dev/site/dist",
            remotePath: "/var/www/html",
            direction: .localToRemote,
            compareMode: .sizeAndDate,
            options: SyncOptions(
                timeOffsetSeconds: 3600,
                modifiedWithinSeconds: 86_400,
                followSymlinks: true,
                simulateOnly: true
            )
        )
        #expect(initialPreset.deleteOrphans == false)

        let store = SyncPresetStore(userDefaults: defaults)
        #expect(store.presets.isEmpty)

        store.add(initialPreset)
        #expect(store.presets == [initialPreset])
        #expect(store.preset(id: presetID) == initialPreset)

        // Reload in a separate SyncPresetStore instance backed by the same UserDefaults
        let reloadedStore = SyncPresetStore(userDefaults: defaults)
        #expect(reloadedStore.presets == [initialPreset])

        var updated = initialPreset
        updated.name = "Mirror Staging"
        updated.direction = .bidirectional
        updated.compareMode = .sizeOnly
        updated.deleteOrphans = true
        updated.options.simulateOnly = false
        reloadedStore.update(updated)

        let reloadedAfterUpdate = SyncPresetStore(userDefaults: defaults)
        #expect(reloadedAfterUpdate.presets == [updated])

        // Verify raw JSON contains expected fields and zero secret keys
        let rawData = try #require(defaults.data(forKey: SyncPresetStore.defaultStorageKey))
        let jsonString = String(decoding: rawData, as: UTF8.self)
        #expect(jsonString.contains("Mirror Staging"))
        #expect(!jsonString.contains("password"))
        #expect(!jsonString.contains("passphrase"))

        reloadedAfterUpdate.delete(id: presetID)
        #expect(reloadedAfterUpdate.presets.isEmpty)
        let reloadedAfterDelete = SyncPresetStore(userDefaults: defaults)
        #expect(reloadedAfterDelete.presets.isEmpty)
    }

    // MARK: - AutomationURLRouter

    @Test("AutomationURLRouter parses all automation routes and builds round-trip URLs")
    func automationURLRouterParsingAndBuilding() throws {
        let presetID = UUID()
        let serverID = UUID()
        let preset = SyncPreset(
            id: presetID,
            name: "Nightly",
            favoriteServerID: serverID,
            localPath: "/tmp/local",
            remotePath: "/srv/remote"
        )
        let profile = ServerProfile(id: serverID, name: "Prod Server", host: "prod.example.com")

        let presetURL = AutomationURLRouter.automationURL(forPreset: preset)
        #expect(try AutomationURLRouter.parse(presetURL) == .syncPreset(presetID))

        let serverURL = AutomationURLRouter.automationURL(forServer: profile)
        #expect(try AutomationURLRouter.parse(serverURL) == .connectFavorite(serverID.uuidString))

        let syncAdHocURL = try #require(URL(
            string: "aethertransfer://sync?favorite=Prod%20Server&local=/tmp/site&remote=/var/www/site&direction=bidirectional&simulate=true"
        ))
        #expect(
            try AutomationURLRouter.parse(syncAdHocURL) == .sync(
                favoriteQuery: "Prod Server",
                localPath: "/tmp/site",
                remotePath: "/var/www/site",
                direction: .bidirectional,
                simulateOnly: true
            )
        )

        let browseURL = try #require(URL(string: "aethertransfer://browse?favorite=Prod&remote=/var/www/logs"))
        #expect(try AutomationURLRouter.parse(browseURL) == .browse(favoriteQuery: "Prod", remotePath: "/var/www/logs"))

        let browseDefaultRemoteURL = try #require(URL(string: "aethertransfer://browse?favorite=Prod"))
        #expect(try AutomationURLRouter.parse(browseDefaultRemoteURL) == .browse(favoriteQuery: "Prod", remotePath: "/"))

        let searchWithFavURL = try #require(URL(string: "aethertransfer://search?favorite=Prod&query=*.swift"))
        #expect(try AutomationURLRouter.parse(searchWithFavURL) == .search(favoriteQuery: "Prod", query: "*.swift"))

        let searchGlobalURL = try #require(URL(string: "aethertransfer:///search?q=config.json"))
        #expect(try AutomationURLRouter.parse(searchGlobalURL) == .search(favoriteQuery: nil, query: "config.json"))

        let downloadURL = try #require(URL(string: "aethertransfer://download?favorite=Prod&remote=/backups/db.sql&local=/tmp/db.sql"))
        #expect(try AutomationURLRouter.parse(downloadURL) == .download(favoriteQuery: "Prod", remotePath: "/backups/db.sql", localPath: "/tmp/db.sql"))

        let connectNamedURL = try #require(URL(string: "aethertransfer://connect?favorite=Staging"))
        #expect(try AutomationURLRouter.parse(connectNamedURL) == .connectFavorite("Staging"))
    }

    @Test("AutomationURLRouter returns nil for legacy routes handled by AetherURLCommand")
    func automationURLRouterLeavesLegacyRoutesNil() throws {
        let uploadURL = try #require(URL(string: "aethertransfer://upload?profileId=\(UUID().uuidString)&remotePath=/uploads"))
        #expect(try AutomationURLRouter.parse(uploadURL) == nil)

        let sftpURL = try #require(URL(string: "sftp://sftp.example.com:2222/srv/data"))
        #expect(try AutomationURLRouter.parse(sftpURL) == nil)

        let fileURL = URL(fileURLWithPath: "/tmp/example.txt")
        #expect(try AutomationURLRouter.parse(fileURL) == nil)
    }

    @Test("AutomationURLRouter rejects URLs with userinfo credentials or forbidden secret query keys")
    func automationURLRouterRejectsCredentialsAndSecretQueries() throws {
        let credentialURLs = [
            "aethertransfer://alice:hunter2@sync?preset=\(UUID().uuidString)",
            "aethertransfer://alice@connect?favorite=Prod",
            "sftp://alice:SuperSecret!@sftp.example.com/srv/data"
        ]

        for raw in credentialURLs {
            let url = try #require(URL(string: raw))
            #expect(throws: AutomationURLRouterError.urlContainsCredentials) {
                try AutomationURLRouter.parse(url)
            }
        }

        let forbiddenKeys = [
            "password",
            "passphrase",
            "secret",
            "token",
            "key",
            "aws_secret_access_key",
            "Token"
        ]

        for forbiddenKey in forbiddenKeys {
            let url = try #require(URL(string: "aethertransfer://connect?favorite=Prod&\(forbiddenKey)=topsecret"))
            do {
                _ = try AutomationURLRouter.parse(url)
                Issue.record("Expected forbiddenQueryKey error for key \(forbiddenKey)")
            } catch let error as AutomationURLRouterError {
                #expect(error == .forbiddenQueryKey(forbiddenKey))
                #expect(error.errorDescription?.isEmpty == false)
            }
        }

        let invalidPresetURL = try #require(URL(string: "aethertransfer://sync?preset=not-a-uuid"))
        #expect(throws: AutomationURLRouterError.invalidPresetID("not-a-uuid")) {
            try AutomationURLRouter.parse(invalidPresetURL)
        }

        let missingQueryURL = try #require(URL(string: "aethertransfer://search?favorite=Prod"))
        #expect(throws: AutomationURLRouterError.missingParameter("query")) {
            try AutomationURLRouter.parse(missingQueryURL)
        }
    }

    @Test("AutomationURLRouter.redactedURLString strips userinfo and redacts sensitive query keys")
    func automationURLRouterRedactedURLString() throws {
        let leakyURL = try #require(URL(
            string: "https://alice:SuperSecretPass@example.com/callback?favorite=Prod&token=tok_123&aws_secret_access_key=aws_456&password=pw_789&remote=/srv"
        ))
        let redacted = AutomationURLRouter.redactedURLString(leakyURL)

        #expect(!redacted.contains("alice"))
        #expect(!redacted.contains("SuperSecretPass"))
        #expect(!redacted.contains("tok_123"))
        #expect(!redacted.contains("aws_456"))
        #expect(!redacted.contains("pw_789"))
        #expect(redacted.contains("token=[REDACTED]"))
        #expect(redacted.contains("aws_secret_access_key=[REDACTED]"))
        #expect(redacted.contains("password=[REDACTED]"))
        #expect(redacted.contains("favorite=Prod"))
        #expect(redacted.contains("remote=/srv"))
    }

    @Test("AutomationURLRouter validates directions, booleans, and redacts cloud token keys")
    func automationURLRouterValidationAndCloudTokenRedaction() throws {
        let invalidDirectionURL = try #require(URL(string: "aethertransfer://sync?favorite=Prod&direction=sideways"))
        #expect(throws: AutomationURLRouterError.invalidDirection("sideways")) {
            try AutomationURLRouter.parse(invalidDirectionURL)
        }

        let invalidBoolURL = try #require(URL(string: "aethertransfer://sync?favorite=Prod&simulate=maybe"))
        #expect(throws: AutomationURLRouterError.invalidBooleanParameter(name: "simulate", value: "maybe")) {
            try AutomationURLRouter.parse(invalidBoolURL)
        }

        let cloudTokenURL = try #require(URL(string: "aethertransfer://download?favorite=Prod&remote=/a.txt&access_token=abc&sig=xyz&sas_token=123"))
        let redacted = AutomationURLRouter.redactedURLString(cloudTokenURL)
        #expect(!redacted.contains("abc"))
        #expect(!redacted.contains("xyz"))
        #expect(!redacted.contains("123"))
        #expect(redacted.contains("access_token=[REDACTED]"))
        #expect(redacted.contains("sig=[REDACTED]"))
        #expect(redacted.contains("sas_token=[REDACTED]"))
    }

    @Test("CustomPlacesStore saves and reloads pinned local and remote places with 0600 permissions")
    func customPlacesStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aether-places-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeFile = tempDir.appendingPathComponent("places.json")
        let store = CustomPlacesStore(file: storeFile)
        #expect(try store.load().isEmpty)

        let serverID = UUID()
        let places = [
            CustomPlaceItem(name: "Workspace", path: "/Users/dev/Workspace", isRemote: false, profileId: nil),
            CustomPlaceItem(name: "WebRoot", path: "/var/www/html", isRemote: true, profileId: serverID, systemImage: "network")
        ]
        try store.save(places)

        let loaded = try store.load()
        #expect(loaded == places)

        let attrs = try FileManager.default.attributesOfItem(atPath: storeFile.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(posix == 0o600)
    }
}
