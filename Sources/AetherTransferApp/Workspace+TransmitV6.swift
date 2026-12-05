import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AetherTransferCore

// MARK: - V6 UI Store Attached Weakly per Workspace

@MainActor
private final class TransmitV6UIRegistry {
    private final class WeakBox {
        weak var workspace: Workspace?
        let store: TransmitV6UIStore

        init(workspace: Workspace, store: TransmitV6UIStore) {
            self.workspace = workspace
            self.store = store
        }
    }

    static let shared = TransmitV6UIRegistry()
    private var entries: [ObjectIdentifier: WeakBox] = [:]

    func store(for workspace: Workspace) -> TransmitV6UIStore {
        let key = ObjectIdentifier(workspace)
        if let existing = entries[key], existing.workspace === workspace {
            return existing.store
        }
        entries = entries.filter { $0.value.workspace != nil }
        let store = TransmitV6UIStore(workspace: workspace)
        entries[key] = WeakBox(workspace: workspace, store: store)
        return store
    }
}

@MainActor
final class TransmitV6UIStore: ObservableObject {
    weak var workspace: Workspace?

    // File Comparison Sheet
    @Published var comparePayload: FileComparePayload?
    @Published var isComparingFiles: Bool = false
    private var compareTask: Task<Void, Never>?

    // Finder Tags Revision Counter (triggers local browser cell re-render on tag edits)
    @Published var finderTagsRevision: Int = 0

    // Network Proxy & Default URL Handler Settings
    @Published var proxyDraft: NetworkProxySettingsDraft {
        didSet {
            guard !isHydrating else { return }
            persistProxyDraft(oldValue: oldValue, newValue: proxyDraft)
        }
    }
    @Published var currentDefaultHandlers: [String: String] = [:]

    // Cloud Upload Header Rules
    @Published var cloudHeaderRuleDrafts: [CloudHeaderRuleDraft] {
        didSet {
            guard !isHydrating else { return }
            persistCloudHeaderRules(cloudHeaderRuleDrafts)
        }
    }

    private var isHydrating = false
    private var proxyPasswordSaveTask: Task<Void, Never>?

    init(workspace: Workspace) {
        self.workspace = workspace
        self.isHydrating = true
        self.proxyDraft = Self.loadProxyDraft()
        self.cloudHeaderRuleDrafts = Self.loadCloudHeaderDrafts()
        self.currentDefaultHandlers = Self.resolveDefaultHandlers()
        self.isHydrating = false
    }

    func reloadSettingsFromStores() {
        isHydrating = true
        defer { isHydrating = false }
        proxyDraft = Self.loadProxyDraft()
        cloudHeaderRuleDrafts = Self.loadCloudHeaderDrafts()
        currentDefaultHandlers = Self.resolveDefaultHandlers()
    }

    func refreshDefaultURLHandlers() {
        currentDefaultHandlers = Self.resolveDefaultHandlers()
    }

    func startComparisonTask(_ operation: @escaping @MainActor () async -> Void) {
        compareTask?.cancel()
        compareTask = Task { @MainActor in
            await operation()
        }
    }

    func cancelComparison() {
        compareTask?.cancel()
        compareTask = nil
        isComparingFiles = false
    }

    func flushProxyPasswordToKeychain() {
        proxyPasswordSaveTask?.cancel()
        proxyPasswordSaveTask = nil
        do {
            try ProxyCredentialStore.save(proxyDraft.password)
            ConnectionSessionPool.drainAll()
        } catch {
            workspace?.error = error.localizedDescription
        }
    }

    func resetProxySettings() {
        proxyPasswordSaveTask?.cancel()
        proxyPasswordSaveTask = nil
        NetworkProxyStore.shared.reset()
        do {
            try ProxyCredentialStore.delete()
        } catch {
            workspace?.error = error.localizedDescription
        }
        ConnectionSessionPool.drainAll()
        isHydrating = true
        proxyDraft = NetworkProxySettingsDraft()
        isHydrating = false
        workspace?.objectWillChange.send()
    }

