import Foundation
import CryptoKit
import Testing
@testable import AetherTransferCore

private final class V6MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: Handler] = [:]

    static func makeSession(handler: @escaping Handler) -> URLSession {
        let suiteID = UUID().uuidString
        lock.withLock { handlers[suiteID] = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [V6MockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Mock-Suite-Id": suiteID]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let req = request
        let client = self.client
        guard let suiteID = req.value(forHTTPHeaderField: "X-Mock-Suite-Id"),
              let handler = Self.lock.withLock({ Self.handlers[suiteID] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let body = try Self.readBody(from: req)
                let (resp, data) = try handler(req, body)
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                if !data.isEmpty {
                    client?.urlProtocol(self, didLoad: data)
                }
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {}

    private static func readBody(from request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                result.append(buffer, count: count)
            } else if count == 0 {
                break
            } else {
                throw stream.streamError ?? URLError(.cannotOpenFile)
            }
        }
        return result
    }
}

private final class V6Recorder<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [T] = []
    func append(_ value: T) { lock.withLock { values.append(value) } }
    func snapshot() -> [T] { lock.withLock { values } }
}

private func makeV6TempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("aether-v6-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Transmit v0.6.0 Core Tests")
struct TransmitV6CoreTests {
    // MARK: - Cloud Header Rules & Sanitizer

    @Test("CloudHeaderSanitizer matches globs and merges rules with case-insensitive override")
    func globMatchingAndRuleMerging() {
        let rules: [CloudHeaderRule] = [
            CloudHeaderRule(pattern: "*", headerName: "Cache-Control", headerValue: "public, max-age=60"),
            CloudHeaderRule(pattern: "assets/*", headerName: "cache-control", headerValue: "public, max-age=3600"),
            CloudHeaderRule(pattern: "*.png", headerName: "Cache-Control", headerValue: "public, max-age=31536000, immutable"),
            CloudHeaderRule(pattern: "*.png", headerName: "x-amz-acl", headerValue: "public-read"),
            CloudHeaderRule(pattern: "*.jpg", headerName: "Content-Disposition", headerValue: "inline"),
            CloudHeaderRule(pattern: "*", headerName: "X-Disabled", headerValue: "nope", enabled: false)
        ]

        let pngResult = CloudHeaderSanitizer.resolveHeaders(rules: rules, for: "/assets/icons/Logo.PNG")
        #expect(pngResult.rejectedHeaderNames.isEmpty)
        #expect(pngResult.headers.count == 2)
        #expect(pngResult.headers["Cache-Control"] == "public, max-age=31536000, immutable")
        #expect(pngResult.headers["x-amz-acl"] == "public-read")
        #expect(pngResult.headers["cache-control"] == nil) // Replaced case-insensitively
        #expect(pngResult.headers["X-Disabled"] == nil)

        let assetDoc = CloudHeaderSanitizer.resolveHeaders(rules: rules, for: "assets/app.js")
        #expect(assetDoc.headers["cache-control"] == "public, max-age=3600")
        #expect(assetDoc.headers["x-amz-acl"] == nil)

        let other = CloudHeaderSanitizer.resolveHeaders(rules: rules, for: "/docs/readme.txt")
        #expect(other.headers == ["Cache-Control": "public, max-age=60"])

        #expect(CloudHeaderSanitizer.matchesGlob(pattern: "assets/*", target: "/assets/sub/file.txt"))
        #expect(!CloudHeaderSanitizer.matchesGlob(pattern: "assets/*", target: "/other/file.txt"))
        #expect(CloudHeaderSanitizer.matchesGlob(pattern: "*.png", target: "hero.png"))
        #expect(!CloudHeaderSanitizer.matchesGlob(pattern: "*.png", target: "hero.png.bak"))
        #expect(!CloudHeaderSanitizer.matchesGlob(pattern: "   ", target: "hero.png"))
    }

    @Test("CloudHeaderSanitizer blocks forbidden auth, signing, and transport headers case-insensitively")
    func forbiddenHeaderBlocking() {
        let raw: [String: String] = [
            "Authorization": "Bearer evil",
            "HOST": "evil.example.com",
            "Content-Length": "999",
            "X-Amz-Date": "20260101T000000Z",
            "x-amz-content-sha256": "UNSIGNED-PAYLOAD",
            "X-AMZ-SECURITY-TOKEN": "stolen-token",
            "x-auth-token": "swift-token",
            "X-Ms-Date": "Mon, 01 Jan 2026 00:00:00 GMT",
            "X-Bz-Content-Sha1": "deadbeef",
            "Cache-Control": "no-store",
            "x-amz-meta-owner": "alice"
        ]

        let result = CloudHeaderSanitizer.sanitize(raw)
        #expect(result.headers == [
            "Cache-Control": "no-store",
            "x-amz-meta-owner": "alice"
        ])
        let rejectedLower = Set(result.rejectedHeaderNames.map { $0.lowercased() })
        #expect(rejectedLower.contains("authorization"))
        #expect(rejectedLower.contains("host"))
        #expect(rejectedLower.contains("content-length"))
        #expect(rejectedLower.contains("x-amz-date"))
        #expect(rejectedLower.contains("x-amz-content-sha256"))
        #expect(rejectedLower.contains("x-amz-security-token"))
        #expect(rejectedLower.contains("x-auth-token"))
        #expect(rejectedLower.contains("x-ms-date"))
        #expect(rejectedLower.contains("x-bz-content-sha1"))
    }

    @Test("CloudHeaderSanitizer blocks CR/LF/NUL header injection and invalid RFC header names")
    func crlfInjectionAndRFCValidation() {
        let rules: [CloudHeaderRule] = [
            CloudHeaderRule(pattern: "*", headerName: "X-Evil\r\nAuthorization: hack", headerValue: "1"),
            CloudHeaderRule(pattern: "*", headerName: "Bad Header Name", headerValue: "1"),
            CloudHeaderRule(pattern: "*", headerName: "Bad:Colon", headerValue: "1"),
            CloudHeaderRule(pattern: "*", headerName: "Null\0Byte", headerValue: "1"),
            CloudHeaderRule(pattern: "*", headerName: "", headerValue: "1"),
            CloudHeaderRule(pattern: "*", headerName: "Cache-Control", headerValue: " max-age=60\r\nX-Injected: evil\0tail ")
        ]

        let resolved = CloudHeaderSanitizer.resolveHeaders(rules: rules, for: "/index.html")
        #expect(resolved.rejectedHeaderNames.count == 5)
        #expect(resolved.headers.count == 1)
        let sanitizedValue = resolved.headers["Cache-Control"] ?? ""
        #expect(!sanitizedValue.contains("\r"))
        #expect(!sanitizedValue.contains("\n"))
        #expect(!sanitizedValue.contains("\0"))
        #expect(sanitizedValue == "max-age=60X-Injected: eviltail")
    }

    @Test("CloudHeaderRuleStore persists and loads JSON rules in UserDefaults")
    func ruleStorePersistence() {
        let suiteName = "com.aethertransfer.tests.v6.headers.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let store = CloudHeaderRuleStore(userDefaults: defaults)
        #expect(store.loadRules().isEmpty)

        let saved = [
            CloudHeaderRule(pattern: "*.css", headerName: "Cache-Control", headerValue: "max-age=86400", enabled: true),
            CloudHeaderRule(pattern: "*.tmp", headerName: "Content-Type", headerValue: "text/plain", enabled: false)
        ]
        store.saveRules(saved)

        let reloadedStore = CloudHeaderRuleStore(userDefaults: defaults)
        let loaded = reloadedStore.loadRules()
        #expect(loaded == saved)

        let resolved = reloadedStore.resolvedHeaders(for: "/styles/app.css")
        #expect(resolved.headers == ["Cache-Control": "max-age=86400"])

        reloadedStore.clearRules()
        #expect(reloadedStore.loadRules().isEmpty)
    }

    // MARK: - S3 / B2 / Azure / Swift Custom Header Wiring & S3 Canonicalization

    @Test("S3Client canonicalizes custom x-amz headers in SigV4 and blocks forbidden overrides")
    func s3CustomHeaderCanonicalization() throws {
        let profile = ServerProfile(
            name: "S3",
            host: "s3.us-east-1.amazonaws.com",
            username: "AKIAIOSFODNN7EXAMPLE",
            protocolKind: .s3,
            s3Bucket: "my-bucket",
            s3Region: "us-east-1"
        )
        let client = S3Client(
            profile: profile,
            credentials: Credentials(password: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", sessionToken: "REAL_SESSION_TOKEN")
        )
        let url = try client.endpointURL(objectKey: "assets/logo.png")
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)

        let req = try client.signedRequest(
            url: url,
            method: "PUT",
            payload: Data("png".utf8),
            extraHeaders: [
                "X-Amz-Meta-Author": "  Alice   Smith \r\nEvil: 1 ",
                "X-Amz-Acl": "public-read",
                "Cache-Control": "max-age=3600\n",
                "Authorization": "Bearer fake",
                "Host": "attacker.example.com",
                "X-Amz-Date": "19990101T000000Z",
                "X-Amz-Content-Sha256": "UNSIGNED-PAYLOAD",
                "X-Amz-Security-Token": "FAKE_TOKEN"
            ],
            now: fixedDate
        )

        #expect(req.value(forHTTPHeaderField: "Host") == "my-bucket.s3.us-east-1.amazonaws.com")
        #expect(req.value(forHTTPHeaderField: "X-Amz-Security-Token") == "REAL_SESSION_TOKEN")
        #expect(req.value(forHTTPHeaderField: "x-amz-date") != "19990101T000000Z")
        #expect(req.value(forHTTPHeaderField: "x-amz-content-sha256") != "UNSIGNED-PAYLOAD")
        #expect(req.value(forHTTPHeaderField: "Cache-Control") == "max-age=3600")
        #expect(req.value(forHTTPHeaderField: "X-Amz-Acl") == "public-read")
        #expect(req.value(forHTTPHeaderField: "X-Amz-Meta-Author") == "Alice   Smith Evil: 1")

        let auth = req.value(forHTTPHeaderField: "Authorization") ?? ""
        #expect(auth.contains("SignedHeaders=host;x-amz-acl;x-amz-content-sha256;x-amz-date;x-amz-meta-author;x-amz-security-token"))

        // Verify collapsed spaces in canonical header value yield identical SigV4 signature as single-spaced input
        let cleanReq = try client.signedRequest(
            url: url,
            method: "PUT",
            payload: Data("png".utf8),
            extraHeaders: [
                "x-amz-meta-author": "Alice Smith Evil: 1",
                "x-amz-acl": "public-read",
                "Cache-Control": "max-age=3600"
            ],
            now: fixedDate
        )
        #expect(req.value(forHTTPHeaderField: "Authorization") == cleanReq.value(forHTTPHeaderField: "Authorization"))
    }

    @Test("Cloud clients wire customHeaders safely on upload without overwriting auth headers")
    func cloudClientsUploadCustomHeaders() async throws {
        let dir = try makeV6TempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("asset.png")
        try Data("hello-image-bytes".utf8).write(to: fileURL)

        let unsafeInputHeaders: [String: String] = [
            "Cache-Control": "public, max-age=3600\r\nX-Injected: bad",
            "Content-Type": "image/png",
            "x-amz-acl": "public-read",
            "x-amz-meta-tag": "v6",
            "x-bz-info-tag": "v6",
            "x-ms-meta-tag": "v6",
            "X-Object-Meta-Tag": "v6",
            "Authorization": "Bearer evil",
            "Host": "evil.example.com",
            "Content-Length": "1",
            "X-Auth-Token": "evil-swift-token",
            "X-Amz-Date": "19990101T000000Z"
        ]

        // 1. S3Client
        let s3Headers = V6Recorder<[String: String]>()
        let s3Session = V6MockURLProtocol.makeSession { req, _ in
            s3Headers.append(req.allHTTPHeaderFields ?? [:])
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }
        let s3Client = S3Client(
            profile: ServerProfile(host: "s3.amazonaws.com", username: "AKIA", protocolKind: .s3, s3Bucket: "bucket"),
            credentials: Credentials(password: "SECRET"),
            session: s3Session
        )
        try await s3Client.upload(fileURL, to: "/assets/asset.png", overwrite: true, customHeaders: unsafeInputHeaders)
        let capturedS3 = try #require(s3Headers.snapshot().last)
        #expect(capturedS3["Cache-Control"] == "public, max-age=3600X-Injected: bad")
        #expect(capturedS3["x-amz-acl"] == "public-read")
        #expect((capturedS3["Authorization"] ?? "").hasPrefix("AWS4-HMAC-SHA256"))
        #expect(capturedS3["Content-Length"] == "17")

        // Existing signature without customHeaders remains source-compatible
        try await s3Client.upload(fileURL, to: "/assets/plain.png", overwrite: true)

        // 2. B2Client
        let b2Headers = V6Recorder<[String: String]>()
        let b2Session = V6MockURLProtocol.makeSession { req, _ in
            let path = req.url!.path
            if path == "/b2api/v2/b2_authorize_account" {
                let json = #"{"accountId":"a1","authorizationToken":"auth1","apiUrl":"https://api.b2.local","downloadUrl":"https://dl.b2.local","allowed":{"bucketId":"b1","bucketName":"bk"}}"#
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data(json.utf8))
            }
            if path == "/b2api/v2/b2_get_upload_url" {
                let json = #"{"bucketId":"b1","uploadUrl":"https://up.b2.local/upload","authorizationToken":"up-tok"}"#
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data(json.utf8))
            }
            if path == "/upload" {
                b2Headers.append(req.allHTTPHeaderFields ?? [:])
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data(#"{"fileId":"f1"}"#.utf8))
            }
            return (HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }
        let b2Client = B2Client(
            profile: ServerProfile(host: "api.b2.local", username: "key", protocolKind: .b2, b2BucketName: "bk", b2BucketId: "b1"),
            credentials: Credentials(password: "sec"),
            session: b2Session
        )
        try await b2Client.upload(fileURL, to: "/assets/asset.png", overwrite: true, customHeaders: unsafeInputHeaders)
        let capturedB2 = try #require(b2Headers.snapshot().last)
        #expect(capturedB2["Authorization"] == "up-tok")
        #expect(capturedB2["Content-Type"] == "image/png")
        #expect(capturedB2["x-bz-info-tag"] == "v6")
        #expect(capturedB2["Content-Length"] == "17")

        // 3. AzureBlobClient
        let azHeaders = V6Recorder<[String: String]>()
        let azSession = V6MockURLProtocol.makeSession { req, _ in
            azHeaders.append(req.allHTTPHeaderFields ?? [:])
            return (HTTPURLResponse(url: req.url!, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }
        let azKey = Data(repeating: 0x2A, count: 32).base64EncodedString()
        let azClient = AzureBlobClient(
            profile: ServerProfile(host: "myacct.blob.core.windows.net", username: "myacct", protocolKind: .azureBlob, azureAccountName: "myacct", azureContainer: "web"),
            credentials: Credentials(password: azKey),
            session: azSession
        )
        try await azClient.upload(fileURL, to: "/assets/asset.png", overwrite: true, customHeaders: unsafeInputHeaders)
        let capturedAz = try #require(azHeaders.snapshot().last)
        #expect((capturedAz["Authorization"] ?? "").hasPrefix("SharedKey myacct:"))
        #expect(capturedAz["x-ms-blob-type"] == "BlockBlob")
        #expect(capturedAz["x-ms-meta-tag"] == "v6")
        #expect(capturedAz["Cache-Control"] == "public, max-age=3600X-Injected: bad")
        #expect(capturedAz["Content-Length"] == "17")

        // 4. SwiftStorageClient
        let swiftHeaders = V6Recorder<[String: String]>()
        let swiftSession = V6MockURLProtocol.makeSession { req, _ in
            swiftHeaders.append(req.allHTTPHeaderFields ?? [:])
            return (HTTPURLResponse(url: req.url!, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }
        let swiftClient = SwiftStorageClient(
            profile: ServerProfile(host: "swift.local", username: "u", protocolKind: .openstackSwift, swiftAuthURL: "https://swift.local/v1/AUTH_u", swiftContainer: "c"),
            credentials: Credentials(sessionToken: "real-swift-token"),
            session: swiftSession
        )
        try await swiftClient.upload(fileURL, to: "/assets/asset.png", overwrite: true, customHeaders: unsafeInputHeaders)
        let capturedSwift = try #require(swiftHeaders.snapshot().last)
        #expect(capturedSwift["X-Auth-Token"] == "real-swift-token")
        #expect(capturedSwift["X-Object-Meta-Tag"] == "v6")
        #expect(capturedSwift["Content-Type"] == "image/png")
        #expect(capturedSwift["Content-Length"] == "17")
    }

    // MARK: - FileDiffEngine

    @Test("FileDiffEngine detects identical text files and emits empty unified patch")
    func diffIdenticalText() async throws {
        let text = "line 1\nline 2\nline 3\n"
        let result = try await FileDiffEngine.diff(
            leftText: text,
            rightText: "line 1\r\nline 2\r\nline 3\r\n",
            leftName: "a.txt",
            rightName: "b.txt"
        )
        #expect(result.isIdentical)
        #expect(!result.isBinary)
        #expect(result.addedCount == 0)
        #expect(result.removedCount == 0)
        #expect(result.unchangedCount == 3)
        #expect(result.lines.count == 3)
        #expect(result.unifiedPatch().isEmpty)
    }

    @Test("FileDiffEngine computes added, removed, unchanged lines and unified patch accurately")
    func diffLineChangesAndUnifiedPatch() async throws {
        let left = """
        alpha
        beta
        gamma
        delta
        epsilon
        zeta
        eta
        theta
        """
        let right = """
        alpha
        beta-updated
        gamma
        delta
        epsilon
        inserted-1
        inserted-2
        zeta
        eta
        """

        let result = try await FileDiffEngine.diff(
            leftText: left,
            rightText: right,
            leftName: "old.txt",
            rightName: "new.txt"
        )

        #expect(!result.isIdentical)
        #expect(!result.isBinary)
        #expect(result.removedCount == 2) // beta, theta
        #expect(result.addedCount == 3)   // beta-updated, inserted-1, inserted-2
        #expect(result.unchangedCount == 6)

        let removedLines = result.lines.filter { $0.kind == .removed }
        #expect(removedLines.map(\.text) == ["beta", "theta"])
        #expect(removedLines.map(\.leftLineNumber) == [2, 8])
        #expect(removedLines.allSatisfy { $0.rightLineNumber == nil })

        let addedLines = result.lines.filter { $0.kind == .added }
        #expect(addedLines.map(\.text) == ["beta-updated", "inserted-1", "inserted-2"])
        #expect(addedLines.map(\.rightLineNumber) == [2, 6, 7])
        #expect(addedLines.allSatisfy { $0.leftLineNumber == nil })

        let patch = result.unifiedPatch(contextLines: 1)
        #expect(patch.contains("--- old.txt\n+++ new.txt\n"))
        #expect(patch.contains("@@ -1,3 +1,3 @@"))
        #expect(patch.contains("-beta\n+beta-updated"))
        #expect(patch.contains("+inserted-1\n+inserted-2"))
        #expect(patch.contains("-theta"))
    }

    @Test("FileDiffEngine handles UTF-16 BOM and Latin-1 decoding fallbacks")
    func diffUTF16AndLatin1Fallbacks() async throws {
        let utf16Left = "hello\nworld\n".data(using: .utf16LittleEndian)!
        let utf16Right = "hello\nswift\n".data(using: .utf16BigEndian)!
        var bomLE = Data([0xFF, 0xFE])
        bomLE.append(utf16Left)
        var bomBE = Data([0xFE, 0xFF])
        bomBE.append(utf16Right)

        let utf16Result = try await FileDiffEngine.diff(
            leftData: bomLE,
            rightData: bomBE,
            leftName: "le.txt",
            rightName: "be.txt"
        )
        #expect(!utf16Result.isBinary)
        #expect(utf16Result.unchangedCount == 1)
        #expect(utf16Result.removedCount == 1)
        #expect(utf16Result.addedCount == 1)

        let latin1Left = "Café\nnaïve\n".data(using: .isoLatin1)!
        let latin1Right = "Café\nrésumé\n".data(using: .isoLatin1)!
        let latin1Result = try await FileDiffEngine.diff(
            leftData: latin1Left,
            rightData: latin1Right,
            leftName: "l1.txt",
            rightName: "l2.txt"
        )
        #expect(!latin1Result.isBinary)
        #expect(latin1Result.unchangedCount == 1)
        #expect(latin1Result.lines.first(where: { $0.kind == .removed })?.text == "naïve")
        #expect(latin1Result.lines.first(where: { $0.kind == .added })?.text == "résumé")
    }

    @Test("FileDiffEngine detects binary files with SHA-256 digests and enforces 2 MB size cap")
    func diffBinaryDetectionAndSizeCap() async throws {
        let binA = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        let binB = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x02, 0x03])

        let expectedHashA = SHA256.hash(data: binA).map { String(format: "%02x", $0) }.joined()
        let expectedHashB = SHA256.hash(data: binB).map { String(format: "%02x", $0) }.joined()

        let binResult = try await FileDiffEngine.diff(
            leftData: binA,
            rightData: binB,
            leftName: "a.png",
            rightName: "b.png"
        )
        #expect(binResult.isBinary)
        #expect(!binResult.isIdentical)
        #expect(binResult.lines.isEmpty)
        if case .binary(let lHash, let rHash, let lBytes, let rBytes) = binResult.content {
            #expect(lHash == expectedHashA)
            #expect(rHash == expectedHashB)
            #expect(lBytes == 10)
            #expect(rBytes == 11)
        } else {
            Issue.record("Expected .binary content")
        }
        let binPatch = binResult.unifiedPatch()
        #expect(binPatch.contains("Binary files a.png"))
        #expect(binPatch.contains(expectedHashA))

        let identicalBin = try await FileDiffEngine.diff(leftData: binA, rightData: binA, leftName: "a.png", rightName: "a2.png")
        #expect(identicalBin.isBinary)
        #expect(identicalBin.isIdentical)
        #expect(identicalBin.unifiedPatch().isEmpty)

        // 2 MB size cap: exact 2 MiB passes, 2 MiB + 1 byte fails
        let dir = try makeV6TempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let limit = FileDiffEngine.defaultMaxBytes
        #expect(limit == 2 * 1024 * 1024)
        let maxFile = dir.appendingPathComponent("exact2mb.txt")
        let overFile = dir.appendingPathComponent("over2mb.txt")
        try Data(repeating: 0x41, count: limit).write(to: maxFile)
        try Data(repeating: 0x41, count: limit + 1).write(to: overFile)

        let exactResult = try await FileDiffEngine.diff(leftURL: maxFile, rightURL: maxFile)
        #expect(exactResult.isIdentical)

        await #expect(throws: FileDiffError.fileTooLarge(name: "over2mb.txt", byteCount: Int64(limit + 1), limitBytes: Int64(limit))) {
            _ = try await FileDiffEngine.diff(leftURL: maxFile, rightURL: overFile)
        }
    }

    // MARK: - RemoteClient Cloud Header Store & URLSession Proxy Plumbing

    @Test("RemoteClient resolves CloudHeaderRuleStore rules into S3/B2/Azure/Swift uploads and respects proxy URLSessionConfiguration")
    func remoteClientPlumbsCloudHeaderRulesAndProxy() async throws {
        let suiteName = "com.aethertransfer.tests.v6.remoteclient.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let ruleStore = CloudHeaderRuleStore(userDefaults: defaults)
        ruleStore.saveRules([
            CloudHeaderRule(pattern: "*.png", headerName: "Cache-Control", headerValue: "public, max-age=31536000", enabled: true),
            CloudHeaderRule(pattern: "assets/*", headerName: "x-amz-acl", headerValue: "public-read", enabled: true),
            CloudHeaderRule(pattern: "*", headerName: "Authorization", headerValue: "Bearer injected", enabled: true),
            CloudHeaderRule(pattern: "*", headerName: "X-Disabled", headerValue: "skip", enabled: false)
        ])

        let proxyStore = NetworkProxyStore(userDefaults: defaults)
        let proxyConfig = NetworkProxyConfig(
            enabled: true,
            kind: .https,
            host: "proxy.corp.example",
            port: 8443,
            username: "proxyuser",
            bypassHosts: ["localhost", "*.internal"]
        )
        try proxyStore.save(proxyConfig)

        let urlConfig = proxyConfig.makeURLSessionConfiguration(password: "proxy-secret")
        let proxyDict = try #require(urlConfig.connectionProxyDictionary)
        #expect(proxyDict["HTTPSEnable"] as? Int == 1)
        #expect(proxyDict["HTTPSProxy"] as? String == "proxy.corp.example")
        #expect(proxyDict["HTTPSPort"] as? Int == 8443)

        let dir = try makeV6TempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pngFile = dir.appendingPathComponent("logo.png")
        try Data("png-bytes".utf8).write(to: pngFile)

        let capturedHeaders = V6Recorder<[String: String]>()
        let mockSession = V6MockURLProtocol.makeSession { req, _ in
            capturedHeaders.append(req.allHTTPHeaderFields ?? [:])
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }

        let s3Profile = ServerProfile(host: "s3.amazonaws.com", username: "AKIA", protocolKind: .s3, s3Bucket: "bucket")
        let remoteClient = RemoteClient(
            profile: s3Profile,
            credentials: Credentials(password: "SECRET"),
            httpSession: mockSession,
            proxyStore: proxyStore,
            headerRuleStore: ruleStore
        )

        try await remoteClient.upload(pngFile, to: "/assets/logo.png", overwrite: true)
        let sent = try #require(capturedHeaders.snapshot().last)
        #expect(sent["Cache-Control"] == "public, max-age=31536000")
        #expect(sent["x-amz-acl"] == "public-read")
        #expect(sent["X-Disabled"] == nil)
        #expect((sent["Authorization"] ?? "").hasPrefix("AWS4-HMAC-SHA256"))

        // Verify URLSession proxy factory wires connectionProxyDictionary when no mock session is injected
        let defaultClient = RemoteClient(
            profile: s3Profile,
            credentials: Credentials(password: "SECRET"),
            proxyConfig: proxyConfig,
            proxyPassword: "proxy-secret",
            proxyStore: proxyStore,
            headerRuleStore: ruleStore
        )
        let effectiveDict = defaultClient.effectiveHTTPSession().configuration.connectionProxyDictionary
        #expect(effectiveDict?["HTTPSProxy"] as? String == "proxy.corp.example")
    }
}
