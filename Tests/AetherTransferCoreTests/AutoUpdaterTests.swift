import XCTest
@testable import AetherTransferCore

final class AutoUpdaterTests: XCTestCase {

    func testSemanticVersionParsingAndComparison() {
        let v010 = SemanticVersion(parsing: "0.1.0")
        let v011 = SemanticVersion(parsing: "v0.1.1")
        let v020Beta = SemanticVersion(parsing: "0.2.0-beta.1")
        let v020 = SemanticVersion(parsing: "0.2.0")
        let v10 = SemanticVersion(parsing: "1.0")

        XCTAssertNotNil(v010)
        XCTAssertNotNil(v011)
        XCTAssertNotNil(v020Beta)
        XCTAssertNotNil(v020)
        XCTAssertEqual(v10, SemanticVersion(major: 1, minor: 0, patch: 0))

        XCTAssertTrue(v010! < v011!)
        XCTAssertTrue(v011! < v020Beta!)
        XCTAssertTrue(v020Beta! < v020!)
        XCTAssertTrue(v020! < v10!)
        XCTAssertNil(SemanticVersion(parsing: "invalid.version"))
    }

    func testManifestValidationAndEvaluation() throws {
        let validSHA = String(repeating: "a1", count: 32)
        let release = UpdateRelease(
            version: "0.1.1",
            buildNumber: "2026102201",
            publishedAt: "2026-10-22T00:00:00Z",
            downloadURL: "https://www.aethernative.com/downloads/AetherTransfer-0.1.1-arm64.zip",
            sha256: validSHA,
            sizeBytes: 2_048_000,
            minimumSystemVersion: "26.0",
            releaseNotesZh: "修复问题并提升传输稳定性。",
            releaseNotesEn: "Bug fixes and stability improvements."
        )
        let manifest = UpdateManifest(latest: release)
        let data = try JSONEncoder().encode(manifest)

        let parsed = try AutoUpdater.parseManifest(from: data)
        XCTAssertEqual(parsed.latest.version, "0.1.1")

        let available = try AutoUpdater.evaluateUpdate(currentVersion: "0.1.0", manifest: parsed)
        XCTAssertNotNil(available)
        XCTAssertEqual(available?.version, "0.1.1")

        let upToDate = try AutoUpdater.evaluateUpdate(currentVersion: "0.1.1", manifest: parsed)
        XCTAssertNil(upToDate)

        // Reject HTTP download URL
        let insecureRelease = UpdateRelease(
            version: "0.1.2",
            publishedAt: "2026-10-22T00:00:00Z",
            downloadURL: "http://example.com/update.zip",
            sha256: validSHA,
            sizeBytes: 1024,
            releaseNotesZh: "测试",
            releaseNotesEn: "Test"
        )
        XCTAssertThrowsError(try insecureRelease.validate(allowLocalFileURL: false)) { error in
            XCTAssertEqual(error as? AutoUpdateError, .insecureDownloadURL)
        }
    }

    func testDownloadVerifyAndAtomicBundleReplacement() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AetherUpdaterTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Build a mock signed v0.1.1 .app bundle
        let sourceBundleDir = tempRoot.appendingPathComponent("build/AetherTransfer.app", isDirectory: true)
        let macOSDir = sourceBundleDir.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let execURL = macOSDir.appendingPathComponent("AetherTransfer")
        let scriptExec = "#!/bin/sh\necho 'AetherTransfer 0.1.1'\n"
        try scriptExec.data(using: .utf8)!.write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let infoPlist: [String: Any] = [
            "CFBundleExecutable": "AetherTransfer",
            "CFBundleIdentifier": "com.aethernative.AetherTransfer",
            "CFBundleName": "AetherTransfer",
            "CFBundleShortVersionString": "0.1.1",
            "CFBundleVersion": "2026102201",
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: sourceBundleDir.appendingPathComponent("Contents/Info.plist"))

        // Ad-hoc sign the mock bundle so `codesign --verify --deep --strict` succeeds
        let signProc = Process()
        signProc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signProc.arguments = ["--force", "--sign", "-", sourceBundleDir.path]
        try signProc.run()
        signProc.waitUntilExit()
        XCTAssertEqual(signProc.terminationStatus, 0)

