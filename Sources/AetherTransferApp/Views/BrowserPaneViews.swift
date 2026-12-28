import SwiftUI
import AppKit
import QuickLook
import UniformTypeIdentifiers
import AetherTransferCore

// MARK: - Shared Icon, Transfer Routing & Context Menu Helpers

enum BrowserIconHelper {
    static func symbolName(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        switch entry.fileExtension {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg":
            return "photo"
        case "mp4", "mov", "avi", "mkv":
            return "film"
        case "mp3", "m4a", "flac", "wav":
            return "music.note"
        case "zip", "tar", "gz", "bz2", "xz", "7z", "dmg":
            return "doc.zipper"
        case "swift", "c", "h", "cpp", "py", "sh", "js", "ts", "json", "xml", "html", "css", "md", "yml", "yaml":
            return "chevron.left.forwardslash.chevron.right"
        case "pdf":
            return "doc.richtext"
        default:
            return "doc"
        }
    }
}

struct OppositeTransferSpec {
    let title: String
    let shortTitle: String
    let systemImage: String
    let isEnabled: Bool
    let targetRole: BrowserPaneRole?
    let canMove: Bool
    let perform: ([FileEntry]) -> Void
    let performMove: (([FileEntry]) -> Void)?
}

enum BrowserTransferRouter {
    @MainActor
    static func oppositeAction(
        from role: BrowserPaneRole,
        workspace: Workspace,
        layout: PaneLayoutController
    ) -> OppositeTransferSpec {
        switch role {
        case .leftLocal:
            switch layout.rightPaneSource {
            case .primaryRemote:
                return OppositeTransferSpec(
                    title: L10n.tr("上传至服务器", "Upload to Server"),
                    shortTitle: L10n.tr("上传", "Upload"),
                    systemImage: "arrow.up.circle",
                    isEnabled: workspace.client != nil,
                    targetRole: .primaryRemote,
                    canMove: false,
                    perform: { entries in workspace.upload(entries) },
                    performMove: nil
                )
            case .secondLocal:
                return OppositeTransferSpec(
                    title: L10n.tr("复制到右侧本地", "Copy to Right Local"),
                    shortTitle: L10n.tr("复制 →", "Copy →"),
                    systemImage: "arrow.right.circle",
                    isEnabled: true,
                    targetRole: .secondLocal,
                    canMove: true,
                    perform: { entries in
                        workspace.transferLocalBetweenPanes(
                            entries,
                            toDirectory: layout.secondLocalPath,
                            move: false,
                            sourceRole: .leftLocal,
                            targetRole: .secondLocal,
                            layout: layout
                        )
                    },
                    performMove: { entries in
                        workspace.transferLocalBetweenPanes(
                            entries,
                            toDirectory: layout.secondLocalPath,
                            move: true,
                            sourceRole: .leftLocal,
                            targetRole: .secondLocal,
                            layout: layout
                        )
                    }
                )
            case .secondRemote:
                let secondClient = layout.secondRemoteClient(speedLimit: workspace.speedLimit)
                return OppositeTransferSpec(
                    title: L10n.tr("上传至右侧服务器", "Upload to Right Server"),
                    shortTitle: L10n.tr("上传 →", "Upload →"),
                    systemImage: "arrow.right.circle",
                    isEnabled: secondClient != nil,
                    targetRole: .secondRemote,
                    canMove: false,
                    perform: { entries in
                        guard let secondClient else { return }
                        workspace.transferLocalToRemote(
                            entries,
                            client: secondClient,
                            toRemoteDir: layout.secondRemotePath,
                            targetRole: .secondRemote,
                            layout: layout
                        )
                    },
                    performMove: nil
                )
            }

        case .primaryRemote:
            if layout.leftPaneSource == .primaryRemote {
                switch layout.rightPaneSource {
                case .secondRemote:
                    let secondClient = layout.secondRemoteClient(speedLimit: workspace.speedLimit)
                    return OppositeTransferSpec(
                        title: L10n.tr("传输至右侧服务器", "Transfer to Right Server"),
                        shortTitle: L10n.tr("传至右侧", "To Right"),
                        systemImage: "arrow.right.arrow.left.circle",
                        isEnabled: workspace.client != nil && secondClient != nil,
                        targetRole: .secondRemote,
                        canMove: false,
                        perform: { entries in
                            guard let primary = workspace.client, let secondClient else { return }
                            workspace.transferServerToServer(
                                entries,
                                sourceClient: primary,
                                destinationClient: secondClient,
                                destinationDir: layout.secondRemotePath,
                                targetRole: .secondRemote,
                                layout: layout
                            )
                        },
                        performMove: nil
                    )
                case .secondLocal:
                    return OppositeTransferSpec(
                        title: L10n.tr("下载至右侧本地", "Download to Right Local"),
                        shortTitle: L10n.tr("下载 →", "Download →"),
                        systemImage: "arrow.down.circle",
                        isEnabled: workspace.client != nil,
                        targetRole: .secondLocal,
                        canMove: false,
                        perform: { entries in
                            guard let primary = workspace.client else { return }
                            workspace.transferRemoteToLocal(
                                entries,
                                client: primary,
                                toLocalDir: layout.secondLocalPath,
                                targetLocalRole: .secondLocal,
                                layout: layout
                            )
                        },
                        performMove: nil
                    )
                case .primaryRemote:
                    break
                }
            }
            return OppositeTransferSpec(
                title: L10n.tr("下载至本地", "Download to Local"),
                shortTitle: L10n.tr("下载", "Download"),
                systemImage: "arrow.down.circle",
                isEnabled: workspace.client != nil,
                targetRole: .leftLocal,
                canMove: false,
                perform: { entries in workspace.download(entries) },
                performMove: nil
            )

        case .secondLocal:
            if layout.leftPaneSource == .primaryRemote {
                return OppositeTransferSpec(
                    title: L10n.tr("上传至主服务器", "Upload to Primary Server"),
                    shortTitle: L10n.tr("← 上传", "← Upload"),
                    systemImage: "arrow.up.circle",
                    isEnabled: workspace.client != nil,
                    targetRole: .primaryRemote,
                    canMove: false,
                    perform: { entries in workspace.upload(entries) },
                    performMove: nil
                )
            }
            return OppositeTransferSpec(
                title: L10n.tr("复制到左侧本地", "Copy to Left Local"),
                shortTitle: L10n.tr("← 复制", "← Copy"),
                systemImage: "arrow.left.circle",
                isEnabled: true,
                targetRole: .leftLocal,
                canMove: true,
                perform: { entries in
                    workspace.transferLocalBetweenPanes(
                        entries,
                        toDirectory: workspace.localPath,
                        move: false,
                        sourceRole: .secondLocal,
                        targetRole: .leftLocal,
                        layout: layout
                    )
                },
                performMove: { entries in
                    workspace.transferLocalBetweenPanes(
                        entries,
                        toDirectory: workspace.localPath,
                        move: true,
                        sourceRole: .secondLocal,
                        targetRole: .leftLocal,
                        layout: layout
                    )
                }
            )

        case .secondRemote:
            let secondClient = layout.secondRemoteClient(speedLimit: workspace.speedLimit)
            if layout.leftPaneSource == .primaryRemote {
                return OppositeTransferSpec(
                    title: L10n.tr("传输至主服务器", "Transfer to Primary Server"),
                    shortTitle: L10n.tr("← 传输", "← Transfer"),
                    systemImage: "arrow.right.arrow.left.circle",
                    isEnabled: workspace.client != nil && secondClient != nil,
                    targetRole: .primaryRemote,
                    canMove: false,
                    perform: { entries in
                        guard let secondClient, let primary = workspace.client else { return }
                        workspace.transferServerToServer(
                            entries,
                            sourceClient: secondClient,
                            destinationClient: primary,
                            destinationDir: workspace.remotePath,
                            targetRole: .primaryRemote,
                            layout: layout
                        )
                    },
                    performMove: nil
                )
            }
            return OppositeTransferSpec(
                title: L10n.tr("下载至左侧本地", "Download to Left Local"),
                shortTitle: L10n.tr("← 下载", "← Download"),
                systemImage: "arrow.down.circle",
                isEnabled: secondClient != nil,
                targetRole: .leftLocal,
                canMove: false,
                perform: { entries in
                    guard let secondClient else { return }
                    workspace.transferRemoteToLocal(
                        entries,
                        client: secondClient,
                        toLocalDir: workspace.localPath,
                        targetLocalRole: .leftLocal,
                        layout: layout
                    )
                },
                performMove: nil
            )
        }
    }
}

struct BrowserEntryContextMenu: View {
    let entries: [FileEntry]
    let currentDirectory: String
    let role: BrowserPaneRole
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController

