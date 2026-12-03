import AppKit
import Combine
import Foundation
import SwiftUI
import AetherTransferCore

// MARK: - V7 UI Store Attached Weakly per Workspace

@MainActor
private final class TransmitV7UIRegistry {
    private final class WeakBox {
        weak var workspace: Workspace?
        let store: TransmitV7UIStore

        init(workspace: Workspace, store: TransmitV7UIStore) {
            self.workspace = workspace
            self.store = store
        }
    }

    static let shared = TransmitV7UIRegistry()
    private var entries: [ObjectIdentifier: WeakBox] = [:]

    func store(for workspace: Workspace) -> TransmitV7UIStore {
        let key = ObjectIdentifier(workspace)
        if let existing = entries[key], existing.workspace === workspace {
            return existing.store
        }
        entries = entries.filter { $0.value.workspace != nil }
        let store = TransmitV7UIStore(workspace: workspace)
        entries[key] = WeakBox(workspace: workspace, store: store)
        return store
    }
}

enum PendingPostConnectAutomation: Sendable {
    case sync(
        profileID: UUID,
        remotePath: String?,
        direction: SyncDirection,
        rule: SyncComparisonRule,
        deleteOrphans: Bool,
        options: SyncOptions
    )
    case search(profileID: UUID, remotePath: String?, query: String)
    case download(profileID: UUID, remotePath: String, localDirectory: String)

    var profileID: UUID {
        switch self {
        case .sync(let profileID, _, _, _, _, _): return profileID
        case .search(let profileID, _, _): return profileID
        case .download(let profileID, _, _): return profileID
        }
    }
}

@MainActor
final class TransmitV7UIStore: ObservableObject {
    weak var workspace: Workspace?

    // Recursive Search
    @Published var showRecursiveSearch: Bool = false
    @Published var recursiveSearchRemote: Bool = false
    @Published var recursiveSearchResults: [SearchResultItem] = []
    @Published var isRecursiveSearching: Bool = false
    @Published var recursiveSearchProgressCount: Int = 0
    @Published var recursiveSearchError: String?
    @Published var recursiveSearchRootOverride: String?
    @Published var recursiveSearchInitialQuery: String = ""
    var recursiveSearchTask: Task<Void, Never>?
    var recursiveSearchGeneration = UUID()

    // Sync Presets & Startup / Multi-window Lifecycle
    @Published var activeSyncPresetID: UUID?
    var didApplyStartupBehavior: Bool = false
    var pendingAutomation: PendingPostConnectAutomation?

    private var cancellables: Set<AnyCancellable> = []

    init(workspace: Workspace) {
        self.workspace = workspace

        // Forward store updates to Workspace observers so views reading via `workspace` stay in sync.
        self.objectWillChange
            .sink { [weak workspace] _ in
                workspace?.objectWillChange.send()
            }
            .store(in: &cancellables)

        workspace.$localPath
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { newPath in
                let trimmed = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    FilesPreferencesStore.shared.lastLocalPath = trimmed
                }
            }
            .store(in: &cancellables)

        workspace.$loadingRemote
            .combineLatest(workspace.$connecting, workspace.$connectedProfile, workspace.$error)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                self?.workspace?.processPendingAutomationIfReady()
            }
            .store(in: &cancellables)
    }
}

// MARK: - Workspace Extension for Transmit v7 Capabilities

extension Workspace {
    var v7UIStore: TransmitV7UIStore {
        TransmitV7UIRegistry.shared.store(for: self)
    }

    var syncPresetStore: SyncPresetStore {
        SyncPresetStore.shared
    }

    // MARK: - 1. Recursive Search State & Actions

    var showRecursiveSearch: Bool {
        get { v7UIStore.showRecursiveSearch }
        set {
            v7UIStore.showRecursiveSearch = newValue
            if !newValue {
                cancelRecursiveSearch()
            }
        }
    }

    var recursiveSearchRemote: Bool {
        get { v7UIStore.recursiveSearchRemote }
        set { v7UIStore.recursiveSearchRemote = newValue }
    }

    var recursiveSearchResults: [SearchResultItem] {
        get { v7UIStore.recursiveSearchResults }
        set { v7UIStore.recursiveSearchResults = newValue }
    }

    var isRecursiveSearching: Bool {
        get { v7UIStore.isRecursiveSearching }
        set { v7UIStore.isRecursiveSearching = newValue }
    }