    func resetCloudHeaderRules() {
        CloudHeaderRuleStore.shared.clearRules()
        isHydrating = true
        cloudHeaderRuleDrafts = []
        isHydrating = false
        workspace?.objectWillChange.send()
    }

    private func persistProxyDraft(oldValue: NetworkProxySettingsDraft, newValue: NetworkProxySettingsDraft) {
        let config = Self.makeProxyConfig(from: newValue)
        do {
            try NetworkProxyStore.shared.save(config)
            ConnectionSessionPool.drainAll()
        } catch {
            workspace?.error = error.localizedDescription
        }

        if oldValue.password != newValue.password {
            let latestPassword = newValue.password
            proxyPasswordSaveTask?.cancel()
            proxyPasswordSaveTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                do {
                    try ProxyCredentialStore.save(latestPassword)
                    ConnectionSessionPool.drainAll()
                } catch {
                    self?.workspace?.error = error.localizedDescription
                }
            }
        }
        workspace?.objectWillChange.send()
    }

    private func persistCloudHeaderRules(_ drafts: [CloudHeaderRuleDraft]) {
        let rules = drafts.map { draft in
            CloudHeaderRule(
                id: draft.id,
                pattern: draft.pattern,
                headerName: draft.headerName,
                headerValue: draft.headerValue,
                enabled: draft.enabled
            )
        }
        CloudHeaderRuleStore.shared.saveRules(rules)
        workspace?.objectWillChange.send()
    }

    private static func loadProxyDraft() -> NetworkProxySettingsDraft {
        let config = NetworkProxyStore.shared.load()
        let password = (try? ProxyCredentialStore.load()) ?? ""
        let kindOption = NetworkProxyProtocolOption(rawValue: config.kind.rawValue) ?? .http
        let bypass = config.bypassHosts.isEmpty && !config.enabled
            ? ["localhost", "127.0.0.1", "::1"]
            : config.bypassHosts
        return NetworkProxySettingsDraft(
            enabled: config.enabled,
            kind: kindOption,
            host: config.host,
            port: config.port,
            username: config.username,
            password: password,
            bypassHosts: bypass,
            tcpKeepAliveEnabled: config.tcpKeepAliveEnabled,
            tcpKeepIdleSeconds: config.tcpKeepIdleSeconds,
            tcpKeepIntervalSeconds: config.tcpKeepIntervalSeconds,
            defaultHandlerScheme: "sftp"
        )
    }

    private static func makeProxyConfig(from draft: NetworkProxySettingsDraft) -> NetworkProxyConfig {
        let kind = ProxyKind(rawValue: draft.kind.rawValue) ?? .http
        return NetworkProxyConfig(
            enabled: draft.enabled,
            kind: kind,
            host: draft.host,
            port: draft.port,
            username: draft.username,
            bypassHosts: draft.bypassHosts,
            tcpKeepAliveEnabled: draft.tcpKeepAliveEnabled,
            tcpKeepIdleSeconds: draft.tcpKeepIdleSeconds,
            tcpKeepIntervalSeconds: draft.tcpKeepIntervalSeconds
        )
    }

    private static func loadCloudHeaderDrafts() -> [CloudHeaderRuleDraft] {
        CloudHeaderRuleStore.shared.loadRules().map { rule in
            CloudHeaderRuleDraft(
                id: rule.id,
                pattern: rule.pattern,
                headerName: rule.headerName,
                headerValue: rule.headerValue,
                enabled: rule.enabled
            )
        }
    }

    private static func resolveDefaultHandlers() -> [String: String] {
        var result: [String: String] = [:]
        for scheme in ["sftp", "ftp", "ftps"] {
            if let sampleURL = URL(string: "\(scheme)://example.com"),
               let appURL = NSWorkspace.shared.urlForApplication(toOpen: sampleURL) {
                result[scheme] = appURL.deletingPathExtension().lastPathComponent
            }
        }
        return result
    }
}