    var body: some View {
        let opposite = BrowserTransferRouter.oppositeAction(from: role, workspace: workspace, layout: layout)

        if entries.count == 1, let entry = entries.first {
            Button(L10n.tr("快速查看 (Quick Look)", "Quick Look")) {
                workspace.previewEntry(entry, in: role, layout: layout)
            }

            Button(entry.isDirectory
                   ? L10n.tr("打开文件夹", "Open Folder")
                   : (role.isRemote ? L10n.tr("下载", "Download") : L10n.tr("在访达中打开", "Open in Finder"))) {
                workspace.openEntry(entry, in: role, layout: layout)
            }

            if !entry.isDirectory && TextFileHelper.isTextFileName(entry.name) {
                Button(L10n.tr("在内置编辑器中查看/修改…", "Edit in Built-in Editor…")) {
                    workspace.openEditorInPane(for: entry, role: role, layout: layout)
                }
            }

            if !entry.isDirectory {
                Button(L10n.tr("在外部编辑器中打开 (保存自动回传)", "Open in External Editor (Auto-Upload on Save)")) {
                    workspace.openInExternalEditor(entry, in: role, layout: layout)
                }
            }

            if !role.isRemote {
                Button(L10n.tr("使用默认应用打开", "Open with Default App")) {
                    workspace.openWithDefaultApp([entry])
                }
                openWithMenu(for: [entry])
                Button(L10n.tr("在访达中显示", "Reveal in Finder")) {
                    workspace.revealInFinder([entry])
                }
                tagsMenu(for: [entry])
            }

            if !entry.isDirectory {
                Button(L10n.tr("对比文件…", "Compare…")) {
                    workspace.compareEntries([entry], in: role, layout: layout)
                }
                .disabled(!workspace.canCompareEntries([entry], in: role, layout: layout))
            }

            Button(L10n.tr("共享…", "Share…")) {
                workspace.shareEntries([entry], role: role, layout: layout)
            }

            Button(opposite.title) {
                opposite.perform([entry])
            }
            .disabled(!opposite.isEnabled)

            if (role == .leftLocal || role == .primaryRemote) && opposite.isEnabled {
                Button(L10n.tr("忽略规则直接传输", "Transfer Without Rules")) {
                    workspace.transferWithoutRules([entry], remote: role == .primaryRemote)
                }
            }

            if opposite.canMove, let moveOp = opposite.performMove {
                Button(L10n.tr("移动到对侧本地", "Move to Opposite Local")) {
                    moveOp([entry])
                }
            }

            if workspace.canPreviewInBrowser(entry, remote: role.isRemote) || (role == .secondRemote && workspace.webURL(for: entry, remote: true, role: .secondRemote) != nil) {
                Button(L10n.tr("在浏览器中预览", "Preview in Browser")) {
                    if role == .secondRemote, let url = workspace.webURL(for: entry, remote: true, role: .secondRemote) {
                        NSWorkspace.shared.open(url)
                    } else {
                        workspace.previewInBrowser(entry, remote: role.isRemote)
                    }
                }
            }

            if !role.isRemote {
                Button(L10n.tr("压缩 (Archive.zip)", "Compress (Archive.zip)")) {
                    workspace.compressLocalEntries([entry], role: role, layout: layout)
                }
                if !entry.isDirectory && entry.fileExtension == "zip" {
                    Button(L10n.tr("解压压缩包…", "Extract Archive…")) {
                        workspace.extractLocalZip(entry, role: role, layout: layout)
                    }
                }
            }

            if role == .leftLocal {
                Button(L10n.tr("压缩并上传…", "Compress and Upload…")) {
                    workspace.compressAndUpload([entry])
                }
                .disabled(workspace.client == nil)
            }

            Divider()

            if entry.isDirectory {
                Button(L10n.tr("添加到常用位置", "Add to Places")) {
                    workspace.addFolderToPlaces(entry, remote: role.isRemote, role: role)
                }
                if role == .leftLocal || role == .primaryRemote {
                    Button(L10n.tr("在文件夹中递归查找…", "Recursive Search in Folder…")) {
                        workspace.openRecursiveSearch(remote: role.isRemote, rootPath: entry.path)
                    }
                }
            }

            Button(L10n.tr("新建文件夹…", "New Folder…")) {
                workspace.createFolder(in: role, layout: layout)
            }
            Button(L10n.tr("新建空文件…", "New Empty File…")) {
                workspace.createNewFile(in: role, layout: layout, directoryOverride: currentDirectory)
            }
            if !role.isRemote || workspace.client(for: role, layout: layout)?.profile.protocolKind == .sftp {
                Button(L10n.tr("创建符号链接…", "Create Symbolic Link…")) {
                    workspace.createSymlink(for: entry, in: role, layout: layout)
                }
            }

            Divider()

            if role == .leftLocal || role == .primaryRemote {
                Button(L10n.tr("复制 (Copy)", "Copy")) {
                    workspace.copySelection(remote: role == .primaryRemote, cut: false)
                }
                if workspace.clipboard != nil {
                    Button(L10n.tr("粘贴到此处 (Paste)", "Paste Here")) {
                        workspace.pasteClipboard(toRemote: role == .primaryRemote)
                    }
                }
                Button(L10n.tr("创建副本 (Duplicate)", "Duplicate")) {
                    workspace.duplicateItem(entry, remote: role == .primaryRemote)
                }
                Divider()
            }

            Button(L10n.tr("复制路径", "Copy Path")) {
                workspace.copyPaths(for: [entry])
            }
            Button(L10n.tr("复制 URL", "Copy URL")) {
                workspace.copyURLs(for: [entry], role: role)
            }
            if role == .primaryRemote {
                if workspace.webURL(for: entry, remote: true, role: role) != nil {
                    Button(L10n.tr("复制 Web URL", "Copy Web URL")) {
                        workspace.copyWebURL(entry, remote: true, role: role)
                    }
                }
                if workspace.connectedProfile?.protocolKind == .s3 && !entry.isDirectory {
                    Button(L10n.tr("复制 S3 临时签名链接 (1小时有效)", "Copy S3 Presigned URL (1h)")) {
                        workspace.copyPathOrURL(entry, remote: true, asURL: true, presignedS3: true)
                    }
                }
            } else if role == .secondRemote, workspace.webURL(for: entry, remote: true, role: role) != nil {
                Button(L10n.tr("复制 Web URL", "Copy Web URL")) {
                    workspace.copyWebURL(entry, remote: true, role: role)
                }
            }

            Divider()

            Button(L10n.tr("重命名…", "Rename…")) {
                workspace.renameEntry(entry, in: role, layout: layout)
            }

            Button(L10n.tr("移动至…", "Move To…")) {
                workspace.requestMove([entry], in: role, currentDirectory: currentDirectory)
            }

            Button(L10n.tr("删除…", "Delete…"), role: .destructive) {
                workspace.deleteEntry(entry, in: role, layout: layout)
            }
        } else if entries.count > 1 {
            Button("\(opposite.title) (\(entries.count))") {
                opposite.perform(entries)
            }
            .disabled(!opposite.isEnabled)

            if (role == .leftLocal || role == .primaryRemote) && opposite.isEnabled {
                Button(L10n.tr("忽略规则直接传输 (\(entries.count))", "Transfer Without Rules (\(entries.count))")) {
                    workspace.transferWithoutRules(entries, remote: role == .primaryRemote)
                }
            }

            if entries.filter({ !$0.isDirectory }).count == 2 {
                Button(L10n.tr("对比所选 2 个文件…", "Compare Selected Files…")) {
                    workspace.compareEntries(entries, in: role, layout: layout)
                }
            }

            if !role.isRemote {
                openWithMenu(for: entries)
                tagsMenu(for: entries)
                Button(L10n.tr("共享…", "Share…")) {
                    workspace.shareEntries(entries, role: role, layout: layout)
                }
                Button(L10n.tr("压缩 (Archive.zip)", "Compress (Archive.zip)")) {
                    workspace.compressLocalEntries(entries, role: role, layout: layout)
                }
            }

            if role == .leftLocal {
                Button(L10n.tr("压缩并上传所选 \(entries.count) 项…", "Compress & Upload \(entries.count) Items…")) {
                    workspace.compressAndUpload(entries)
                }
                .disabled(workspace.client == nil)
            }

            Divider()

            Button(L10n.tr("复制路径 (\(entries.count) 项)", "Copy Paths (\(entries.count))")) {
                workspace.copyPaths(for: entries)
            }
            Button(L10n.tr("复制 URL (\(entries.count) 项)", "Copy URLs (\(entries.count))")) {
                workspace.copyURLs(for: entries, role: role)
            }

            Divider()

            if role == .leftLocal || role == .primaryRemote {
                Button(L10n.tr("批量重命名…", "Batch Rename…")) {
                    workspace.batchRenameTargetRemote = (role == .primaryRemote)
                    workspace.showBatchRename = true
                }
            }

            Button(L10n.tr("删除所选 \(entries.count) 项", "Delete \(entries.count) Items"), role: .destructive) {
                workspace.deleteEntries(entries, in: role, layout: layout)
            }
        } else {
            BrowserBackgroundContextMenu(
                directoryPath: currentDirectory,
                role: role,
                workspace: workspace,
                layout: layout
            )
        }
    }

    @ViewBuilder
    private func openWithMenu(for targetEntries: [FileEntry]) -> some View {
        let apps = workspace.applicationsToOpen(targetEntries)
        Menu(L10n.tr("打开方式", "Open With")) {
            ForEach(Array(apps.enumerated()), id: \.element) { idx, appURL in
                let name = appURL.deletingPathExtension().lastPathComponent
                Button(idx == 0 ? "\(name) (\(L10n.tr("默认", "Default")))" : name) {
                    workspace.openEntries(targetEntries, withApplicationAt: appURL)
                }
            }
            if !apps.isEmpty {
                Divider()
            }
            Button(L10n.tr("其他…", "Other…")) {
                workspace.openEntriesWithOtherApplication(targetEntries)
            }
        }
    }

    @ViewBuilder
    private func tagsMenu(for targetEntries: [FileEntry]) -> some View {
        let activeTags = workspace.finderTags(for: targetEntries)
        Menu(L10n.tr("访达标签", "Tags")) {
            ForEach(FinderTagOption.allCases) { tag in
                Button {
                    workspace.toggleFinderTag(tag, on: targetEntries)
                } label: {
                    HStack {
                        if activeTags.contains(tag) {
                            Image(systemName: "checkmark")
                        }
                        Text(tag.localizedTitle)
                    }
                }
            }
            Divider()
            Button(L10n.tr("清除所有标签", "Clear All Tags")) {
                workspace.clearFinderTags(on: targetEntries)
            }
            .disabled(activeTags.isEmpty)
        }
    }
}

