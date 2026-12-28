import AppKit
import Combine
import Darwin
import SwiftUI
import UserNotifications
import AetherTransferCore

public struct EditingFileContext: Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let remote: Bool
    public let profileID: UUID?
    public let clientSnapshot: RemoteClient?
    public var content: String
    public var rawData: Data?
    public var encoding: TextFileEncoding
    public var isSaving: Bool = false
    public init(
        name: String,
        path: String,
        remote: Bool,
        content: String,
        rawData: Data? = nil,
        encoding: TextFileEncoding = .utf8,
        profileID: UUID? = nil,
        clientSnapshot: RemoteClient? = nil
    ) {
        self.name = name
        self.path = path
        self.remote = remote
        self.profileID = profileID
        self.clientSnapshot = clientSnapshot
        self.content = content
        self.rawData = rawData
        self.encoding = encoding
    }
}

public enum FileViewMode: String, CaseIterable, Identifiable, Sendable {
    case list = "列表"
    case columns = "分栏"
    case icons = "网格"
    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .list: return L10n.tr("列表", "List")
        case .columns: return L10n.tr("分栏", "Columns")
        case .icons: return L10n.tr("网格", "Grid")
        }
    }
}

public enum DefaultConflictPreference: String, CaseIterable, Identifiable, Sendable {
    case ask = "ask"
    case overwrite = "overwrite"
    case merge = "merge"
    case keepBoth = "keepBoth"
    case skip = "skip"

    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .ask: return L10n.tr("每次询问", "Always Ask")
        case .overwrite: return ConflictResolution.overwrite.localizedTitle
        case .merge: return ConflictResolution.merge.localizedTitle
        case .keepBoth: return ConflictResolution.keepBoth.localizedTitle
        case .skip: return ConflictResolution.skip.localizedTitle
        }
    }
}

