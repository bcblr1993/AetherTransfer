import Foundation
import Testing
@testable import AetherTransferCore

@Suite("Transmit v0.8.0 Folders, Quick Connect Protocol & History Clear")
struct TransmitV8IntegrationTests {

    @Test("ServerFolderManager creates, renames, deletes folders and persists in UserDefaults")
    func serverFolderLifecycleAndPersistence() {
        let suiteName = "com.aethernative.AetherTransfer.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var folders = ServerFolderManager.loadFolders(defaults: defaults)
        #expect(folders.isEmpty)

        // Create folders (including ignoring blank / reserved ungrouped)
        #expect(ServerFolderManager.addFolder("   ", folders: &folders) == nil)
        #expect(ServerFolderManager.addFolder("未分组", folders: &folders) == nil)
        #expect(ServerFolderManager.addFolder("Production", folders: &folders) == "Production")
        #expect(ServerFolderManager.addFolder("Staging", folders: &folders) == "Staging")
        #expect(ServerFolderManager.addFolder("Production", folders: &folders) == "Production")

        ServerFolderManager.saveFolders(folders, defaults: defaults)
        let reloaded = ServerFolderManager.loadFolders(defaults: defaults)
        #expect(reloaded == ["Production", "Staging"])

        var profiles = [
            ServerProfile(name: "Web 1", group: "Production", host: "web1.example.com"),
            ServerProfile(name: "Web 2", group: "Production", host: "web2.example.com"),
            ServerProfile(name: "Localhost", group: "", host: "localhost")
        ]

        // Merged groups keeps empty custom folder "Staging" when includeEmptyCustomFolders is true
        let merged = ServerFolderManager.mergedGroups(
            profiles: profiles,
            customFolders: reloaded,
            includeEmptyCustomFolders: true
        )
        #expect(merged.named.map(\.groupName) == ["Production", "Staging"])
        #expect(merged.named[0].profiles.count == 2)
        #expect(merged.named[1].profiles.isEmpty)
        #expect(merged.ungrouped.map(\.name) == ["Localhost"])

        // Rename "Production" -> "Client Sites" moves both profiles cleanly
        let renamed = ServerFolderManager.renameFolder(
            from: "Production",
            to: "Client Sites",
            folders: &folders,
            profiles: &profiles
        )
        #expect(renamed)
        #expect(folders == ["Client Sites", "Staging"])
        #expect(profiles[0].group == "Client Sites")
        #expect(profiles[1].group == "Client Sites")
        #expect(profiles[2].group == "")

        // Delete "Client Sites" moves profiles cleanly to ungrouped ("")
        let deleted = ServerFolderManager.deleteFolder(
            "Client Sites",
            folders: &folders,
            profiles: &profiles
        )
        #expect(deleted)
        #expect(folders == ["Staging"])
        #expect(profiles.allSatisfy { $0.group.isEmpty })
    }

    @Test("QuickConnectPreferences persists and restores TransferProtocol via UserDefaults")
    func quickConnectProtocolPersistence() {
        let suiteName = "com.aethernative.AetherTransfer.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(QuickConnectPreferences.lastProtocolKey == "com.aethernative.AetherTransfer.lastQuickConnectProtocol")
        #expect(QuickConnectPreferences.loadLastProtocol(defaults: defaults) == .sftp)

        for proto in TransferProtocol.allCases {
            QuickConnectPreferences.saveLastProtocol(proto, defaults: defaults)
            #expect(QuickConnectPreferences.loadLastProtocol(defaults: defaults) == proto)
        }
    }

    @Test("ConnectionHistoryStore.clear removes all persisted history entries")
    func connectionHistoryClearRemovesEntries() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aether-v8-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConnectionHistoryStore(directory: tempDir)
        try await store.record(ConnectionHistoryEntry(
            name: "Prod SFTP",
            host: "prod.example.com",
            port: 22,
            username: "deploy",
            protocolKind: .sftp
        ))
        #expect(await store.load().count == 1)

        try await store.clear()
        #expect(await store.load().isEmpty)
    }
}