struct BrowserBackgroundContextMenu: View {
    let directoryPath: String
    let role: BrowserPaneRole
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController

    var body: some View {
        Button(L10n.tr("新建文件夹…", "New Folder…")) {
            workspace.createFolder(in: role, layout: layout)
        }
        Button(L10n.tr("新建空文件…", "New Empty File…")) {
            workspace.createNewFile(in: role, layout: layout, directoryOverride: directoryPath)
        }
        if (role == .leftLocal || role == .primaryRemote), workspace.clipboard != nil {
            Button(L10n.tr("粘贴到此处 (Paste)", "Paste Here")) {
                workspace.pasteClipboard(toRemote: role == .primaryRemote)
            }
        }
        Divider()
        Button(L10n.tr("添加到常用位置", "Add to Places")) {
            workspace.addFolderToPlaces(nil, remote: role.isRemote, role: role)
        }
        if role == .leftLocal || role == .primaryRemote {
            Button(L10n.tr("在文件夹中递归查找…", "Recursive Search in Folder…")) {
                workspace.openRecursiveSearch(remote: role.isRemote, rootPath: directoryPath)
            }
        }
        Button(L10n.tr("刷新", "Refresh")) {
            workspace.refreshPane(role: role, layout: layout)
        }
    }
}

// MARK: - Main View