// MARK: - Comparison Target

private struct ComparisonTarget {
    let entry: FileEntry
    let role: BrowserPaneRole
    let client: RemoteClient?
}

// MARK: - Workspace Extension for Transmit v6 Features

extension Workspace {
    var v6UIStore: TransmitV6UIStore {
        TransmitV6UIRegistry.shared.store(for: self)
    }

    // MARK: - Selection Resolution Across All Display Modes

    func resolvedSelectionEntries(for role: BrowserPaneRole) -> [FileEntry] {
        let side = appearance.paneSide(for: role, layout: layout)
        if appearance.displayMode(for: side) == .columns,
           let millerEntry = layout.millerSelectedEntries[role] {
            return [millerEntry]
        }

        let files: [FileEntry]
        let selection: Set<String>
        switch role {
        case .leftLocal:
            files = localFiles
            selection = localSelection
        case .primaryRemote:
            files = remoteFiles
            selection = remoteSelection
        case .secondLocal:
            files = layout.secondLocalFiles
            selection = layout.secondLocalSelection
        case .secondRemote:
            files = layout.secondRemoteFiles
            selection = layout.secondRemoteSelection
        }

        let directMatches = files.filter { selection.contains($0.id) }
        if !directMatches.isEmpty || selection.isEmpty {
            return directMatches
        }

        if role.isRemote {
            return selection.map { path in
                let name = (path as NSString).lastPathComponent
                return FileEntry(name: name.isEmpty ? path : name, path: path, isDirectory: false)
            }
        }

        return selection.compactMap { path in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
            let url = URL(fileURLWithPath: path)
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let size = (attrs?[.size] as? Int64) ?? 0
            let modified = attrs?[.modificationDate] as? Date
            return FileEntry(
                name: url.lastPathComponent,
                path: path,
                isDirectory: isDir.boolValue,
                size: size,
                modified: modified
            )
        }
    }

    private func paneFiles(for role: BrowserPaneRole) -> [FileEntry] {
        switch role {
        case .leftLocal: return localFiles
        case .primaryRemote: return remoteFiles
        case .secondLocal: return layout.secondLocalFiles
        case .secondRemote: return layout.secondRemoteFiles
        }
    }

    private func oppositeRole(from role: BrowserPaneRole) -> BrowserPaneRole {
        let side = appearance.paneSide(for: role, layout: layout)
        return side == .left ? activeRightPaneRole : activeLeftPaneRole
    }

    // MARK: - 1. File Comparison (FileDiffEngine -> FileCompareSheet)

    var canCompareSelectedItems: Bool {
        resolveComparisonPair(preferredEntries: nil, role: focusedPaneRole) != nil
    }

    func canCompareEntries(_ entries: [FileEntry], in role: BrowserPaneRole, layout: PaneLayoutController) -> Bool {
        resolveComparisonPair(preferredEntries: entries, role: role) != nil
    }

    func compareSelectedItems() {
        let role = focusedPaneRole
        let selected = resolvedSelectionEntries(for: role)
        compareEntries(selected, in: role, layout: layout)
    }