        // 2. Zip the .app bundle using ditto
        let zipURL = tempRoot.appendingPathComponent("AetherTransfer-0.1.1.zip")
        try ArchiveHelper.createZip(from: [sourceBundleDir], destinationZipURL: zipURL)
        let sha256 = try AutoUpdater.computeSHA256Hex(of: zipURL)
        let zipSize = (try fm.attributesOfItem(atPath: zipURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        let release = UpdateRelease(
            version: "0.1.1",
            buildNumber: "2026102201",
            publishedAt: "2026-10-22T00:00:00Z",
            downloadURL: zipURL.absoluteString,
            sha256: sha256,
            sizeBytes: zipSize,
            releaseNotesZh: "支持应用内在线更新并立即重启。",
            releaseNotesEn: "Added in-app update with immediate restart."
        )

        // 3. Test tampered SHA-256 rejection first
        let badRelease = UpdateRelease(
            version: "0.1.1",
            publishedAt: "2026-10-22T00:00:00Z",
            downloadURL: zipURL.absoluteString,
            sha256: String(repeating: "00", count: 32),
            sizeBytes: zipSize,
            releaseNotesZh: "",
            releaseNotesEn: ""
        )
        do {
            _ = try await AutoUpdater.downloadAndStageUpdate(
                release: badRelease,
                stagingRoot: tempRoot.appendingPathComponent("staging-bad"),
                allowLocalFileURL: true,
                requireCodeSignature: true
            )
            XCTFail("Expected checksumMismatch error")
        } catch let error as AutoUpdateError {
            if case .checksumMismatch = error {
                // Expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }

        // 4. Stage valid update and verify signature + Info.plist
        let stagedApp = try await AutoUpdater.downloadAndStageUpdate(
            release: release,
            stagingRoot: tempRoot.appendingPathComponent("staging-good"),
            allowLocalFileURL: true,
            requireCodeSignature: true
        )
        XCTAssertTrue(fm.fileExists(atPath: stagedApp.path))

        // 5. Create an existing "old" target .app and run the generated replacement script
        let targetApp = tempRoot.appendingPathComponent("Applications/AetherTransfer.app", isDirectory: true)
        try fm.createDirectory(at: targetApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try "old-0.1.0".data(using: .utf8)!.write(to: targetApp.appendingPathComponent("Contents/old.txt"))

        // Use a non-existent PID (999999) so the script doesn't wait, and relaunch: false for unit test
        let script = AutoUpdater.generateRelaunchScript(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: 999999,
            relaunch: false
        )
        let scriptFile = tempRoot.appendingPathComponent("run-swap.sh")
        try script.data(using: .utf8)!.write(to: scriptFile)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFile.path)

        let swapProc = Process()
        swapProc.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapProc.arguments = [scriptFile.path]
        try swapProc.run()
        swapProc.waitUntilExit()
        XCTAssertEqual(swapProc.terminationStatus, 0)

        // Verify targetApp now has the new 0.1.1 Info.plist and old.txt is gone
        XCTAssertFalse(fm.fileExists(atPath: targetApp.appendingPathComponent("Contents/old.txt").path))
        let installedPlistData = try Data(contentsOf: targetApp.appendingPathComponent("Contents/Info.plist"))
        let installedPlist = try PropertyListSerialization.propertyList(from: installedPlistData, format: nil) as? [String: Any]
        XCTAssertEqual(installedPlist?["CFBundleShortVersionString"] as? String, "0.1.1")
    }

    func testShellAndAppleScriptEscaping() {
        let trickyPath = "/Users/test/My 'Secret' Folder/\"quote\"/file"
        let singleEscaped = ShellEscape.singleQuoted(trickyPath)
        XCTAssertEqual(singleEscaped, "'/Users/test/My '\\''Secret'\\'' Folder/\"quote\"/file'")

        let asEscaped = ShellEscape.appleScriptQuoted("cd '/Users/test/My '\\''Secret'\\'' Folder'")
        XCTAssertEqual(asEscaped, "\"cd '/Users/test/My '\\\\''Secret'\\\\'' Folder'\"")
    }

    func testGitHubReleaseManifestFallbackParsing() throws {
        let validSHA = String(repeating: "b2", count: 32)
        let githubJSON = """
        {
          "tag_name": "v0.1.2",
          "published_at": "2026-10-23T10:00:00Z",
          "body": "Release notes for v0.1.2\\nSHA256: \(validSHA)",
          "assets": [
            {
              "name": "AetherTransfer-0.1.2-arm64.zip",
              "browser_download_url": "https://github.com/bcblr1993/AetherTransfer/releases/download/v0.1.2/AetherTransfer-0.1.2-arm64.zip",
              "size": 1572864,
              "digest": "sha256:\(validSHA)"
            }
          ]
        }
        """.data(using: .utf8)!

        let manifest = try AutoUpdater.parseManifest(from: githubJSON)
        XCTAssertEqual(manifest.latest.version, "0.1.2")
        XCTAssertEqual(manifest.latest.sha256, validSHA)
        XCTAssertEqual(manifest.latest.sizeBytes, 1_572_864)
    }

    func testDefaultFeedIsPublishedAsGitHubReleaseAsset() throws {
        let url = try XCTUnwrap(URL(string: AutoUpdater.defaultFeedURLString))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "github.com")
        XCTAssertEqual(url.path, "/bcblr1993/AetherTransfer/releases/latest/download/appcast.json")
    }

    // MARK: - Helper for building mock .app bundles in tests

    private func createMockAppBundle(
        at bundleURL: URL,
        version: String,
        buildNumber: String = "2026120301",
        adHocSign: Bool = false,
        extraMarkerText: String? = nil
    ) throws {
        let fm = FileManager.default
        let macOSDir = bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let execURL = macOSDir.appendingPathComponent("AetherTransfer")
        let scriptExec = "#!/bin/sh\necho 'AetherTransfer \(version)'\n"
        try scriptExec.data(using: .utf8)!.write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let infoPlist: [String: Any] = [
            "CFBundleExecutable": "AetherTransfer",
            "CFBundleIdentifier": "com.aethernative.AetherTransfer",
            "CFBundleName": "AetherTransfer",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": buildNumber,
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))

        if let extraMarkerText {
            try extraMarkerText.data(using: .utf8)!.write(to: bundleURL.appendingPathComponent("Contents/marker.txt"))
        }

        if adHocSign {
            let signProc = Process()
            signProc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            signProc.arguments = ["--force", "--sign", "-", bundleURL.path]
            try signProc.run()
            signProc.waitUntilExit()
            XCTAssertEqual(signProc.terminationStatus, 0)
        }
    }

    private func readBundleVersion(at bundleURL: URL) throws -> String? {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return plist?["CFBundleShortVersionString"] as? String
    }

    func testPreflightRejectsAppTranslocationAndNonWritableTarget() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AetherPreflightTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let stagedApp = tempRoot.appendingPathComponent("staging/unpacked/AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: stagedApp, version: "0.7.0")

        // 1. AppTranslocation path must be rejected with .appTranslocated
        let translocatedTarget = URL(fileURLWithPath: "/private/var/folders/xx/yy/T/AppTranslocation/11111111-2222-3333-4444-555555555555/d/AetherTransfer.app")
        XCTAssertThrowsError(try AutoUpdater.preflightInstallTarget(stagedAppURL: stagedApp, targetAppURL: translocatedTarget)) { error in
            guard case AutoUpdateError.appTranslocated = error else {
                XCTFail("Expected .appTranslocated, got \(error)")
                return
            }
        }

        // 2. Non-.app target must throw .installationFailed
        let nonAppTarget = tempRoot.appendingPathComponent("Applications/NotAnApp", isDirectory: true)
        XCTAssertThrowsError(try AutoUpdater.preflightInstallTarget(stagedAppURL: stagedApp, targetAppURL: nonAppTarget)) { error in
            guard case AutoUpdateError.installationFailed = error else {
                XCTFail("Expected .installationFailed for non-.app target, got \(error)")
                return
            }
        }

        // 3. Missing staged bundle must throw .installationFailed
        let writableDir = tempRoot.appendingPathComponent("WritableApps", isDirectory: true)
        try fm.createDirectory(at: writableDir, withIntermediateDirectories: true)
        let writableTarget = writableDir.appendingPathComponent("AetherTransfer.app", isDirectory: true)
        let missingStaged = tempRoot.appendingPathComponent("staging/unpacked/Missing.app", isDirectory: true)
        XCTAssertThrowsError(try AutoUpdater.preflightInstallTarget(stagedAppURL: missingStaged, targetAppURL: writableTarget)) { error in
            guard case AutoUpdateError.installationFailed = error else {
                XCTFail("Expected .installationFailed for missing staged bundle, got \(error)")
                return
            }
        }

        // 4. Read-only (0o555) parent directory must throw .targetNotWritable
        let readOnlyDir = tempRoot.appendingPathComponent("ReadOnlyApps", isDirectory: true)
        try fm.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path) }

