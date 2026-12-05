import Foundation
import XCTest
@testable import AetherTransferCore

final class DirectoryCacheAndDiagnosticsTests: XCTestCase {
    private var previousLanguage: AppLanguage = .system

    override func setUp() {
        super.setUp()
        previousLanguage = L10n.currentPreference
        L10n.currentPreference = .en
    }

    override func tearDown() {
        L10n.currentPreference = previousLanguage
        super.tearDown()
    }

    // MARK: - DirectoryListingCache

    func testDirectoryCacheHitMissAndPathNormalization() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let cache = DirectoryListingCache(maxEntries: 8, ttl: 60, nowProvider: { now })
        let profileID = UUID()
        let sample = [
            FileEntry(name: "index.html", path: "/var/www/index.html", isDirectory: false, size: 512)
        ]

        XCTAssertNil(cache.entries(for: profileID, path: "/var/www"))

        cache.store(sample, for: profileID, path: "/var/www/")
        XCTAssertEqual(cache.entries(for: profileID, path: "/var/www"), sample)
        XCTAssertEqual(cache.entries(for: profileID, path: "/var/./www"), sample)
        XCTAssertEqual(cache.entries(for: profileID, path: "/var/tmp/../www/"), sample)
    }

    func testDirectoryCacheTTLExpirationAndRefresh() {
        final class Clock: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let clock = Clock(Date(timeIntervalSince1970: 1_760_000_000))
        let cache = DirectoryListingCache(maxEntries: 8, ttl: 60, nowProvider: { clock.now })
        let profileID = UUID()
        let items = [FileEntry(name: "notes.txt", path: "/docs/notes.txt", isDirectory: false, size: 42)]

        cache.store(items, for: profileID, path: "/docs")
        clock.now = clock.now.addingTimeInterval(59)
        XCTAssertEqual(cache.entries(for: profileID, path: "/docs"), items)

        clock.now = clock.now.addingTimeInterval(1) // +60s from store
        XCTAssertNil(cache.entries(for: profileID, path: "/docs"))

        // Re-storing refreshes TTL
        cache.store(items, for: profileID, path: "/docs")
        clock.now = clock.now.addingTimeInterval(30)
        XCTAssertEqual(cache.entries(for: profileID, path: "/docs"), items)
    }

    func testDirectoryCacheLRUEvictionAtMaxEntries() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let cache = DirectoryListingCache(maxEntries: 3, ttl: 60, nowProvider: { now })
        let profileID = UUID()

        let a = [FileEntry(name: "a", path: "/a/a", isDirectory: false)]
        let b = [FileEntry(name: "b", path: "/b/b", isDirectory: false)]
        let c = [FileEntry(name: "c", path: "/c/c", isDirectory: false)]
        let d = [FileEntry(name: "d", path: "/d/d", isDirectory: false)]

        cache.store(a, for: profileID, path: "/a")
        cache.store(b, for: profileID, path: "/b")
        cache.store(c, for: profileID, path: "/c")

        // Touch /a so /b becomes the least recently used entry
        XCTAssertEqual(cache.entries(for: profileID, path: "/a"), a)

        // Inserting /d should evict /b
        cache.store(d, for: profileID, path: "/d")
        XCTAssertNil(cache.entries(for: profileID, path: "/b"))
        XCTAssertEqual(cache.entries(for: profileID, path: "/a"), a)
        XCTAssertEqual(cache.entries(for: profileID, path: "/c"), c)
        XCTAssertEqual(cache.entries(for: profileID, path: "/d"), d)

        // Updating an existing entry promotes it without evicting others
        let cUpdated = [FileEntry(name: "c2", path: "/c/c2", isDirectory: false)]
        cache.store(cUpdated, for: profileID, path: "/c")
        XCTAssertEqual(cache.entries(for: profileID, path: "/a"), a)
        XCTAssertEqual(cache.entries(for: profileID, path: "/c"), cUpdated)
        XCTAssertEqual(cache.entries(for: profileID, path: "/d"), d)
    }

    func testDirectoryCacheInvalidationSubtreeAndMultiProfileIsolation() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let cache = DirectoryListingCache(maxEntries: 32, ttl: 60, nowProvider: { now })
        let profileA = UUID()
        let profileB = UUID()

        let entryA1 = [FileEntry(name: "a1", path: "/var/a1", isDirectory: false)]
        let entryA2 = [FileEntry(name: "a2", path: "/var/www/a2", isDirectory: false)]
        let entryA3 = [FileEntry(name: "a3", path: "/var/www/html/a3", isDirectory: false)]
        let entryASibling = [FileEntry(name: "s", path: "/var2/s", isDirectory: false)]
        let entryAEtc = [FileEntry(name: "e", path: "/etc/e", isDirectory: false)]
        let entryB = [FileEntry(name: "b", path: "/var/www/b", isDirectory: false)]

        cache.store(entryA1, for: profileA, path: "/var")
        cache.store(entryA2, for: profileA, path: "/var/www")
        cache.store(entryA3, for: profileA, path: "/var/www/html")
        cache.store(entryASibling, for: profileA, path: "/var2")
        cache.store(entryAEtc, for: profileA, path: "/etc")
        cache.store(entryB, for: profileB, path: "/var/www")

        // Single-path invalidation isolates by profile
        cache.invalidate(profileID: profileA, path: "/var")
        XCTAssertNil(cache.entries(for: profileA, path: "/var"))
        XCTAssertEqual(cache.entries(for: profileA, path: "/var/www"), entryA2)
        XCTAssertEqual(cache.entries(for: profileB, path: "/var/www"), entryB)

        // Subtree invalidation removes /var/www and /var/www/html, not /var2 or /etc or profileB
        cache.store(entryA1, for: profileA, path: "/var")
        cache.invalidateSubtree(profileID: profileA, prefix: "/var")
        XCTAssertNil(cache.entries(for: profileA, path: "/var"))
        XCTAssertNil(cache.entries(for: profileA, path: "/var/www"))
        XCTAssertNil(cache.entries(for: profileA, path: "/var/www/html"))
        XCTAssertEqual(cache.entries(for: profileA, path: "/var2"), entryASibling)
        XCTAssertEqual(cache.entries(for: profileA, path: "/etc"), entryAEtc)
        XCTAssertEqual(cache.entries(for: profileB, path: "/var/www"), entryB)

        // invalidateAll clears only profileA
        cache.invalidateAll(for: profileA)
        XCTAssertNil(cache.entries(for: profileA, path: "/var2"))
        XCTAssertNil(cache.entries(for: profileA, path: "/etc"))
        XCTAssertEqual(cache.entries(for: profileB, path: "/var/www"), entryB)

        // Root subtree invalidation clears all entries for target profile only
        cache.store(entryA1, for: profileA, path: "/a")
        cache.store(entryA2, for: profileA, path: "/b/c")
        cache.invalidateSubtree(profileID: profileA, prefix: "/")
        XCTAssertNil(cache.entries(for: profileA, path: "/a"))
        XCTAssertNil(cache.entries(for: profileA, path: "/b/c"))
        XCTAssertEqual(cache.entries(for: profileB, path: "/var/www"), entryB)

        cache.clear()
        XCTAssertEqual(cache.count, 0)
    }

    func testDirectoryCacheConcurrentAccessIsThreadSafe() {
        let cache = DirectoryListingCache(maxEntries: 16, ttl: 60)
        let profiles = [UUID(), UUID(), UUID()]

        DispatchQueue.concurrentPerform(iterations: 200) { idx in
            let profile = profiles[idx % profiles.count]
            let path = "/dir/\(idx % 20)"
            let entries = [FileEntry(name: "f\(idx)", path: "\(path)/f\(idx)", isDirectory: false)]
            cache.store(entries, for: profile, path: path)
            _ = cache.entries(for: profile, path: path)
            if idx % 15 == 0 {
                cache.invalidateSubtree(profileID: profile, prefix: "/dir")
            }
        }
        XCTAssertLessThanOrEqual(cache.count, 16)
    }

    // MARK: - InlineRenameHelper

    func testInlineRenameEditableStemRange() {
        func selected(_ filename: String, isDirectory: Bool) -> String {
            let range = InlineRenameHelper.editableStemRange(for: filename, isDirectory: isDirectory)
            return (filename as NSString).substring(with: range)
        }

        XCTAssertEqual(selected("photo.png", isDirectory: false), "photo")
        XCTAssertEqual(selected("archive.tar.gz", isDirectory: false), "archive.tar")
        XCTAssertEqual(selected(".env.local", isDirectory: false), ".env")
        XCTAssertEqual(selected(".gitignore", isDirectory: false), ".gitignore")
        XCTAssertEqual(selected("Makefile", isDirectory: false), "Makefile")
        XCTAssertEqual(selected("trailing.", isDirectory: false), "trailing.")
        XCTAssertEqual(selected("v1.0.0", isDirectory: true), "v1.0.0")
        XCTAssertEqual(selected(".git", isDirectory: true), ".git")
        XCTAssertEqual(selected("照片.png", isDirectory: false), "照片")
        XCTAssertEqual(selected("🚀launch.zip", isDirectory: false), "🚀launch")
        XCTAssertEqual(selected("", isDirectory: false), "")
    }

    func testInlineRenameValidation() {
        XCTAssertEqual(InlineRenameHelper.validateRenamedName("  new-name.txt \n", original: "old.txt"), "new-name.txt")
        XCTAssertEqual(InlineRenameHelper.validateRenamedName(".env.prod", original: ".env.local"), ".env.prod")
        XCTAssertNil(InlineRenameHelper.validateRenamedName("photo.png", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("  photo.png  ", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("   \t ", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName(".", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("..", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("bad/name.png", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("bad\0name.png", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("bad\nname.png", original: "photo.png"))
        XCTAssertNil(InlineRenameHelper.validateRenamedName("bad\rname.png", original: "photo.png"))
    }

    // MARK: - TypeAheadMatcher

    func testTypeAheadBufferTimeoutPrefixPreferenceDiacriticsAndWrapAround() {
        final class Clock: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let clock = Clock(Date(timeIntervalSince1970: 1_760_000_000))
        let matcher = TypeAheadMatcher(timeout: 1.0, nowProvider: { clock.now })

        let names = [
            "alpha.txt",       // 0
            "my_cat.txt",      // 1 (substring "cat")
            "Café.txt",        // 2 (diacritic prefix "cafe")
            "catalog.pdf",     // 3 (prefix "cat")
            "naïve.md",        // 4 (diacritic prefix "naive")
            "avocado.png"      // 5 (prefix "a")
        ]

        // Prefix preferred over substring ("my_cat.txt" at 1 vs "catalog.pdf" at 3)
        XCTAssertEqual(matcher.matchIndex(forInput: "c", in: names, currentSelectionIndex: 0), 2)
        clock.now = clock.now.addingTimeInterval(0.3)
        XCTAssertEqual(matcher.matchIndex(forInput: "a", in: names, currentSelectionIndex: 0), 2)
        clock.now = clock.now.addingTimeInterval(0.3)
        XCTAssertEqual(matcher.matchIndex(forInput: "t", in: names, currentSelectionIndex: 0), 3)
        XCTAssertEqual(matcher.currentBuffer, "cat")

        // Timeout >= 1.0s resets buffer
        clock.now = clock.now.addingTimeInterval(1.0)
        XCTAssertEqual(matcher.matchIndex(forInput: "n", in: names, currentSelectionIndex: nil), 4)
        clock.now = clock.now.addingTimeInterval(0.2)
        XCTAssertEqual(matcher.matchIndex(forInput: "a", in: names, currentSelectionIndex: nil), 4)
        clock.now = clock.now.addingTimeInterval(0.2)
        XCTAssertEqual(matcher.matchIndex(forInput: "i", in: names, currentSelectionIndex: nil), 4)
        XCTAssertEqual(matcher.currentBuffer, "nai")

        // Case and diacritic insensitive
        matcher.reset()
        XCTAssertEqual(matcher.matchIndex(forInput: "CAFE", in: names, currentSelectionIndex: nil), 2)

        // Wraps around after currentSelectionIndex
        matcher.reset()
        XCTAssertEqual(matcher.matchIndex(forInput: "a", in: names, currentSelectionIndex: 2), 5)
        matcher.reset()
        XCTAssertEqual(matcher.matchIndex(forInput: "a", in: names, currentSelectionIndex: 5), 0)

        // Substring fallback wraps around after currentSelectionIndex when no prefix matches
        matcher.reset()
        let entries = names.map { FileEntry(name: $0, path: "/\($0)", isDirectory: false) }
        XCTAssertEqual(matcher.matchIndex(forInput: "pdf", in: entries, currentSelectionIndex: 4), 3)

        // Prefix preference holds even when a substring match appears earlier in wrap-around order
        matcher.reset()
        let wrapNames = ["foo_first.txt", "bar_foo.txt", "baz.txt"]
        XCTAssertEqual(matcher.matchIndex(forInput: "foo", in: wrapNames, currentSelectionIndex: 0), 0)

        // Out-of-bounds selection index and empty lists are handled safely
        matcher.reset()
        XCTAssertEqual(matcher.matchIndex(forInput: "baz", in: wrapNames, currentSelectionIndex: 99), 2)
        XCTAssertNil(matcher.matchIndex(forInput: "a", in: [String](), currentSelectionIndex: 0))
    }

    // MARK: - TransferErrorDiagnostics

    func testTransferErrorDiagnosticsCategoriesBilingualAndRedaction() {
        let cases: [(String, TransferProtocol?, ErrorCategory)] = [
            ("CURLE_RECV_ERROR: Connection reset by peer", .sftp, .networkReset),
            ("Could not resolve host: missing.example.com", .ftp, .networkReset),
            ("Operation timed out after 15000 ms (CURLE_OPERATION_TIMEDOUT)", .sftp, .timeout),
            ("SSL connection timeout during handshake", .webdavs, .timeout),
            ("530 Login incorrect", .ftp, .authentication),
            ("Permission denied (publickey,password).", .sftp, .authentication),
            ("S3 PUT HTTP 403: SignatureDoesNotMatch", .s3, .authentication),
            ("Remote host identification has changed!", .sftp, .hostKeyChanged),
            ("CURLE_PEER_FAILED_VERIFICATION: SSH remote key did not match", .sftp, .hostKeyChanged),
            ("SSL certificate problem: self-signed certificate", .webdavs, .tlsCertificate),
            ("CURLE_PEER_FAILED_VERIFICATION: certificate has expired", .ftpsExplicit, .tlsCertificate),
            ("SSH_FX_PERMISSION_DENIED: Permission denied", .sftp, .permissionDenied),
            ("S3 PUT HTTP 403: AccessDenied", .s3, .permissionDenied),
            ("550 Permission denied", .ftp, .permissionDenied),
            ("Target already exists: archive.zip", .sftp, .conflict),
            ("WebDAV MKCOL HTTP 409 Conflict", .webdav, .conflict),
            ("SSH_FX_NO_SUCH_FILE: No such file or directory", .sftp, .notFound),
            ("S3 CopyObject HTTP 404 NoSuchKey", .s3, .notFound),
            ("550 Failed to open file: No such file", .ftp, .notFound),
            ("No space left on device (ENOSPC)", .sftp, .quotaOrDiskFull),
            ("552 Exceeded storage allocation", .ftp, .quotaOrDiskFull),
            ("Unexpected opaque failure code 9999", nil, .unknown)
        ]

        for (raw, proto, expectedCategory) in cases {
            L10n.currentPreference = .en
            let enDiag = TransferErrorDiagnostics.diagnose(raw, protocolKind: proto)
            XCTAssertEqual(enDiag.category, expectedCategory, "Failed EN category for: \(raw)")
            XCTAssertFalse(enDiag.summary.isEmpty)
            XCTAssertFalse(enDiag.suggestion.isEmpty)

            L10n.currentPreference = .zhHans
            let zhDiag = TransferErrorDiagnostics.diagnose(raw, protocolKind: proto)
            XCTAssertEqual(zhDiag.category, expectedCategory, "Failed ZH category for: \(raw)")
            XCTAssertFalse(zhDiag.summary.isEmpty)
            XCTAssertFalse(zhDiag.suggestion.isEmpty)
            XCTAssertNotEqual(enDiag.summary, zhDiag.summary, "Expected bilingual summary for \(expectedCategory)")
            XCTAssertNotEqual(enDiag.suggestion, zhDiag.suggestion, "Expected bilingual suggestion for \(expectedCategory)")
        }
    }

    func testTransferErrorDiagnosticsSanitizesSecretsInTechnicalDetail() {
        let raw = """
        Connection failed to sftp://deploy:SuperSecretPass99@files.example.com/srv/www
        Authorization: Bearer tok_live_abc123
        PASS myFtpSecret42
        X-Amz-Security-Token=aws_sess_xyz
        password="hunter2"
        """
        let diag = TransferErrorDiagnostics.diagnose(raw, protocolKind: .sftp)

        XCTAssertFalse(diag.technicalDetail.contains("SuperSecretPass99"))
        XCTAssertFalse(diag.technicalDetail.contains("tok_live_abc123"))
        XCTAssertFalse(diag.technicalDetail.contains("myFtpSecret42"))
        XCTAssertFalse(diag.technicalDetail.contains("aws_sess_xyz"))
        XCTAssertFalse(diag.technicalDetail.contains("hunter2"))
        XCTAssertFalse(diag.summary.contains("SuperSecretPass99"))
        XCTAssertFalse(diag.suggestion.contains("SuperSecretPass99"))
        XCTAssertEqual(diag.technicalDetail, TranscriptRedactor.sanitize(raw.trimmingCharacters(in: .whitespacesAndNewlines)))

        let hostKeyErr = TransferErrorDiagnostics.diagnose(TransferError.hostKeyRequired(key: "AAAAB3", changed: true), protocolKind: .sftp)
        XCTAssertEqual(hostKeyErr.category, .hostKeyChanged)

        let conflictErr = TransferErrorDiagnostics.diagnose(TransferError.conflict("report.pdf"), protocolKind: .sftp)
        XCTAssertEqual(conflictErr.category, .conflict)
    }
}