    func compareEntries(_ entries: [FileEntry], in role: BrowserPaneRole, layout: PaneLayoutController) {
        guard let pair = resolveComparisonPair(preferredEntries: entries, role: role) else {
            self.error = L10n.tr(
                "请在当前面板选择两个文件，或在另一侧面板选中（或存在同名）文件后再执行对比。",
                "Select two files in the same pane, or select / match a same-named file in the opposite pane to compare."
            )
            return
        }

        let maxBytes = Int64(FileDiffEngine.defaultMaxBytes)
        if pair.left.entry.size > maxBytes {
            self.error = FileDiffError.fileTooLarge(
                name: pair.left.entry.name,
                byteCount: pair.left.entry.size,
                limitBytes: maxBytes
            ).localizedDescription
            return
        }
        if pair.right.entry.size > maxBytes {
            self.error = FileDiffError.fileTooLarge(
                name: pair.right.entry.name,
                byteCount: pair.right.entry.size,
                limitBytes: maxBytes
            ).localizedDescription
            return
        }

        let leftTarget = pair.left
        let rightTarget = pair.right
        let store = v6UIStore
        store.isComparingFiles = true

        store.startComparisonTask { [weak self] in
            guard let self else { return }
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("aether-diff-\(UUID().uuidString)", isDirectory: true)
            defer {
                try? FileManager.default.removeItem(at: tempDir)
            }

            do {
                try FileManager.default.createDirectory(
                    at: tempDir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try Task.checkCancellation()

                let leftURL = try await Self.materializeComparisonFile(
                    target: leftTarget,
                    prefix: "left",
                    tempDir: tempDir,
                    maxBytes: maxBytes
                )
                try Task.checkCancellation()

                let rightURL = try await Self.materializeComparisonFile(
                    target: rightTarget,
                    prefix: "right",
                    tempDir: tempDir,
                    maxBytes: maxBytes
                )
                try Task.checkCancellation()

                let diffResult = try await FileDiffEngine.diff(
                    leftURL: leftURL,
                    rightURL: rightURL,
                    leftName: leftTarget.entry.name,
                    rightName: rightTarget.entry.name,
                    maxBytes: FileDiffEngine.defaultMaxBytes
                )
                try Task.checkCancellation()

                let uiLines: [FileDiffLineItem] = diffResult.lines.map { coreLine in
                    let kind: FileDiffLineKind = switch coreLine.kind {
                    case .unchanged: .unchanged
                    case .added: .added
                    case .removed: .removed
                    }
                    return FileDiffLineItem(
                        kind: kind,
                        leftLineNumber: coreLine.leftLineNumber,
                        rightLineNumber: coreLine.rightLineNumber,
                        text: coreLine.text
                    )
                }

                let payload = FileComparePayload(
                    leftName: diffResult.leftName,
                    rightName: diffResult.rightName,
                    leftPath: leftTarget.entry.path,
                    rightPath: rightTarget.entry.path,
                    isBinary: diffResult.isBinary,
                    leftBytes: diffResult.leftBytes,
                    rightBytes: diffResult.rightBytes,
                    leftSHA256: diffResult.leftSHA256,
                    rightSHA256: diffResult.rightSHA256,
                    lines: uiLines,
                    addedCount: diffResult.addedCount,
                    removedCount: diffResult.removedCount,
                    unchangedCount: diffResult.unchangedCount,
                    unifiedPatch: diffResult.unifiedPatch()
                )

                store.isComparingFiles = false
                store.comparePayload = payload
            } catch is CancellationError {
                store.isComparingFiles = false
            } catch {
                store.isComparingFiles = false
                self.error = error.localizedDescription
            }
        }
    }

    private static func materializeComparisonFile(
        target: ComparisonTarget,
        prefix: String,
        tempDir: URL,
        maxBytes: Int64
    ) async throws -> URL {
        if !target.role.isRemote {
            let localURL = URL(fileURLWithPath: target.entry.path)
            let fileSize: Int64? = try await Task.detached(priority: .userInitiated) {
                let attrs = try FileManager.default.attributesOfItem(atPath: localURL.path)
                return (attrs[.size] as? NSNumber)?.int64Value
            }.value
            if let fileSize, fileSize > maxBytes {
                throw FileDiffError.fileTooLarge(
                    name: target.entry.name,
                    byteCount: fileSize,
                    limitBytes: maxBytes
                )
            }
            return localURL
        }

        guard let client = target.client else {
            throw TransferError.invalidConnection
        }
        let safeName = target.entry.name.replacingOccurrences(of: "/", with: "_")
        let destination = tempDir.appendingPathComponent("\(prefix)-\(safeName.isEmpty ? "item" : safeName)")
        try await client.download(target.entry.path, to: destination, overwrite: true)
        return destination
    }

    private func resolveComparisonPair(
        preferredEntries: [FileEntry]?,
        role: BrowserPaneRole
    ) -> (left: ComparisonTarget, right: ComparisonTarget)? {
        let sourceEntries = (preferredEntries?.isEmpty == false ? preferredEntries! : resolvedSelectionEntries(for: role))
            .filter { !$0.isDirectory }

        if sourceEntries.count == 2 {
            let activeClient = client(for: role, layout: layout)
            return (
                ComparisonTarget(entry: sourceEntries[0], role: role, client: activeClient),
                ComparisonTarget(entry: sourceEntries[1], role: role, client: activeClient)
            )
        }

        guard sourceEntries.count == 1 else { return nil }
        let primary = sourceEntries[0]
        let oppRole = oppositeRole(from: role)
        guard oppRole != role else { return nil }
        if oppRole.isRemote && client(for: oppRole, layout: layout) == nil {
            return nil
        }

        let oppSelected = resolvedSelectionEntries(for: oppRole).filter { !$0.isDirectory }
        let matchedOpposite: FileEntry?
        if oppSelected.count == 1 {
            matchedOpposite = oppSelected[0]
        } else {
            let oppFiles = paneFiles(for: oppRole).filter { !$0.isDirectory }
            matchedOpposite = oppFiles.first(where: { $0.name == primary.name })
                ?? oppFiles.first(where: { $0.name.caseInsensitiveCompare(primary.name) == .orderedSame })
        }

        guard let oppositeEntry = matchedOpposite else { return nil }

        let primaryTarget = ComparisonTarget(
            entry: primary,
            role: role,
            client: client(for: role, layout: layout)
        )
        let oppositeTarget = ComparisonTarget(
            entry: oppositeEntry,
            role: oppRole,
            client: client(for: oppRole, layout: layout)
        )

        if appearance.paneSide(for: role, layout: layout) == .left {
            return (left: primaryTarget, right: oppositeTarget)
        } else {
            return (left: oppositeTarget, right: primaryTarget)
        }
    }

    // MARK: - 2. Local Finder Tags

    func finderTags(for entries: [FileEntry]) -> Set<FinderTagOption> {
        guard !entries.isEmpty else { return [] }
        var intersection: Set<FinderTagOption>?
        for entry in entries {
            let tags = Set(
                BrowserMediaCache.shared.cachedFinderTags(forLocalPath: entry.path)
                    ?? BrowserMediaCache.readFinderTagsSync(at: entry.path)
            )
            if let existing = intersection {
                intersection = existing.intersection(tags)
            } else {
                intersection = tags
            }
        }
        return intersection ?? []
    }

    func setFinderTag(_ tag: FinderTagOption?, on items: [FileEntry]) {
        guard !items.isEmpty else { return }
        let paths = items.map(\.path)
        let store = v6UIStore

        Task { @MainActor [weak self] in
            let failure: String? = await Task.detached(priority: .userInitiated) {
                for path in paths {
                    let url = URL(fileURLWithPath: path)
                    let nextNames: [String]
                    if let tag {
                        var preserved = BrowserMediaCache.readRawFinderTagNames(at: path)
                            .filter { FinderTagOption(tagName: $0) == nil }
                        preserved.append(tag.rawValue)
                        nextNames = preserved
                    } else {
                        nextNames = []
                    }
                    do {
                        try (url as NSURL).setResourceValue(nextNames as NSArray, forKey: .tagNamesKey)
                    } catch {
                        return error.localizedDescription
                    }
                }
                return nil
            }.value

            for path in paths {
                BrowserMediaCache.shared.invalidateFinderTags(forLocalPath: path)
            }
            store.finderTagsRevision &+= 1
            if let failure {
                self?.error = failure
            } else if let tag {
                self?.flashNotice(L10n.tr("已设置访达标签：\(tag.localizedTitle)", "Applied Finder tag: \(tag.localizedTitle)"))
            } else {
                self?.flashNotice(L10n.tr("已清除访达标签", "Cleared Finder tags"))
            }
        }
    }

    func toggleFinderTag(_ tag: FinderTagOption, on items: [FileEntry]) {
        guard !items.isEmpty else { return }
        let paths = items.map(\.path)
        let currentlyAllTagged = finderTags(for: items).contains(tag)
        let store = v6UIStore

        Task { @MainActor [weak self] in
            let failure: String? = await Task.detached(priority: .userInitiated) {
                for path in paths {
                    let url = URL(fileURLWithPath: path)
                    var rawNames = BrowserMediaCache.readRawFinderTagNames(at: path)
                    if currentlyAllTagged {
                        rawNames.removeAll { FinderTagOption(tagName: $0) == tag }
                    } else if !rawNames.contains(where: { FinderTagOption(tagName: $0) == tag }) {
                        rawNames.append(tag.rawValue)
                    }
                    do {
                        try (url as NSURL).setResourceValue(rawNames as NSArray, forKey: .tagNamesKey)
                    } catch {
                        return error.localizedDescription
                    }
                }
                return nil
            }.value

            for path in paths {
                BrowserMediaCache.shared.invalidateFinderTags(forLocalPath: path)
            }
            store.finderTagsRevision &+= 1
            if let failure {
                self?.error = failure
            }
        }
    }

    func clearFinderTags(on items: [FileEntry]) {
        setFinderTag(nil, on: items)
    }

    // MARK: - 3. Open With

    func applicationsToOpen(_ entries: [FileEntry]) -> [URL] {
        guard let first = entries.first else { return [] }
        let targetURL = URL(fileURLWithPath: first.path)
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: targetURL)?.standardizedFileURL
        let discovered = NSWorkspace.shared.urlsForApplications(toOpen: targetURL)

        var seenPaths = Set<String>()
        var result: [URL] = []
        if let defaultApp {
            seenPaths.insert(defaultApp.path)
            result.append(defaultApp)
        }
        let sortedOthers = discovered
            .map(\.standardizedFileURL)
            .filter { seenPaths.insert($0.path).inserted }
            .sorted {
                $0.deletingPathExtension().lastPathComponent
                    .localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
            }
        result.append(contentsOf: sortedOthers)
        return result
    }

