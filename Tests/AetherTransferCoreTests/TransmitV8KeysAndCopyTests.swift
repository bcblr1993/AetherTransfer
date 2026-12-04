import Foundation
import Testing
@testable import AetherTransferCore

@Suite("Transmit v0.8.0 SSHKeyManager & FileSelectionCopyFormatter")
struct TransmitV8KeysAndCopyTests {
    private func makeTempDir(prefix: String = "aether-v8-keys-copy") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func posixPermissions(at url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    // MARK: - SSHKeyManager Import, Fingerprint, List, Read & Delete

    @Test("importKeyFile copies sibling .pub, enforces 0o600 permissions, and populates SHA256 fingerprint")
    func importKeyWithSiblingPub() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("source", isDirectory: true)
        let destDir = root.appendingPathComponent("ssh", isDirectory: true)
        let generated = try SSHKeyManager.generateKeyPair(
            name: "source_ed25519",
            algorithm: .ed25519,
            comment: "v8-import@aether",
            passphrase: "",
            in: srcDir
        )
        let srcPrivURL = URL(fileURLWithPath: generated.privateKeyPath)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: srcPrivURL.path)

        let imported = try SSHKeyManager.importKeyFile(from: srcPrivURL, named: "prod_deploy", in: destDir)
        #expect(imported.name == "prod_deploy")
        #expect(imported.privateKeyPath == destDir.appendingPathComponent("prod_deploy").path)
        #expect(imported.publicKeyPath == destDir.appendingPathComponent("prod_deploy.pub").path)
        #expect(imported.publicKeyContent == generated.publicKeyContent)
        #expect(imported.keyType == "ssh-ed25519")
        #expect(imported.fingerprint.hasPrefix("SHA256:"))
        #expect(imported.fingerprint == KnownHostsManager.formattedFingerprint(generated.publicKeyContent))
        #expect(try posixPermissions(at: URL(fileURLWithPath: imported.privateKeyPath)) == 0o600)