    var recursiveSearchProgressCount: Int {
        get { v7UIStore.recursiveSearchProgressCount }
        set { v7UIStore.recursiveSearchProgressCount = newValue }
    }

    var recursiveSearchTask: Task<Void, Never>? {
        get { v7UIStore.recursiveSearchTask }
        set { v7UIStore.recursiveSearchTask = newValue }
    }

    var recursiveSearchDraftRows: [RecursiveSearchDraftRow] {
        recursiveSearchResults.map { item in
            RecursiveSearchDraftRow(
                id: item.id,
                entry: item.entry,
                parentPath: item.parentPath,
                relativePath: item.relativePath,
                isRemote: item.isRemote
            )
        }
    }

    var activeRecursiveSearchLocalRoot: String {
        if !recursiveSearchRemote, let override = v7UIStore.recursiveSearchRootOverride, !override.isEmpty {
            return override
        }
        return localPath
    }

    var activeRecursiveSearchRemoteRoot: String? {
        guard connectedProfile != nil else { return nil }
        if recursiveSearchRemote, let override = v7UIStore.recursiveSearchRootOverride, !override.isEmpty {
            return override
        }
        return remotePath
    }

    func openRecursiveSearch(
        remote: Bool? = nil,
        rootPath: String? = nil,
        initialQuery: String = "",
        autoStart: Bool = false
    ) {
        let canUseRemote = connectedProfile != nil
        let targetRemote = (remote ?? focusedPaneRole.isRemote) && canUseRemote

        cancelRecursiveSearch()
        recursiveSearchRemote = targetRemote
        v7UIStore.recursiveSearchRootOverride = rootPath
        v7UIStore.recursiveSearchInitialQuery = initialQuery
        v7UIStore.recursiveSearchError = nil
        recursiveSearchResults = []
        recursiveSearchProgressCount = 0
        showRecursiveSearch = true

        if autoStart {
            let options = RecursiveSearchFilterOptions(
                scope: targetRemote ? .remote : .local,
                query: initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            startRecursiveSearch(options: options)
        }
    }

    func startRecursiveSearch(options: RecursiveSearchFilterOptions) {
        cancelRecursiveSearch()

        let generation = UUID()
        v7UIStore.recursiveSearchGeneration = generation
        recursiveSearchRemote = (options.scope == .remote)
        recursiveSearchResults = []
        recursiveSearchProgressCount = 0
        v7UIStore.recursiveSearchError = nil
        isRecursiveSearching = true

        let criteria = SearchCriteria(
            query: options.query,
            caseSensitive: options.caseSensitive,
            includeDirectories: options.includeFolders,
            includeHidden: options.includeHidden,
            minBytes: options.minBytes,
            maxBytes: options.maxBytes,
            modifiedWithinSeconds: options.modifiedWithinSeconds
        )

        if options.scope == .remote {
            guard let activeClient = client else {
                isRecursiveSearching = false
                v7UIStore.recursiveSearchError = L10n.tr("请先连接远程服务器。", "Connect to a remote server first.")
                return
            }
            let root = activeRecursiveSearchRemoteRoot ?? remotePath
            rulesAndTranscriptStore.appendTranscript(
                for: activeClient.profile,
                category: .command,
                message: "Recursive remote search in \(root) query=\"\(options.query)\""
            )
            recursiveSearchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = RecursiveSearchEngine.searchRemote(rootPath: root, criteria: criteria) { dirPath in
                    try await activeClient.list(dirPath)
                }
                await self.consumeRecursiveSearchStream(stream, generation: generation)
            }
        } else {
            let root = activeRecursiveSearchLocalRoot
            rulesAndTranscriptStore.appendTranscript(
                for: nil,
                category: .command,
                message: "Recursive local search in \(root) query=\"\(options.query)\""
            )
            recursiveSearchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let stream = RecursiveSearchEngine.searchLocal(rootPath: root, criteria: criteria)
                await self.consumeRecursiveSearchStream(stream, generation: generation)
            }
        }
    }

    private func consumeRecursiveSearchStream(
        _ stream: AsyncThrowingStream<SearchResultItem, Error>,
        generation: UUID
    ) async {
        do {
            for try await item in stream {
                guard !Task.isCancelled, v7UIStore.recursiveSearchGeneration == generation else {
                    return
                }
                recursiveSearchResults.append(item)
                recursiveSearchProgressCount = recursiveSearchResults.count
            }
            if v7UIStore.recursiveSearchGeneration == generation {
                isRecursiveSearching = false
                recursiveSearchTask = nil
            }
        } catch is CancellationError {
            if v7UIStore.recursiveSearchGeneration == generation {
                isRecursiveSearching = false
                recursiveSearchTask = nil
            }
        } catch {
            if v7UIStore.recursiveSearchGeneration == generation {
                isRecursiveSearching = false
                recursiveSearchTask = nil
                v7UIStore.recursiveSearchError = error.localizedDescription
            }
        }
    }

    func cancelRecursiveSearch() {
        v7UIStore.recursiveSearchGeneration = UUID()
        recursiveSearchTask?.cancel()
        recursiveSearchTask = nil
        isRecursiveSearching = false
    }

    func jumpToSearchResult(_ row: RecursiveSearchDraftRow) {
        let item = SearchResultItem(
            id: row.id,
            entry: row.entry,
            parentPath: row.parentPath,
            relativePath: row.relativePath,
            isRemote: row.isRemote
        )
        jumpToSearchResult(item)
    }

    func jumpToSearchResult(_ item: SearchResultItem) {
        showRecursiveSearch = false
        let targetParent = item.parentPath.isEmpty
            ? (item.isRemote ? RemotePath.parent(item.entry.path) : URL(fileURLWithPath: item.entry.path).deletingLastPathComponent().path)
            : item.parentPath

        if item.isRemote {
            if layout.leftPaneSource == .primaryRemote {
                layout.activePaneSide = .left
            } else {
                layout.rightPaneSource = .primaryRemote
                layout.activePaneSide = .right
            }
            navigateRemote(to: targetParent)
        } else {
            layout.leftPaneSource = .local
            layout.activePaneSide = .left
            navigateLocal(to: targetParent)
        }
    }

    func quickLookSearchResult(_ row: RecursiveSearchDraftRow) {
        previewItem(row.entry, remote: row.isRemote)
    }

    func quickLookSearchResult(_ item: SearchResultItem) {
        previewItem(item.entry, remote: item.isRemote)
    }

    func transferSearchResult(_ row: RecursiveSearchDraftRow) {
        let item = SearchResultItem(
            id: row.id,
            entry: row.entry,
            parentPath: row.parentPath,
            relativePath: row.relativePath,
            isRemote: row.isRemote
        )
        transferSearchResult(item)
    }

    func transferSearchResult(_ item: SearchResultItem) {
        if item.isRemote {
            download([item.entry], to: localPath)
        } else {
            upload([item.entry], to: remotePath)
        }
    }

    // MARK: - 2. Transfer Without Rules

    var canTransferSelectionWithoutRules: Bool {
        guard connectedProfile != nil else { return false }
        let role = focusedPaneRole
        switch role {
        case .leftLocal, .primaryRemote, .secondLocal:
            return !resolvedSelectionEntries(for: role).isEmpty
        case .secondRemote:
            return false
        }
    }

    func transferSelectionWithoutRules() {
        let role = focusedPaneRole
        let entries = resolvedSelectionEntries(for: role)
        guard !entries.isEmpty else { return }
        switch role {
        case .leftLocal, .secondLocal:
            upload(entries, bypassingRules: true)
        case .primaryRemote:
            download(entries, bypassingRules: true)
        case .secondRemote:
            break
        }
    }

    // MARK: - 3. WebURLMapper Browser Preview & Copy Web URL

    func webURL(for entry: FileEntry, remote: Bool, role: BrowserPaneRole? = nil) -> URL? {
        guard remote else { return nil }
        let resolvedProfile: ServerProfile?
        switch role {
        case .secondRemote:
            resolvedProfile = layout.secondRemoteProfile
        case .primaryRemote, .none:
            resolvedProfile = connectedProfile
        case .leftLocal, .secondLocal:
            resolvedProfile = nil
        }
        guard let profile = resolvedProfile else { return nil }
        let targetPath: String
        if entry.isDirectory && !entry.path.hasSuffix("/") {
            targetPath = entry.path + "/"
        } else {
            targetPath = entry.path
        }
        return WebURLMapper.webURL(forRemotePath: targetPath, profile: profile)
    }

    func previewInBrowser(_ entry: FileEntry) {
        let isRemote = isRemoteEntry(entry) || (focusedPaneRole.isRemote && remoteFiles.contains(where: { $0.id == entry.id }))
        previewInBrowser(entry, remote: isRemote)
    }

    var canPreviewSelectedInBrowser: Bool {
        let role = focusedPaneRole
        guard let entry = resolvedSelectionEntries(for: role).first else { return false }
        return canPreviewInBrowser(entry, remote: role.isRemote)
    }

    func previewSelectedInBrowser() {
        let role = focusedPaneRole
        guard let entry = resolvedSelectionEntries(for: role).first else { return }
        if role == .secondRemote {
            guard let webURL = webURL(for: entry, remote: true, role: .secondRemote) else {
                self.error = L10n.tr(
                    "当前服务器未配置有效的站点 Web URL (siteURL) 或 WebDAV 地址，无法在浏览器中预览。",
                    "No valid Site Web URL or WebDAV endpoint is configured for this server bookmark."
                )
                return
            }
            NSWorkspace.shared.open(webURL)
            return
        }
        previewInBrowser(entry, remote: role.isRemote)
    }

    func copyWebURL(_ entry: FileEntry, remote: Bool = true, role: BrowserPaneRole? = nil) {
        guard let url = webURL(for: entry, remote: remote, role: role) else {
            self.error = L10n.tr(
                "当前服务器未配置有效的站点 Web URL (siteURL) 或 WebDAV 地址。",
                "No valid Site Web URL or WebDAV endpoint is configured for this server bookmark."
            )
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        flashNotice(L10n.tr("已复制 Web URL", "Copied Web URL"))
    }

    // MARK: - 4. Custom Places Store Pinning

    func addFolderToPlaces(_ entry: FileEntry?, remote: Bool, role: BrowserPaneRole? = nil) {
        let targetRole = role ?? focusedPaneRole
        let rawPath: String
        if let entry {
            if entry.isDirectory {
                rawPath = entry.path
            } else if remote {
                rawPath = RemotePath.parent(entry.path)
            } else {
                rawPath = URL(fileURLWithPath: entry.path).deletingLastPathComponent().path
            }
        } else {
            rawPath = currentPath(for: targetRole, layout: layout)
        }

        let trimmedPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return }

        let normalized = RemotePath.normalize(trimmedPath)
        let profileId: UUID? = remote
            ? (targetRole == .secondRemote ? layout.secondRemoteProfile?.id : connectedProfile?.id)
            : nil

        let displayName: String = {
            if let entry, entry.isDirectory, !entry.name.isEmpty {
                return entry.name
            }
            let last = (normalized as NSString).lastPathComponent
            return last.isEmpty ? "/" : last
        }()

        let alreadyExists = layout.customPlaces.contains { place in
            RemotePath.normalize(place.path) == normalized &&
            place.isRemote == remote &&
            place.profileId == profileId
        }
        if alreadyExists {
            flashNotice(L10n.tr("常用位置中已存在：\(displayName)", "Already in Places: \(displayName)"))
            return
        }

        layout.pinCustomPlace(name: displayName, path: normalized, isRemote: remote, profileId: profileId)
        flashNotice(L10n.tr("已添加到常用位置：\(displayName)", "Added to Places: \(displayName)"))
    }

    func addSelectedToPlaces() {
        let role = focusedPaneRole
        let selected = resolvedSelectionEntries(for: role).first
        addFolderToPlaces(selected, remote: role.isRemote, role: role)
    }

    // MARK: - 5. Duplicate Server (Non-Secret Fields Only)

    func duplicateServer(_ profile: ServerProfile) {
        var copy = profile
        copy.id = UUID()
        let baseName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = baseName.isEmpty ? profile.host : baseName
        copy.name = "\(label) Copy"

        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles.insert(copy, at: index + 1)
        } else {
            profiles.append(copy)
        }
        selectedServer = copy.id
        persist()
        flashNotice(L10n.tr("已复制服务器配置：\(copy.name)", "Duplicated server: \(copy.name)"))
    }

    // MARK: - 6. Startup Behavior & Multi-Window Launch

    func applyStartupBehaviorIfNeeded() {
        guard !v7UIStore.didApplyStartupBehavior else { return }
        v7UIStore.didApplyStartupBehavior = true

        let prefs = FilesPreferencesStore.shared
        switch prefs.startupBehavior {
        case .showServersLaunchpad:
            break

        case .openLastLocalFolder:
            let candidate = prefs.lastLocalPath.trimmingCharacters(in: .whitespacesAndNewlines)
            var isDir: ObjCBool = false
            if !candidate.isEmpty,
               FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir),
               isDir.boolValue {
                let normalizedTarget = URL(fileURLWithPath: candidate).standardizedFileURL.path
                let normalizedCurrent = URL(fileURLWithPath: localPath).standardizedFileURL.path
                if normalizedTarget != normalizedCurrent {
                    navigateLocal(to: normalizedTarget)
                }
            }
            prefs.lastLocalPath = localPath

        case .autoConnectFavorite:
            guard let favoriteID = prefs.startupFavoriteServerID,
                  let profile = profiles.first(where: { $0.id == favoriteID }) else {
                return
            }
            connectSaved(profile)
        }
    }

    func applyWindowLaunchRequest(_ request: WindowLaunchRequest?) {
        // Secondary windows should not trigger primary-window startup auto-connect behavior.
        v7UIStore.didApplyStartupBehavior = true
        guard let request else { return }

        if let local = request.initialLocalPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !local.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: local, isDirectory: &isDir), isDir.boolValue {
                navigateLocal(to: local)
            }
        }

        if let serverID = request.favoriteServerID,
           var profile = profiles.first(where: { $0.id == serverID }) {
            if let remote = request.initialRemotePath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !remote.isEmpty,
               (try? RemotePath.validate(remote)) != nil {
                profile.initialPath = RemotePath.normalize(remote)
            }
            layout.rightPaneSource = .primaryRemote
            connectSaved(profile)
        }
    }

    func moveTabToNewWindow(_ tabID: UUID, openWindow: (WindowLaunchRequest) -> Void) {
        if tabID == tabManager.activeTabId {
            tabManager.updateActiveTab(
                localPath: localPath,
                remotePath: remotePath,
                profileId: connectedProfile?.id,
                profileName: connectedProfile.map { $0.name.isEmpty ? $0.host : $0.name }
            )
        }
        guard let tab = tabManager.tabs.first(where: { $0.id == tabID }) else { return }
        let request = WindowLaunchRequest(
            favoriteServerID: tab.connectedProfileId,
            initialLocalPath: tab.localPath,
            initialRemotePath: tab.connectedProfileId != nil ? tab.remotePath : nil,
            detachedTabTitle: tab.title
        )
        openWindow(request)
        if tabManager.tabs.count > 1 {
            closeTab(tabID)
        }
    }

    // MARK: - 7. Sync Presets & Automation Routing

    @discardableResult
    func saveCurrentSyncPreset(
        name: String,
        localPath: String,
        remotePath: String,
        direction: SyncDirection,
        compareMode: SyncCompareMode,
        deleteOrphans: Bool,
        options: SyncOptions
    ) -> SyncPreset? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        guard let serverID = connectedProfile?.id ?? selectedServer else {
            self.error = L10n.tr(
                "请先连接或选择一个服务器书签后再保存同步预设。",
                "Connect to or select a server bookmark before saving a sync preset."
            )
            return nil
        }

        let resolvedLocal = localPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? self.localPath
            : localPath
        let resolvedRemote = RemotePath.normalize(remotePath.isEmpty ? self.remotePath : remotePath)

        let preset = SyncPreset(
            name: trimmedName,
            favoriteServerID: serverID,
            localPath: resolvedLocal,
            remotePath: resolvedRemote,
            direction: direction,
            compareMode: compareMode,
            deleteOrphans: deleteOrphans,
            options: options
        )
        syncPresetStore.add(preset)
        v7UIStore.activeSyncPresetID = preset.id
        flashNotice(L10n.tr("已保存同步预设：\(trimmedName)", "Saved sync preset: \(trimmedName)"))
        return preset
    }

    func launchSyncPreset(_ preset: SyncPreset) {
        guard let profile = profiles.first(where: { $0.id == preset.favoriteServerID }) else {
            self.error = L10n.tr(
                "找不到同步预设「\(preset.name)」关联的服务器配置。",
                "Could not find the server bookmark for sync preset \"\(preset.name)\"."
            )
            return
        }

        v7UIStore.activeSyncPresetID = preset.id

        let trimmedLocal = preset.localPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLocal.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: trimmedLocal, isDirectory: &isDir), isDir.boolValue {
                navigateLocal(to: trimmedLocal)
            }
        }

        // Always open SyncSheet in preview-first mode without auto-deleting remote files.
        let safeDeleteOrphans = false
        prepareAndLaunchSyncPreview(
            profile: profile,
            remotePath: preset.remotePath,
            direction: preset.direction,
            rule: preset.compareMode,
            deleteOrphans: safeDeleteOrphans,
            options: preset.options
        )
    }

    private func prepareAndLaunchSyncPreview(
        profile: ServerProfile,
        remotePath targetRemote: String?,
        direction: SyncDirection,
        rule: SyncComparisonRule,
        deleteOrphans: Bool,
        options: SyncOptions
    ) {
        syncDirection = direction
        syncRule = rule
        syncDeleteOrphans = deleteOrphans
        syncOptions = options

        let normalizedRemote = targetRemote.map { RemotePath.normalize($0) }
        if connectedProfile?.id == profile.id, client != nil {
            if let normalizedRemote, RemotePath.normalize(self.remotePath) != normalizedRemote {
                self.remotePath = normalizedRemote
                remoteHistory.navigateTo(normalizedRemote)
                tabManager.updateActiveTab(remotePath: normalizedRemote)
            }
            startSyncAnalysis()
            return
        }

        v7UIStore.pendingAutomation = .sync(
            profileID: profile.id,
            remotePath: normalizedRemote,
            direction: direction,
            rule: rule,
            deleteOrphans: deleteOrphans,
            options: options
        )
        var targetProfile = profile
        if let normalizedRemote {
            targetProfile.initialPath = normalizedRemote
        }
        layout.rightPaneSource = .primaryRemote
        connectSaved(targetProfile)
    }

    func handleAutomationAction(_ action: AutomationAction) {
        switch action {
        case .syncPreset(let presetID):
            guard let preset = syncPresetStore.preset(id: presetID) else {
                self.error = L10n.tr(
                    "找不到对应的同步预设 (ID: \(presetID.uuidString))。",
                    "Could not find sync preset (ID: \(presetID.uuidString))."
                )
                return
            }
            launchSyncPreset(preset)

        case .sync(let favoriteQuery, let localPath, let remotePath, let direction, let simulateOnly):
            guard let profile = findSavedProfile(matching: favoriteQuery) else {
                self.error = L10n.tr(
                    "找不到匹配的服务器配置：\(favoriteQuery)",
                    "Could not find matching server bookmark: \(favoriteQuery)"
                )
                return
            }
            if let localPath, !localPath.isEmpty {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: localPath, isDirectory: &isDir), isDir.boolValue {
                    navigateLocal(to: localPath)
                }
            }
            var options = syncOptions
            options.simulateOnly = simulateOnly
            prepareAndLaunchSyncPreview(
                profile: profile,
                remotePath: remotePath,
                direction: direction ?? .localToRemote,
                rule: syncRule,
                deleteOrphans: false,
                options: options
            )

        case .browse(let favoriteQuery, let remotePath):
            guard let profile = findSavedProfile(matching: favoriteQuery) else {
                self.error = L10n.tr(
                    "找不到匹配的服务器配置：\(favoriteQuery)",
                    "Could not find matching server bookmark: \(favoriteQuery)"
                )
                return
            }
            let normalized = RemotePath.normalize(remotePath)
            if connectedProfile?.id == profile.id, client != nil {
                layout.rightPaneSource = .primaryRemote
                navigateRemote(to: normalized)
            } else {
                var target = profile
                target.initialPath = normalized
                layout.rightPaneSource = .primaryRemote
                connectSaved(target)
            }

        case .search(let favoriteQuery, let query):
            if let favoriteQuery, !favoriteQuery.isEmpty {
                guard let profile = findSavedProfile(matching: favoriteQuery) else {
                    self.error = L10n.tr(
                        "找不到匹配的服务器配置：\(favoriteQuery)",
                        "Could not find matching server bookmark: \(favoriteQuery)"
                    )
                    return
                }
                if connectedProfile?.id == profile.id, client != nil {
                    openRecursiveSearch(remote: true, rootPath: remotePath, initialQuery: query, autoStart: true)
                } else {
                    v7UIStore.pendingAutomation = .search(
                        profileID: profile.id,
                        remotePath: profile.initialPath,
                        query: query
                    )
                    layout.rightPaneSource = .primaryRemote
                    connectSaved(profile)
                }
            } else {
                let useRemote = focusedPaneRole.isRemote && connectedProfile != nil
                openRecursiveSearch(remote: useRemote, initialQuery: query, autoStart: true)
            }

        case .download(let favoriteQuery, let remotePath, let localPath):
            guard let profile = findSavedProfile(matching: favoriteQuery) else {
                self.error = L10n.tr(
                    "找不到匹配的服务器配置：\(favoriteQuery)",
                    "Could not find matching server bookmark: \(favoriteQuery)"
                )
                return
            }
            let normalizedRemote = RemotePath.normalize(remotePath)
            let resolvedLocalDir = resolveAutomationDownloadDirectory(localPath)
            if connectedProfile?.id == profile.id, client != nil {
                enqueueAutomationDownload(remotePath: normalizedRemote, localDirectory: resolvedLocalDir)
            } else {
                v7UIStore.pendingAutomation = .download(
                    profileID: profile.id,
                    remotePath: normalizedRemote,
                    localDirectory: resolvedLocalDir
                )
                layout.rightPaneSource = .primaryRemote
                connectSaved(profile)
            }

        case .connectFavorite(let favoriteQuery):
            guard let profile = findSavedProfile(matching: favoriteQuery) else {
                self.error = L10n.tr(
                    "找不到匹配的服务器配置：\(favoriteQuery)",
                    "Could not find matching server bookmark: \(favoriteQuery)"
                )
                return
            }
            layout.rightPaneSource = .primaryRemote
            connectSaved(profile)
        }
    }

    func processPendingAutomationIfReady() {
        guard let pending = v7UIStore.pendingAutomation else { return }

        // Do not advance or clear while waiting on host-key or password verification.
        if hostChallenge != nil || passwordPrompt != nil {
            return
        }

        if let err = self.error, !err.isEmpty {
            v7UIStore.pendingAutomation = nil
            return
        }

        guard let activeProfile = connectedProfile, activeProfile.id == pending.profileID else {
            if !connecting && !loadingRemote {
                v7UIStore.pendingAutomation = nil
            }
            return
        }

        guard !connecting, !loadingRemote, client != nil else { return }

        v7UIStore.pendingAutomation = nil
        switch pending {
        case .sync(_, let targetRemote, let direction, let rule, let deleteOrphans, let options):
            syncDirection = direction
            syncRule = rule
            syncDeleteOrphans = deleteOrphans
            syncOptions = options
            if let targetRemote {
                let normalized = RemotePath.normalize(targetRemote)
                if RemotePath.normalize(remotePath) != normalized {
                    remotePath = normalized
                }
            }
            startSyncAnalysis()

        case .search(_, let targetRemote, let query):
            openRecursiveSearch(
                remote: true,
                rootPath: targetRemote ?? remotePath,
                initialQuery: query,
                autoStart: true
            )

        case .download(_, let targetRemote, let localDirectory):
            enqueueAutomationDownload(remotePath: targetRemote, localDirectory: localDirectory)
        }
    }

    private func enqueueAutomationDownload(remotePath: String, localDirectory: String) {
        let fileName = (remotePath as NSString).lastPathComponent
        let entry = FileEntry(
            name: fileName.isEmpty ? "download" : fileName,
            path: remotePath,
            isDirectory: false
        )
        download([entry], to: localDirectory)
    }

    private func resolveAutomationDownloadDirectory(_ rawLocalPath: String?) -> String {
        guard let raw = rawLocalPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return localPath
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: raw, isDirectory: &isDir) {
            return isDir.boolValue ? raw : URL(fileURLWithPath: raw).deletingLastPathComponent().path
        }
        let url = URL(fileURLWithPath: raw)
        if url.pathExtension.isEmpty {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.path
        }
        let parent = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent.path
    }

    private func findSavedProfile(matching query: String) -> ServerProfile? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let uuid = UUID(uuidString: trimmed),
           let byID = profiles.first(where: { $0.id == uuid }) {
            return byID
        }
        if let byName = profiles.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return byName
        }
        return profiles.first(where: { $0.host.caseInsensitiveCompare(trimmed) == .orderedSame })
    }
}