    func openEntries(_ entries: [FileEntry], withApplicationAt appURL: URL) {
        let urls = entries.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { [weak self] _, error in
            if let error {
                Task { @MainActor in
                    self?.error = error.localizedDescription
                }
            }
        }
    }

    func openEntriesWithOtherApplication(_ entries: [FileEntry]) {
        guard !entries.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.tr("选择打开方式应用", "Choose Application")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK, let appURL = panel.url {
            openEntries(entries, withApplicationAt: appURL)
        }
    }

    // MARK: - 4. Native Share… (NSSharingServicePicker)

    var canShareSelectedItems: Bool {
        !resolvedSelectionEntries(for: focusedPaneRole).isEmpty
    }

    func shareSelectedItems() {
        let role = focusedPaneRole
        let entries = resolvedSelectionEntries(for: role)
        shareEntries(entries, role: role, layout: layout)
    }

    func shareEntries(
        _ entries: [FileEntry],
        role: BrowserPaneRole,
        layout: PaneLayoutController,
        anchorView: NSView? = nil,
        anchorRect: NSRect? = nil
    ) {
        guard !entries.isEmpty else { return }

        if !role.isRemote {
            let urls = entries.map { URL(fileURLWithPath: $0.path) }
            presentSharingPicker(items: urls, anchorView: anchorView, anchorRect: anchorRect)
            return
        }

        if entries.count == 1,
           let entry = entries.first,
           !entry.isDirectory,
           entry.size <= 50 * 1024 * 1024,
           let activeClient = client(for: role, layout: layout) {
            let shareRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AetherShare", isDirectory: true)
            let sessionDir = shareRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let tempFile = sessionDir.appendingPathComponent(entry.name)

            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    Self.cleanupStaleShareFiles(in: shareRoot)
                    try FileManager.default.createDirectory(
                        at: sessionDir,
                        withIntermediateDirectories: true,
                        attributes: [.posixPermissions: 0o700]
                    )
                    try await activeClient.download(entry.path, to: tempFile, overwrite: true)
                    self.presentSharingPicker(items: [tempFile], anchorView: anchorView, anchorRect: anchorRect)
                } catch is CancellationError {
                    try? FileManager.default.removeItem(at: sessionDir)
                } catch {
                    try? FileManager.default.removeItem(at: sessionDir)
                    self.error = error.localizedDescription
                }
            }
            return
        }

        if let profile = activeProfile(for: role, layout: layout) {
            let urls: [Any] = entries.compactMap { entry in
                let str = FileClipboard.remoteURLString(for: entry, profile: profile)
                return URL(string: str) ?? str as Any
            }
            if !urls.isEmpty {
                presentSharingPicker(items: urls, anchorView: anchorView, anchorRect: anchorRect)
                return
            }
        }

        self.error = L10n.tr("无法共享所选远程项目。", "Unable to share the selected remote item(s).")
    }

    private func activeProfile(for role: BrowserPaneRole, layout: PaneLayoutController) -> ServerProfile? {
        switch role {
        case .primaryRemote: return connectedProfile
        case .secondRemote: return layout.secondRemoteProfile
        case .leftLocal, .secondLocal: return nil
        }
    }

    private func presentSharingPicker(items: [Any], anchorView: NSView?, anchorRect: NSRect?) {
        guard !items.isEmpty else { return }
        let targetView = anchorView ?? NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView
        guard let targetView else { return }

        let resolvedRect: NSRect
        if let anchorRect, !anchorRect.isEmpty {
            resolvedRect = anchorRect
        } else if let window = targetView.window {
            let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            let localPoint = targetView.convert(windowPoint, from: nil)
            if targetView.bounds.contains(localPoint) {
                resolvedRect = NSRect(x: localPoint.x - 1, y: localPoint.y - 1, width: 2, height: 2)
            } else {
                resolvedRect = NSRect(x: targetView.bounds.midX - 1, y: targetView.bounds.midY - 1, width: 2, height: 2)
            }
        } else {
            resolvedRect = NSRect(x: targetView.bounds.midX - 1, y: targetView.bounds.midY - 1, width: 2, height: 2)
        }

        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: resolvedRect, of: targetView, preferredEdge: .minY)
    }

    private nonisolated static func cleanupStaleShareFiles(in root: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for item in contents {
            let modDate = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modDate < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    // MARK: - 5. Set Default FTP / SFTP / FTPS URL Handler

    func setDefaultURLHandler(forScheme scheme: String) {
        let normalized = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["ftp", "sftp", "ftps"].contains(normalized) else { return }
        let appURL = Bundle.main.bundleURL
        let store = v6UIStore

        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: normalized) { [weak self] error in
            Task { @MainActor in
                store.refreshDefaultURLHandlers()
                if let error {
                    self?.error = L10n.tr(
                        "设置 \(normalized):// 默认处理程序失败：\(error.localizedDescription)",
                        "Failed to set default handler for \(normalized)://: \(error.localizedDescription)"
                    )
                } else {
                    self?.flashNotice(L10n.tr(
                        "已将 AetherTransfer 设为 \(normalized):// 默认客户端",
                        "Set AetherTransfer as default \(normalized):// handler"
                    ))
                }
            }
        }
    }
}