struct MainView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var rulesStore: RulesAndTranscriptStore
    @ObservedObject private var v3Store: TransmitV3UIStore
    @ObservedObject private var v6Store: TransmitV6UIStore
    @ObservedObject private var v7Store: TransmitV7UIStore
    @ObservedObject private var appearance: PaneAppearanceState
    @ObservedObject private var layout: PaneLayoutController
    @State private var showConnect = false
    @State private var query = ""

    init(workspace: Workspace) {
        self.workspace = workspace
        self._rulesStore = ObservedObject(wrappedValue: workspace.rulesAndTranscriptStore)
        self._v3Store = ObservedObject(wrappedValue: workspace.v3UIStore)
        self._v6Store = ObservedObject(wrappedValue: workspace.v6UIStore)
        self._v7Store = ObservedObject(wrappedValue: workspace.v7UIStore)
        self._appearance = ObservedObject(wrappedValue: workspace.appearance)
        self._layout = ObservedObject(wrappedValue: workspace.layout)
    }

    private var activeLeftRole: BrowserPaneRole {
        workspace.activeLeftPaneRole
    }

    private var activeRightRole: BrowserPaneRole {
        workspace.activeRightPaneRole
    }

    private var focusedPaneRole: BrowserPaneRole {
        workspace.focusedPaneRole
    }

    private func resolveSelectedEntries(
        selection: Set<String>,
        files: [FileEntry],
        role: BrowserPaneRole
    ) -> [FileEntry] {
        let side = appearance.paneSide(for: role, layout: layout)
        if appearance.displayMode(for: side) == .columns,
           let millerEntry = layout.millerSelectedEntries[role] {
            return [millerEntry]
        }
        let directMatches = files.filter { selection.contains($0.id) }
        if !directMatches.isEmpty || selection.isEmpty || role.isRemote {
            return directMatches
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

    private var leftSelectedEntries: [FileEntry] {
        switch activeLeftRole {
        case .leftLocal:
            return resolveSelectedEntries(selection: workspace.localSelection, files: workspace.localFiles, role: .leftLocal)
        case .primaryRemote:
            return resolveSelectedEntries(selection: workspace.remoteSelection, files: workspace.remoteFiles, role: .primaryRemote)
        default:
            return []
        }
    }

    private var rightSelectedEntries: [FileEntry] {
        switch activeRightRole {
        case .primaryRemote:
            return resolveSelectedEntries(selection: workspace.remoteSelection, files: workspace.remoteFiles, role: .primaryRemote)
        case .secondLocal:
            return resolveSelectedEntries(selection: layout.secondLocalSelection, files: layout.secondLocalFiles, role: .secondLocal)
        case .secondRemote:
            return resolveSelectedEntries(selection: layout.secondRemoteSelection, files: layout.secondRemoteFiles, role: .secondRemote)
        default:
            return []
        }
    }

    private var inspectedTarget: (entry: FileEntry, isRemote: Bool)? {
        if layout.activePaneSide == .right, let entry = rightSelectedEntries.first {
            return (entry, activeRightRole.isRemote)
        }
        if let entry = leftSelectedEntries.first {
            return (entry, activeLeftRole.isRemote)
        }
        if let entry = rightSelectedEntries.first {
            return (entry, activeRightRole.isRemote)
        }
        if let entry = workspace.selectedEntry {
            return (entry, workspace.isRemoteEntry(entry))
        }
        return nil
    }

    private var sharedServerItems: [LaunchpadSharedServerItem] {
        workspace.discoveredLocalServers.map { server in
            LaunchpadSharedServerItem(
                id: server.id,
                name: server.name,
                subtitle: "\(server.protocolKind.title) · \(server.host):\(server.port)",
                protocolKind: server.protocolKind,
                host: server.host,
                port: server.port
            )
        }
    }

    private var historyItems: [LaunchpadHistoryItem] {
        workspace.connectionHistory.map { entry in
            let matchedProfile = entry.profileId.flatMap { pid in
                workspace.profiles.first(where: { $0.id == pid })
            }
            let snapshot = matchedProfile ?? ServerProfile(
                name: entry.name,
                host: entry.host,
                port: entry.port,
                username: entry.username,
                protocolKind: entry.protocolKind,
                initialPath: entry.remotePath,
                colorTag: entry.colorTag ?? ""
            )
            return LaunchpadHistoryItem(
                id: entry.id,
                profileId: entry.profileId,
                name: entry.name,
                host: entry.host,
                dateLabel: ConnectionHistoryStore.relativeDateLabel(for: entry.connectedAt),
                colorTag: entry.colorTag ?? "",
                protocolKind: entry.protocolKind,
                profileSnapshot: snapshot
            )
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                paneWorkspaceView

                if rulesStore.isActivityDrawerVisible {
                    Divider()
                    ActivityQueueDrawer(workspace: workspace)
                        .frame(height: 190)
                }

                if appearance.showActivityBar {
                    Divider()
                    ActivityBarView(workspace: workspace)
                }

                if appearance.showStatusBar {
                    Divider()
                    StatusBarView(workspace: workspace, layout: layout)
                }
            }

            if workspace.showInspector {
                Divider()
                FileInspectorView(
                    entry: inspectedTarget?.entry,
                    isRemoteOverride: inspectedTarget?.isRemote,
                    workspace: workspace
                )
                .frame(width: 290)
                .background(.ultraThinMaterial)
            }
        }
        .background(WindowTitlebarConfigurator())
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                TitlebarTabStripView(workspace: workspace)
            }

            let leftAction = BrowserTransferRouter.oppositeAction(from: activeLeftRole, workspace: workspace, layout: layout)
            let rightAction = BrowserTransferRouter.oppositeAction(from: activeRightRole, workspace: workspace, layout: layout)
            let uploadPair = !activeLeftRole.isRemote
                ? (entries: leftSelectedEntries, action: leftAction)
                : (entries: rightSelectedEntries, action: rightAction)
            let downloadPair = activeRightRole.isRemote
                ? (entries: rightSelectedEntries, action: rightAction)
                : (entries: leftSelectedEntries, action: leftAction)

            TitlebarTrailingControls(
                workspace: workspace,
                layout: layout,
                v3Store: v3Store,
                searchQuery: $query,
                focusedPaneRole: focusedPaneRole,
                canUploadSelection: !uploadPair.entries.isEmpty && uploadPair.action.isEnabled,
                canDownloadSelection: !downloadPair.entries.isEmpty && downloadPair.action.isEnabled,
                onUploadSelection: { uploadPair.action.perform(uploadPair.entries) },
                onDownloadSelection: { downloadPair.action.perform(downloadPair.entries) },
                onRefreshAll: {
                    workspace.refreshLocal()
                    workspace.refreshRemote()
                    if layout.rightPaneSource == .secondLocal {
                        layout.refreshSecondLocal(showHidden: workspace.showHidden)
                    } else if layout.rightPaneSource == .secondRemote {
                        layout.refreshSecondRemote(workspace: workspace)
                    }
                }
            )
        }
        .sheet(isPresented: $showConnect) {
            ConnectionView(workspace: workspace, existingProfile: workspace.editingProfile)
        }
        .sheet(item: $workspace.editingFile) { ctx in
            QuickEditorSheet(workspace: workspace, context: ctx)
        }
        .sheet(isPresented: $workspace.showBatchRename) {
            let isRemote = workspace.batchRenameTargetRemote
            let files = isRemote ? workspace.remoteFiles : workspace.localFiles
            let selection = isRemote ? workspace.remoteSelection : workspace.localSelection
            let targetFiles = files.filter { selection.contains($0.id) }
            BatchRenameSheet(workspace: workspace, items: targetFiles, isRemote: isRemote)
        }
        .sheet(isPresented: $workspace.showSyncSheet) {
            SyncSheet(workspace: workspace)
        }
        .sheet(isPresented: $workspace.showUpdateSheet) {
            SoftwareUpdateSheet(workspace: workspace)
        }
        .sheet(isPresented: $workspace.showSSHKeyManager) {
            SSHKeyManagerSheet(workspace: workspace)
        }
        .sheet(isPresented: $workspace.showEncryptedSyncSheet) {
            EncryptedSyncVaultSheet(workspace: workspace)
        }
        .sheet(isPresented: $v3Store.showRawCommandSheet) {
            RawCommandSheet(workspace: workspace)
        }
        .sheet(isPresented: $v3Store.showImportServersSheet) {
            ImportServersSheet(workspace: workspace)
        }
        .sheet(isPresented: $workspace.showMoveSheet) {
            MoveItemsSheet(
                workspace: workspace,
                layout: layout,
                entries: workspace.moveSheetEntries,
                role: workspace.moveSheetRole,
                initialDirectory: workspace.moveSheetCurrentDirectory
            )
        }
        .sheet(isPresented: $workspace.showCertificateSheet) {
            if let profile = workspace.connectedProfile {
                CertificateDetailsSheet(profile: profile)
            }
        }
        .sheet(item: $v3Store.mfaChallengeProfile) { profile in
            MFAPromptSheet(workspace: workspace, profile: profile)
        }
        .sheet(
            isPresented: Binding(
                get: { v3Store.showBucketPickerSheet && v3Store.bucketPickerOrigin == .main },
                set: { newValue in
                    if !newValue && v3Store.bucketPickerOrigin == .main {
                        v3Store.showBucketPickerSheet = false
                    }
                }
            )
        ) {
            S3BucketPickerSheet(workspace: workspace)
        }
        .quickLookPreview($workspace.previewURL)
        .sheet(item: $v6Store.comparePayload) { payload in
            FileCompareSheet(payload: payload)
        }
        .sheet(isPresented: $v7Store.showRecursiveSearch, onDismiss: {
            workspace.cancelRecursiveSearch()
        }) {
            RecursiveSearchSheet(
                localRootPath: workspace.activeRecursiveSearchLocalRoot,
                remoteRootPath: workspace.activeRecursiveSearchRemoteRoot,
                isRemoteConnected: workspace.connectedProfile != nil,
                initialScope: v7Store.recursiveSearchRemote ? .remote : .local,
                initialQuery: v7Store.recursiveSearchInitialQuery,
                results: workspace.recursiveSearchDraftRows,
                isScanning: v7Store.isRecursiveSearching,
                statusMessage: v7Store.isRecursiveSearching
                    ? L10n.tr(
                        "已匹配 \(v7Store.recursiveSearchProgressCount) 项",
                        "\(v7Store.recursiveSearchProgressCount) match(es)"
                    )
                    : nil,
                errorMessage: v7Store.recursiveSearchError,
                onStartSearch: { options in
                    workspace.startRecursiveSearch(options: options)
                },
                onCancelSearch: {
                    workspace.cancelRecursiveSearch()
                },
                onOpenOrReveal: { row in
                    workspace.jumpToSearchResult(row)
                },
                onQuickLook: { row in
                    workspace.quickLookSearchResult(row)
                },
                onTransfer: { row in
                    workspace.transferSearchResult(row)
                }
            )
        }
        .focusedSceneObject(workspace)
        .overlay {
            if workspace.isAnalyzingSync {
                ZStack {
                    Color.black.opacity(0.35)
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(L10n.tr("正在递归比对本地与远程目录差异…", "Comparing local and remote directories recursively…"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .transition(.opacity)
            } else if v6Store.isComparingFiles {
                ZStack {
                    Color.black.opacity(0.35)
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(L10n.tr("正在加载并逐行对比文件内容…", "Loading and comparing file contents…"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                        Button(L10n.tr("取消", "Cancel")) {
                            v6Store.cancelComparison()
                        }
                        .controlSize(.small)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .transition(.opacity)
            }
        }
        .alert(workspace.errorAlertTitle, isPresented: Binding(get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })) {
            Button(L10n.tr("确定", "OK")) { workspace.error = nil }
        } message: { Text(workspace.errorAlertMessage) }
        .sheet(item: $workspace.hostChallenge) { challenge in
            HostChallengeDialog(challenge: challenge, workspace: workspace)
        }
        .sheet(item: $workspace.passwordPrompt) { profile in
            PasswordPromptSheet(profile: profile, workspace: workspace)
        }
        .sheet(item: $layout.secondRemoteHostChallenge) { challenge in
            SecondRemoteHostChallengeDialog(challenge: challenge, workspace: workspace, layout: layout)
        }
        .sheet(item: $layout.secondRemotePasswordPrompt) { profile in
            SecondRemotePasswordSheet(profile: profile, workspace: workspace, layout: layout)
        }
        .sheet(item: $layout.secondRemoteEditingFile) { ctx in
            SecondRemoteQuickEditorSheet(workspace: workspace, layout: layout, context: ctx)
        }
        .onAppear {
            if workspace.viewMode != .list {
                appearance.syncFromWorkspaceViewMode(workspace.viewMode)
            }
            v3Store.displayMode = workspace.focusedPaneDisplayMode
            if workspace.connectedProfile != nil && rulesStore.defaultFocusPane == .remoteWhenConnected {
                layout.activePaneSide = .right
            }
        }
        .onChange(of: rulesStore.goToFolderRequestCounter) { _, _ in
            openFocusedGoToFolder()
        }
        .onChange(of: rulesStore.newEmptyFileRequestCounter) { _, _ in
            workspace.createNewFile(in: focusedPaneRole, layout: layout)
        }
        .onChange(of: v3Store.newFolderRequestCounter) { _, _ in
            workspace.createFolder(in: focusedPaneRole, layout: layout)
        }
        .onChange(of: v3Store.quickConnectRequestCounter) { _, _ in
            workspace.editingProfile = nil
            showConnect = true
        }
        .onChange(of: v3Store.viewOptionsRequestCounter) { _, _ in
            let targetRole = focusedPaneRole
            if v3Store.showViewOptionsPopover && v3Store.viewOptionsPaneRole == targetRole {
                v3Store.showViewOptionsPopover = false
            } else {
                v3Store.viewOptionsPaneRole = targetRole
                v3Store.showViewOptionsPopover = true
            }
        }
        .onChange(of: v3Store.externalEditRequestCounter) { _, _ in
            if let target = inspectedTarget, !target.entry.isDirectory {
                let role: BrowserPaneRole = (target.isRemote == activeRightRole.isRemote) ? activeRightRole : activeLeftRole
                workspace.openInExternalEditor(target.entry, in: role, layout: layout)
            } else if let entry = workspace.selectedEntry, !entry.isDirectory {
                workspace.openInExternalEditor(entry, remote: workspace.isRemoteEntry(entry))
            }
        }
        .onChange(of: workspace.showHidden) { _, _ in
            workspace.refreshLocal()
            if layout.rightPaneSource == .secondLocal {
                layout.refreshSecondLocal(showHidden: workspace.showHidden)
            }
        }
        .onChange(of: layout.rightPaneSource) { _, newSource in
            if newSource == .secondLocal {
                layout.activateSecondLocal(showHidden: workspace.showHidden)
            }
            if newSource == .primaryRemote && layout.leftPaneSource == .primaryRemote {
                layout.leftPaneSource = .local
            }
        }
        .onChange(of: workspace.connectedProfile?.id) { _, newID in
            if newID == nil {
                layout.millerSelectedEntries.removeValue(forKey: .primaryRemote)
                if layout.leftPaneSource == .primaryRemote {
                    layout.leftPaneSource = .local
                }
            } else if rulesStore.defaultFocusPane == .remoteWhenConnected {
                layout.activePaneSide = .right
            }
        }
    }

    private func openFocusedGoToFolder() {
        switch layout.focusMode {
        case .localOnly:
            layout.showLeftGoToFolder = true
        case .remoteOnly:
            layout.showRightGoToFolder = true
        case .dualPane:
            if layout.activePaneSide == .left {
                layout.showLeftGoToFolder = true
            } else {
                layout.showRightGoToFolder = true
            }
        }
    }

    @ViewBuilder
    private var paneWorkspaceView: some View {
        switch layout.focusMode {
        case .localOnly:
            leftPaneContent
        case .remoteOnly:
            rightPaneContent
        case .dualPane:
            HSplitView {
                leftPaneContent
                rightPaneContent
            }
        }
    }

    @ViewBuilder
    private var leftPaneContent: some View {
        if layout.leftPaneSource == .primaryRemote, let server = workspace.connectedProfile {
            FilePaneView(
                title: server.name.isEmpty ? server.host : server.name,
                path: $workspace.remotePath,
                files: workspace.v3SortedRemoteFiles,
                selection: $workspace.remoteSelection,
                loading: workspace.loadingRemote,
                query: query,
                remote: true,
                side: .left,
                role: .primaryRemote,
                showGoToFolder: $layout.showLeftGoToFolder,
                workspace: workspace,
                appearance: appearance,
                layout: layout
            )
        } else {
            FilePaneView(
                title: L10n.tr("本地", "Local"),
                path: $workspace.localPath,
                files: workspace.v3SortedLocalFiles,
                selection: $workspace.localSelection,
                loading: workspace.loadingLocal,
                query: query,
                remote: false,
                side: .left,
                role: .leftLocal,
                showGoToFolder: $layout.showLeftGoToFolder,
                workspace: workspace,
                appearance: appearance,
                layout: layout
            )
        }
    }

    @ViewBuilder
    private var rightPaneContent: some View {
        switch layout.rightPaneSource {
        case .primaryRemote:
            if let server = workspace.connectedProfile {
                FilePaneView(
                    title: server.name.isEmpty ? server.host : server.name,
                    path: $workspace.remotePath,
                    files: workspace.v3SortedRemoteFiles,
                    selection: $workspace.remoteSelection,
                    loading: workspace.loadingRemote,
                    query: query,
                    remote: true,
                    side: .right,
                    role: .primaryRemote,
                    showGoToFolder: $layout.showRightGoToFolder,
                    workspace: workspace,
                    appearance: appearance,
                    layout: layout
                )
            } else {
                DisconnectedStateView(
                    showConnect: $showConnect,
                    workspace: workspace,
                    externalSearchQuery: query,
                    extraSharedServers: sharedServerItems,
                    extraHistory: historyItems,
                    onSwitchPaneSource: {
                        layout.rightPaneSource = .secondLocal
                        layout.activateSecondLocal(showHidden: workspace.showHidden)
                    },
                    onConnectSharedServer: { shared in
                        var draft = ServerProfile(
                            name: shared.name,
                            host: shared.host,
                            port: shared.port,
                            protocolKind: shared.protocolKind
                        )
                        draft.id = UUID()
                        workspace.editingProfile = draft
                        showConnect = true
                    },
                    onDropWithoutConnection: {
                        workspace.error = L10n.tr("请先连接服务器，再把文件拖到这里上传。",
                                                  "Connect to a server first, then drop files here to upload.")
                    }
                )
            }

        case .secondLocal:
            FilePaneView(
                title: L10n.tr("本地 (右侧)", "Local (Right)"),
                path: $layout.secondLocalPath,
                files: workspace.v3SortedSecondLocalFiles(layout: layout),
                selection: $layout.secondLocalSelection,
                loading: layout.loadingSecondLocal,
                query: query,
                remote: false,
                side: .right,
                role: .secondLocal,
                showGoToFolder: $layout.showRightGoToFolder,
                workspace: workspace,
                appearance: appearance,
                layout: layout
            )

        case .secondRemote:
            if let secondServer = layout.secondRemoteProfile {
                FilePaneView(
                    title: secondServer.name.isEmpty ? secondServer.host : secondServer.name,
                    path: $layout.secondRemotePath,
                    files: workspace.v3SortedSecondRemoteFiles(layout: layout),
                    selection: $layout.secondRemoteSelection,
                    loading: layout.loadingSecondRemote,
                    query: query,
                    remote: true,
                    side: .right,
                    role: .secondRemote,
                    showGoToFolder: $layout.showRightGoToFolder,
                    workspace: workspace,
                    appearance: appearance,
                    layout: layout
                )
            } else {
                VStack(spacing: 0) {
                    RightPaneSourceHeaderBar(layout: layout, workspace: workspace)
                    Divider()
                    SecondRemoteLauncherView(workspace: workspace, layout: layout, showConnect: $showConnect)
                }
            }
        }
    }
}

private struct RightPaneSourceHeaderBar: View {
    @ObservedObject var layout: PaneLayoutController
    @ObservedObject var workspace: Workspace

    var body: some View {
        HStack(spacing: 8) {
            RightPaneSourceMenu(layout: layout, workspace: workspace)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(.bar)
    }
}

private struct RightPaneSourceMenu: View {
    @ObservedObject var layout: PaneLayoutController
    @ObservedObject var workspace: Workspace

    var body: some View {
        Menu {
            ForEach(RightPaneSourceKind.allCases) { source in
                Button {
                    layout.rightPaneSource = source
                } label: {
                    HStack {
                        Text(source.localizedTitle)
                        if layout.rightPaneSource == source {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: sourceIcon)
                    .foregroundStyle(Color.accentColor)
                Text(layout.rightPaneSource.localizedTitle)
                    .font(.caption.weight(.medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.borderlessButton)
        .help(L10n.tr("切换右侧面板来源（主服务器 / 第二个本地 / 第二个服务器）", "Switch right pane source (Primary Remote / Second Local / Second Remote)"))
    }

    private var sourceIcon: String {
        switch layout.rightPaneSource {
        case .primaryRemote: return "network"
        case .secondLocal: return "internaldrive"
        case .secondRemote: return "server.rack"
        }
    }
}

private struct SecondRemoteLauncherView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    @Binding var showConnect: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.left.arrow.right.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)

            Text(L10n.tr("服务器 ⇄ 服务器传输", "Server-to-Server Mode"))
                .font(.title3.bold())

            Text(L10n.tr("选择一个已保存的书签作为右侧第二个远程连接，即可在两个服务器之间直接拖放与传输。",
                         "Choose a saved bookmark for the right-hand remote pane to drag and transfer directly between two servers."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            if workspace.profiles.isEmpty {
                Button(L10n.tr("新建服务器连接…", "New Server Connection…")) {
                    workspace.editingProfile = nil
                    showConnect = true
                }
                .buttonStyle(.glassProminent)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(workspace.profiles) { profile in
                            Button {
                                layout.connectSecondRemoteSaved(profile, workspace: workspace)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "server.rack")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name.isEmpty ? profile.host : profile.name)
                                            .fontWeight(.medium)
                                        Text("\(profile.protocolKind.title) · \(profile.host):\(profile.port)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(L10n.tr("连接", "Connect"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: 360)
                }
                .frame(maxHeight: 220)
            }
        }
        .padding()
        .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SecondRemoteHostChallengeDialog: View {
    let challenge: Workspace.HostChallenge
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(L10n.tr("核对第二服务器指纹", "Verify Second Server Host Key"), systemImage: "lock.shield")
                .font(.title2.bold())
            Text(L10n.tr("首次连接至「\(challenge.profile.host)」，请核对公钥指纹：",
                         "First connection to \"\(challenge.profile.host)\". Verify its public key fingerprint:"))
            Text(RemoteClient.fingerprint(challenge.key))
                .font(.system(.body, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05))
                .cornerRadius(6)
                .textSelection(.enabled)
            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    layout.secondRemoteHostChallenge = nil
                    layout.disconnectSecondRemote(workspace: workspace)
                }
                Spacer()
                Button(L10n.tr("信任并连接", "Trust & Connect")) {
                    layout.approveSecondRemoteHostKey(workspace: workspace)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

private struct SecondRemotePasswordSheet: View {
    let profile: ServerProfile
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    @State private var password = ""
    @State private var remember = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.tr("输入第二服务器密码", "Enter Password for Second Server"))
                .font(.headline)
            Text("\(profile.username)@\(profile.host)")
                .font(.caption)
                .foregroundStyle(.secondary)
            RevealableSecureField(title: L10n.tr("密码", "Password"), text: $password)
                .textFieldStyle(.roundedBorder)
            Toggle(L10n.tr("保存到钥匙串", "Remember in Keychain"), isOn: $remember)
            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    layout.secondRemotePasswordPrompt = nil
                }
                Spacer()
                Button(L10n.tr("连接", "Connect")) {
                    layout.connectSecondRemoteWithPassword(profile, password: password, remember: remember, workspace: workspace)
                }
                .buttonStyle(.glassProminent)
                .disabled(password.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
    }
}

private struct SecondRemoteQuickEditorSheet: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    let context: EditingFileContext
    @State private var text: String

    init(workspace: Workspace, layout: PaneLayoutController, context: EditingFileContext) {
        self.workspace = workspace
        self.layout = layout
        self.context = context
        self._text = State(initialValue: context.content)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(context.name, systemImage: "doc.text.fill")
                    .font(.headline)

                Text(L10n.tr("第二远程服务器文件", "Second Remote File"))
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15))
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(4)

                Spacer()

                if context.isSaving {
                    ProgressView().controlSize(.small)
                }

                Button(L10n.tr("关闭", "Close")) {
                    layout.secondRemoteEditingFile = nil
                }
                .keyboardShortcut(.cancelAction)

                Button(L10n.tr("保存更改", "Save Changes")) {
                    layout.saveSecondRemoteEditorContent(text, workspace: workspace)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut("s", modifiers: [.command])
            }
            .padding(14)
            .background(.ultraThinMaterial)

            Divider()

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .padding(10)
        }
        .frame(minWidth: 700, minHeight: 520)
    }
}

// MARK: - Go To Folder Popover (⇧⌘G)

private struct GoToFolderPopover: View {
    let title: String
    let currentPath: String
    let history: [String]
    let remote: Bool
    let onNavigate: (String) -> Void
    @Binding var isPresented: Bool
    @State private var inputPath: String = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "folder.badge.questionmark")
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.headline)
                Spacer()
                Text("⇧⌘G")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                TextField(L10n.tr("输入目标文件夹路径…", "Enter folder path…"), text: $inputPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($isFieldFocused)
                    .onSubmit {
                        commitNavigation()
                    }

                Button(L10n.tr("前往", "Go")) {
                    commitNavigation()
                }
                .buttonStyle(.glassProminent)
                .disabled(inputPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            let suggestions = filteredHistory
            if !suggestions.isEmpty {
                Divider()
                Text(L10n.tr("最近访问路径", "Recent Locations"))
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(suggestions, id: \.self) { candidate in
                            Button {
                                inputPath = candidate
                                commitNavigation()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: remote ? "network" : "folder")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(candidate)
                                        .font(.system(size: 11, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.04)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
        .padding(14)
        .frame(width: 380)
        .onAppear {
            inputPath = currentPath
            DispatchQueue.main.async {
                isFieldFocused = true
            }
        }
    }

    private var filteredHistory: [String] {
        let trimmed = inputPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = history.filter { $0 != currentPath }
        if trimmed.isEmpty || trimmed == currentPath {
            return Array(pool.prefix(8))
        }
        return Array(pool.filter { $0.localizedCaseInsensitiveContains(trimmed) }.prefix(8))
    }

    private func commitNavigation() {
        let trimmed = inputPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let expanded = (!remote && trimmed.hasPrefix("~"))
            ? NSString(string: trimmed).expandingTildeInPath
            : trimmed
        isPresented = false
        onNavigate(expanded)
    }
}

// MARK: - File Pane View

struct FilePaneView: View {
    let title: String
    @Binding var path: String
    let files: [FileEntry]
    @Binding var selection: Set<String>
    let loading: Bool
    let query: String
    let remote: Bool
    let side: PaneSide
    let role: BrowserPaneRole
    @Binding var showGoToFolder: Bool
    @ObservedObject var workspace: Workspace
    @ObservedObject var appearance: PaneAppearanceState
    @ObservedObject var layout: PaneLayoutController
    @ObservedObject private var v3Store: TransmitV3UIStore
    @ObservedObject private var v6Store: TransmitV6UIStore

    @State private var dropTargetID: String?
    @State private var isPaneDropTargeted = false

    init(
        title: String,
        path: Binding<String>,
        files: [FileEntry],
        selection: Binding<Set<String>>,
        loading: Bool,
        query: String,
        remote: Bool,
        side: PaneSide,
        role: BrowserPaneRole,
        showGoToFolder: Binding<Bool>,
        workspace: Workspace,
        appearance: PaneAppearanceState,
        layout: PaneLayoutController
    ) {
        self.title = title
        self._path = path
        self.files = files
        self._selection = selection
        self.loading = loading
        self.query = query
        self.remote = remote
        self.side = side
        self.role = role
        self._showGoToFolder = showGoToFolder
        self.workspace = workspace
        self.appearance = appearance
        self.layout = layout
        self._v3Store = ObservedObject(wrappedValue: workspace.v3UIStore)
        self._v6Store = ObservedObject(wrappedValue: workspace.v6UIStore)
    }

    private var paneDisplayMode: BrowserDisplayMode {
        appearance.displayMode(for: side)
    }

    private var paneDisplayModeBinding: Binding<BrowserDisplayMode> {
        Binding(
            get: { appearance.displayMode(for: side) },
            set: { appearance.applyDisplayMode($0, for: side, workspace: workspace) }
        )
    }

    private var viewOptionsPopoverBinding: Binding<Bool> {
        Binding(
            get: { v3Store.showViewOptionsPopover && v3Store.viewOptionsPaneRole == role },
            set: { isPresented in
                if isPresented {
                    v3Store.viewOptionsPaneRole = role
                    v3Store.showViewOptionsPopover = true
                } else if v3Store.viewOptionsPaneRole == role {
                    v3Store.showViewOptionsPopover = false
                }
            }
        )
    }

    private var activeProfileID: UUID? {
        switch role {
        case .primaryRemote: return workspace.connectedProfile?.id
        case .secondRemote: return layout.secondRemoteProfile?.id
        case .leftLocal, .secondLocal: return nil
        }
    }

    private var placesForLeftBar: [PinnedPlace] {
        PinnedPlace.defaultLocalPlaces() + layout.customPlaces.map(PinnedPlace.init(customPlace:))
    }

    private var paneSourceOptions: [PaneSourceOption] {
        if side == .left {
            if workspace.connectedProfile != nil {
                return LeftPaneSourceKind.allCases.map { source in
                    PaneSourceOption(
                        id: source.rawValue,
                        title: source.localizedTitle,
                        systemImage: source == .local ? "laptopcomputer" : "globe",
                        isSelected: layout.leftPaneSource == source
                    )
                }
            }
            return [
                PaneSourceOption(
                    id: LeftPaneSourceKind.local.rawValue,
                    title: LeftPaneSourceKind.local.localizedTitle,
                    systemImage: "laptopcomputer",
                    isSelected: true
                )
            ]
        }
        return RightPaneSourceKind.allCases.map { source in
            let icon: String
            switch source {
            case .primaryRemote: icon = "globe"
            case .secondLocal: icon = "laptopcomputer"
            case .secondRemote: icon = "server.rack"
            }
            return PaneSourceOption(
                id: source.rawValue,
                title: source.localizedTitle,
                systemImage: icon,
                isSelected: layout.rightPaneSource == source
            )
        }
    }

    var currentSortField: FileSortField {
        switch role {
        case .leftLocal: return workspace.localSortField
        case .primaryRemote: return workspace.remoteSortField
        case .secondLocal: return layout.secondLocalSortField
        case .secondRemote: return layout.secondRemoteSortField
        }
    }

    var currentSortAscending: Bool {
        switch role {
        case .leftLocal: return workspace.localSortAscending
        case .primaryRemote: return workspace.remoteSortAscending
        case .secondLocal: return layout.secondLocalSortAscending
        case .secondRemote: return layout.secondRemoteSortAscending
        }
    }

    var filtered: [FileEntry] {
        files.filter {
            (workspace.showHidden || !$0.name.hasPrefix(".")) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if side == .left && appearance.showPlacesBar {
                TransmitPlacesBar(
                    places: placesForLeftBar,
                    currentPath: path,
                    currentIsRemote: remote,
                    onSelectPlace: { place in
                        selectLeftPlace(place)
                    },
                    onRemovePlace: { place in
                        if !place.isDefault,
                           let custom = layout.customPlaces.first(where: { $0.id == place.id }) {
                            layout.unpinCustomPlace(custom)
                        }
                    },
                    onPinDroppedItems: { items in
                        layout.pinDroppedItems(
                            items,
                            connectedProfileId: workspace.connectedProfile?.id,
                            secondRemoteProfileId: layout.secondRemoteProfile?.id
                        )
                    }
                )
                Divider()
            }

            TransmitPaneHeaderBar(
                isRemote: remote,
                currentPath: path,
                isLoading: loading,
                sourceOptions: paneSourceOptions,
                profiles: workspace.profiles,
                connectedProfileID: workspace.connectedProfile?.id,
                displayMode: paneDisplayModeBinding,
                showHidden: $workspace.showHidden,
                showPermissionsColumn: $appearance.showPermissionsColumn,
                showKindColumn: $appearance.showKindColumn,
                onSelectSource: { optionId in
                    selectPaneSource(id: optionId)
                },
                onConnectProfile: { profile in
                    connectFromHeader(profile: profile)
                },
                onNavigate: { targetPath in
                    workspace.navigatePane(to: targetPath, role: role, layout: layout)
                },
                onGoToFolder: {
                    layout.activePaneSide = side
                    showGoToFolder = true
                },
                onRefresh: {
                    workspace.refreshPane(role: role, layout: layout)
                },
                onShowViewOptions: {
                    layout.activePaneSide = side
                    if v3Store.showViewOptionsPopover && v3Store.viewOptionsPaneRole == role {
                        v3Store.showViewOptionsPopover = false
                    } else {
                        v3Store.viewOptionsPaneRole = role
                        v3Store.showViewOptionsPopover = true
                    }
                }
            )
            .background(.bar)
            .popover(isPresented: $showGoToFolder) {
                GoToFolderPopover(
                    title: L10n.tr("前往文件夹", "Go to Folder"),
                    currentPath: path,
                    history: role.isRemote ? layout.remotePathHistory : layout.localPathHistory,
                    remote: role.isRemote,
                    onNavigate: { target in
                        workspace.navigatePane(to: target, role: role, layout: layout)
                    },
                    isPresented: $showGoToFolder
                )
            }
            .popover(isPresented: viewOptionsPopoverBinding) {
                ViewOptionsPopover(workspace: workspace, appearance: appearance)
            }

            Divider()
            paneBodyContent
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        .simultaneousGesture(TapGesture().onEnded {
            if layout.activePaneSide != side {
                layout.activePaneSide = side
            }
        })
        .dropDestination(for: DroppedItem.self) { items, _ in
            workspace.handleDrop(items, to: role, directory: nil, layout: layout)
        } isTargeted: { targeted in
            isPaneDropTargeted = targeted
        }
        .overlay {
            if isPaneDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var paneBodyContent: some View {
        switch paneDisplayMode {
        case .list:
            outlineListBrowserView

        case .columns:
            ColumnBrowserView(
                path: path,
                files: filtered,
                selection: $selection,
                remote: remote,
                role: role,
                query: query,
                sortField: currentSortField,
                sortAscending: currentSortAscending,
                workspace: workspace,
                layout: layout
            )
            .dropDestination(for: DroppedItem.self) { items, _ in
                workspace.handleDrop(items, to: role, directory: nil, layout: layout)
            }

        case .icons:
            thumbnailGridView(entries: filtered)

        case .gallery:
            gallerySplitView(entries: filtered)
        }
    }

    private var outlineCallbacks: OutlineFileActionCallbacks {
        let opposite = BrowserTransferRouter.oppositeAction(from: role, workspace: workspace, layout: layout)
        let allowBypassRules = (role == .leftLocal || role == .primaryRemote) && opposite.isEnabled
        let allowRecursiveSearch = (role == .leftLocal || role == .primaryRemote)
        return OutlineFileActionCallbacks(
            transferOppositeTitle: opposite.title,
            canTransferOpposite: opposite.isEnabled,
            canTransferWithoutRules: allowBypassRules,
            canCopyURL: true,
            canDuplicate: role == .leftLocal || role == .primaryRemote,
            showHidden: workspace.showHidden,
            onTransferOpposite: { entries in
                opposite.perform(entries)
            },
            onTransferWithoutRules: allowBypassRules ? { entries in
                workspace.transferWithoutRules(entries, remote: role == .primaryRemote)
            } : nil,
            onQuickLook: { entry in
                workspace.previewEntry(entry, in: role, layout: layout)
            },
            onOpenOrEdit: { entry in
                workspace.openEntry(entry, in: role, layout: layout)
            },
            onEditBuiltIn: { entry in
                workspace.openEditorInPane(for: entry, role: role, layout: layout)
            },
            onExternalEdit: { entry in
                workspace.openInExternalEditor(entry, in: role, layout: layout)
            },
            canPreviewInBrowser: { entry in
                if role == .secondRemote {
                    return workspace.webURL(for: entry, remote: true, role: .secondRemote) != nil
                }
                return workspace.canPreviewInBrowser(entry, remote: role.isRemote)
            },
            onPreviewInBrowser: { entry in
                if role == .secondRemote, let url = workspace.webURL(for: entry, remote: true, role: .secondRemote) {
                    NSWorkspace.shared.open(url)
                } else {
                    workspace.previewInBrowser(entry, remote: role.isRemote)
                }
            },
            onNewFolder: { targetDir in
                workspace.createFolder(in: role, layout: layout, directoryOverride: targetDir)
            },
            onNewFile: { targetDir in
                workspace.createNewFile(in: role, layout: layout, directoryOverride: targetDir)
            },
            onRename: { entry in
                workspace.renameEntry(entry, in: role, layout: layout)
            },
            onMove: { entries in
                workspace.requestMove(entries, in: role, currentDirectory: path)
            },
            onDuplicate: { entry in
                workspace.duplicateItem(entry, remote: role == .primaryRemote)
            },
            onRevealInFinder: !remote ? { entries in
                workspace.revealInFinder(entries)
            } : nil,
            onOpenWithDefaultApp: !remote ? { entries in
                workspace.openWithDefaultApp(entries)
            } : nil,
            onCopyPath: { entries in
                workspace.copyPaths(for: entries)
            },
            onCopyURL: { entries in
                workspace.copyURLs(for: entries, role: role)
            },
            canCopyWebURL: { entry in
                role.isRemote && workspace.webURL(for: entry, remote: true, role: role) != nil
            },
            onCopyWebURL: { entry in
                workspace.copyWebURL(entry, remote: true, role: role)
            },
            onGetInfo: { entry in
                layout.activePaneSide = side
                selection = [entry.id]
                workspace.showInspector = true
            },
            onDelete: { entries in
                workspace.deleteEntries(entries, in: role, layout: layout)
            },
            onRefresh: {
                workspace.refreshPane(role: role, layout: layout)
            },
            onToggleHiddenFiles: {
                workspace.showHidden.toggle()
            },
            onPinFolderToPlaces: { entry, targetPath in
                if let entry {
                    workspace.addFolderToPlaces(entry, remote: remote, role: role)
                } else {
                    let dirName = (targetPath as NSString).lastPathComponent.isEmpty ? "/" : (targetPath as NSString).lastPathComponent
                    let pid = activeProfileID
                    layout.pinCustomPlace(name: dirName, path: targetPath, isRemote: remote, profileId: pid)
                    workspace.flashNotice(L10n.tr("已添加到常用位置：\(dirName)", "Added to Places: \(dirName)"))
                }
            },
            onRecursiveSearchFolder: allowRecursiveSearch ? { folderPath in
                workspace.openRecursiveSearch(remote: role.isRemote, rootPath: folderPath)
            } : nil,
            canCompare: { entries in
                workspace.canCompareEntries(entries, in: role, layout: layout)
            },
            onCompare: { entries in
                workspace.compareEntries(entries, in: role, layout: layout)
            },
            applicationsForEntries: !remote ? { entries in
                workspace.applicationsToOpen(entries)
            } : nil,
            onOpenWithApp: !remote ? { entries, appURL in
                workspace.openEntries(entries, withApplicationAt: appURL)
            } : nil,
            onOpenWithOtherApp: !remote ? { entries in
                workspace.openEntriesWithOtherApplication(entries)
            } : nil,
            finderTagsForEntries: !remote ? { entries in
                workspace.finderTags(for: entries)
            } : nil,
            onToggleFinderTag: !remote ? { tag, entries in
                workspace.toggleFinderTag(tag, on: entries)
            } : nil,
            onClearFinderTags: !remote ? { entries in
                workspace.clearFinderTags(on: entries)
            } : nil,
            onShare: { entries, anchorView, anchorRect in
                workspace.shareEntries(entries, role: role, layout: layout, anchorView: anchorView, anchorRect: anchorRect)
            }
        )
    }

    @ViewBuilder
    private var outlineListBrowserView: some View {
        OutlineFileTableView(
            rootPath: path,
            entries: files,
            selection: $selection,
            isRemote: remote,
            profileID: activeProfileID,
            isLoading: loading,
            showHidden: workspace.showHidden,
            query: query,
            sortField: currentSortField,
            sortAscending: currentSortAscending,
            foldersFirst: v3Store.foldersFirst,
            showPermissionsColumn: $appearance.showPermissionsColumn,
            showKindColumn: $appearance.showKindColumn,
            finderTagsRevision: v6Store.finderTagsRevision,
            callbacks: outlineCallbacks,
            onSortChange: { field in
                toggleSortForRole(field)
            },
            onFocusPane: {
                if layout.activePaneSide != side {
                    layout.activePaneSide = side
                }
            },
            onActivate: { entry in
                activateEntry(entry)
            },
            onInlineRename: { entry, newName in
                workspace.renameEntry(entry, to: newName, in: role, layout: layout)
            },
            onGoParent: {
                workspace.parentPane(role: role, layout: layout)
            },
            loadChildren: { entry in
                try await workspace.loadOutlineChildren(for: entry, role: role, layout: layout)
            },
            makeDragProvider: { entry in
                workspace.dragProvider(for: entry, role: role, layout: layout)
            },
            onDropURLs: { urls, targetDir in
                let dropped = urls.map { DroppedItem.file($0) }
                return workspace.handleDrop(dropped, to: role, directory: targetDir, layout: layout)
            },
            onDropDraggedFiles: { draggedFiles, targetDir in
                let dropped = draggedFiles.map { DroppedItem.app($0) }
                return workspace.handleDrop(dropped, to: role, directory: targetDir, layout: layout)
            }
        )
        .overlay {
            if filtered.isEmpty && !loading {
                emptyFolderPlaceholder
                    .allowsHitTesting(false)
            }
        }
    }

    private func selectLeftPlace(_ place: PinnedPlace) {
        layout.activePaneSide = .left
        if !place.isRemote {
            if layout.leftPaneSource != .local {
                layout.leftPaneSource = .local
            }
            workspace.navigateLocal(to: place.path)
            layout.recordPathVisit(place.path, remote: false)
            return
        }
        if let pid = place.profileID {
            if workspace.connectedProfile?.id == pid {
                workspace.navigateRemote(to: place.path)
            } else if layout.secondRemoteProfile?.id == pid {
                layout.navigateSecondRemote(to: place.path, workspace: workspace)
            } else if var profile = workspace.profiles.first(where: { $0.id == pid }) {
                if profile.trustedHostKey != nil || profile.protocolKind != .sftp {
                    profile.initialPath = place.path
                }
                workspace.connectSaved(profile)
            }
        } else if workspace.connectedProfile != nil {
            workspace.navigateRemote(to: place.path)
        }
    }

    private func selectPaneSource(id: String) {
        if side == .left {
            if let source = LeftPaneSourceKind(rawValue: id) {
                layout.leftPaneSource = source
            }
        } else if let source = RightPaneSourceKind(rawValue: id) {
            layout.rightPaneSource = source
            if source == .secondLocal {
                layout.activateSecondLocal(showHidden: workspace.showHidden)
            }
        }
    }

    private func connectFromHeader(profile: ServerProfile) {
        if side == .right && layout.rightPaneSource == .secondRemote {
            layout.connectSecondRemoteSaved(profile, workspace: workspace)
        } else {
            if side == .right {
                layout.rightPaneSource = .primaryRemote
            }
            workspace.connectSavedApplyingFolderLink(profile)
        }
    }

    @ViewBuilder
    private func thumbnailGridView(entries: [FileEntry]) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                let cellWidth = CGFloat(appearance.gridItemSize)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth + 24), spacing: 12)], spacing: 12) {
                    ForEach(entries) { entry in
                        FileGridCell(
                            entry: entry,
                            remote: remote,
                            cellSize: cellWidth,
                            isSelected: selection.contains(entry.id) || dropTargetID == entry.id,
                            tagsRevision: v6Store.finderTagsRevision
                        )
                        .onDrag { workspace.dragProvider(for: entry, role: role, layout: layout) }
                        .dropDestination(for: DroppedItem.self) { items, _ in
                            workspace.handleDrop(items, to: role, directory: entry.isDirectory ? entry.path : nil, layout: layout)
                        } isTargeted: { targeted in
                            if entry.isDirectory {
                                dropTargetID = targeted ? entry.id : (dropTargetID == entry.id ? nil : dropTargetID)
                            }
                        }
                        .onTapGesture {
                            layout.activePaneSide = side
                            selection = [entry.id]
                        }
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            activateEntry(entry)
                        })
                        .contextMenu {
                            let targetSelection = selection.contains(entry.id) && selection.count > 1
                                ? files.filter { selection.contains($0.id) }
                                : [entry]
                            BrowserEntryContextMenu(
                                entries: targetSelection,
                                currentDirectory: path,
                                role: role,
                                workspace: workspace,
                                layout: layout
                            )
                        }
                    }
                }
                .padding(14)
            }
            .dropDestination(for: DroppedItem.self) { items, _ in
                workspace.handleDrop(items, to: role, directory: nil, layout: layout)
            }
            .contextMenu {
                BrowserBackgroundContextMenu(
                    directoryPath: path,
                    role: role,
                    workspace: workspace,
                    layout: layout
                )
            }
            .overlay {
                if entries.isEmpty && !loading {
                    emptyFolderPlaceholder
                }
            }

            Divider()

            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(value: $appearance.gridItemSize, in: 72...160, step: 4)
                    .frame(width: 140)
                    .controlSize(.small)
                    .accessibilityLabel(L10n.tr("缩略图大小", "Thumbnail Size"))
                Text("\(Int(appearance.gridItemSize)) pt")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial)
        }
    }

    @ViewBuilder
    private func gallerySplitView(entries: [FileEntry]) -> some View {
        let selectedEntry = selection.first.flatMap { id in files.first(where: { $0.id == id }) }
        VStack(spacing: 0) {
            GalleryPreviewCanvas(
                entry: selectedEntry,
                role: role,
                workspace: workspace,
                layout: layout
            )
            .frame(minHeight: 190, maxHeight: 250)

            Divider()

            outlineListBrowserView
        }
    }

    private var emptyFolderPlaceholder: some View {
        ContentUnavailableView(
            L10n.tr("没有项目", "No Items"),
            systemImage: "folder",
            description: Text(query.isEmpty
                ? L10n.tr("此文件夹为空。", "This folder is empty.")
                : L10n.tr("未找到匹配的项目。", "No matching items found."))
        )
        .dropDestination(for: DroppedItem.self) { items, _ in
            workspace.handleDrop(items, to: role, directory: nil, layout: layout)
        }
    }

    private func activateEntry(_ entry: FileEntry) {
        workspace.activateEntry(entry, in: role, layout: layout)
    }

    private func toggleSortForRole(_ field: FileSortField) {
        switch role {
        case .leftLocal: workspace.toggleSort(field, remote: false)
        case .primaryRemote: workspace.toggleSort(field, remote: true)
        case .secondLocal: layout.toggleSecondLocalSort(field)
        case .secondRemote: layout.toggleSecondRemoteSort(field)
        }
    }
}