@MainActor final class Workspace: ObservableObject {
    @Published var profiles: [ServerProfile] = []
    @Published var selectedServer: UUID?
    @Published var localPath: String
    @Published var remotePath: String = "/"
    @Published var localFiles: [FileEntry] = []
    @Published var remoteFiles: [FileEntry] = []
    @Published var localSelection: Set<String> = []
    @Published var remoteSelection: Set<String> = []
    @Published var transferTasks: [TransferTaskItem] = []
    @Published var connecting = false
    @Published var loadingLocal = false
    @Published var loadingRemote = false
    @Published var showHidden = false
    @Published var error: String? {
        didSet {
            guard !isApplyingPrecomputedDiagnosis else { return }
            if let error {
                let trimmed = error.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    errorDiagnosis = nil
                    activeErrorProtocolKind = nil
                } else {
                    let proto = activeErrorProtocolKind ?? connectedProfile?.protocolKind
                    errorDiagnosis = TransferErrorDiagnostics.diagnose(trimmed, protocolKind: proto)
                }
            } else {
                errorDiagnosis = nil
                activeErrorProtocolKind = nil
            }
        }
    }
    @Published var errorDiagnosis: ErrorDiagnosis?
    private var activeErrorProtocolKind: TransferProtocol?
    private var isApplyingPrecomputedDiagnosis = false
    @Published var hostChallenge: HostChallenge?
    @Published var passwordPrompt: ServerProfile? {
        didSet {
            if passwordPrompt == nil && !isConsumingPasswordPrompt {
                pendingDropletUpload = nil
            }
        }
    }
    private var isConsumingPasswordPrompt = false
    @Published var connectedProfile: ServerProfile?

    // Bookmark editing
    @Published var editingProfile: ServerProfile?

    // Multi-tab Management
    @Published var tabManager: TabSessionManager

    // Navigation History
    @Published var localHistory: NavigationHistory
    @Published var remoteHistory: NavigationHistory

    // View & Sorting options
    @Published var viewMode: FileViewMode = .list
    @Published var localSortField: FileSortField = .name
    @Published var localSortAscending: Bool = true
    @Published var remoteSortField: FileSortField = .name
    @Published var remoteSortAscending: Bool = true

    // File Inspector
    @Published var showInspector: Bool = false

    // Quick Text Editor
    @Published var editingFile: EditingFileContext?

    // Batch Renamer
    @Published var showBatchRename: Bool = false
    @Published var batchRenameTargetRemote: Bool = false

    // Quick Look Preview
    @Published var previewURL: URL?
    @Published var isFetchingPreview: Bool = false

    // Directory Synchronization
    struct SyncExecutionProgress: Equatable, Sendable {
        var totalItems: Int
        var completedItems: Int
        var transferredCount: Int
        var deletedCount: Int
        var skippedCount: Int
        var failedCount: Int
        var currentItemPath: String
        var isFinished: Bool
        var summaryText: String
    }

    @Published var syncPlan: SyncPlan?
    @Published var showSyncSheet: Bool = false
    @Published var isAnalyzingSync: Bool = false
    @Published var syncExecutionProgress: SyncExecutionProgress?
    @Published var syncDirection: SyncDirection = .localToRemote
    @Published var syncRule: SyncComparisonRule = .sizeAndDate
    @Published var syncDeleteOrphans: Bool = false
    @Published var syncIgnorePatternsText: String = SyncIgnoreFilter.defaultPatternString
    @Published var syncOptions: SyncOptions = SyncOptions()
    @Published var customServerFolders: [String] = []

    // Transmit Parity: SSH Key Manager, Encrypted Sync, Clipboard & External Editor
    @Published var showSSHKeyManager: Bool = false
    @Published var showEncryptedSyncSheet: Bool = false
    @Published var showMoveSheet: Bool = false
    @Published var moveSheetEntries: [FileEntry] = []
    @Published var moveSheetRole: BrowserPaneRole = .leftLocal
    @Published var moveSheetCurrentDirectory: String = "/"
    @Published var showCertificateSheet: Bool = false
    @Published var clipboard: FileClipboardPayload?
    @Published var activeExternalEditSessions: [ExternalEditorSession] = []
    @Published var statusNotice: String?
    @Published var connectionHistory: [ConnectionHistoryEntry] = []
    @Published var discoveredLocalServers: [DiscoveredLocalServer] = []
    let appearance = PaneAppearanceState()
    let layout = PaneLayoutController()
    private let externalEditorManager = ExternalEditorManager()
    private var externalEditorWatchTask: Task<Void, Never>?
    private let connectionHistoryStore = ConnectionHistoryStore()
    private let bonjourDiscovery = BonjourServerDiscovery()
    private var cancellables: Set<AnyCancellable> = []
    private var needsConnectionHistoryRecord = false

    @Published var conflictMatrix: TransferConflictMatrix {
        didSet {
            if let data = try? JSONEncoder().encode(conflictMatrix) {
                UserDefaults.standard.set(data, forKey: "com.aethernative.AetherTransfer.v5.conflictMatrix")
            }
        }
    }

    @Published var tabTitleStyle: TabTitleStyle {
        didSet {
            UserDefaults.standard.set(tabTitleStyle.rawValue, forKey: "com.aethernative.AetherTransfer.v5.tabTitleStyle")
        }
    }

    // Synchronized Browsing (Transmit Sync Navigation)
    @Published var isSyncBrowsingEnabled: Bool = false
    private var syncNavManager = SyncNavigationManager(localRoot: "", remoteRoot: "", isEnabled: false)

    // In-App Auto-Updater
    @Published var updateState: UpdateState = .idle
    @Published var showUpdateSheet: Bool = false
    @Published var isInstallingUpdate: Bool = false
    @Published var autoCheckForUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckForUpdates, forKey: "com.aethernative.AetherTransfer.autoCheckUpdates")
        }
    }
    private var updateTask: Task<Void, Never>?

    // Language & User Preferences
    @Published var appLanguage: AppLanguage {
        didSet {
            L10n.currentPreference = appLanguage
            objectWillChange.send()
        }
    }
    @Published var maxConcurrentTransfers: Int {
        didSet {
            let clamped = min(10, max(1, maxConcurrentTransfers))
            if maxConcurrentTransfers != clamped {
                maxConcurrentTransfers = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "com.aethernative.AetherTransfer.maxConcurrentTransfers")
            queue.setMaxConcurrentTransfers(clamped)
        }
    }
    @Published var defaultConflictPreference: DefaultConflictPreference {
        didSet {
            UserDefaults.standard.set(defaultConflictPreference.rawValue, forKey: "com.aethernative.AetherTransfer.defaultConflictPreference")
        }
    }
    @Published var defaultLocalPath: String {
        didSet {
            UserDefaults.standard.set(defaultLocalPath, forKey: "com.aethernative.AetherTransfer.defaultLocalPath")
        }
    }

    private struct TabStateSnapshot {
        var localPath: String
        var remotePath: String
        var connectedProfile: ServerProfile?
        var credentials: Credentials
        var localFiles: [FileEntry]
        var remoteFiles: [FileEntry]
        var localHistory: NavigationHistory
        var remoteHistory: NavigationHistory
    }
    private var tabSnapshots: [UUID: TabStateSnapshot] = [:]

    // Cached tree for sync recalculation
    private var cachedSyncLocalFiles: [LocalFileItem] = []
    private var cachedSyncRemoteFiles: [FileEntry] = []

    let directoryCache = DirectoryListingCache()
    private var credentials = Credentials()
    private let store = ProfileStore()
    private let queue = TransferQueueManager(maxConcurrentTransfers: 3)
    private var browseTask: Task<Void, Never>?
    private var localTask: Task<Void, Never>?
    private var scheduledRemoteRefreshTask: Task<Void, Never>?
    private var scheduledLocalRefreshTask: Task<Void, Never>?
    private var syncExecutionTask: Task<Void, Never>?
    private var externalEditCredentialsByProfileID: [UUID: Credentials] = [:]
    private var localGeneration = UUID()
    private var remoteGeneration = UUID()
    private var pendingDropletUpload: (urls: [URL], profile: ServerProfile, remotePath: String)?
    private var knownTransferStates: [UUID: TransferState] = [:]
    private var didRequestNotificationAuthorization = false
    private var lastCompletionSoundDate: Date?

    struct HostChallenge: Identifiable {
        let id = UUID()
        let key: String
        let profile: ServerProfile
    }

    /// Returns a `RemoteClient` guaranteed to target `original.profile` & `original.credentials`,
    /// while picking up the latest queue speed limit and transfer mode preferences.
    func resolvedClient(preserving original: RemoteClient) -> RemoteClient {
        RemoteClient(
            profile: original.profile,
            credentials: original.credentials,
            speedLimitBytesPerSec: queue.speedLimitBytesPerSec,
            transferMode: effectiveTransferMode(for: original.profile)
        )
    }

    var client: RemoteClient? {
        connectedProfile.map {
            RemoteClient(
                profile: $0,
                credentials: credentials,
                speedLimitBytesPerSec: queue.speedLimitBytesPerSec,
                transferMode: effectiveTransferMode(for: $0)
            )
        }
    }

    var sortedLocalFiles: [FileEntry] {
        FileEntry.sorted(localFiles, by: localSortField, ascending: localSortAscending, foldersFirst: true)
    }

    var sortedRemoteFiles: [FileEntry] {
        FileEntry.sorted(remoteFiles, by: remoteSortField, ascending: remoteSortAscending, foldersFirst: true)
    }

    func toggleSort(_ field: FileSortField, remote: Bool) {
        if remote {
            if remoteSortField == field {
                remoteSortAscending.toggle()
            } else {
                remoteSortField = field
                remoteSortAscending = true
            }
        } else {
            if localSortField == field {
                localSortAscending.toggle()
            } else {
                localSortField = field
                localSortAscending = true
            }
        }
    }

    var activeTransferCount: Int {
        transferTasks.filter { $0.state == .inProgress || $0.state == .queued }.count
    }

    var overallTransferSpeed: String {
        TransferQueueManager.formatSpeed(queue.totalSpeed)
    }

    var speedLimit: Int64? {
        queue.speedLimitBytesPerSec
    }

    var speedLimitText: String {
        if let limit = speedLimit {
            return L10n.tr("限速: \(TransferQueueManager.formatSpeed(Double(limit)))",
                           "Limit: \(TransferQueueManager.formatSpeed(Double(limit)))")
        }
        return L10n.tr("不限速", "Unlimited")
    }

    func setSpeedLimit(_ limit: Int64?) {
        queue.setSpeedLimit(limit)
        objectWillChange.send()
    }

    var isQueuePaused: Bool {
        queue.isPaused
    }

    func toggleQueuePause() {
        if queue.isPaused {
            queue.resume()
        } else {
            queue.pause()
        }
        objectWillChange.send()
    }

    func toggleSyncBrowsing() {
        isSyncBrowsingEnabled.toggle()
        syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
        syncNavManager.isEnabled = isSyncBrowsingEnabled
    }

    var selectedEntry: FileEntry? {
        if !remoteSelection.isEmpty, let id = remoteSelection.first {
            return remoteFiles.first(where: { $0.id == id })
        }
        if !localSelection.isEmpty, let id = localSelection.first {
            return localFiles.first(where: { $0.id == id })
        }
        return nil
    }

    var hasAvailableUpdate: Bool {
        if case .available = updateState { return true }
        if case .readyToInstall = updateState { return true }
        return false
    }

    init() {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        let savedDefaultLocal = UserDefaults.standard.string(forKey: "com.aethernative.AetherTransfer.defaultLocalPath")
        let initialLocal = (savedDefaultLocal != nil && FileManager.default.fileExists(atPath: savedDefaultLocal!)) ? savedDefaultLocal! : homeDir
        self.defaultLocalPath = initialLocal
        self.localPath = initialLocal
        self.localHistory = NavigationHistory(initialPath: initialLocal)
        self.remoteHistory = NavigationHistory(initialPath: "/")
        self.tabManager = TabSessionManager(initialLocalPath: initialLocal)
        self.appLanguage = L10n.currentPreference

        let savedConcurrency = UserDefaults.standard.integer(forKey: "com.aethernative.AetherTransfer.maxConcurrentTransfers")
        let initialConcurrency = (1...10).contains(savedConcurrency) ? savedConcurrency : 3
        self.maxConcurrentTransfers = initialConcurrency
        self.queue.setMaxConcurrentTransfers(initialConcurrency)

        let savedConflictRaw = UserDefaults.standard.string(forKey: "com.aethernative.AetherTransfer.defaultConflictPreference") ?? "ask"
        let initialLegacyConflict = DefaultConflictPreference(rawValue: savedConflictRaw) ?? .ask
        self.defaultConflictPreference = initialLegacyConflict

        if let matrixData = UserDefaults.standard.data(forKey: "com.aethernative.AetherTransfer.v5.conflictMatrix"),
           let decodedMatrix = try? JSONDecoder().decode(TransferConflictMatrix.self, from: matrixData) {
            self.conflictMatrix = decodedMatrix
        } else {
            let filePolicy: FileConflictPolicy
            let folderPolicy: FolderConflictPolicy
            switch initialLegacyConflict {
            case .ask: filePolicy = .ask; folderPolicy = .ask
            case .overwrite: filePolicy = .replace; folderPolicy = .replace
            case .merge: filePolicy = .replace; folderPolicy = .merge
            case .keepBoth: filePolicy = .keepBoth; folderPolicy = .ask
            case .skip: filePolicy = .skip; folderPolicy = .skip
            }
            self.conflictMatrix = TransferConflictMatrix(
                uploadFile: filePolicy,
                uploadFolder: folderPolicy,
                downloadFile: filePolicy,
                downloadFolder: folderPolicy,
                continueAfterError: true
            )
        }

        let savedTabStyleRaw = UserDefaults.standard.string(forKey: "com.aethernative.AetherTransfer.v5.tabTitleStyle") ?? TabTitleStyle.server.rawValue
        self.tabTitleStyle = TabTitleStyle(rawValue: savedTabStyleRaw) ?? .server

        let autoCheckDefault = UserDefaults.standard.object(forKey: "com.aethernative.AetherTransfer.autoCheckUpdates") as? Bool ?? true
        self.autoCheckForUpdates = autoCheckDefault

        do { profiles = try store.load() } catch { self.error = error.localizedDescription }
        self.customServerFolders = ServerFolderManager.loadFolders()

        queue.onQueueUpdated = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.transferTasks = self.queue.items
                self.handleQueueCompletionNotifications(for: self.transferTasks)
                let count = self.activeTransferCount
                NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
            }
        }

        refreshLocal()
        _ = rulesAndTranscriptStore

        appearance.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        layout.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        bonjourDiscovery.start { [weak self] servers in
            Task { @MainActor in
                self?.discoveredLocalServers = servers
            }
        }

        let historyStore = connectionHistoryStore
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        Task { @MainActor [weak self] in
            let loadedHistory = await historyStore.load()
            self?.connectionHistory = loadedHistory
            _ = await ResumeTransferStore().cleanupOrphanedZeroByteStagingFiles(in: homeURL)
        }

        if autoCheckDefault {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.checkForUpdates(silentIfUpToDate: true)
            }
        }
        startExternalEditorWatcher()
    }

    deinit {
        bonjourDiscovery.stop()
        externalEditorWatchTask?.cancel()
        browseTask?.cancel()
        localTask?.cancel()
        updateTask?.cancel()
        scheduledRemoteRefreshTask?.cancel()
        scheduledLocalRefreshTask?.cancel()
        syncExecutionTask?.cancel()
    }

    // MARK: - Focused Pane & Display Mode Helpers

    var activeLeftPaneRole: BrowserPaneRole {
        (layout.leftPaneSource == .primaryRemote && connectedProfile != nil)
            ? .primaryRemote
            : .leftLocal
    }

    var activeRightPaneRole: BrowserPaneRole {
        switch layout.rightPaneSource {
        case .primaryRemote: return .primaryRemote
        case .secondLocal: return .secondLocal
        case .secondRemote: return .secondRemote
        }
    }

    var focusedPaneSide: PaneSide {
        switch layout.focusMode {
        case .localOnly: return .left
        case .remoteOnly: return .right
        case .dualPane: return layout.activePaneSide
        }
    }

    var focusedPaneRole: BrowserPaneRole {
        focusedPaneSide == .left ? activeLeftPaneRole : activeRightPaneRole
    }

    var focusedPaneDisplayMode: BrowserDisplayMode {
        appearance.displayMode(for: focusedPaneSide)
    }

    func setFocusedPaneDisplayMode(_ mode: BrowserDisplayMode) {
        appearance.applyDisplayMode(mode, for: focusedPaneSide, workspace: self)
        v3UIStore.displayMode = mode
    }

    func loadOutlineChildren(
        for entry: FileEntry,
        role: BrowserPaneRole,
        layout: PaneLayoutController
    ) async throws -> [FileEntry] {
        guard entry.isDirectory else { return [] }
        if !role.isRemote {
            let includeHidden = showHidden
            let targetURL = URL(fileURLWithPath: entry.path)
            return try await Task.detached(priority: .userInitiated) {
                try LocalFiles.list(targetURL, showHidden: includeHidden)
            }.value
        }
        guard let activeClient = client(for: role, layout: layout) else {
            throw TransferError.invalidConnection
        }
        if let cached = directoryCache.entries(for: activeClient.profile.id, path: entry.path) {
            return cached
        }
        let entries = try await activeClient.list(entry.path)
        directoryCache.store(entries, for: activeClient.profile.id, path: entry.path)
        return entries
    }

    func clearConnectionHistory() {
        let historyStore = connectionHistoryStore
        Task { @MainActor [weak self] in
            try? await historyStore.clear()
            self?.connectionHistory = []
        }
    }

    func removeConnectionHistoryEntry(id: UUID) {
        let historyStore = connectionHistoryStore
        Task { @MainActor [weak self] in
            try? await historyStore.remove(id: id)
            let updated = await historyStore.load()
            self?.connectionHistory = updated
        }
    }

    // MARK: - Server Bookmark Folders

    @discardableResult
    func createServerFolder(_ rawName: String) -> String? {
        var updated = customServerFolders
        guard let created = ServerFolderManager.addFolder(rawName, folders: &updated) else {
            return nil
        }
        customServerFolders = updated
        ServerFolderManager.saveFolders(updated)
        return created
    }

    @discardableResult
    func renameServerFolder(from oldName: String, to newName: String) -> Bool {
        var updatedFolders = customServerFolders
        var updatedProfiles = profiles
        let changed = ServerFolderManager.renameFolder(
            from: oldName,
            to: newName,
            folders: &updatedFolders,
            profiles: &updatedProfiles
        )
        guard changed else { return false }
        customServerFolders = updatedFolders
        ServerFolderManager.saveFolders(updatedFolders)
        profiles = updatedProfiles
        persist()
        return true
    }

    @discardableResult
    func deleteServerFolder(_ name: String) -> Bool {
        var updatedFolders = customServerFolders
        var updatedProfiles = profiles
        let changed = ServerFolderManager.deleteFolder(
            name,
            folders: &updatedFolders,
            profiles: &updatedProfiles
        )
        guard changed else { return false }
        customServerFolders = updatedFolders
        ServerFolderManager.saveFolders(updatedFolders)
        profiles = updatedProfiles
        persist()
        return true
    }

    private func recordConnectionHistory(for profile: ServerProfile, remotePath: String) {
        let matchedId = profiles.contains(where: { $0.id == profile.id }) ? profile.id : nil
        let entry = ConnectionHistoryEntry(
            profileId: matchedId,
            name: profile.name.isEmpty ? profile.host : profile.name,
            host: profile.host,
            port: profile.port,
            username: profile.username,
            protocolKind: profile.protocolKind,
            remotePath: remotePath,
            connectedAt: Date(),
            colorTag: profile.colorTag.isEmpty ? nil : profile.colorTag
        )
        let historyStore = connectionHistoryStore
        Task { @MainActor [weak self] in
            try? await historyStore.record(entry)
            let updated = await historyStore.load()
            self?.connectionHistory = updated
        }
    }

    // MARK: - In-App Auto-Updater Actions
    func openUpdateWindowAndCheck() {
        showUpdateSheet = true
        switch updateState {
        case .idle, .upToDate, .failed:
            checkForUpdates(silentIfUpToDate: false)
        default:
            break
        }
    }

    func checkForUpdates(silentIfUpToDate: Bool = false) {
        updateTask?.cancel()
        if !silentIfUpToDate {
            showUpdateSheet = true
        }
        updateState = .checking
        let currentVersion = AutoUpdater.currentAppVersion()
        let allowLocal = ProcessInfo.processInfo.environment["AETHER_UPDATE_ALLOW_FILE_URL"] == "1"

        updateTask = Task {
            do {
                let feedURL = try AutoUpdater.resolvedFeedURL()
                let manifest = try await AutoUpdater.fetchManifest(from: feedURL, allowLocalFileURL: allowLocal)
                try Task.checkCancellation()
                if let release = try AutoUpdater.evaluateUpdate(currentVersion: currentVersion, manifest: manifest) {
                    self.updateState = .available(release)
                    self.showUpdateSheet = true
                } else {
                    self.updateState = .upToDate(currentVersion: currentVersion)
                }
            } catch is CancellationError {
                self.updateState = .idle
            } catch {
                if silentIfUpToDate {
                    self.updateState = .idle
                } else {
                    self.updateState = .failed(error.localizedDescription)
                }
            }
        }
    }

    func downloadUpdate(_ release: UpdateRelease) {
        updateTask?.cancel()
        updateState = .downloading(release: release, completedBytes: 0, totalBytes: release.sizeBytes, progress: 0)
        let allowLocal = ProcessInfo.processInfo.environment["AETHER_UPDATE_ALLOW_FILE_URL"] == "1"

        updateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stagedApp = try await AutoUpdater.downloadAndStageUpdate(
                    release: release,
                    allowLocalFileURL: allowLocal,
                    requireCodeSignature: true,
                    progress: { [weak self] completed, total in
                        Task { @MainActor in
                            guard let self else { return }
                            let fraction = total > 0 ? min(1.0, Double(completed) / Double(total)) : 0
                            self.updateState = .downloading(
                                release: release,
                                completedBytes: completed,
                                totalBytes: total,
                                progress: fraction
                            )
                        }
                    }
                )
                try Task.checkCancellation()
                self.updateState = .readyToInstall(release: release, stagedAppURL: stagedApp)
            } catch is CancellationError {
                self.updateState = .available(release)
            } catch {
                self.updateState = .failed(error.localizedDescription)
            }
        }
    }

    func cancelUpdateDownload() {
        updateTask?.cancel()
        if case .downloading(let release, _, _, _) = updateState {
            updateState = .available(release)
        }
    }

    func installUpdateAndRelaunch() {
        guard case .readyToInstall(let release, let stagedAppURL) = updateState else { return }
        do {
            try AutoUpdater.preflightInstallTarget(stagedAppURL: stagedAppURL, targetAppURL: Bundle.main.bundleURL)
        } catch {
            updateState = .failed(error.localizedDescription)
            return
        }

        updateState = .installing(release: release)
        do {
            try AutoUpdater.installAndRelaunch(stagedAppURL: stagedAppURL) { [weak self] in
                self?.isInstallingUpdate = true
                self?.showUpdateSheet = false
                for window in NSApp.windows {
                    if let sheet = window.attachedSheet {
                        window.endSheet(sheet)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    MainActor.assumeIsolated {
                        NSApp.terminate(nil)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    Darwin.exit(0)
                }
            }
        } catch {
            isInstallingUpdate = false
            updateState = .failed(error.localizedDescription)
        }
    }

    // MARK: - Error Presentation & Session Pool Lifecycle
    var errorSuggestion: String? {
        errorDiagnosis?.suggestion
    }

    var errorAlertTitle: String {
        if let diagnosis = errorDiagnosis, diagnosis.category != .unknown {
            return diagnosis.summary
        }
        return L10n.tr("操作失败", "Operation Failed")
    }

    var errorAlertMessage: String {
        guard let diagnosis = errorDiagnosis else {
            return TranscriptRedactor.sanitize(error ?? "")
        }
        if diagnosis.category != .unknown {
            if diagnosis.technicalDetail.isEmpty {
                return diagnosis.suggestion
            }
            return """
            \(diagnosis.suggestion)

            \(L10n.tr("技术详情：", "Technical details: "))\(diagnosis.technicalDetail)
            """
        }
        if diagnosis.technicalDetail.isEmpty {
            return diagnosis.suggestion
        }
        return """
        \(diagnosis.technicalDetail)

        \(diagnosis.suggestion)
        """
    }

    func presentError(_ error: any Error, protocolKind: TransferProtocol? = nil) {
        let proto = protocolKind ?? connectedProfile?.protocolKind
        let diagnosis = TransferErrorDiagnostics.diagnose(error, protocolKind: proto)
        activeErrorProtocolKind = proto
        isApplyingPrecomputedDiagnosis = true
        self.error = diagnosis.technicalDetail
        self.errorDiagnosis = diagnosis
        isApplyingPrecomputedDiagnosis = false
    }

    func presentErrorMessage(_ message: String, protocolKind: TransferProtocol? = nil) {
        let proto = protocolKind ?? connectedProfile?.protocolKind
        let sanitized = TranscriptRedactor.sanitize(message)
        activeErrorProtocolKind = proto
        isApplyingPrecomputedDiagnosis = true
        self.error = sanitized
        self.errorDiagnosis = sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : TransferErrorDiagnostics.diagnose(sanitized, protocolKind: proto)
        isApplyingPrecomputedDiagnosis = false
    }

    func drainSessionPool(for profile: ServerProfile, credentials: Credentials) {
        let proxyConfig = NetworkProxyStore.shared.load()
        let proxyPassword = proxyConfig.isProxyActive ? ((try? ProxyCredentialStore.load()) ?? "") : ""
        ConnectionSessionPool.drain(
            for: profile,
            credentials: credentials,
            proxyConfig: proxyConfig,
            proxyPassword: proxyPassword
        )
    }

    func drainConnectedSessionPool() {
        guard let activeProfile = connectedProfile else { return }
        drainSessionPool(for: activeProfile, credentials: credentials)
    }

    // MARK: - Profile Persistence & Bookmark Management
    func persist() { do { try store.save(profiles) } catch { self.error = error.localizedDescription } }

    func save(_ profile: ServerProfile, credentials: Credentials, remember: Bool) throws {
        try profile.validate()
        let previousProfile = profiles.first(where: { $0.id == profile.id })
        let previousCredentials = try? CredentialStore.loadCredentials(id: profile.id)
        try CredentialStore.store(credentials, id: profile.id, remember: remember)
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        else { profiles.append(profile) }
        try store.save(profiles)

        if let previousProfile, let previousCredentials {
            drainSessionPool(for: previousProfile, credentials: previousCredentials)
        } else if previousProfile != nil {
            ConnectionSessionPool.drainAll()
        }
        drainSessionPool(for: profile, credentials: credentials)
        if connectedProfile?.id == profile.id {
            drainSessionPool(for: connectedProfile!, credentials: self.credentials)
        }
    }

    func loadCredentials(for profile: ServerProfile) -> Credentials {
        do { return try CredentialStore.loadCredentials(id: profile.id) }
        catch { self.error = error.localizedDescription; return Credentials() }
    }

    func deleteProfile(_ profile: ServerProfile) {
        profiles.removeAll { $0.id == profile.id }
        persist()
        try? CredentialStore.store(Credentials(), id: profile.id, remember: false)
        if connectedProfile?.id == profile.id {
            disconnect()
        }
    }

    func duplicateProfile(_ profile: ServerProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = "\(profile.name) \(L10n.tr("副本", "Copy"))"
        profiles.append(copy)
        persist()
    }

    func connectSaved(_ profile: ServerProfile) {
        do {
            let saved = try CredentialStore.loadCredentials(id: profile.id)
            if profile.needsPasswordPrompt(for: saved) { passwordPrompt = profile; return }
            connect(profile, credentials: saved)
        } catch { self.error = error.localizedDescription }
    }

    /// 钥匙串里没有密码时由输入框调用；选择保存则写入钥匙串，口令保持原样。
    func connectWithPromptedPassword(_ profile: ServerProfile, password: String, remember: Bool) {
        isConsumingPasswordPrompt = true
        passwordPrompt = nil
        isConsumingPasswordPrompt = false
        var credentials = (try? CredentialStore.loadCredentials(id: profile.id)) ?? Credentials()
        credentials.password = password
        if remember {
            do { try CredentialStore.save(password, id: profile.id) }
            catch { self.error = error.localizedDescription }
        }
        if let pending = pendingDropletUpload, pending.profile.id == profile.id {
            pendingDropletUpload = nil
            enqueueDropletUpload(pending.urls, to: profile, credentials: credentials, remotePath: pending.remotePath)
            return
        }
        connect(profile, credentials: credentials)
    }

    func connect(
        _ profile: ServerProfile,
        credentials: Credentials,
        mfaTokenCode: String? = nil,
        bypassSTS: Bool = false
    ) {
        let roleARN = profile.s3IAMRoleARN.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bypassSTS && profile.protocolKind == .s3 && !roleARN.isEmpty {
            let mfaSerial = profile.s3MFASerial.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanToken = mfaTokenCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !mfaSerial.isEmpty && cleanToken.isEmpty {
                v3UIStore.mfaChallengeProfile = profile
                v3UIStore.mfaChallengeCredentials = credentials
                return
            }

            scheduledRemoteRefreshTask?.cancel()
            scheduledRemoteRefreshTask = nil
            browseTask?.cancel()
            let generation = UUID()
            remoteGeneration = generation
            connecting = true
            browseTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let (stsProfile, stsCredentials, temp) = try await AWSSTSClient().assumeRoleProfileAndCredentials(
                        profile: profile,
                        credentials: credentials,
                        mfaTokenCode: cleanToken.isEmpty ? nil : cleanToken,
                        session: RemoteClient.urlSession()
                    )
                    guard generation == self.remoteGeneration, !Task.isCancelled else { return }
                    self.rulesAndTranscriptStore.appendTranscript(
                        for: profile,
                        category: .connect,
                        message: "Assumed IAM Role via AWS STS (expires: \(temp.expiration?.description ?? "session"))"
                    )
                    self.performConnect(stsProfile, credentials: stsCredentials)
                } catch is CancellationError {
                    if generation == self.remoteGeneration {
                        self.connecting = false
                    }
                } catch {
                    if generation == self.remoteGeneration {
                        self.connecting = false
                        self.presentError(error, protocolKind: profile.protocolKind)
                    }
                }
            }
            return
        }

        performConnect(profile, credentials: credentials)
    }

    private func performConnect(_ profile: ServerProfile, credentials: Credentials) {
        browseTask?.cancel()
        connectedProfile = profile; self.credentials = credentials
        selectedServer = profile.id; remotePath = RemotePath.normalize(profile.initialPath)
        remoteHistory = NavigationHistory(initialPath: remotePath)
        remoteFiles = []; connecting = true
        needsConnectionHistoryRecord = true

        let linkedLocal = profile.defaultLocalPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !linkedLocal.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: linkedLocal, isDirectory: &isDir), isDir.boolValue {
                let normalizedLinked = URL(fileURLWithPath: linkedLocal).standardizedFileURL.path
                if URL(fileURLWithPath: localPath).standardizedFileURL.path != normalizedLinked {
                    localHistory.navigateTo(normalizedLinked)
                    localPath = localHistory.currentPath
                    refreshLocal()
                }
            }
        }

        let title = profile.name.isEmpty ? profile.host : profile.name
        tabManager.updateActiveTab(localPath: localPath, remotePath: remotePath, profileId: profile.id, profileName: title, title: title)
        syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)

        let endpoint = profile.host.isEmpty ? title : "\(profile.host):\(profile.port)"
        let userLabel = profile.username.isEmpty ? "-" : profile.username
        rulesAndTranscriptStore.appendTranscript(
            for: profile,
            category: .connect,
            message: "Connecting (\(profile.protocolKind.title)) user=\(userLabel) host=\(endpoint) path=\(remotePath)"
        )
        refreshRemote()
    }

    func cancelConnecting() {
        scheduledRemoteRefreshTask?.cancel()
        scheduledRemoteRefreshTask = nil
        browseTask?.cancel()
        remoteGeneration = UUID()
        connecting = false
        loadingRemote = false
        needsConnectionHistoryRecord = false
        if remoteFiles.isEmpty {
            connectedProfile = nil
            tabManager.clearActiveConnection(fallbackTitle: L10n.tr("本地工作区", "Local Workspace"))
        }
    }

    func disconnect(confirmActiveTransfers: Bool = true) {
        if confirmActiveTransfers, !confirmActiveTransfersResolution(actionLabel: L10n.tr("断开连接", "Disconnect")) {
            return
        }
        let previousProfile = connectedProfile
        let previousCredentials = credentials
        scheduledRemoteRefreshTask?.cancel()
        scheduledRemoteRefreshTask = nil
        syncExecutionTask?.cancel()
        syncExecutionTask = nil
        needsConnectionHistoryRecord = false
        browseTask?.cancel(); remoteGeneration = UUID(); connectedProfile = nil; remoteFiles = []
        remoteSelection = []; connecting = false; loadingRemote = false
        tabManager.clearActiveConnection(fallbackTitle: L10n.tr("本地工作区", "Local Workspace"))
        saveActiveTabSnapshot()
        if let previousProfile {
            directoryCache.invalidateAll(for: previousProfile.id)
            drainSessionPool(for: previousProfile, credentials: previousCredentials)
            let label = previousProfile.name.isEmpty ? previousProfile.host : previousProfile.name
            rulesAndTranscriptStore.appendTranscript(
                for: previousProfile,
                category: .connect,
                message: "Disconnected from \(label)"
            )
        }
        if layout.secondRemoteProfile == nil {
            ConnectionSessionPool.drainAll()
        }
    }

    func approveHostKey() {
        guard let challenge = hostChallenge else { return }
        drainSessionPool(for: challenge.profile, credentials: credentials)
        var profile = challenge.profile; profile.trustedHostKey = challenge.key
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile; persist() }
        hostChallenge = nil; connect(profile, credentials: credentials, bypassSTS: true)
    }

    // MARK: - Navigation
    func navigateLocal(to path: String) {
        localHistory.navigateTo(path)
        localPath = localHistory.currentPath
        tabManager.updateActiveTab(localPath: localPath)
        refreshLocal()

        if isSyncBrowsingEnabled, connectedProfile != nil,
           let targetRemote = syncNavManager.remotePathForLocalNavigation(to: path) {
            remoteHistory.navigateTo(targetRemote)
            remotePath = remoteHistory.currentPath
            tabManager.updateActiveTab(remotePath: remotePath)
            let hydrated = hydrateRemoteFromCacheIfAvailable()
            refreshRemote(showSpinner: !hydrated)
        }
    }

    func navigateRemote(to path: String) {
        remoteHistory.navigateTo(path)
        remotePath = remoteHistory.currentPath
        tabManager.updateActiveTab(remotePath: remotePath)
        let hydrated = hydrateRemoteFromCacheIfAvailable()
        refreshRemote(showSpinner: !hydrated)

        if isSyncBrowsingEnabled,
           let targetLocal = syncNavManager.localPathForRemoteNavigation(to: path) {
            localHistory.navigateTo(targetLocal)
            localPath = localHistory.currentPath
            tabManager.updateActiveTab(localPath: localPath)
            refreshLocal()
        }
    }

    func goBack(remote: Bool) {
        if remote {
            if remoteHistory.goBack() {
                remotePath = remoteHistory.currentPath
                tabManager.updateActiveTab(remotePath: remotePath)
                let hydrated = hydrateRemoteFromCacheIfAvailable()
                refreshRemote(showSpinner: !hydrated)
            }
        } else {
            if localHistory.goBack() {
                localPath = localHistory.currentPath
                tabManager.updateActiveTab(localPath: localPath)
                refreshLocal()
            }
        }
    }

    func goForward(remote: Bool) {
        if remote {
            if remoteHistory.goForward() {
                remotePath = remoteHistory.currentPath
                tabManager.updateActiveTab(remotePath: remotePath)
                let hydrated = hydrateRemoteFromCacheIfAvailable()
                refreshRemote(showSpinner: !hydrated)
            }
        } else {
            if localHistory.goForward() {
                localPath = localHistory.currentPath
                tabManager.updateActiveTab(localPath: localPath)
                refreshLocal()
            }
        }
    }

    @discardableResult
    private func hydrateRemoteFromCacheIfAvailable() -> Bool {
        guard let profileID = connectedProfile?.id,
              let cached = directoryCache.entries(for: profileID, path: remotePath) else {
            return false
        }
        remoteFiles = cached
        remoteSelection = []
        loadingRemote = false
        return true
    }

    func scheduleRemoteRefresh(delayMs: Int = 250) {
        scheduledRemoteRefreshTask?.cancel()
        let clampedMs = max(0, delayMs)
        scheduledRemoteRefreshTask = Task { @MainActor [weak self] in
            if clampedMs > 0 {
                try? await Task.sleep(nanoseconds: UInt64(clampedMs) * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.scheduledRemoteRefreshTask = nil
            self.refreshRemote()
        }
    }

    func scheduleLocalRefresh(delayMs: Int = 250) {
        scheduledLocalRefreshTask?.cancel()
        let clampedMs = max(0, delayMs)
        scheduledLocalRefreshTask = Task { @MainActor [weak self] in
            if clampedMs > 0 {
                try? await Task.sleep(nanoseconds: UInt64(clampedMs) * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.scheduledLocalRefreshTask = nil
            self.refreshLocal()
        }
    }

    func refreshLocal() {
        scheduledLocalRefreshTask?.cancel()
        scheduledLocalRefreshTask = nil
        localTask?.cancel()
        let path = localPath, hidden = showHidden, generation = UUID()
        localGeneration = generation; loadingLocal = true
        localTask = Task {
            do {
                let files = try await Task.detached { try LocalFiles.list(URL(fileURLWithPath: path), showHidden: hidden) }.value
                guard generation == localGeneration else { return }
                localFiles = files; localSelection = []
            } catch { if generation == localGeneration { self.presentError(error) } }
            if generation == localGeneration { loadingLocal = false }
        }
    }

    func refreshRemote(showSpinner: Bool = true) {
        scheduledRemoteRefreshTask?.cancel()
        scheduledRemoteRefreshTask = nil
        guard let client else { return }
        browseTask?.cancel()
        let path = remotePath, generation = UUID()
        remoteGeneration = generation
        loadingRemote = showSpinner
        rulesAndTranscriptStore.appendTranscript(
            for: client.profile,
            category: .command,
            message: "LIST \(path)"
        )
        browseTask = Task {
            do {
                let files = try await client.list(path)
                guard generation == remoteGeneration else { return }
                directoryCache.store(files, for: client.profile.id, path: path)
                remoteFiles = files
                if showSpinner {
                    remoteSelection = []
                } else {
                    let validIDs = Set(files.map(\.id))
                    remoteSelection = remoteSelection.intersection(validIDs)
                }
                if needsConnectionHistoryRecord {
                    needsConnectionHistoryRecord = false
                    recordConnectionHistory(for: client.profile, remotePath: path)
                }
                rulesAndTranscriptStore.appendTranscript(
                    for: client.profile,
                    category: .response,
                    message: "Listed \(files.count) item(s) in \(path)"
                )
            } catch let failure as TransferError {
                guard generation == remoteGeneration else { return }
                if case .hostKeyRequired(let key, let changed) = failure, !changed {
                    rulesAndTranscriptStore.appendTranscript(
                        for: client.profile,
                        category: .connect,
                        message: "Host key verification required for \(client.profile.host)"
                    )
                    hostChallenge = HostChallenge(key: key, profile: client.profile)
                } else { presentError(failure, protocolKind: client.profile.protocolKind) }
            } catch is CancellationError { }
            catch { if generation == remoteGeneration { self.presentError(error, protocolKind: client.profile.protocolKind) } }
            if generation == remoteGeneration { loadingRemote = false; connecting = false }
        }
    }

    func open(_ entry: FileEntry, remote: Bool) {
        if entry.isDirectory {
            if remote { navigateRemote(to: entry.path) }
            else { navigateLocal(to: entry.path) }
            return
        }
        switch FilesPreferencesStore.shared.doubleClickAction {
        case .transfer:
            if remote { download([entry]) }
            else if client != nil { upload([entry]) }
            else { NSWorkspace.shared.open(URL(fileURLWithPath: entry.path)) }
        case .editBuiltIn:
            if TextFileHelper.isTextFileName(entry.name) || fileRulesStore.isAsciiTransferFile(entry.name) {
                openEditor(for: entry, remote: remote)
            } else if remote {
                download([entry])
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: entry.path))
            }
        case .editExternal:
            openInExternalEditor(entry, remote: remote)
        case .doNothing:
            return
        }
    }

    func parent(remote: Bool) {
        if remote { navigateRemote(to: RemotePath.parent(remotePath)) }
        else { navigateLocal(to: URL(fileURLWithPath: localPath).deletingLastPathComponent().path) }
    }

    func chooseLocal() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { navigateLocal(to: url.path) }
    }

    // MARK: - Uploads & Downloads
    func uploadSelection() { upload(localFiles.filter { localSelection.contains($0.id) }) }
    func downloadSelection() { download(remoteFiles.filter { remoteSelection.contains($0.id) }) }

    /// 上传到指定远程目录（默认当前远程目录）；目标不是当前目录时先列出它用于冲突判断。
    func upload(_ entries: [FileEntry], to remoteDirectory: String? = nil, bypassingRules: Bool = false) {
        guard let client else { error = L10n.tr("请先连接服务器。", "Connect to a server first."); return }
        guard !entries.isEmpty else { return }
        let target = RemotePath.normalize(remoteDirectory ?? remotePath)
        rulesAndTranscriptStore.appendTranscript(
            for: client.profile,
            category: .command,
            message: "PUT \(entries.count) item(s) -> \(target)\(bypassingRules ? " [bypassing rules]" : "")"
        )
        if target == remotePath {
            enqueueUploads(entries, to: target, existing: remoteFiles.map(\.name), client: client, bypassingRules: bypassingRules)
            return
        }
        Task { [weak self] in
            do {
                let names = try await client.list(target).map(\.name)
                self?.enqueueUploads(entries, to: target, existing: names, client: client, bypassingRules: bypassingRules)
            } catch { self?.error = error.localizedDescription }
        }
    }

    private func enqueueUploads(_ entries: [FileEntry], to target: String, existing: [String], client: RemoteClient, bypassingRules: Bool = false) {
        var names = existing
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        for entry in entries {
            if !bypassingRules && FileRulesStore.matchesAny(
                rules: activeSkipRules,
                name: entry.name,
                relativePath: entry.name,
                isDirectory: entry.isDirectory,
                size: entry.size,
                modified: entry.modified,
                scope: .transfersAndSync
            ) {
                rulesAndTranscriptStore.appendTranscript(
                    for: client.profile,
                    category: .transfer,
                    message: "Skipped \(entry.name) matching Skip Rules"
                )
                continue
            }
            let name = entry.isDirectory
                ? uploadDirectory(entry, to: target, existing: names, client: client, bypassingRules: bypassingRules)
                : uploadSingleFile(entry, to: target, existing: names, client: client)
            if let name { names.append(name) }
        }
    }

    private func uploadSingleFile(_ entry: FileEntry, to targetDir: String, existing: [String], client: RemoteClient) -> String? {
        do {
            guard let decision = resolveTransferConflict(entry.name, isDirectory: false, direction: .upload, existing: existing) else { return nil }
            let targetName = decision.targetName
            let overwrite = decision.overwrite
            let finalTarget = try RemotePath.join(targetDir, targetName)
            let remoteURL = FileClipboard.preferredUploadURLString(
                forRemotePath: finalTarget,
                isDirectory: false,
                profile: client.profile
            )
            let copyURL = rulesAndTranscriptStore.copyURLAfterUpload
            queue.enqueue(
                name: targetName,
                direction: .upload,
                copyURLOnComplete: copyURL,
                remoteURLString: remoteURL
            ) { [weak self] progress in
                let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                let task = try ResumableTransfer(
                    direction: .upload,
                    local: URL(fileURLWithPath: entry.path),
                    remote: finalTarget,
                    profile: activeClient.profile,
                    overwrite: overwrite
                )
                try await task.run(client: activeClient, progress: progress)
                await MainActor.run {
                    self?.directoryCache.invalidate(profileID: activeClient.profile.id, path: targetDir)
                    if self?.connectedProfile?.id == activeClient.profile.id {
                        self?.scheduleRemoteRefresh()
                    }
                }
            }
            return targetName
        } catch { self.presentError(error, protocolKind: client.profile.protocolKind); return nil }
    }

    private func uploadDirectory(_ entry: FileEntry, to targetDir: String, existing: [String], client: RemoteClient, bypassingRules: Bool = false) -> String? {
        let rootURL = URL(fileURLWithPath: entry.path)
        guard let decision = resolveTransferConflict(entry.name, isDirectory: true, direction: .upload, existing: existing) else { return nil }
        let folderName = decision.targetName
        let finalOverwrite = decision.overwrite
        let baseRemoteFolder = RemotePath.normalize(targetDir + "/" + folderName)
        let includeHidden = showHidden
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        Task { [weak self] in
            guard let self else { return }
            do {
                try await client.mkdirRecursive(baseRemoteFolder)
                self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: targetDir)
                let rawItems = try await Task.detached(priority: .userInitiated) {
                    try LocalFiles.walk(rootURL, showHidden: includeHidden)
                }.value
                let items = bypassingRules
                    ? rawItems
                    : FileRulesStore.filterLocalItems(
                        rawItems,
                        rules: activeSkipRules,
                        scope: .transfersAndSync
                    )
                let skippedCount = rawItems.count - items.count
                if skippedCount > 0 {
                    self.rulesAndTranscriptStore.appendTranscript(
                        for: client.profile,
                        category: .transfer,
                        message: "Skipped \(skippedCount) item(s) in \(folderName) matching Skip Rules"
                    )
                }
                for item in items {
                    let targetRemote = RemotePath.normalize(baseRemoteFolder + "/" + item.relativePath)
                    if item.isDirectory {
                        try await client.mkdirRecursive(targetRemote)
                    } else {
                        let parent = RemotePath.parent(targetRemote)
                        try await client.mkdirRecursive(parent)
                        queue.enqueue(name: "\(folderName)/\(item.relativePath)", direction: .upload) { [weak self] progress in
                            let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                            let task = try ResumableTransfer(
                                direction: .upload,
                                local: item.fileURL,
                                remote: targetRemote,
                                profile: activeClient.profile,
                                overwrite: finalOverwrite
                            )
                            try await task.run(client: activeClient, progress: progress)
                            await MainActor.run {
                                self?.directoryCache.invalidateSubtree(profileID: activeClient.profile.id, prefix: targetDir)
                                if self?.connectedProfile?.id == activeClient.profile.id {
                                    self?.scheduleRemoteRefresh()
                                }
                            }
                        }
                    }
                }
                scheduleRemoteRefresh()
            } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
        }
        return folderName
    }

    /// 下载到指定本地目录（默认当前本地目录）。
    func download(_ entries: [FileEntry], to localDirectory: String? = nil, bypassingRules: Bool = false) {
        guard let client else { error = L10n.tr("请先连接服务器。", "Connect to a server first."); return }
        guard !entries.isEmpty else { return }
        let target = localDirectory ?? localPath
        rulesAndTranscriptStore.appendTranscript(
            for: client.profile,
            category: .command,
            message: "GET \(entries.count) item(s) -> \(URL(fileURLWithPath: target).lastPathComponent)\(bypassingRules ? " [bypassing rules]" : "")"
        )
        let localDir = URL(fileURLWithPath: target)
        var names = (try? FileManager.default.contentsOfDirectory(atPath: target)) ?? []
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        for entry in entries {
            if !bypassingRules && FileRulesStore.matchesAny(
                rules: activeSkipRules,
                name: entry.name,
                relativePath: entry.name,
                isDirectory: entry.isDirectory,
                size: entry.size,
                modified: entry.modified,
                scope: .transfersAndSync
            ) {
                rulesAndTranscriptStore.appendTranscript(
                    for: client.profile,
                    category: .transfer,
                    message: "Skipped \(entry.name) matching Skip Rules"
                )
                continue
            }
            let name = entry.isDirectory
                ? downloadDirectory(entry, to: localDir, existing: names, client: client, bypassingRules: bypassingRules)
                : downloadSingleFile(entry, to: localDir, existing: names, client: client)
            if let name { names.append(name) }
        }
    }

    private func downloadSingleFile(_ entry: FileEntry, to localDir: URL, existing: [String], client: RemoteClient) -> String? {
        guard let decision = resolveTransferConflict(entry.name, isDirectory: false, direction: .download, existing: existing) else { return nil }
        let targetName = decision.targetName
        let overwrite = decision.overwrite
        let destination = localDir.appendingPathComponent(targetName)
        queue.enqueue(name: targetName, direction: .download) { [weak self] progress in
            let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
            let task = try ResumableTransfer(
                direction: .download,
                local: destination,
                remote: entry.path,
                profile: activeClient.profile,
                overwrite: overwrite
            )
            try await task.run(client: activeClient, progress: progress)
            await MainActor.run { self?.scheduleLocalRefresh() }
        }
        return targetName
    }

    private func downloadDirectory(_ entry: FileEntry, to localParent: URL, existing: [String], client: RemoteClient, bypassingRules: Bool = false) -> String? {
        guard let decision = resolveTransferConflict(entry.name, isDirectory: true, direction: .download, existing: existing) else { return nil }
        let folderName = decision.targetName
        let finalOverwrite = decision.overwrite
        let finalBaseLocalDir = localParent.appendingPathComponent(folderName)
        let remoteBase = entry.path
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        let enabledRules = bypassingRules ? [] : activeSkipRules.filter { $0.isEnabled && $0.scope.appliesToTransfers }
        Task { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: finalBaseLocalDir, withIntermediateDirectories: true)
                let remoteItems = try await client.listRecursive(remoteBase)
                for item in remoteItems {
                    guard item.path != remoteBase else { continue }
                    var rel = String(item.path.dropFirst(remoteBase.count))
                    if rel.hasPrefix("/") { rel.removeFirst() }
                    guard !rel.isEmpty else { continue }
                    if !bypassingRules && FileRulesStore.shouldSkipItem(
                        relativePath: rel,
                        isDirectory: item.isDirectory,
                        size: item.size,
                        modified: item.modified,
                        enabledRules: enabledRules
                    ) {
                        continue
                    }
                    let localTarget = finalBaseLocalDir.appendingPathComponent(rel)
                    if item.isDirectory {
                        try FileManager.default.createDirectory(at: localTarget, withIntermediateDirectories: true)
                    } else {
                        try FileManager.default.createDirectory(at: localTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
                        queue.enqueue(name: "\(folderName)/\(rel)", direction: .download) { [weak self] progress in
                            let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                            let task = try ResumableTransfer(
                                direction: .download,
                                local: localTarget,
                                remote: item.path,
                                profile: activeClient.profile,
                                overwrite: finalOverwrite
                            )
                            try await task.run(client: activeClient, progress: progress)
                            await MainActor.run { self?.scheduleLocalRefresh() }
                        }
                    }
                }
                scheduleLocalRefresh()
            } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
        }
        return folderName
    }

    /// 目标已存在时按偏好或询问处理；返回最终名称与是否覆盖，跳过时返回 nil。
    private func resolveConflict(_ name: String, existing: [String]) -> (String, Bool)? {
        guard existing.contains(name) else { return (name, false) }
        switch confirmConflict(name) {
        case .skip: return nil
        case .overwrite, .merge: return (name, true)
        case .keepBoth: return (RemotePath.uniqueName(for: name, existingNames: existing), false)
        }
    }

    private func resolveTransferConflict(
        _ name: String,
        isDirectory: Bool,
        direction: TransferDirection,
        existing: [String]
    ) -> (targetName: String, overwrite: Bool, resume: Bool)? {
        guard existing.contains(name) else { return (name, false, false) }

        if isDirectory {
            switch TransferConflictMatrix.resolveFolderConflict(
                name: name,
                existingNames: existing,
                policy: conflictMatrix.folderPolicy(for: direction)
            ) {
            case .skip: return nil
            case .replace, .merge: return (name, true, false)
            case .ask:
                return resolveConflict(name, existing: existing).map { ($0.0, $0.1, false) }
            }
        }

        switch TransferConflictMatrix.resolveFileConflict(
            name: name,
            existingNames: existing,
            policy: conflictMatrix.filePolicy(for: direction)
        ) {
        case .skip:
            return nil
        case .replace(let targetName):
            return (targetName, true, false)
        case .resume(let targetName):
            return (targetName, true, true)
        case .keepBoth(let targetName):
            return (targetName, false, false)
        case .ask:
            let alert = NSAlert()
            alert.messageText = L10n.tr("目标 \(name) 已存在", "Target \"\(name)\" already exists")
            alert.informativeText = L10n.tr("请选择如何处理此冲突：", "Choose how to resolve this conflict:")
            alert.addButton(withTitle: FileConflictPolicy.replace.localizedTitle)
            alert.addButton(withTitle: FileConflictPolicy.resume.localizedTitle)
            alert.addButton(withTitle: FileConflictPolicy.keepBoth.localizedTitle)
            alert.addButton(withTitle: FileConflictPolicy.skip.localizedTitle)
            switch alert.runModal() {
            case .alertFirstButtonReturn: return (name, true, false)
            case .alertSecondButtonReturn: return (name, true, true)
            case .alertThirdButtonReturn: return (RemotePath.uniqueName(for: name, existingNames: existing), false, false)
            default: return nil
            }
        }
    }

    private func confirmConflict(_ name: String) -> ConflictResolution {
        switch defaultConflictPreference {
        case .overwrite: return .overwrite
        case .merge: return .merge
        case .keepBoth: return .keepBoth
        case .skip: return .skip
        case .ask: break
        }
        let alert = NSAlert()
        alert.messageText = L10n.tr("目标 \(name) 已存在", "Target \"\(name)\" already exists")
        alert.informativeText = L10n.tr("请选择如何处理此冲突：", "Choose how to resolve this conflict:")
        alert.addButton(withTitle: ConflictResolution.overwrite.localizedTitle)
        alert.addButton(withTitle: ConflictResolution.merge.localizedTitle)
        alert.addButton(withTitle: ConflictResolution.keepBoth.localizedTitle)
        alert.addButton(withTitle: ConflictResolution.skip.localizedTitle)
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn: return .overwrite
        case .alertSecondButtonReturn: return .merge
        case .alertThirdButtonReturn: return .keepBoth
        default: return .skip
        }
    }

    func cancelTransfer(_ id: UUID) { queue.cancel(id: id) }
    func retryTransfer(_ id: UUID) { queue.retry(id: id) }
    func clearCompletedTransfers() { queue.clearCompleted() }
    func cancelAllTransfers() { queue.cancelAll() }

    func queueMoveToTop(_ id: UUID) {
        queue.moveToTop(id: id)
        transferTasks = queue.items
    }

    @discardableResult
    func queueRetryAllFailed() -> Int {
        let count = queue.retryAllFailed()
        transferTasks = queue.items
        return count
    }

    func stopExternalEditSession(id: UUID) {
        externalEditorManager.removeSession(id: id)
        activeExternalEditSessions = externalEditorManager.activeSessions()
    }

    func createFolder(remote: Bool) {
        guard let name = askName(
            title: L10n.tr("新建文件夹", "New Folder"),
            initial: L10n.tr("新文件夹", "Untitled Folder")
        ) else { return }
        do {
            try RemotePath.validateName(name)
            if remote, let client {
                let targetParent = remotePath
                let path = try RemotePath.join(targetParent, name)
                Task {
                    do {
                        try await client.mkdir(path)
                        self.directoryCache.invalidate(profileID: client.profile.id, path: targetParent)
                        self.refreshRemote()
                    } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
                }
            } else {
                try FileManager.default.createDirectory(at: URL(fileURLWithPath: localPath).appendingPathComponent(name), withIntermediateDirectories: false)
                refreshLocal()
            }
        } catch { self.presentError(error, protocolKind: remote ? connectedProfile?.protocolKind : nil) }
    }

    func rename(_ entry: FileEntry, remote: Bool) {
        guard let name = askName(title: L10n.tr("重命名", "Rename"), initial: entry.name) else { return }
        performRename(entry, to: name, remote: remote)
    }

    func performRename(_ entry: FileEntry, to proposedName: String, remote: Bool) {
        do {
            try RemotePath.validateName(proposedName)
            let parentDir = RemotePath.parent(entry.path)
            if remote, let client {
                let destination = try RemotePath.join(parentDir, proposedName)
                if destination == entry.path { return }
                if parentDir == remotePath && remoteFiles.contains(where: { $0.path == destination }) {
                    throw TransferError.conflict(proposedName)
                }
                Task {
                    do {
                        try await client.rename(entry.path, to: destination)
                        self.directoryCache.invalidate(profileID: client.profile.id, path: parentDir)
                        if entry.isDirectory {
                            self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: entry.path)
                        }
                        self.refreshRemote()
                    } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
                }
            } else {
                try FileManager.default.moveItem(at: URL(fileURLWithPath: entry.path), to: URL(fileURLWithPath: parentDir).appendingPathComponent(proposedName))
                refreshLocal()
            }
        } catch { self.presentError(error, protocolKind: remote ? connectedProfile?.protocolKind : nil) }
    }

    func delete(_ entry: FileEntry, remote: Bool) {
        if FilesPreferencesStore.shared.askBeforeDeleting {
            let alert = NSAlert()
            alert.messageText = L10n.tr("删除 \(entry.name)？", "Delete \"\(entry.name)\"?")
            alert.informativeText = remote
                ? L10n.tr("服务器删除无法从本机废纸篓恢复。", "Remote deletion is permanent and cannot be undone from local Trash.")
                : L10n.tr("文件将移到废纸篓。", "The item will be moved to the Trash.")
            alert.addButton(withTitle: L10n.tr("删除", "Delete"))
            alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if remote, let client {
            let parentDir = RemotePath.parent(entry.path)
            Task {
                do {
                    try await client.remove(entry.path, directory: entry.isDirectory)
                    self.directoryCache.invalidate(profileID: client.profile.id, path: parentDir)
                    if entry.isDirectory {
                        self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: entry.path)
                    }
                    self.refreshRemote()
                } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
            }
        } else {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil); refreshLocal() }
            catch { self.presentError(error) }
        }
    }

    private func saveActiveTabSnapshot() {
        let currentId = tabManager.activeTabId
        tabManager.updateActiveTab(localPath: localPath, remotePath: remotePath)
        tabSnapshots[currentId] = TabStateSnapshot(
            localPath: localPath,
            remotePath: remotePath,
            connectedProfile: connectedProfile,
            credentials: credentials,
            localFiles: localFiles,
            remoteFiles: remoteFiles,
            localHistory: localHistory,
            remoteHistory: remoteHistory
        )
    }

    func addNewTab() {
        saveActiveTabSnapshot()
        tabManager.createTab(
            title: connectedProfile?.name.isEmpty == false ? connectedProfile!.name : L10n.tr("新标签页", "New Tab"),
            localPath: localPath,
            remotePath: remotePath,
            connectedProfileId: connectedProfile?.id,
            connectedProfileName: connectedProfile?.name
        )
        saveActiveTabSnapshot()
    }

    private func cancelPendingNavigationTasks() {
        scheduledLocalRefreshTask?.cancel()
        scheduledLocalRefreshTask = nil
        scheduledRemoteRefreshTask?.cancel()
        scheduledRemoteRefreshTask = nil
        localTask?.cancel()
        localTask = nil
        browseTask?.cancel()
        browseTask = nil
        localGeneration = UUID()
        remoteGeneration = UUID()
        loadingLocal = false
        loadingRemote = false
        connecting = false
        needsConnectionHistoryRecord = false
    }

    func duplicateTab(_ id: UUID) {
        saveActiveTabSnapshot()
        cancelPendingNavigationTasks()
        let sourceSnapshot = tabSnapshots[id]
        guard let newId = tabManager.duplicateTab(id: id) else { return }
        if let sourceSnapshot {
            tabSnapshots[newId] = sourceSnapshot
        }
        if let snapshot = tabSnapshots[newId] {
            localPath = snapshot.localPath
            remotePath = snapshot.remotePath
            connectedProfile = snapshot.connectedProfile
            credentials = snapshot.credentials
            selectedServer = snapshot.connectedProfile?.id
            localFiles = snapshot.localFiles
            remoteFiles = snapshot.remoteFiles
            localHistory = snapshot.localHistory
            remoteHistory = snapshot.remoteHistory
            localSelection = []
            remoteSelection = []
            syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
        }
    }

    func closeOtherTabs(keeping id: UUID) {
        if id != tabManager.activeTabId {
            selectTab(id)
        }
        saveActiveTabSnapshot()
        tabSnapshots = tabSnapshots.filter { $0.key == id }
        tabManager.closeOtherTabs(keeping: id)
    }

    func connectSavedInNewTab(_ profile: ServerProfile) {
        saveActiveTabSnapshot()
        let label = profile.name.isEmpty ? profile.host : profile.name
        let newId = tabManager.createTab(
            title: label,
            localPath: localPath,
            remotePath: RemotePath.normalize(profile.initialPath),
            connectedProfileId: profile.id,
            connectedProfileName: label
        )
        connectedProfile = nil
        remoteFiles = []
        remoteSelection = []
        layout.rightPaneSource = .primaryRemote
        tabSnapshots[newId] = TabStateSnapshot(
            localPath: localPath,
            remotePath: RemotePath.normalize(profile.initialPath),
            connectedProfile: nil,
            credentials: Credentials(),
            localFiles: localFiles,
            remoteFiles: [],
            localHistory: localHistory,
            remoteHistory: NavigationHistory(initialPath: profile.initialPath)
        )
        connectSavedApplyingFolderLink(profile)
    }

    func selectTab(_ id: UUID) {
        guard id != tabManager.activeTabId else { return }
        saveActiveTabSnapshot()
        cancelPendingNavigationTasks()
        tabManager.selectTab(id)
        if let snapshot = tabSnapshots[id] {
            localPath = snapshot.localPath
            remotePath = snapshot.remotePath
            connectedProfile = snapshot.connectedProfile
            credentials = snapshot.credentials
            selectedServer = snapshot.connectedProfile?.id
            localFiles = snapshot.localFiles
            remoteFiles = snapshot.remoteFiles
            localHistory = snapshot.localHistory
            remoteHistory = snapshot.remoteHistory
            localSelection = []
            remoteSelection = []
            syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
            return
        }
        if let tab = tabManager.activeTab {
            localPath = tab.localPath
            localHistory = NavigationHistory(initialPath: tab.localPath)
            remotePath = tab.remotePath
            remoteHistory = NavigationHistory(initialPath: tab.remotePath)
            localSelection = []
            remoteSelection = []
            syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
            if let pid = tab.connectedProfileId, let profile = profiles.first(where: { $0.id == pid }) {
                connectSaved(profile)
            } else if tab.connectedProfileId == nil {
                disconnect(confirmActiveTransfers: false)
            }
            refreshLocal()
        }
    }

    func selectPreviousTab() {
        let tabs = tabManager.tabs
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == tabManager.activeTabId }) else { return }
        let prevIndex = (idx - 1 + tabs.count) % tabs.count
        selectTab(tabs[prevIndex].id)
    }

    func selectNextTab() {
        let tabs = tabManager.tabs
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == tabManager.activeTabId }) else { return }
        let nextIndex = (idx + 1) % tabs.count
        selectTab(tabs[nextIndex].id)
    }

    func closeTab(_ id: UUID) {
        if activeTransferCount > 0 {
            guard confirmActiveTransfersResolution(actionLabel: L10n.tr("关闭标签页", "Close Tab")) else {
                return
            }
        }
        tabSnapshots.removeValue(forKey: id)
        let wasActive = (id == tabManager.activeTabId)
        tabManager.closeTab(id: id)
        if wasActive {
            cancelPendingNavigationTasks()
            let newActiveId = tabManager.activeTabId
            if let snapshot = tabSnapshots[newActiveId] {
                localPath = snapshot.localPath
                remotePath = snapshot.remotePath
                connectedProfile = snapshot.connectedProfile
                credentials = snapshot.credentials
                selectedServer = snapshot.connectedProfile?.id
                localFiles = snapshot.localFiles
                remoteFiles = snapshot.remoteFiles
                localHistory = snapshot.localHistory
                remoteHistory = snapshot.remoteHistory
                localSelection = []
                remoteSelection = []
                syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
            } else if let tab = tabManager.activeTab {
                localPath = tab.localPath
                remotePath = tab.remotePath
                localSelection = []
                remoteSelection = []
                syncNavManager.updateRoots(localRoot: localPath, remoteRoot: remotePath)
                refreshLocal()
                if connectedProfile != nil { refreshRemote() }
            }
        }
    }

    private func confirmActiveTransfersResolution(actionLabel: String) -> Bool {
        let count = activeTransferCount
        guard count > 0 else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr(
            "仍有 \(count) 个传输任务正在进行",
            "\(count) Active Transfer(s) in Progress"
        )
        alert.informativeText = L10n.tr(
            "执行「\(actionLabel)」前，请选择取消正在进行的传输还是保持其在后台继续运行。",
            "Before performing \"\(actionLabel)\", choose whether to cancel active transfers or keep them running in the background."
        )
        alert.addButton(withTitle: L10n.tr("取消传输并\(actionLabel)", "Cancel Transfers & \(actionLabel)"))
        alert.addButton(withTitle: L10n.tr("保持后台传输并继续", "Keep Transfers Running"))
        alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            queue.cancelAll()
            return true
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func handleQueueCompletionNotifications(for tasks: [TransferTaskItem]) {
        let currentIDs = Set(tasks.map(\.id))
        knownTransferStates = knownTransferStates.filter { currentIDs.contains($0.key) }

        for item in tasks {
            let prev = knownTransferStates[item.id]
            knownTransferStates[item.id] = item.state
            if prev != .completed && item.state == .completed {
                postTransferCompleteNotification(for: item)
            } else if prev != .failed && item.state == .failed && !conflictMatrix.continueAfterError && !queue.isPaused {
                queue.pause()
                flashNotice(L10n.tr("遇到错误已暂停传输队列", "Queue paused due to transfer error"))
            }
        }
    }

    private func postTransferCompleteNotification(for item: TransferTaskItem) {
        if FilesPreferencesStore.shared.playSoundOnTransferComplete {
            let now = Date()
            if lastCompletionSoundDate.map({ now.timeIntervalSince($0) >= 0.8 }) ?? true {
                lastCompletionSoundDate = now
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
        }

        guard FilesPreferencesStore.shared.notifyOnTransferComplete else { return }
        guard Bundle.main.bundleIdentifier != nil,
              Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        let title = item.direction == .upload
            ? L10n.tr("上传完成", "Upload Complete")
            : L10n.tr("下载完成", "Download Complete")
        let body = item.name

        Task { @MainActor [weak self] in
            guard let self else { return }
            let center = UNUserNotificationCenter.current()
            if !self.didRequestNotificationAuthorization {
                self.didRequestNotificationAuthorization = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(
                identifier: "aether-transfer-\(item.id.uuidString)",
                content: content,
                trigger: nil
            )
            try? await center.add(request)
        }
    }

    func applyPermissions(to entry: FileEntry, permissions: POSIXPermissions, remote: Bool) {
        if remote, let client {
            let parentDir = RemotePath.parent(entry.path)
            Task {
                do {
                    try await client.chmod(entry.path, permissions: permissions)
                    self.directoryCache.invalidate(profileID: client.profile.id, path: parentDir)
                    self.refreshRemote()
                } catch { self.presentError(error, protocolKind: client.profile.protocolKind) }
            }
        } else {
            do {
                try FileManager.default.setAttributes([.posixPermissions: permissions.octalInt], ofItemAtPath: entry.path)
                refreshLocal()
            } catch { self.presentError(error) }
        }
    }

    func executeBatchRename(plans: [RenameItemPlan], remote: Bool) {
        let validPlans = plans.filter { !$0.hasError && $0.originalName != $0.newName }
        guard !validPlans.isEmpty else { return }
        Task {
            if remote, let client {
                let baseRemote = remotePath
                for plan in validPlans {
                    do {
                        let source = try RemotePath.join(baseRemote, plan.originalName)
                        let target = try RemotePath.join(baseRemote, plan.newName)
                        try await client.rename(source, to: target)
                    } catch {
                        self.presentError(error, protocolKind: client.profile.protocolKind)
                    }
                }
                self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: baseRemote)
                self.refreshRemote()
            } else {
                let localDir = URL(fileURLWithPath: localPath)
                for plan in validPlans {
                    do {
                        let source = localDir.appendingPathComponent(plan.originalName)
                        let target = localDir.appendingPathComponent(plan.newName)
                        try FileManager.default.moveItem(at: source, to: target)
                    } catch {
                        self.error = L10n.tr("重命名 \(plan.originalName) 失败: \(error.localizedDescription)",
                                             "Failed to rename \(plan.originalName): \(error.localizedDescription)")
                    }
                }
                refreshLocal()
            }
        }
    }

    nonisolated private static func decodeTextWithFallback(_ data: Data) throws -> (text: String, encoding: TextFileEncoding) {
        let candidates: [TextFileEncoding] = [.utf8, .utf16, .gb18030, .isoLatin1]
        for candidate in candidates {
            if let decoded = try? TextFileHelper.decodeText(data, encoding: candidate) {
                return (decoded, candidate)
            }
        }
        throw TextFileEncodingError.decodingFailed(.utf8)
    }

    func openEditor(for entry: FileEntry, remote: Bool) {
        if remote, let client {
            Task {
                do {
                    let tempCache = FileManager.default.temporaryDirectory.appendingPathComponent("aether-edit-\(UUID().uuidString)-\(entry.name)")
                    defer { try? FileManager.default.removeItem(at: tempCache) }
                    try await client.download(entry.path, to: tempCache, overwrite: true)
                    let (data, text, detectedEncoding) = try await Task.detached(priority: .userInitiated) {
                        let data = try Data(contentsOf: tempCache)
                        let decoded = try Self.decodeTextWithFallback(data)
                        return (data, decoded.text, decoded.encoding)
                    }.value
                    self.editingFile = EditingFileContext(
                        name: entry.name,
                        path: entry.path,
                        remote: true,
                        content: text,
                        rawData: data,
                        encoding: detectedEncoding,
                        profileID: client.profile.id,
                        clientSnapshot: client
                    )
                } catch {
                    self.error = L10n.tr("无法以文本形式打开此文件：\(error.localizedDescription)",
                                         "Unable to open file as text: \(error.localizedDescription)")
                }
            }
        } else {
            let fileURL = URL(fileURLWithPath: entry.path)
            Task {
                do {
                    let (data, text, detectedEncoding) = try await Task.detached(priority: .userInitiated) {
                        let data = try Data(contentsOf: fileURL)
                        let decoded = try Self.decodeTextWithFallback(data)
                        return (data, decoded.text, decoded.encoding)
                    }.value
                    self.editingFile = EditingFileContext(
                        name: entry.name,
                        path: entry.path,
                        remote: false,
                        content: text,
                        rawData: data,
                        encoding: detectedEncoding
                    )
                } catch {
                    self.error = L10n.tr("无法以文本形式打开此文件：\(error.localizedDescription)",
                                         "Unable to open file as text: \(error.localizedDescription)")
                }
            }
        }
    }

    func saveEditorContent(_ newContent: String) {
        v3SaveEditorContent(newContent, encoding: editingFile?.encoding ?? .utf8)
    }

    func openTerminal(remote: Bool) {
        let shellCmd: String
        if remote, let server = connectedProfile {
            shellCmd = TerminalIntegration.sshCommand(for: server)
        } else {
            shellCmd = "cd \(ShellEscape.singleQuoted(localPath))"
        }
        let detected = TerminalIntegration.detectPreferredTerminal()
        if detected.kind == .apexTerm, let appURL = detected.appURL {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(shellCmd, forType: .string)
            NSWorkspace.shared.open(appURL)
            flashNotice(L10n.tr("已启动 ApexTerm 并复制终端指令", "Launched ApexTerm and copied SSH command"))
            return
        }
        let script = "tell application \"Terminal\" to do script \(ShellEscape.appleScriptQuoted(shellCmd))"
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    func flashNotice(_ text: String) {
        statusNotice = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.statusNotice == text {
                self?.statusNotice = nil
            }
        }
    }

    // MARK: - External Editor with Auto-Upload on Save (Transmit Parity)
    private func openFileWithPreferredEditor(_ fileURL: URL) {
        if let editorURL = FilesPreferencesStore.shared.preferredEditorURL(for: fileURL.lastPathComponent),
           FileManager.default.fileExists(atPath: editorURL.path) {
            NSWorkspace.shared.open(
                [fileURL],
                withApplicationAt: editorURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
            return
        }
        let editorPath = rulesAndTranscriptStore.preferredExternalEditorPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !editorPath.isEmpty && FileManager.default.fileExists(atPath: editorPath) {
            NSWorkspace.shared.open(
                [fileURL],
                withApplicationAt: URL(fileURLWithPath: editorPath),
                configuration: NSWorkspace.OpenConfiguration()
            )
        } else {
            NSWorkspace.shared.open(fileURL)
        }
    }

    private func startExternalEditorWatcher() {
        externalEditorWatchTask?.cancel()
        let manager = externalEditorManager
        externalEditorWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let modifiedSessions = await Task.detached(priority: .utility) {
                    manager.drainModifiedSessions()
                }.value
                guard !modifiedSessions.isEmpty else { continue }
                self.activeExternalEditSessions = manager.activeSessions()
                for session in modifiedSessions {
                    let creds: Credentials = {
                        if let cached = self.externalEditCredentialsByProfileID[session.profile.id] {
                            return cached
                        }
                        if self.connectedProfile?.id == session.profile.id {
                            return self.credentials
                        }
                        return self.loadCredentials(for: session.profile)
                    }()
                    let sessionClient = RemoteClient(
                        profile: session.profile,
                        credentials: creds,
                        speedLimitBytesPerSec: self.queue.speedLimitBytesPerSec,
                        transferMode: self.effectiveTransferMode(for: session.profile)
                    )
                    self.rulesAndTranscriptStore.appendTranscript(
                        for: session.profile,
                        category: .transfer,
                        message: "External editor change detected; auto-uploading \(session.entryName) -> \(session.remotePath)"
                    )
                    let remoteURL = FileClipboard.preferredUploadURLString(
                        forRemotePath: session.remotePath,
                        isDirectory: false,
                        profile: session.profile
                    )
                    self.queue.enqueue(
                        name: "\(L10n.tr("外部编辑自动回传", "Auto-Save Upload")): \(session.entryName)",
                        direction: .upload,
                        copyURLOnComplete: false,
                        remoteURLString: remoteURL
                    ) { [weak self] progress in
                        try await sessionClient.upload(session.localFileURL, to: session.remotePath, overwrite: true, progress: progress)
                        await MainActor.run {
                            self?.rulesAndTranscriptStore.appendTranscript(
                                for: session.profile,
                                category: .transfer,
                                message: "External editor auto-upload completed: \(session.entryName) -> \(session.remotePath)"
                            )
                            self?.flashNotice(L10n.tr("已自动回传外部修改：\(session.entryName)", "Auto-uploaded saved changes: \(session.entryName)"))
                            self?.directoryCache.invalidate(profileID: session.profile.id, path: RemotePath.parent(session.remotePath))
                            if self?.connectedProfile?.id == session.profile.id {
                                self?.scheduleRemoteRefresh()
                            }
                        }
                    }
                }
            }
        }
    }

    func openInExternalEditor(_ entry: FileEntry, remote: Bool, clientOverride: RemoteClient? = nil) {
        guard !entry.isDirectory else { return }
        if !remote {
            openFileWithPreferredEditor(URL(fileURLWithPath: entry.path))
            return
        }
        guard let activeClient = clientOverride ?? client else { return }
        let sessionDir = externalEditorManager.stagingRootDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        let localFileURL = sessionDir.appendingPathComponent(entry.name)
        Task {
            do {
                try await activeClient.download(entry.path, to: localFileURL, overwrite: true)
                _ = try externalEditorManager.registerSession(
                    entryName: entry.name,
                    remotePath: entry.path,
                    localFileURL: localFileURL,
                    profile: activeClient.profile
                )
                self.externalEditCredentialsByProfileID[activeClient.profile.id] = activeClient.credentials
                self.activeExternalEditSessions = externalEditorManager.activeSessions()
                self.openFileWithPreferredEditor(localFileURL)
                self.rulesAndTranscriptStore.appendTranscript(
                    for: activeClient.profile,
                    category: .transfer,
                    message: "Opened \(entry.name) in external editor (auto-upload active)"
                )
                flashNotice(L10n.tr("已在外部编辑器打开 \(entry.name)，保存后将自动回传",
                                    "Opened \(entry.name) in external editor; saving will auto-upload"))
            } catch {
                self.error = L10n.tr("外部编辑器打开失败：\(error.localizedDescription)",
                                     "Failed to open in external editor: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Clipboard (Copy / Cut / Paste / Duplicate / Copy URL / Presigned S3 URL)
    func copySelection(remote: Bool, cut: Bool = false) {
        let entries = remote
            ? remoteFiles.filter { remoteSelection.contains($0.id) }
            : localFiles.filter { localSelection.contains($0.id) }
        guard !entries.isEmpty else { return }
        clipboard = FileClipboardPayload(
            entries: entries,
            sourceRemote: remote,
            sourceProfileId: remote ? connectedProfile?.id : nil,
            operation: cut ? .move : .copy
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entries.map(\.path).joined(separator: "\n"), forType: .string)
        flashNotice(L10n.tr("已\(cut ? "剪切" : "复制") \(entries.count) 个项目",
                            "\(cut ? "Cut" : "Copied") \(entries.count) item(s)"))
    }

    func pasteClipboard(toRemote targetRemote: Bool) {
        guard let payload = clipboard, !payload.entries.isEmpty else { return }
        if !payload.sourceRemote && targetRemote {
            upload(payload.entries, to: remotePath)
        } else if payload.sourceRemote && !targetRemote {
            download(payload.entries, to: localPath)
        } else if !payload.sourceRemote && !targetRemote {
            let urls = payload.entries.map { URL(fileURLWithPath: $0.path) }
            if payload.operation == .move {
                var moveFailed = false
                for url in urls {
                    let dst = URL(fileURLWithPath: localPath).appendingPathComponent(url.lastPathComponent)
                    do {
                        try FileManager.default.moveItem(at: url, to: dst)
                    } catch {
                        moveFailed = true
                        self.presentError(error)
                    }
                }
                if !moveFailed {
                    clipboard = nil
                }
                refreshLocal()
            } else {
                copyLocalURLs(urls, to: localPath)
            }
        } else if payload.sourceRemote && targetRemote, let client {
            guard payload.sourceProfileId == client.profile.id else {
                self.presentErrorMessage(
                    L10n.tr("剪切板项目来自另一个服务器连接，请切换到来源服务器或使用双远程拖放。",
                            "Clipboard items belong to a different server connection. Switch back or use server-to-server drag and drop."),
                    protocolKind: client.profile.protocolKind
                )
                return
            }
            if payload.operation == .move {
                let targetDir = remotePath
                Task {
                    var moveFailed = false
                    for item in payload.entries {
                        do {
                            let dst = try RemotePath.join(targetDir, item.name)
                            if dst != item.path {
                                try await client.rename(item.path, to: dst)
                                self.directoryCache.invalidate(profileID: client.profile.id, path: RemotePath.parent(item.path))
                                if item.isDirectory {
                                    self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: item.path)
                                }
                            }
                        } catch {
                            moveFailed = true
                            self.presentError(error, protocolKind: client.profile.protocolKind)
                        }
                    }
                    self.directoryCache.invalidate(profileID: client.profile.id, path: targetDir)
                    if !moveFailed {
                        self.clipboard = nil
                    }
                    self.refreshRemote()
                }
            } else {
                for item in payload.entries where !item.isDirectory {
                    duplicateItem(item, remote: true)
                }
            }
        }
    }

    var canCopySelectedPathsOrURLs: Bool {
        !resolvedSelectionEntries(for: focusedPaneRole).isEmpty
    }

    func copySelectedPaths() {
        let role = focusedPaneRole
        let entries = resolvedSelectionEntries(for: role)
        copyPaths(for: entries)
    }

    func copySelectedURLs() {
        let role = focusedPaneRole
        let entries = resolvedSelectionEntries(for: role)
        copyURLs(for: entries, role: role)
    }

    func copyPaths(for entries: [FileEntry]) {
        guard !entries.isEmpty else { return }
        let formatted = FileSelectionCopyFormatter.copyPaths(for: entries)
        guard !formatted.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        if entries.count == 1 {
            flashNotice(L10n.tr("已复制路径：\(formatted.prefix(48))", "Copied path to clipboard"))
        } else {
            flashNotice(L10n.tr("已复制 \(entries.count) 个项目路径", "Copied \(entries.count) path(s) to clipboard"))
        }
    }

    func copyURLs(for entries: [FileEntry], role: BrowserPaneRole) {
        guard !entries.isEmpty else { return }
        let targetProfile: ServerProfile? = {
            switch role {
            case .leftLocal, .secondLocal:
                return nil
            case .primaryRemote:
                return connectedProfile
            case .secondRemote:
                return layout.secondRemoteProfile
            }
        }()
        let formatted = FileSelectionCopyFormatter.copyURLs(
            for: entries,
            remote: role.isRemote,
            profile: targetProfile
        )
        guard !formatted.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        if entries.count == 1 {
            flashNotice(L10n.tr("已复制 URL：\(formatted.prefix(48))", "Copied URL to clipboard"))
        } else {
            flashNotice(L10n.tr("已复制 \(entries.count) 个项目 URL", "Copied \(entries.count) URL(s) to clipboard"))
        }
    }

    func copyPathOrURL(_ entry: FileEntry, remote: Bool, asURL: Bool, presignedS3: Bool = false) {
        if presignedS3, remote, let client {
            do {
                let stringToCopy = try client.presignedDownloadURL(for: entry.path, expiresIn: 3600).absoluteString
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(stringToCopy, forType: .string)
                flashNotice(L10n.tr("已复制到剪贴板：\(stringToCopy.prefix(48))", "Copied to clipboard"))
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        if asURL {
            copyURLs(for: [entry], role: remote ? .primaryRemote : .leftLocal)
        } else {
            copyPaths(for: [entry])
        }
    }

    func duplicateItem(_ entry: FileEntry, remote: Bool) {
        if !remote {
            let existing = localFiles.map(\.name)
            let newName = FileClipboard.duplicateName(for: entry.name, existingNames: existing)
            let src = URL(fileURLWithPath: entry.path)
            let dst = URL(fileURLWithPath: localPath).appendingPathComponent(newName)
            do {
                try FileManager.default.copyItem(at: src, to: dst)
                refreshLocal()
            } catch {
                self.error = error.localizedDescription
            }
        } else if let client, !entry.isDirectory {
            let existing = remoteFiles.map(\.name)
            let newName = FileClipboard.duplicateName(for: entry.name, existingNames: existing)
            guard let targetRemote = try? RemotePath.join(remotePath, newName) else { return }
            let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("aether-dup-\(UUID().uuidString)-\(entry.name)")
            queue.enqueue(name: "\(L10n.tr("创建副本", "Duplicate")): \(newName)", direction: .upload) { [weak self] progress in
                let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                try await activeClient.download(entry.path, to: tempFile, overwrite: true)
                defer { try? FileManager.default.removeItem(at: tempFile) }
                try await activeClient.upload(tempFile, to: targetRemote, overwrite: false, progress: progress)
                await MainActor.run {
                    self?.directoryCache.invalidate(profileID: activeClient.profile.id, path: RemotePath.parent(targetRemote))
                    if self?.connectedProfile?.id == activeClient.profile.id {
                        self?.scheduleRemoteRefresh()
                    }
                }
            }
        }
    }

    // MARK: - SSH Config Import & Encrypted Profile Vault Sync
    func importSSHConfigHosts() -> Int {
        let parsed = SSHConfigParser.parseDefaultConfig()
        var added = 0
        for entry in parsed {
            let candidate = entry.toServerProfile()
            let exists = profiles.contains { $0.name == candidate.name && $0.host == candidate.host && $0.username == candidate.username }
            if !exists {
                profiles.append(candidate)
                added += 1
            }
        }
        if added > 0 { persist() }
        flashNotice(L10n.tr("已从 ~/.ssh/config 导入 \(added) 台主机", "Imported \(added) host(s) from ~/.ssh/config"))
        return added
    }

    func exportEncryptedVault(password: String) throws -> Data {
        try EncryptedProfileSync.encrypt(profiles: profiles, masterPassword: password)
    }

    @discardableResult
    func importEncryptedVault(data: Data, password: String) throws -> Int {
        let decrypted = try EncryptedProfileSync.decrypt(vaultData: data, masterPassword: password)
        for profile in decrypted {
            if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
                profiles[idx] = profile
            } else {
                profiles.append(profile)
            }
        }
        persist()
        flashNotice(L10n.tr("已解密并同步 \(decrypted.count) 个加密书签", "Decrypted and synced \(decrypted.count) bookmark(s)"))
        return decrypted.count
    }

    // MARK: - Menu Bar & Standalone Droplet Upload (Drop files onto any saved ServerProfile)
    func uploadDroppedURLs(_ urls: [URL], to profile: ServerProfile, remotePath targetRemoteOverride: String? = nil) {
        guard !urls.isEmpty else { return }
        let trimmedOverride = targetRemoteOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetRemoteDir = RemotePath.normalize(trimmedOverride.isEmpty ? profile.initialPath : trimmedOverride)
        let creds = loadCredentials(for: profile)
        if profile.needsPasswordPrompt(for: creds) {
            pendingDropletUpload = (urls: urls, profile: profile, remotePath: targetRemoteDir)
            passwordPrompt = profile
            return
        }
        enqueueDropletUpload(urls, to: profile, credentials: creds, remotePath: targetRemoteDir)
    }

    private func enqueueDropletUpload(_ urls: [URL], to profile: ServerProfile, credentials creds: Credentials, remotePath remoteDir: String) {
        let targetClient = RemoteClient(
            profile: profile,
            credentials: creds,
            speedLimitBytesPerSec: queue.speedLimitBytesPerSec,
            transferMode: effectiveTransferMode(for: profile)
        )
        let serverLabel = profile.name.isEmpty ? profile.host : profile.name
        let includeHidden = showHidden
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        let copyURL = rulesAndTranscriptStore.copyURLAfterUpload

        rulesAndTranscriptStore.appendTranscript(
            for: profile,
            category: .command,
            message: "Droplet upload \(urls.count) item(s) -> \(remoteDir)"
        )

        for url in urls {
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir {
                guard let baseRemoteFolder = try? RemotePath.join(remoteDir, name) else { continue }
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        try await targetClient.mkdirRecursive(baseRemoteFolder)
                        let rawItems = try await Task.detached(priority: .userInitiated) {
                            try LocalFiles.walk(url, showHidden: includeHidden)
                        }.value
                        let items = FileRulesStore.filterLocalItems(rawItems, rules: activeSkipRules, scope: .transfersAndSync)
                        for item in items {
                            let itemRemote = RemotePath.normalize(baseRemoteFolder + "/" + item.relativePath)
                            if item.isDirectory {
                                try await targetClient.mkdirRecursive(itemRemote)
                            } else {
                                try await targetClient.mkdirRecursive(RemotePath.parent(itemRemote))
                                queue.enqueue(
                                    name: "[\(serverLabel)] \(name)/\(item.relativePath)",
                                    direction: .upload
                                ) { [weak self] progress in
                                    try await targetClient.upload(item.fileURL, to: itemRemote, overwrite: true, progress: progress)
                                    await MainActor.run {
                                        self?.directoryCache.invalidateSubtree(profileID: profile.id, prefix: remoteDir)
                                        if self?.connectedProfile?.id == profile.id {
                                            self?.scheduleRemoteRefresh()
                                        }
                                    }
                                }
                            }
                        }
                        self.flashNotice(L10n.tr("闪电上传已入队：\(name)", "Droplet folder upload queued: \(name)"))
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            } else {
                guard let targetRemote = try? RemotePath.join(remoteDir, name) else { continue }
                let remoteURL = FileClipboard.preferredUploadURLString(
                    forRemotePath: targetRemote,
                    isDirectory: false,
                    profile: profile
                )
                queue.enqueue(
                    name: "[\(serverLabel)] \(name)",
                    direction: .upload,
                    copyURLOnComplete: copyURL,
                    remoteURLString: remoteURL
                ) { [weak self] progress in
                    try await targetClient.upload(url, to: targetRemote, overwrite: true, progress: progress)
                    await MainActor.run {
                        self?.directoryCache.invalidate(profileID: profile.id, path: RemotePath.parent(targetRemote))
                        if self?.connectedProfile?.id == profile.id {
                            self?.scheduleRemoteRefresh()
                        }
                        self?.flashNotice(L10n.tr("闪电上传完成：\(name)", "Droplet upload completed: \(name)"))
                    }
                }
            }
        }
    }

    // MARK: - Quick Look Preview
    static let quickLookPreviewRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AetherPreview", isDirectory: true)

    static func makeQuickLookPreviewURL(for filename: String) -> URL {
        let baseDir = quickLookPreviewRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let sanitizedName = URL(fileURLWithPath: filename).lastPathComponent
        let finalName = (sanitizedName.isEmpty || sanitizedName == "." || sanitizedName == "..") ? "preview" : sanitizedName
        return baseDir.appendingPathComponent(finalName)
    }

    func previewItem(_ entry: FileEntry, remote: Bool) {
        if !remote {
            self.previewURL = URL(fileURLWithPath: entry.path)
            return
        }

        guard !entry.isDirectory, let client else { return }
        isFetchingPreview = true
        let cacheFile = Self.makeQuickLookPreviewURL(for: entry.name)

        Task {
            do {
                try await client.download(entry.path, to: cacheFile, overwrite: true)
                await MainActor.run {
                    self.previewURL = cacheFile
                    self.isFetchingPreview = false
                }
            } catch {
                try? FileManager.default.removeItem(at: cacheFile.deletingLastPathComponent())
                await MainActor.run {
                    self.isFetchingPreview = false
                    self.error = L10n.tr("预览下载失败: \(error.localizedDescription)",
                                         "Preview download failed: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Directory Synchronization
    func startSyncAnalysis() {
        guard let client else { return }
        isAnalyzingSync = true
        syncExecutionProgress = nil

        let currentLocal = localPath
        let currentRemote = remotePath
        let currentHidden = showHidden
        let currentDirection = syncDirection
        let currentRule = syncRule
        let currentDelete = syncDeleteOrphans
        let ignorePatterns = SyncIgnoreFilter.parsePatterns(syncIgnorePatternsText)
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        let currentOptions = syncOptions

        rulesAndTranscriptStore.appendTranscript(
            for: client.profile,
            category: .sync,
            message: "Analyzing sync: \(currentLocal) <-> \(currentRemote)"
        )

        Task {
            do {
                let localRoot = URL(fileURLWithPath: currentLocal)
                let locals = try await Task.detached(priority: .userInitiated) {
                    try LocalFiles.walk(localRoot, showHidden: currentHidden)
                }.value
                let remotes = try await client.listRecursive(currentRemote)
                let plan = SyncEngine.generatePlan(
                    localRoot: localRoot,
                    localFiles: locals,
                    remoteRoot: currentRemote,
                    remoteFiles: remotes,
                    direction: currentDirection,
                    rule: currentRule,
                    deleteOrphans: currentDelete,
                    ignorePatterns: ignorePatterns,
                    skipRules: activeSkipRules,
                    options: currentOptions
                )

                await MainActor.run {
                    self.cachedSyncLocalFiles = locals
                    self.cachedSyncRemoteFiles = remotes
                    self.syncPlan = plan
                    self.showSyncSheet = true
                    self.isAnalyzingSync = false
                }
            } catch {
                await MainActor.run {
                    self.isAnalyzingSync = false
                    self.error = L10n.tr("同步分析失败: \(error.localizedDescription)",
                                         "Sync analysis failed: \(error.localizedDescription)")
                }
            }
        }
    }

    func recalculateSyncPlan() {
        let localRoot = URL(fileURLWithPath: localPath)
        let ignorePatterns = SyncIgnoreFilter.parsePatterns(syncIgnorePatternsText)
        let activeSkipRules = rulesAndTranscriptStore.skipRules
        self.syncPlan = SyncEngine.generatePlan(
            localRoot: localRoot,
            localFiles: cachedSyncLocalFiles,
            remoteRoot: remotePath,
            remoteFiles: cachedSyncRemoteFiles,
            direction: syncDirection,
            rule: syncRule,
            deleteOrphans: syncDeleteOrphans,
            ignorePatterns: ignorePatterns,
            skipRules: activeSkipRules,
            options: syncOptions
        )
    }

    func executeSyncPlan() {
        guard let plan = syncPlan, let client else { return }
        guard !plan.simulateOnly && !syncOptions.simulateOnly else { return }

        let activeItems = plan.activeItems
        let initialSkipped = plan.items.filter { !$0.isEnabled || $0.actionType == .skipIdentical }.count
        let initialSummary = plan.summaryLine(transferred: 0, deleted: 0, skipped: initialSkipped)

        guard !activeItems.isEmpty else {
            syncExecutionProgress = SyncExecutionProgress(
                totalItems: 0,
                completedItems: 0,
                transferredCount: 0,
                deletedCount: 0,
                skippedCount: initialSkipped,
                failedCount: 0,
                currentItemPath: "",
                isFinished: true,
                summaryText: initialSummary
            )
            return
        }

        syncExecutionProgress = SyncExecutionProgress(
            totalItems: activeItems.count,
            completedItems: 0,
            transferredCount: 0,
            deletedCount: 0,
            skippedCount: initialSkipped,
            failedCount: 0,
            currentItemPath: activeItems.first?.relativePath ?? "",
            isFinished: false,
            summaryText: initialSummary
        )

        let syncRemoteRoot = remotePath
        rulesAndTranscriptStore.appendTranscript(
            for: client.profile,
            category: .sync,
            message: "Executing sync plan: \(plan.uploadItems.count) upload, \(plan.downloadItems.count) download, \(plan.deleteItems.count) delete (deleteOrphans=\(plan.deleteOrphans))"
        )

        syncExecutionTask?.cancel()
        syncExecutionTask = Task { [weak self] in
            guard let self else { return }

            // Ensure directories exist first before file transfers
            for item in activeItems where item.isDirectory && (item.actionType == .upload || item.actionType == .download) {
                guard !Task.isCancelled else { return }
                if item.actionType == .upload, let remotePath = item.remotePath {
                    do {
                        try await client.mkdirRecursive(remotePath)
                        self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: syncRemoteRoot)
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, transferredDelta: 1)
                    } catch {
                        self.presentError(error, protocolKind: client.profile.protocolKind)
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                    }
                } else if item.actionType == .download, let localURL = item.localURL {
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try FileManager.default.createDirectory(at: localURL, withIntermediateDirectories: true)
                        }.value
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, transferredDelta: 1)
                    } catch {
                        self.presentError(error)
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                    }
                } else {
                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                }
            }

            let nonDeleteFileItems = activeItems.filter {
                !($0.isDirectory && ($0.actionType == .upload || $0.actionType == .download))
                && $0.actionType != .deleteRemote && $0.actionType != .deleteLocal
            }
            let orderedDeleteItems = activeItems
                .filter { $0.actionType == .deleteRemote || $0.actionType == .deleteLocal }
                .sorted { lhs, rhs in
                    let lhsDepth = lhs.relativePath.split(separator: "/").count
                    let rhsDepth = rhs.relativePath.split(separator: "/").count
                    if lhsDepth != rhsDepth { return lhsDepth > rhsDepth }
                    if lhs.isDirectory != rhs.isDirectory { return !lhs.isDirectory }
                    return lhs.relativePath > rhs.relativePath
                }

            for item in nonDeleteFileItems + orderedDeleteItems {
                guard !Task.isCancelled else { return }

                switch item.actionType {
                case .upload:
                    guard let localURL = item.localURL, let remotePath = item.remotePath else {
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                        continue
                    }
                    let parent = RemotePath.parent(remotePath)
                    try? await client.mkdirRecursive(parent)
                    queue.enqueue(
                        name: "\(L10n.tr("同步上传", "Sync Upload")): \(item.relativePath)",
                        direction: .upload,
                        operation: { [weak self] progress in
                            let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                            try await activeClient.upload(localURL, to: remotePath, overwrite: true, progress: progress)
                        },
                        onFinish: { [weak self] state, _ in
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                if state == .completed {
                                    self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: syncRemoteRoot)
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, transferredDelta: 1)
                                } else if state == .cancelled {
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                                } else {
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                                }
                            }
                        }
                    )

                case .download:
                    guard let localURL = item.localURL, let remotePath = item.remotePath else {
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                        continue
                    }
                    try? await Task.detached(priority: .userInitiated) {
                        try FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    }.value
                    queue.enqueue(
                        name: "\(L10n.tr("同步下载", "Sync Download")): \(item.relativePath)",
                        direction: .download,
                        operation: { [weak self] progress in
                            let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                            try await activeClient.download(remotePath, to: localURL, overwrite: true, progress: progress)
                        },
                        onFinish: { [weak self] state, _ in
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                if state == .completed {
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, transferredDelta: 1)
                                } else if state == .cancelled {
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                                } else {
                                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                                }
                            }
                        }
                    )

                case .deleteRemote:
                    if plan.deleteOrphans, let remotePath = item.remotePath {
                        do {
                            try await client.remove(remotePath, directory: item.isDirectory)
                            self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: syncRemoteRoot)
                            rulesAndTranscriptStore.appendTranscript(
                                for: client.profile,
                                category: .sync,
                                message: "Sync deleted remote: \(remotePath)"
                            )
                            self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, deletedDelta: 1)
                        } catch {
                            self.presentError(error, protocolKind: client.profile.protocolKind)
                            self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                        }
                    } else {
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                    }

                case .deleteLocal:
                    if plan.deleteOrphans, let localURL = item.localURL {
                        do {
                            try await Task.detached(priority: .userInitiated) {
                                if FileManager.default.fileExists(atPath: localURL.path) {
                                    try FileManager.default.removeItem(at: localURL)
                                }
                            }.value
                            rulesAndTranscriptStore.appendTranscript(
                                for: client.profile,
                                category: .sync,
                                message: "Sync deleted local: \(item.relativePath)"
                            )
                            self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, deletedDelta: 1)
                        } catch {
                            self.presentError(error)
                            self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, failedDelta: 1)
                        }
                    } else {
                        self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                    }

                case .skipIdentical:
                    self.recordSyncExecutionStep(plan: plan, profile: client.profile, remoteRoot: syncRemoteRoot, path: item.relativePath, skippedDelta: 1)
                }
            }
        }
    }

    private func recordSyncExecutionStep(
        plan: SyncPlan,
        profile: ServerProfile,
        remoteRoot: String,
        path: String,
        transferredDelta: Int = 0,
        deletedDelta: Int = 0,
        skippedDelta: Int = 0,
        failedDelta: Int = 0
    ) {
        guard var progress = syncExecutionProgress else { return }
        progress.completedItems += 1
        progress.transferredCount += transferredDelta
        progress.deletedCount += deletedDelta
        progress.skippedCount += skippedDelta
        progress.failedCount += failedDelta
        progress.currentItemPath = path
        progress.summaryText = plan.summaryLine(
            transferred: progress.transferredCount,
            deleted: progress.deletedCount,
            skipped: progress.skippedCount
        )
        if progress.completedItems >= progress.totalItems {
            progress.isFinished = true
            directoryCache.invalidateSubtree(profileID: profile.id, prefix: remoteRoot)
            rulesAndTranscriptStore.appendTranscript(
                for: profile,
                category: .sync,
                message: "Sync completed: \(progress.summaryText)"
            )
            flashNotice(progress.summaryText)
            scheduleLocalRefresh()
            scheduleRemoteRefresh()
        }
        syncExecutionProgress = progress
    }

    // MARK: - Drag and Drop Helpers
    /// 复制到本地目录：跳过已在该目录的项目和把文件夹放进自身的情况；冲突按偏好处理，复制在后台进行。
    func copyLocalURLs(_ urls: [URL], to targetDirectory: String) {
        let destURL = URL(fileURLWithPath: targetDirectory).standardizedFileURL
        var names = (try? FileManager.default.contentsOfDirectory(atPath: destURL.path)) ?? []
        var plan: [(source: URL, target: URL, overwrite: Bool)] = []
        for url in urls.map(\.standardizedFileURL) {
            if url.deletingLastPathComponent().path == destURL.path { continue }
            if destURL.path == url.path || destURL.path.hasPrefix(url.path + "/") { continue }
            guard let (name, overwrite) = resolveConflict(url.lastPathComponent, existing: names) else { continue }
            names.append(name)
            plan.append((url, destURL.appendingPathComponent(name), overwrite))
        }
        guard !plan.isEmpty else { return }
        let copies = plan
        Task { [weak self] in
            let failures = await Task.detached { () -> [String] in
                var failures: [String] = []
                for item in copies {
                    do {
                        if item.overwrite { try FileManager.default.trashItem(at: item.target, resultingItemURL: nil) }
                        try FileManager.default.copyItem(at: item.source, to: item.target)
                    } catch { failures.append("\(item.source.lastPathComponent): \(error.localizedDescription)") }
                }
                return failures
            }.value
            guard let self else { return }
            if !failures.isEmpty {
                self.error = L10n.tr("复制文件失败：", "Failed to copy: ") + failures.joined(separator: "\n")
            }
            self.refreshLocal()
        }
    }

    @discardableResult
    func enqueueTransfer(name: String, direction: TransferDirection,
                         copyURLOnComplete: Bool = false, remoteURLString: String? = nil,
                         operation: @escaping TransferOperation,
                         onFinish: TransferFinishHandler? = nil) -> UUID {
        return queue.enqueue(
            name: name,
            direction: direction,
            copyURLOnComplete: copyURLOnComplete,
            remoteURLString: remoteURLString,
            operation: operation,
            onFinish: onFinish
        )
    }

    // MARK: - Compress and Upload
    func compressAndUpload(_ entries: [FileEntry]) {
        guard let client, !entries.isEmpty else { return }
        let zipName: String = {
            if entries.count == 1 {
                return "\(entries[0].name).zip"
            }
            return "Archive.zip"
        }()

        let tempZip = FileManager.default.temporaryDirectory.appendingPathComponent("aether-zip-\(UUID().uuidString)-\(zipName)")
        let sourceURLs = entries.map { URL(fileURLWithPath: $0.path) }

        let targetRemoteDir = remotePath
        Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try ArchiveHelper.createZip(from: sourceURLs, destinationZipURL: tempZip)
                }.value
                let targetRemote = try RemotePath.join(targetRemoteDir, zipName)
                queue.enqueue(name: "\(L10n.tr("压缩并上传", "Compress & Upload")): \(zipName)", direction: .upload) { [weak self] progress in
                    defer { try? FileManager.default.removeItem(at: tempZip) }
                    let activeClient = await MainActor.run { self?.resolvedClient(preserving: client) ?? client }
                    try await activeClient.upload(tempZip, to: targetRemote, overwrite: true, progress: progress)
                    await MainActor.run {
                        self?.directoryCache.invalidate(profileID: activeClient.profile.id, path: RemotePath.parent(targetRemote))
                        if self?.connectedProfile?.id == activeClient.profile.id {
                            self?.scheduleRemoteRefresh()
                        }
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: tempZip)
                await MainActor.run {
                    self.error = L10n.tr("压缩并上传失败: \(error.localizedDescription)",
                                         "Compress and upload failed: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Bookmark Export / Import
    func exportBookmarksJSON() -> Data? {
        try? ServerProfile.exportJSON(profiles)
    }

    func importBookmarksJSON(_ data: Data) throws {
        let imported = try ServerProfile.importJSON(data)
        for profile in imported {
            if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
                profiles[idx] = profile
            } else {
                profiles.append(profile)
            }
        }
        persist()
    }

    // MARK: - Transmit 5 Actions: Move, Finder Reveal, Open With Default App, DockSend

    func requestMoveSelection() {
        let role = focusedPaneRole
        let entries: [FileEntry]
        let currentDir: String
        switch role {
        case .leftLocal:
            entries = localFiles.filter { localSelection.contains($0.id) }
            currentDir = localPath
        case .primaryRemote:
            entries = remoteFiles.filter { remoteSelection.contains($0.id) }
            currentDir = remotePath
        case .secondLocal:
            entries = layout.secondLocalFiles.filter { layout.secondLocalSelection.contains($0.id) }
            currentDir = layout.secondLocalPath
        case .secondRemote:
            entries = layout.secondRemoteFiles.filter { layout.secondRemoteSelection.contains($0.id) }
            currentDir = layout.secondRemotePath
        }
        guard !entries.isEmpty else { return }
        requestMove(entries, in: role, currentDirectory: currentDir)
    }

    func requestMove(_ entries: [FileEntry], in role: BrowserPaneRole, currentDirectory: String) {
        guard !entries.isEmpty else { return }
        moveSheetEntries = entries
        moveSheetRole = role
        moveSheetCurrentDirectory = currentDirectory
        showMoveSheet = true
    }

    func moveEntries(_ entries: [FileEntry], toDirectory destination: String, in role: BrowserPaneRole, layout: PaneLayoutController) {
        guard !entries.isEmpty else { return }
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if !role.isRemote {
            let destURL = URL(fileURLWithPath: trimmed).standardizedFileURL
            Task { @MainActor [weak self] in
                guard let self else { return }
                let failure: String? = await Task.detached {
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: destURL.path, isDirectory: &isDir), isDir.boolValue else {
                        return L10n.tr("目标文件夹不存在：\(destURL.path)", "Destination folder does not exist: \(destURL.path)")
                    }
                    for entry in entries {
                        let sourceURL = URL(fileURLWithPath: entry.path).standardizedFileURL
                        let targetURL = destURL.appendingPathComponent(entry.name)
                        if sourceURL == targetURL { continue }
                        if FileManager.default.fileExists(atPath: targetURL.path) {
                            return L10n.tr("目标位置已存在同名项目：\(entry.name)", "Item already exists at destination: \(entry.name)")
                        }
                        do {
                            try FileManager.default.moveItem(at: sourceURL, to: targetURL)
                        } catch {
                            return error.localizedDescription
                        }
                    }
                    return nil
                }.value

                if let failure {
                    self.error = failure
                } else {
                    self.flashNotice(L10n.tr("已移动 \(entries.count) 项", "Moved \(entries.count) item(s)"))
                    self.refreshPane(role: role, layout: layout)
                }
            }
        } else {
            let activeClient: RemoteClient?
            switch role {
            case .primaryRemote:
                activeClient = self.client
            case .secondRemote:
                activeClient = layout.secondRemoteClient(speedLimit: speedLimit)
            default:
                activeClient = nil
            }
            guard let client = activeClient else {
                self.error = L10n.tr("请先连接服务器。", "Connect to a server first.")
                return
            }
            let normalizedDest = RemotePath.normalize(trimmed)
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let existingNames = try await Set(client.list(normalizedDest).map(\.name))
                    for entry in entries {
                        let targetPath = try RemotePath.join(normalizedDest, entry.name)
                        if RemotePath.normalize(entry.path) == targetPath { continue }
                        if existingNames.contains(entry.name) {
                            throw TransferError.conflict(entry.name)
                        }
                        try await client.rename(entry.path, to: targetPath)
                        self.directoryCache.invalidate(profileID: client.profile.id, path: RemotePath.parent(entry.path))
                        if entry.isDirectory {
                            self.directoryCache.invalidateSubtree(profileID: client.profile.id, prefix: entry.path)
                        }
                    }
                    self.directoryCache.invalidate(profileID: client.profile.id, path: normalizedDest)
                    self.flashNotice(L10n.tr("已移动 \(entries.count) 项至 \(normalizedDest)", "Moved \(entries.count) item(s) to \(normalizedDest)"))
                    self.refreshPane(role: role, layout: layout)
                } catch {
                    self.presentError(error, protocolKind: client.profile.protocolKind)
                }
            }
        }
    }

    func revealSelectedInFinder() {
        let role = focusedPaneRole
        guard !role.isRemote else { return }
        let entries: [FileEntry] = role == .secondLocal
            ? layout.secondLocalFiles.filter { layout.secondLocalSelection.contains($0.id) }
            : localFiles.filter { localSelection.contains($0.id) }
        revealInFinder(entries)
    }

    func revealInFinder(_ entries: [FileEntry]) {
        let urls = entries.map { URL(fileURLWithPath: $0.path) }
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: localPath)])
        }
    }

    func openSelectedWithDefaultApp() {
        let role = focusedPaneRole
        guard !role.isRemote else { return }
        let entries: [FileEntry] = role == .secondLocal
            ? layout.secondLocalFiles.filter { layout.secondLocalSelection.contains($0.id) }
            : localFiles.filter { localSelection.contains($0.id) }
        openWithDefaultApp(entries)
    }

    func openWithDefaultApp(_ entries: [FileEntry]) {
        for entry in entries {
            NSWorkspace.shared.open(URL(fileURLWithPath: entry.path))
        }
    }

    func handleDockSendURLs(_ urls: [URL]) {
        let cleanURLs = urls.filter { $0.isFileURL }
        guard !cleanURLs.isEmpty else { return }
        let dockTargets = profiles.filter(\.useDockSend)
        if !dockTargets.isEmpty {
            for target in dockTargets {
                uploadDroppedURLs(cleanURLs, to: target)
            }
            let names = dockTargets.map { $0.name.isEmpty ? $0.host : $0.name }.joined(separator: ", ")
            flashNotice(L10n.tr("DockSend 已加入 \(cleanURLs.count) 项至：\(names)", "DockSend queued \(cleanURLs.count) item(s) to \(names)"))
        } else if let current = connectedProfile {
            uploadDroppedURLs(cleanURLs, to: current, remotePath: remotePath)
        } else {
            flashNotice(L10n.tr("未找到启用 DockSend 的书签，请在书签设置中开启 DockSend。", "No DockSend bookmark enabled. Enable DockSend in a bookmark first."))
        }
    }

    private func askName(title: String, initial: String) -> String? {
        let alert = NSAlert(); alert.messageText = title
        let field = NSTextField(string: initial); field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L10n.tr("确定", "OK"))
        alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