        let listed = SSHKeyManager.listKeys(in: destDir)
        #expect(listed.count == 1)
        #expect(listed[0].name == "prod_deploy")
        #expect(listed[0].fingerprint == imported.fingerprint)
    }

    @Test("importKeyFile extracts .pub when sibling .pub is missing for unencrypted key")
    func importKeyWithoutPubExtractsPubAndFingerprint() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("source", isDirectory: true)
        let destDir = root.appendingPathComponent("ssh", isDirectory: true)
        let generated = try SSHKeyManager.generateKeyPair(
            name: "raw_ed25519",
            algorithm: .ed25519,
            comment: "no-pub@aether",
            passphrase: "",
            in: srcDir
        )
        try FileManager.default.removeItem(atPath: generated.publicKeyPath)

        let srcPrivURL = URL(fileURLWithPath: generated.privateKeyPath)
        let imported = try SSHKeyManager.importKeyFile(from: srcPrivURL, named: "extracted_key", in: destDir)

        #expect(imported.name == "extracted_key")
        #expect(FileManager.default.fileExists(atPath: imported.publicKeyPath))
        #expect(imported.publicKeyContent.hasPrefix("ssh-ed25519 "))
        #expect(imported.fingerprint.hasPrefix("SHA256:"))
        #expect(imported.fingerprint == KnownHostsManager.formattedFingerprint(generated.publicKeyContent))
        #expect(try posixPermissions(at: URL(fileURLWithPath: imported.privateKeyPath)) == 0o600)
    }

    @Test("importKeyFile and listKeys handle passphrase-protected private keys without sibling .pub")
    func importAndListPassphraseProtectedKeysWithoutPub() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("source", isDirectory: true)
        let destDir = root.appendingPathComponent("ssh", isDirectory: true)

        // 1. OpenSSH passphrase-protected key without .pub
        let openSSHKey = try SSHKeyManager.generateKeyPair(
            name: "enc_openssh",
            algorithm: .ed25519,
            comment: "enc@aether",
            passphrase: "correct-horse-battery-staple",
            in: srcDir
        )
        try FileManager.default.removeItem(atPath: openSSHKey.publicKeyPath)

        let importedOpenSSH = try SSHKeyManager.importKeyFile(
            from: URL(fileURLWithPath: openSSHKey.privateKeyPath),
            named: "enc_openssh_imported",
            in: destDir
        )
        #expect(importedOpenSSH.name == "enc_openssh_imported")
        #expect(importedOpenSSH.fingerprint.hasPrefix("SHA256:"))
        #expect(importedOpenSSH.fingerprint == KnownHostsManager.formattedFingerprint(openSSHKey.publicKeyContent))
        #expect(try posixPermissions(at: URL(fileURLWithPath: importedOpenSSH.privateKeyPath)) == 0o600)

        // 2. Legacy PEM passphrase-protected RSA key without .pub (ssh-keygen -lf cannot read without passphrase)
        let pemPrivURL = srcDir.appendingPathComponent("enc_pem_rsa")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-m", "PEM", "-t", "rsa", "-b", "2048", "-N", "pem-secret-123", "-C", "pem@aether", "-f", pemPrivURL.path, "-q"]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
        try FileManager.default.removeItem(at: srcDir.appendingPathComponent("enc_pem_rsa.pub"))

        let importedPEM = try SSHKeyManager.importKeyFile(
            from: pemPrivURL,
            named: "enc_pem_imported",
            in: destDir
        )
        #expect(importedPEM.name == "enc_pem_imported")
        #expect(try posixPermissions(at: URL(fileURLWithPath: importedPEM.privateKeyPath)) == 0o600)

        let listed = SSHKeyManager.listKeys(in: destDir)
        let listedNames = Set(listed.map(\.name))
        #expect(listedNames == ["enc_openssh_imported", "enc_pem_imported"])
    }

    @Test("importKeyFile rejects symlinks, >64 KiB files, non-key files, invalid names, and destination conflicts")
    func importKeyRejectsInvalidInputsAndConflicts() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("source", isDirectory: true)
        let destDir = root.appendingPathComponent("ssh", isDirectory: true)
        let generated = try SSHKeyManager.generateKeyPair(
            name: "valid_key",
            algorithm: .ed25519,
            comment: "valid@aether",
            passphrase: "",
            in: srcDir
        )
        let validURL = URL(fileURLWithPath: generated.privateKeyPath)

        // Symlink source
        let symlinkURL = srcDir.appendingPathComponent("symlink_key")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validURL)
        #expect(throws: TransferError.self) {
            _ = try SSHKeyManager.importKeyFile(from: symlinkURL, named: "from_symlink", in: destDir)
        }

        // File > 64 KiB
        let oversizedURL = srcDir.appendingPathComponent("oversized_key")
        let validContent = try String(contentsOf: validURL, encoding: .utf8)
        let oversizedContent = validContent + String(repeating: "A", count: 65 * 1024)
        try oversizedContent.write(to: oversizedURL, atomically: true, encoding: .utf8)
        #expect(throws: TransferError.self) {
            _ = try SSHKeyManager.importKeyFile(from: oversizedURL, named: "oversized", in: destDir)
        }

        // Missing -----BEGIN ... PRIVATE KEY----- header
        let notAKeyURL = srcDir.appendingPathComponent("not_a_key")
        try "-----BEGIN PUBLIC KEY-----\nAAAAB3NzaC1yc2E=\n-----END PUBLIC KEY-----\n"
            .write(to: notAKeyURL, atomically: true, encoding: .utf8)
        #expect(throws: TransferError.self) {
            _ = try SSHKeyManager.importKeyFile(from: notAKeyURL, named: "not_a_key", in: destDir)
        }

        // Invalid names
        for badName in ["", " ", ".", "..", "sub/key", "../escape", "bad..name", "bad.pub"] {
            #expect(throws: TransferError.self) {
                _ = try SSHKeyManager.importKeyFile(from: validURL, named: badName, in: destDir)
            }
        }

        // Conflict when destination already exists
        _ = try SSHKeyManager.importKeyFile(from: validURL, named: "existing_key", in: destDir)
        #expect(throws: TransferError.self) {
            do {
                _ = try SSHKeyManager.importKeyFile(from: validURL, named: "existing_key", in: destDir)
            } catch let error as TransferError {
                if case .conflict(let name) = error {
                    #expect(name == "existing_key")
                } else {
                    Issue.record("Expected TransferError.conflict, got \(error)")
                }
                throw error
            }
        }
    }

    @Test("readPrivateKeyContent reads regular key cleanly and deleteKeyPair removes key + .pub while rejecting symlinks")
    func readAndDeleteKeyPair() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sshDir = root.appendingPathComponent("ssh", isDirectory: true)
        let item = try SSHKeyManager.generateKeyPair(
            name: "deletable_key",
            algorithm: .ed25519,
            comment: "del@aether",
            passphrase: "",
            in: sshDir
        )

        let content = try SSHKeyManager.readPrivateKeyContent(at: URL(fileURLWithPath: item.privateKeyPath))
        #expect(content.contains("-----BEGIN OPENSSH PRIVATE KEY-----"))

        // Symlink must be rejected by readPrivateKeyContent
        let linkURL = root.appendingPathComponent("key_link")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: URL(fileURLWithPath: item.privateKeyPath))
        #expect(throws: TransferError.self) {
            _ = try SSHKeyManager.readPrivateKeyContent(at: linkURL)
        }

        // Symlink item must be rejected by deleteKeyPair without deleting target
        let symlinkItem = SSHKeyPairItem(
            name: "key_link",
            privateKeyPath: linkURL.path,
            publicKeyPath: "",
            publicKeyContent: ""
        )
        #expect(throws: TransferError.self) {
            try SSHKeyManager.deleteKeyPair(symlinkItem)
        }
        #expect(FileManager.default.fileExists(atPath: item.privateKeyPath))

        // Real key pair deletion removes both private key and .pub
        try SSHKeyManager.deleteKeyPair(item)
        #expect(!FileManager.default.fileExists(atPath: item.privateKeyPath))
        #expect(!FileManager.default.fileExists(atPath: item.publicKeyPath))
        #expect(SSHKeyManager.listKeys(in: sshDir).isEmpty)
    }

    // MARK: - FileSelectionCopyFormatter

    @Test("FileSelectionCopyFormatter formats single and multi-select paths with newlines")
    func copyPathsFormatting() {
        #expect(FileSelectionCopyFormatter.copyPaths(for: []) == "")

        let single = [
            FileEntry(name: "app.swift", path: "/Users/dev/project/app.swift", isDirectory: false)
        ]
        #expect(FileSelectionCopyFormatter.copyPaths(for: single) == "/Users/dev/project/app.swift")

        let multi = [
            FileEntry(name: "src", path: "/var/www/src", isDirectory: true),
            FileEntry(name: "index.html", path: "/var/www/index.html", isDirectory: false),
            FileEntry(name: "my file.txt", path: "/var/www/my file.txt", isDirectory: false)
        ]
        #expect(
            FileSelectionCopyFormatter.copyPaths(for: multi)
                == "/var/www/src\n/var/www/index.html\n/var/www/my file.txt"
        )
    }

    @Test("FileSelectionCopyFormatter formats local file:// URLs and remote WebURLMapper / non-secret protocol URLs")
    func copyURLsFormattingAndRedaction() {
        // Local entries -> file:// URLs
        let localEntries = [
            FileEntry(name: "report 2026.pdf", path: "/Users/alice/Documents/report 2026.pdf", isDirectory: false),
            FileEntry(name: "assets", path: "/Users/alice/Documents/assets", isDirectory: true)
        ]
        #expect(
            FileSelectionCopyFormatter.copyURLs(for: localEntries, remote: false, profile: nil)
                == "file:///Users/alice/Documents/report%202026.pdf\nfile:///Users/alice/Documents/assets/"
        )

        // Remote entries with siteURL -> uses WebURLMapper.webURL
        let siteProfile = ServerProfile(
            name: "Prod Web",
            host: "sftp.example.com",
            port: 2222,
            username: "deploy",
            protocolKind: .sftp,
            initialPath: "/var/www/html",
            siteURL: "https://cdn.example.com/static/"
        )
        let remoteEntries = [
            FileEntry(name: "app.js", path: "/var/www/html/js/app.js", isDirectory: false),
            FileEntry(name: "images", path: "/var/www/html/images", isDirectory: true)
        ]
        #expect(
            FileSelectionCopyFormatter.copyURLs(for: remoteEntries, remote: true, profile: siteProfile)
                == "https://cdn.example.com/static/js/app.js\nhttps://cdn.example.com/static/images/"
        )

        // Remote entries without siteURL -> non-secret protocol URL with zero password/userinfo leaked
        let sftpProfile = ServerProfile(
            name: "SFTP",
            host: "files.example.com",
            port: 2222,
            username: "secret-user",
            protocolKind: .sftp,
            initialPath: "/srv"
        )
        let sftpResult = FileSelectionCopyFormatter.copyURLs(
            for: [
                FileEntry(name: "a.txt", path: "/srv/a.txt", isDirectory: false),
                FileEntry(name: "sub", path: "/srv/sub", isDirectory: true)
            ],
            remote: true,
            profile: sftpProfile
        )
        #expect(sftpResult == "sftp://files.example.com:2222/srv/a.txt\nsftp://files.example.com:2222/srv/sub/")
        #expect(!sftpResult.contains("secret-user"))
        #expect(!sftpResult.contains("@"))

        // Unsafe siteURL containing userinfo must NOT leak credentials; falls back to safe protocol URL
        let leakySiteProfile = ServerProfile(
            name: "Leaky",
            host: "files.example.com",
            port: 22,
            username: "deploy",
            protocolKind: .sftp,
            initialPath: "/srv",
            siteURL: "https://admin:supersecret@cdn.example.com"
        )
        let sanitizedResult = FileSelectionCopyFormatter.copyURLs(
            for: [FileEntry(name: "a.txt", path: "/srv/a.txt", isDirectory: false)],
            remote: true,
            profile: leakySiteProfile
        )
        #expect(sanitizedResult == "sftp://files.example.com:22/srv/a.txt")
        #expect(!sanitizedResult.contains("supersecret"))
        #expect(!sanitizedResult.contains("admin"))
        #expect(!sanitizedResult.contains("@"))
    }
}