// MARK: - Gallery / Preview Split Canvas

private struct GalleryPreviewCanvas: View {
    let entry: FileEntry?
    let role: BrowserPaneRole
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    @State private var previewContent: QuickPreviewContent?
    @State private var modeString: String = "—"

    var body: some View {
        VStack(spacing: 0) {
            if let entry {
                ZStack {
                    Color.primary.opacity(0.025)
                    previewVisual(for: entry)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contextMenu {
                    BrowserEntryContextMenu(
                        entries: [entry],
                        currentDirectory: RemotePath.parent(entry.path),
                        role: role,
                        workspace: workspace,
                        layout: layout
                    )
                }

                Divider()

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(entry.name)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            if entry.isSymbolicLink {
                                Label(L10n.tr("符号链接", "Symlink"), systemImage: "arrowshape.turn.up.right.fill")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                            }
                        }
                        HStack(spacing: 8) {
                            Text(entry.localizedKindDescription)
                            if !entry.isDirectory {
                                Text("·")
                                Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                    .monospacedDigit()
                            }
                            Text("·")
                            Text(modeString)
                                .font(.system(.caption2, design: .monospaced))
                            if let mod = entry.modified {
                                Text("·")
                                Text(mod.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        workspace.previewEntry(entry, in: role, layout: layout)
                    } label: {
                        Label(L10n.tr("快速查看", "Quick Look"), systemImage: "eye")
                    }
                    .controlSize(.small)

                    Button {
                        workspace.openEntry(entry, in: role, layout: layout)
                    } label: {
                        Label(
                            entry.isDirectory ? L10n.tr("打开", "Open") : (role.isRemote ? L10n.tr("下载", "Download") : L10n.tr("打开", "Open")),
                            systemImage: role.isRemote && !entry.isDirectory ? "arrow.down" : "arrow.up.forward.app"
                        )
                    }
                    .controlSize(.small)
                    .buttonStyle(.glassProminent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .task(id: "\(role):\(entry.id):\(entry.size)") {
                    previewContent = nil
                    modeString = await BrowserMediaCache.shared.formattedPermissions(for: entry, remote: role.isRemote)
                    let client = workspace.client(for: role, layout: layout)
                    previewContent = await BrowserMediaCache.shared.loadPreview(for: entry, remote: role.isRemote, client: client)
                }
            } else {
                ContentUnavailableView(
                    L10n.tr("快速预览", "Quick Preview"),
                    systemImage: "rectangle.split.1x2",
                    description: Text(L10n.tr("在下方列表中选择文件查看图像、文本片段与详细属性", "Select an item below to preview images, text snippets, and metadata"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func previewVisual(for entry: FileEntry) -> some View {
        switch previewContent {
        case .image(let nsImage):
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        case .text(let snippet):
            ScrollView {
                Text(snippet.isEmpty ? L10n.tr("(空文件)", "(Empty File)") : snippet)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxWidth: 620, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
        case .icon(let nsImage, _):
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 84, height: 84)
        case nil:
            ProgressView()
        }
    }
}

// MARK: - Thumbnail Grid Cell

struct FileGridCell: View {
    let entry: FileEntry
    let remote: Bool
    let cellSize: CGFloat
    let isSelected: Bool
    let tagsRevision: Int
    @State private var thumbnailImage: NSImage?
    @State private var finderTags: [FinderTagOption] = []

    init(entry: FileEntry, remote: Bool = false, cellSize: CGFloat = 104, isSelected: Bool, tagsRevision: Int = 0) {
        self.entry = entry
        self.remote = remote
        self.cellSize = cellSize
        self.isSelected = isSelected
        self.tagsRevision = tagsRevision
    }

    private var iconDimension: CGFloat {
        max(36, cellSize * 0.56)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let thumbnailImage {
                        Image(nsImage: thumbnailImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        Image(systemName: entry.isDirectory ? "folder.fill" : BrowserIconHelper.symbolName(for: entry))
                            .font(.system(size: iconDimension * 0.72))
                            .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                    }
                }
                .frame(width: iconDimension, height: iconDimension)

                if entry.isSymbolicLink {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.system(size: 10, weight: .bold))
                        .padding(3)
                        .background(Circle().fill(.ultraThinMaterial))
                        .foregroundStyle(Color.primary)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .offset(x: 3, y: 3)
                        .accessibilityLabel(L10n.tr("符号链接", "Symbolic Link"))
                }
            }

            HStack(spacing: 3) {
                if !finderTags.isEmpty {
                    HStack(spacing: -2) {
                        ForEach(Array(finderTags.prefix(3))) { tag in
                            Circle()
                                .fill(tag.color)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 0.75))
                        }
                    }
                }

                Text(entry.name)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
            }

            if !entry.isDirectory {
                Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .padding(8)
        .frame(width: cellSize, height: cellSize + 24)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
        .task(id: "\(remote):\(entry.id):\(Int(cellSize)):\(entry.modified?.timeIntervalSince1970 ?? 0)") {
            if remote {
                thumbnailImage = BrowserMediaCache.shared.iconForRemoteEntry(entry)
            } else {
                thumbnailImage = await BrowserMediaCache.shared.thumbnail(
                    forLocalEntry: entry,
                    pixelSize: Int(iconDimension * 2)
                )
            }
        }
        .task(id: "\(remote):tags:\(entry.path):\(tagsRevision)") {
            if remote {
                finderTags = []
            } else {
                finderTags = await BrowserMediaCache.shared.finderTags(forLocalPath: entry.path)
            }
        }
    }
}

// MARK: - Status Bar View

struct StatusBarView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController

    private var leftEntries: [FileEntry] {
        layout.leftPaneSource == .primaryRemote ? workspace.remoteFiles : workspace.localFiles
    }

    private var leftSelection: Set<String> {
        layout.leftPaneSource == .primaryRemote ? workspace.remoteSelection : workspace.localSelection
    }

    private var leftSelectedBytes: Int64 {
        leftEntries
            .filter { leftSelection.contains($0.id) && !$0.isDirectory }
            .reduce(0) { $0 + $1.size }
    }

    private var rightCount: Int {
        switch layout.rightPaneSource {
        case .primaryRemote: return workspace.remoteFiles.count
        case .secondLocal: return layout.secondLocalFiles.count
        case .secondRemote: return layout.secondRemoteFiles.count
        }
    }

    private var rightSelectedCount: Int {
        switch layout.rightPaneSource {
        case .primaryRemote: return workspace.remoteSelection.count
        case .secondLocal: return layout.secondLocalSelection.count
        case .secondRemote: return layout.secondRemoteSelection.count
        }
    }

    private var rightSelectedBytes: Int64 {
        let entries: [FileEntry]
        let sel: Set<String>
        switch layout.rightPaneSource {
        case .primaryRemote:
            entries = workspace.remoteFiles
            sel = workspace.remoteSelection
        case .secondLocal:
            entries = layout.secondLocalFiles
            sel = layout.secondLocalSelection
        case .secondRemote:
            entries = layout.secondRemoteFiles
            sel = layout.secondRemoteSelection
        }
        return entries.filter { sel.contains($0.id) && !$0.isDirectory }.reduce(0) { $0 + $1.size }
    }

    private func paneSummary(count: Int, selectedCount: Int, selectedBytes: Int64) -> String {
        if selectedCount > 0 {
            let sizeText = L10n.formatByteCount(selectedBytes)
            return L10n.tr(
                "\(count) 项，已选 \(selectedCount) 项 (\(sizeText))",
                "\(count) items, \(selectedCount) selected (\(sizeText))"
            )
        }
        return L10n.tr("\(count) 项", "\(count) items")
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if let server = workspace.connectedProfile, layout.leftPaneSource == .primaryRemote {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(server.name.isEmpty ? server.host : server.name)
                        .lineLimit(1)
                    Text("·").foregroundStyle(.tertiary)
                }
                Text(paneSummary(
                    count: leftEntries.count,
                    selectedCount: leftSelection.count,
                    selectedBytes: leftSelectedBytes
                ))
                .monospacedDigit()
                Spacer(minLength: 4)
                if let notice = workspace.statusNotice {
                    Text(notice)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            HStack(spacing: 6) {
                if let server = workspace.connectedProfile, layout.rightPaneSource == .primaryRemote {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(server.name.isEmpty ? server.host : server.name)
                        .lineLimit(1)
                    Text("·").foregroundStyle(.tertiary)
                }
                Text(paneSummary(
                    count: rightCount,
                    selectedCount: rightSelectedCount,
                    selectedBytes: rightSelectedBytes
                ))
                .monospacedDigit()
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(height: 22)
        .background(.bar)
    }
}