        let readOnlyTarget = readOnlyDir.appendingPathComponent("AetherTransfer.app", isDirectory: true)
        XCTAssertThrowsError(try AutoUpdater.preflightInstallTarget(stagedAppURL: stagedApp, targetAppURL: readOnlyTarget)) { error in
            guard case AutoUpdateError.targetNotWritable = error else {
                XCTFail("Expected .targetNotWritable for 0o555 parent dir, got \(error)")
                return
            }
        }

        // 5. Writable .app target passes
        try createMockAppBundle(at: writableTarget, version: "0.6.0")
        XCTAssertNoThrow(try AutoUpdater.preflightInstallTarget(stagedAppURL: stagedApp, targetAppURL: writableTarget))
    }

    func testRelaunchScriptAbortsSafelyIfProcessDoesNotExit() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AetherTimeoutTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let stagedApp = tempRoot.appendingPathComponent("staging/unpacked/AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: stagedApp, version: "0.7.0")

        let targetApp = tempRoot.appendingPathComponent("Applications/AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: targetApp, version: "0.6.0", extraMarkerText: "keep-old")

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["5"]
        try sleeper.run()
        defer {
            if sleeper.isRunning {
                sleeper.terminate()
                sleeper.waitUntilExit()
            }
        }

        let scriptURL = tempRoot.appendingPathComponent("abort-updater.sh")
        let logURL = tempRoot.appendingPathComponent("abort-updater.log")
        let script = AutoUpdater.generateRelaunchScript(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: sleeper.processIdentifier,
            relaunch: false,
            waitTimeoutTenths: 5,
            scriptPath: scriptURL,
            logPath: logURL
        )
        try script.data(using: .utf8)!.write(to: scriptURL)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path]
        try proc.run()
        proc.waitUntilExit()

        XCTAssertNotEqual(proc.terminationStatus, 0)
        XCTAssertEqual(try readBundleVersion(at: targetApp), "0.6.0")
        XCTAssertTrue(fm.fileExists(atPath: targetApp.appendingPathComponent("Contents/marker.txt").path))
        XCTAssertTrue(fm.fileExists(atPath: logURL.path))
        let logText = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertFalse(logText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        sleeper.terminate()
        sleeper.waitUntilExit()
    }

    func testRelaunchScriptSameFilesystemDittoSwapAndRollback() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AetherDittoSwapTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Part A: Successful same-filesystem ditto swap + complete cleanup
        let stagingRoot = tempRoot.appendingPathComponent("staging-ok", isDirectory: true)
        let stagedApp = stagingRoot.appendingPathComponent("unpacked/AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: stagedApp, version: "0.7.0")

        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let targetApp = appsDir.appendingPathComponent("AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: targetApp, version: "0.6.0", extraMarkerText: "old-marker")

        let scriptURL = tempRoot.appendingPathComponent("swap-ok.sh")
        let logURL = tempRoot.appendingPathComponent("swap-ok.log")
        let fakePID: Int32 = 999998

        let script = AutoUpdater.generateRelaunchScript(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: fakePID,
            relaunch: false,
            waitTimeoutTenths: 5,
            scriptPath: scriptURL,
            logPath: logURL
        )
        try script.data(using: .utf8)!.write(to: scriptURL)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let swapProc = Process()
        swapProc.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapProc.arguments = [scriptURL.path]
        try swapProc.run()
        swapProc.waitUntilExit()

        XCTAssertEqual(swapProc.terminationStatus, 0)
        XCTAssertEqual(try readBundleVersion(at: targetApp), "0.7.0")
        XCTAssertFalse(fm.fileExists(atPath: targetApp.appendingPathComponent("Contents/marker.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: appsDir.appendingPathComponent("AetherTransfer.app.rollback-\(fakePID)").path))
        XCTAssertFalse(fm.fileExists(atPath: appsDir.appendingPathComponent(".AetherTransfer-staged-\(fakePID).app").path))
        XCTAssertFalse(fm.fileExists(atPath: stagingRoot.path))
        XCTAssertFalse(fm.fileExists(atPath: scriptURL.path))
        XCTAssertFalse(fm.fileExists(atPath: logURL.path))

        // Part B: Staged source fails -> target remains intact (and rollback leaves no partial state)
        let missingStaged = tempRoot.appendingPathComponent("staging-missing/unpacked/AetherTransfer.app", isDirectory: true)
        let failScriptURL = tempRoot.appendingPathComponent("swap-fail.sh")
        let failLogURL = tempRoot.appendingPathComponent("swap-fail.log")
        let failScript = AutoUpdater.generateRelaunchScript(
            stagedAppURL: missingStaged,
            targetAppURL: targetApp,
            processIdentifier: fakePID,
            relaunch: false,
            waitTimeoutTenths: 5,
            scriptPath: failScriptURL,
            logPath: failLogURL
        )
        try failScript.data(using: .utf8)!.write(to: failScriptURL)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: failScriptURL.path)

        let failProc = Process()
        failProc.executableURL = URL(fileURLWithPath: "/bin/sh")
        failProc.arguments = [failScriptURL.path]
        try failProc.run()
        failProc.waitUntilExit()

        XCTAssertNotEqual(failProc.terminationStatus, 0)
        XCTAssertEqual(try readBundleVersion(at: targetApp), "0.7.0")
        XCTAssertFalse(fm.fileExists(atPath: appsDir.appendingPathComponent("AetherTransfer.app.rollback-\(fakePID)").path))
        XCTAssertFalse(fm.fileExists(atPath: appsDir.appendingPathComponent(".AetherTransfer-staged-\(fakePID).app").path))
    }

    func testDetachedInstallAndRelaunchEndToEndWithLiveChildProcess() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AetherE2EUpdaterTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Build mock v0.6.0 target .app
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let targetApp = appsDir.appendingPathComponent("AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: targetApp, version: "0.6.0", extraMarkerText: "v060")

        // Build signed mock v0.7.0 .app, zip it, and stage via downloadAndStageUpdate
        let buildApp = tempRoot.appendingPathComponent("build/AetherTransfer.app", isDirectory: true)
        try createMockAppBundle(at: buildApp, version: "0.7.0", buildNumber: "2026120307", adHocSign: true)
        let zipURL = tempRoot.appendingPathComponent("AetherTransfer-0.7.0.zip")
        try ArchiveHelper.createZip(from: [buildApp], destinationZipURL: zipURL)
        let sha256 = try AutoUpdater.computeSHA256Hex(of: zipURL)
        let zipSize = (try fm.attributesOfItem(atPath: zipURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        let release = UpdateRelease(
            version: "0.7.0",
            buildNumber: "2026120307",
            publishedAt: "2026-12-03T00:00:00Z",
            downloadURL: zipURL.absoluteString,
            sha256: sha256,
            sizeBytes: zipSize,
            releaseNotesZh: "v0.7.0 测试版本",
            releaseNotesEn: "v0.7.0 test release"
        )
        let stagingRoot = tempRoot.appendingPathComponent("staging-070", isDirectory: true)
        let stagedApp = try await AutoUpdater.downloadAndStageUpdate(
            release: release,
            stagingRoot: stagingRoot,
            allowLocalFileURL: true,
            requireCodeSignature: true
        )

        // Spawn short-lived live process (0.3s)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["0.3"]
        try child.run()
        let childPID = child.processIdentifier
        defer {
            if child.isRunning {
                child.terminate()
                child.waitUntilExit()
            }
        }

        var didInvokeTerminate = false
        try AutoUpdater.installAndRelaunch(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: childPID,
            relaunch: false,
            waitTimeoutTenths: 50
        ) {
            didInvokeTerminate = true
        }
        XCTAssertTrue(didInvokeTerminate)

        // Poll up to 5s until Info.plist updates to 0.7.0 and all temporary updater artifacts are cleaned
        let deadline = Date().addingTimeInterval(5.0)
        var updatedVersion: String?
        var stagingCleaned = false
        var appsLeftovers: [String] = []
        var tmpUpdaterFiles: [String] = []

        while Date() < deadline {
            updatedVersion = try? readBundleVersion(at: targetApp)
            stagingCleaned = !fm.fileExists(atPath: stagingRoot.path)
            let appsItems = (try? fm.contentsOfDirectory(atPath: appsDir.path)) ?? []
            appsLeftovers = appsItems.filter { $0.contains(".rollback-") || $0.hasPrefix(".AetherTransfer-staged-") }
            let tmpItems = (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []
            tmpUpdaterFiles = tmpItems.filter { $0.hasPrefix("aether-updater-\(childPID)-") }

            if updatedVersion == "0.7.0" && stagingCleaned && appsLeftovers.isEmpty && tmpUpdaterFiles.isEmpty {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        XCTAssertEqual(updatedVersion, "0.7.0")
        XCTAssertFalse(fm.fileExists(atPath: targetApp.appendingPathComponent("Contents/marker.txt").path))
        XCTAssertTrue(stagingCleaned, "Expected staging root to be removed")
        XCTAssertTrue(appsLeftovers.isEmpty, "Unexpected leftover swap artifacts: \(appsLeftovers)")
        XCTAssertTrue(tmpUpdaterFiles.isEmpty, "Unexpected leftover script/log files: \(tmpUpdaterFiles)")
    }

    func testRelaunchScriptUsesSingleInstanceOpenWithReplacingPID() {
        let stagedApp = URL(fileURLWithPath: "/tmp/staging/AetherTransfer.app")
        let targetApp = URL(fileURLWithPath: "/Applications/AetherTransfer.app")

        let scriptWithRelaunch = AutoUpdater.generateRelaunchScript(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: 4321,
            relaunch: true
        )

        XCTAssertTrue(scriptWithRelaunch.contains("/usr/bin/open '/Applications/AetherTransfer.app' --args --replacing-pid \"$PID\""))
        XCTAssertFalse(scriptWithRelaunch.contains("/usr/bin/open -n"))

        let scriptWithoutRelaunch = AutoUpdater.generateRelaunchScript(
            stagedAppURL: stagedApp,
            targetAppURL: targetApp,
            processIdentifier: 4321,
            relaunch: false
        )
        XCTAssertFalse(scriptWithoutRelaunch.contains("/usr/bin/open"))
    }

    func testParseReplacingPID() {
        XCTAssertEqual(
            AutoUpdater.parseReplacingPID(from: ["/Applications/AetherTransfer.app/Contents/MacOS/AetherTransfer", "--replacing-pid", "4210"]),
            4210
        )
        XCTAssertEqual(
            AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid=9876"]),
            9876
        )
        XCTAssertEqual(
            AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid", " 512 "]),
            512
        )
        XCTAssertNil(AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid"]))
        XCTAssertNil(AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid", "abc"]))
        XCTAssertNil(AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid", "0"]))
        XCTAssertNil(AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--replacing-pid=-5"]))
        XCTAssertNil(AutoUpdater.parseReplacingPID(from: ["AetherTransfer", "--other", "1234"]))
    }

    func testShouldTerminatePeerInstanceMatrix() {
        // Never terminate self
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 100,
            selfPID: 100,
            replacingPID: 100,
            peerBundleExists: false,
            peerVersion: "0.1.0",
            selfVersion: "0.8.0",
            peerBuild: "1",
            selfBuild: "100"
        ))

        // Invalid peer PID
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: -1,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: false,
            peerVersion: "0.1.0",
            selfVersion: "0.8.0",
            peerBuild: "1",
            selfBuild: "100"
        ))

        // Explicit --replacing-pid match
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: 200,
            peerBundleExists: true,
            peerVersion: "0.7.1",
            selfVersion: "0.7.1",
            peerBuild: "2026120301",
            selfBuild: "2026120301"
        ))

        // Missing peer bundle on disk
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: false,
            peerVersion: "0.7.1",
            selfVersion: "0.7.1",
            peerBuild: "2026120301",
            selfBuild: "2026120301"
        ))

        // Older semver
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.7.0",
            selfVersion: "0.7.1",
            peerBuild: "2026120399",
            selfBuild: "2026120301"
        ))

        // Older prerelease vs release
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.7.1-beta.1",
            selfVersion: "0.7.1",
            peerBuild: "1",
            selfBuild: "1"
        ))

        // Newer semver must NOT be terminated even if build is lower
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.8.0",
            selfVersion: "0.7.1",
            peerBuild: "1",
            selfBuild: "999"
        ))

        // Same semver, older build
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.7.1",
            selfVersion: "0.7.1",
            peerBuild: "9",
            selfBuild: "10"
        ))

        // Same semver, same or newer build -> keep peer alive
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.7.1",
            selfVersion: "0.7.1",
            peerBuild: "2026120301",
            selfBuild: "2026120301"
        ))
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: "0.7.1",
            selfVersion: "0.7.1",
            peerBuild: "2026120302",
            selfBuild: "2026120301"
        ))

        // Nil versions, older build -> terminate; nil builds -> keep
        XCTAssertTrue(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: nil,
            peerBundleExists: true,
            peerVersion: nil,
            selfVersion: nil,
            peerBuild: "100",
            selfBuild: "200"
        ))
        XCTAssertFalse(AutoUpdater.shouldTerminatePeerInstance(
            peerPID: 200,
            selfPID: 100,
            replacingPID: 999,
            peerBundleExists: true,
            peerVersion: nil,
            selfVersion: "0.7.1",
            peerBuild: nil,
            selfBuild: nil
        ))
    }
}
