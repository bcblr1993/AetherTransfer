import Foundation
import Testing
@testable import AetherTransferCore

@Suite("Transmit v0.5.0 Core Parity Tests")
struct TransmitV5CoreTests {
    @Test("TransferConflictMatrix file and folder decisions cover all Transmit 5 policies")
    func conflictMatrixDecisions() throws {
        var matrix = TransferConflictMatrix(
            uploadFile: .keepBoth,
            uploadFolder: .merge,
            downloadFile: .resume,
            downloadFolder: .replace,
            continueAfterError: false
        )

        let existing = ["report.pdf", "report (1).pdf", "assets"]
        #expect(
            TransferConflictMatrix.resolveFileConflict(
                name: "report.pdf",
                existingNames: existing,
                policy: matrix.filePolicy(for: .upload)
            ) == .keepBoth(targetName: "report (2).pdf")
        )
        #expect(
            TransferConflictMatrix.resolveFileConflict(
                name: "report.pdf",
                existingNames: existing,
                policy: matrix.filePolicy(for: .download)
            ) == .resume(targetName: "report.pdf")
        )
        #expect(
            TransferConflictMatrix.resolveFileConflict(
                name: "new.pdf",
                existingNames: existing,
                policy: .ask
            ) == .replace(targetName: "new.pdf")
        )
        #expect(
            TransferConflictMatrix.resolveFolderConflict(
                name: "assets",
                existingNames: existing,
                policy: matrix.folderPolicy(for: .upload)
            ) == .merge
        )
        #expect(
            TransferConflictMatrix.resolveFolderConflict(
                name: "assets",
                existingNames: existing,
                policy: matrix.folderPolicy(for: .download)
            ) == .replace
        )

        let data = try JSONEncoder().encode(matrix)
        let decoded = try JSONDecoder().decode(TransferConflictMatrix.self, from: data)
        #expect(decoded == matrix)
        matrix.continueAfterError = true
        #expect(decoded.continueAfterError == false)
    }

    @Test("ServerProfile decodes legacy bookmarks without iconName or useDockSend and preserves new fields")
    func serverProfileBackwardsCompatibility() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "Legacy Node",
          "host": "10.0.0.5",
          "port": 22,
          "username": "deploy",
          "protocolKind": "sftp"
        }
        """
        let decoded = try JSONDecoder().decode(ServerProfile.self, from: Data(legacyJSON.utf8))
        #expect(decoded.iconName == "")
        #expect(decoded.useDockSend == false)
        #expect(ServerIconPreset.allCases.count >= 12)

        var updated = decoded
        updated.iconName = ServerIconPreset.cloud.rawValue
        updated.useDockSend = true
        let reencoded = try JSONDecoder().decode(ServerProfile.self, from: try JSONEncoder().encode(updated))
        #expect(reencoded.iconName == "cloud.fill")
        #expect(reencoded.useDockSend == true)
    }

    @Test("TabSessionManager supports duplicateTab and closeOtherTabs")
    func tabDuplicationAndCloseOthers() {
        var manager = TabSessionManager(initialLocalPath: "/tmp")
        let firstId = manager.activeTabId
        let profileId = UUID()
        manager.updateActiveTab(localPath: "/Users/test", remotePath: "/var/www", profileId: profileId, profileName: "Prod")

        let dupId = manager.duplicateTab(id: firstId)
        #expect(dupId != nil)
        #expect(manager.tabs.count == 2)
        #expect(manager.activeTabId == dupId)
        #expect(manager.activeTab?.remotePath == "/var/www")
        #expect(manager.activeTab?.connectedProfileId == profileId)

        let extraId = manager.createTab(title: "Third", localPath: "/tmp")
        #expect(manager.tabs.count == 3)

        manager.closeOtherTabs(keeping: extraId)
        #expect(manager.tabs.count == 1)
        #expect(manager.activeTabId == extraId)
    }

    @Test("CertificateInspector reports pinned SSH host key for SFTP and plaintext warning for FTP")
    func certificateInspectorSFTPAndFTP() async throws {
        let fakeHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK02N2lN5k6Q1S2Y3J4F5P6R7T8U9V0W1X2Y3Z4A5B6C"
        let sftp = ServerProfile(
            name: "SFTP Host",
            host: "sftp.example.com",
            username: "deploy",
            protocolKind: .sftp,
            trustedHostKey: fakeHostKey
        )
        let sftpInfo = try await CertificateInspector.inspect(profile: sftp)
        #expect(sftpInfo.isSSH)
        #expect(!sftpInfo.isTLS)
        #expect(sftpInfo.isTrusted)
        #expect(sftpInfo.sha256Fingerprint.hasPrefix("SHA256:"))

        let ftp = ServerProfile(name: "Plain FTP", host: "ftp.example.com", username: "anon", protocolKind: .ftp)
        let ftpInfo = try await CertificateInspector.inspect(profile: ftp)
        #expect(!ftpInfo.isTLS)
        #expect(!ftpInfo.isSSH)
        #expect(!ftpInfo.isTrusted)
    }
}
