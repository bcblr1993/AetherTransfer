import AppKit
import SwiftUI
import AetherTransferCore

@MainActor
final class AetherAppDelegate: NSObject, NSApplicationDelegate {
    var onDockOpenFiles: (([URL]) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.removeItem(at: Workspace.dragExportRoot)
        try? FileManager.default.removeItem(at: Workspace.quickLookPreviewRoot)
        let bundleID = Bundle.main.bundleIdentifier ?? AutoUpdater.expectedBundleIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let replacingPID = AutoUpdater.parseReplacingPID()
        let selfVersion = AutoUpdater.currentAppVersion()
        let selfBuild = AutoUpdater.currentBuildNumber()
        let runningPeers = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)

        var terminatedPeer = false
        for peer in runningPeers where peer.processIdentifier != selfPID {
            let peerBundleURL = peer.bundleURL
            let peerBundleExists = peerBundleURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            let peerInfo = peerBundleURL.flatMap { Self.readBundleInfoDictionary(at: $0) }
            let peerVersion = peerInfo?["CFBundleShortVersionString"] as? String
            let peerBuild = peerInfo?["CFBundleVersion"] as? String

            if AutoUpdater.shouldTerminatePeerInstance(
                peerPID: peer.processIdentifier,
                selfPID: selfPID,
                replacingPID: replacingPID,
                peerBundleExists: peerBundleExists,
                peerVersion: peerVersion,
                selfVersion: selfVersion,
                peerBuild: peerBuild,
                selfBuild: selfBuild
            ) {
                terminatedPeer = true
                peer.terminate()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    if !peer.isTerminated {
                        peer.forceTerminate()
                    }
                }
            }
        }

        if terminatedPeer {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let fileURLs = urls.filter { $0.isFileURL }
        guard !fileURLs.isEmpty else { return }
        onDockOpenFiles?(fileURLs)
    }

    private static func readBundleInfoDictionary(at bundleURL: URL) -> [String: Any]? {
        let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoPlistURL) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

@main struct AetherTransferApp: App {
    @NSApplicationDelegateAdaptor(AetherAppDelegate.self) private var appDelegate
    @StateObject private var workspace = Workspace()
    @FocusedObject private var focusedWorkspace: Workspace?
    @Environment(\.openWindow) private var openWindow

    private var activeWorkspace: Workspace {
        focusedWorkspace ?? workspace
    }

    var body: some Scene {
        WindowGroup("AetherTransfer") {
            MainView(workspace: workspace)
                .frame(minWidth: 1040, minHeight: 680)
                .onOpenURL { url in
                    workspace.handleIncomingURL(url)
                }
                .onAppear {
                    let ws = workspace
                    appDelegate.onDockOpenFiles = { [weak ws] urls in
                        ws?.handleDockSendURLs(urls)
                    }
                    workspace.applyStartupBehaviorIfNeeded()
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L10n.tr("检查更新…", "Check for Updates…")) {
                    activeWorkspace.openUpdateWindowAndCheck()
                }
                .keyboardShortcut("u", modifiers: [.command])

                Menu(L10n.tr("界面语言 (Language)", "Language")) {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            activeWorkspace.appLanguage = lang
                        } label: {
                            HStack {
                                Text(lang.displayName)
                                if activeWorkspace.appLanguage == lang {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }

            CommandGroup(after: .newItem) {
                Button(L10n.tr("新建窗口", "New Window")) {
                    openWindow(id: "workspace-window", value: WindowLaunchRequest())
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button(L10n.tr("新建标签页", "New Tab")) { activeWorkspace.addNewTab() }
                    .keyboardShortcut("t", modifiers: [.command])
                Button(L10n.tr("关闭标签页", "Close Tab")) {
                    if let tab = activeWorkspace.tabManager.activeTab {
                        activeWorkspace.closeTab(tab.id)
                    }
                }
                .keyboardShortcut("w", modifiers: [.command])
                Button(L10n.tr("新建文件夹…", "New Folder…")) {
                    activeWorkspace.requestNewFolder()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Button(L10n.tr("新建空文件…", "New Empty File…")) {
                    activeWorkspace.requestNewEmptyFile()
                }
                .keyboardShortcut("n", modifiers: [.command, .option])

                Divider()

                Button(L10n.tr("递归查找…", "Recursive Find…")) {
                    activeWorkspace.openRecursiveSearch()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Button(L10n.tr("添加到常用位置", "Add to Places")) {
                    activeWorkspace.addSelectedToPlaces()
                }
                .keyboardShortcut("p", modifiers: [.command, .option])

                Divider()

                Button(L10n.tr("快速查看", "Quick Look")) {
                    let role = activeWorkspace.focusedPaneRole
                    if let entry = activeWorkspace.resolvedSelectionEntries(for: role).first ?? activeWorkspace.selectedEntry {
                        activeWorkspace.previewItem(entry, remote: role.isRemote)
                    }
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(activeWorkspace.selectedEntry == nil)

                Button(L10n.tr("在浏览器中预览", "Preview in Browser")) {
                    activeWorkspace.previewSelectedInBrowser()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(!activeWorkspace.canPreviewSelectedInBrowser)

                Button(L10n.tr("在内置编辑器中打开…", "Edit in Built-in Editor…")) {
                    let role = activeWorkspace.focusedPaneRole
                    if let entry = activeWorkspace.resolvedSelectionEntries(for: role).first ?? activeWorkspace.selectedEntry, !entry.isDirectory {
                        activeWorkspace.openEditor(for: entry, remote: role.isRemote)
                    }
                }
                .disabled(activeWorkspace.selectedEntry == nil || activeWorkspace.selectedEntry?.isDirectory == true)

                Button(L10n.tr("在外部编辑器中打开", "Edit in External Editor")) {
                    activeWorkspace.requestExternalEdit()
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(activeWorkspace.selectedEntry == nil || activeWorkspace.selectedEntry?.isDirectory == true)

                Button(L10n.tr("对比文件…", "Compare…")) {
                    activeWorkspace.compareSelectedItems()
                }
                .keyboardShortcut("=", modifiers: [.command, .option])
                .disabled(!activeWorkspace.canCompareSelectedItems)

                Button(L10n.tr("共享…", "Share…")) {
                    activeWorkspace.shareSelectedItems()
                }
                .disabled(!activeWorkspace.canShareSelectedItems)

                Divider()

                Button(L10n.tr("复制所选项目", "Copy Selection")) {
                    activeWorkspace.copySelection(remote: activeWorkspace.focusedPaneRole.isRemote)
                }
                .keyboardShortcut("c", modifiers: [.command, .option])

                Button(L10n.tr("粘贴到当前面板", "Paste Here")) {
                    activeWorkspace.pasteClipboard(toRemote: activeWorkspace.connectedProfile != nil && activeWorkspace.focusedPaneRole.isRemote)
                }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(activeWorkspace.clipboard == nil)

                Button(L10n.tr("创建副本 (Duplicate)", "Duplicate")) {
                    let role = activeWorkspace.focusedPaneRole
                    if let entry = activeWorkspace.resolvedSelectionEntries(for: role).first ?? activeWorkspace.selectedEntry {
                        activeWorkspace.duplicateItem(entry, remote: role.isRemote)
                    }
                }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(activeWorkspace.selectedEntry == nil)

                Button(L10n.tr("移动至…", "Move To…")) {
                    activeWorkspace.requestMoveSelection()
                }
                .disabled(activeWorkspace.selectedEntry == nil)

                Button(L10n.tr("在访达中显示", "Reveal in Finder")) {
                    activeWorkspace.revealSelectedInFinder()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(activeWorkspace.focusedPaneRole.isRemote)

                Button(L10n.tr("使用默认应用打开", "Open with Default App")) {
                    activeWorkspace.openSelectedWithDefaultApp()
                }
                .disabled(activeWorkspace.focusedPaneRole.isRemote || activeWorkspace.localSelection.isEmpty)

                Divider()

                Button(L10n.tr("选择本地文件夹…", "Choose Local Folder…")) {
                    activeWorkspace.chooseLocal()
                }
                .keyboardShortcut("o", modifiers: [.command])
                Button(L10n.tr("刷新", "Refresh")) {
                    activeWorkspace.refreshLocal()
                    activeWorkspace.refreshRemote()
                    if activeWorkspace.layout.rightPaneSource == .secondLocal {
                        activeWorkspace.layout.refreshSecondLocal(showHidden: activeWorkspace.showHidden)
                    } else if activeWorkspace.layout.rightPaneSource == .secondRemote {
                        activeWorkspace.layout.refreshSecondRemote(workspace: activeWorkspace)
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])

                Divider()

                Button(L10n.tr("导入服务器书签向导…", "Import Servers…")) {
                    activeWorkspace.v3UIStore.showImportServersSheet = true
                }
                Button(L10n.tr("从 ~/.ssh/config 导入主机", "Import Hosts from ~/.ssh/config")) {
                    _ = activeWorkspace.importSSHConfigHosts()
                }
                Button(L10n.tr("SSH 密钥管理器…", "SSH Key Manager…")) {
                    activeWorkspace.showSSHKeyManager = true
                }
                Button(L10n.tr("零知识加密书签同步 (.aethersync)…", "Encrypted Bookmark Sync (.aethersync)…")) {
                    activeWorkspace.showEncryptedSyncSheet = true
                }
            }

            CommandGroup(after: .pasteboard) {
                Button(L10n.tr("复制路径", "Copy Path")) {
                    activeWorkspace.copySelectedPaths()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!activeWorkspace.canCopySelectedPathsOrURLs)

                Button(L10n.tr("复制 URL", "Copy URL")) {
                    activeWorkspace.copySelectedURLs()
                }
                .keyboardShortcut("c", modifiers: [.command, .control])
                .disabled(!activeWorkspace.canCopySelectedPathsOrURLs)
            }

            CommandGroup(after: .sidebar) {
                Button {
                    activeWorkspace.setFocusedPaneDisplayMode(.list)
                } label: {
                    Label(
                        BrowserDisplayMode.list.localizedTitle,
                        systemImage: activeWorkspace.focusedPaneDisplayMode == .list ? "checkmark" : BrowserDisplayMode.list.systemImage
                    )
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button {
                    activeWorkspace.setFocusedPaneDisplayMode(.columns)
                } label: {
                    Label(
                        BrowserDisplayMode.columns.localizedTitle,
                        systemImage: activeWorkspace.focusedPaneDisplayMode == .columns ? "checkmark" : BrowserDisplayMode.columns.systemImage
                    )
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button {
                    activeWorkspace.setFocusedPaneDisplayMode(.icons)
                } label: {
                    Label(
                        BrowserDisplayMode.icons.localizedTitle,
                        systemImage: activeWorkspace.focusedPaneDisplayMode == .icons ? "checkmark" : BrowserDisplayMode.icons.systemImage
                    )
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button {
                    activeWorkspace.setFocusedPaneDisplayMode(.gallery)
                } label: {
                    Label(
                        BrowserDisplayMode.gallery.localizedTitle,
                        systemImage: activeWorkspace.focusedPaneDisplayMode == .gallery ? "checkmark" : BrowserDisplayMode.gallery.systemImage
                    )
                }
                .keyboardShortcut("4", modifiers: [.command])

                Divider()

                Button {
                    activeWorkspace.layout.focusMode = .localOnly
                } label: {
                    Label(
                        WorkspaceFocusMode.localOnly.localizedTitle,
                        systemImage: activeWorkspace.layout.focusMode == .localOnly ? "checkmark" : "sidebar.left"
                    )
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button {
                    activeWorkspace.layout.focusMode = .dualPane
                } label: {
                    Label(
                        WorkspaceFocusMode.dualPane.localizedTitle,
                        systemImage: activeWorkspace.layout.focusMode == .dualPane ? "checkmark" : "rectangle.split.2x1"
                    )
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Button {
                    activeWorkspace.layout.focusMode = .remoteOnly
                } label: {
                    Label(
                        WorkspaceFocusMode.remoteOnly.localizedTitle,
                        systemImage: activeWorkspace.layout.focusMode == .remoteOnly ? "checkmark" : "sidebar.right"
                    )
                }
                .keyboardShortcut("3", modifiers: [.command, .option])

                Divider()

                Toggle(
                    L10n.tr("显示常用位置栏", "Show Places Bar"),
                    isOn: Binding(
                        get: { activeWorkspace.appearance.showPlacesBar },
                        set: { activeWorkspace.appearance.showPlacesBar = $0 }
                    )
                )

                Toggle(
                    L10n.tr("显示状态栏", "Show Status Bar"),
                    isOn: Binding(
                        get: { activeWorkspace.appearance.showStatusBar },
                        set: { activeWorkspace.appearance.showStatusBar = $0 }
                    )
                )
                .keyboardShortcut("/", modifiers: [.command])

                Toggle(
                    L10n.tr("显示活动栏", "Show Activity Bar"),
                    isOn: Binding(
                        get: { activeWorkspace.appearance.showActivityBar },
                        set: { activeWorkspace.appearance.showActivityBar = $0 }
                    )
                )

                Divider()

                Toggle(L10n.tr("显示隐藏文件", "Show Hidden Files"), isOn: Binding(
                    get: { activeWorkspace.showHidden },
                    set: { activeWorkspace.showHidden = $0 }
                ))
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Toggle(L10n.tr("检查器面板", "Inspector"), isOn: Binding(
                    get: { activeWorkspace.showInspector },
                    set: { activeWorkspace.showInspector = $0 }
                ))
                    .keyboardShortcut("i", modifiers: [.command])
                Toggle(
                    L10n.tr("传输日志", "Transcript"),
                    isOn: Binding(
                        get: { activeWorkspace.rulesAndTranscriptStore.isTranscriptVisible },
                        set: { activeWorkspace.rulesAndTranscriptStore.setTranscriptVisible($0) }
                    )
                )
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button(L10n.tr("显示选项…", "View Options…")) {
                    activeWorkspace.requestViewOptions()
                }
                .keyboardShortcut("j", modifiers: [.command])

                Divider()

                Button(L10n.tr("上一个标签页", "Previous Tab")) {
                    activeWorkspace.selectPreviousTab()
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(activeWorkspace.tabManager.tabs.count <= 1)

                Button(L10n.tr("下一个标签页", "Next Tab")) {
                    activeWorkspace.selectNextTab()
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(activeWorkspace.tabManager.tabs.count <= 1)
            }

            CommandMenu(L10n.tr("转到", "Go")) {
                Button(L10n.tr("后退", "Back")) {
                    activeWorkspace.goBackPane(role: activeWorkspace.focusedPaneRole, layout: activeWorkspace.layout)
                }
                .keyboardShortcut("[", modifiers: [.command])
                Button(L10n.tr("前进", "Forward")) {
                    activeWorkspace.goForwardPane(role: activeWorkspace.focusedPaneRole, layout: activeWorkspace.layout)
                }
                .keyboardShortcut("]", modifiers: [.command])
                Button(L10n.tr("上一级文件夹", "Enclosing Folder")) {
                    activeWorkspace.parentPane(role: activeWorkspace.focusedPaneRole, layout: activeWorkspace.layout)
                }
                .keyboardShortcut(.upArrow, modifiers: [.command])
                Button(L10n.tr("前往文件夹…", "Go to Folder…")) {
                    activeWorkspace.requestGoToFolder()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Divider()

                Button(L10n.tr("在终端中打开", "Open in Terminal")) {
                    activeWorkspace.openTerminal(remote: activeWorkspace.focusedPaneRole.isRemote)
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button(L10n.tr(
                    activeWorkspace.isSyncBrowsingEnabled ? "关闭同步浏览" : "开启同步浏览",
                    activeWorkspace.isSyncBrowsingEnabled ? "Disable Synchronized Browsing" : "Enable Synchronized Browsing"
                )) {
                    activeWorkspace.toggleSyncBrowsing()
                }
                .disabled(activeWorkspace.connectedProfile == nil)
            }

            CommandMenu(L10n.tr("传输", "Transfer")) {
                Button(L10n.tr("上传所选项目", "Upload Selection")) {
                    activeWorkspace.uploadSelection()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(activeWorkspace.connectedProfile == nil || activeWorkspace.localSelection.isEmpty)

                Button(L10n.tr("下载所选项目", "Download Selection")) {
                    activeWorkspace.downloadSelection()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(activeWorkspace.connectedProfile == nil || activeWorkspace.remoteSelection.isEmpty)

                Button(L10n.tr("忽略规则传输所选项目", "Transfer Selected Without Rules")) {
                    activeWorkspace.transferSelectionWithoutRules()
                }
                .disabled(!activeWorkspace.canTransferSelectionWithoutRules)

                Button(L10n.tr("文件夹同步…", "Folder Sync…")) {
                    activeWorkspace.startSyncAnalysis()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(activeWorkspace.connectedProfile == nil)

                Divider()

                Menu(L10n.tr("传输模式", "Transfer Mode")) {
                    ForEach(TransferMode.allCases) { mode in
                        Button {
                            activeWorkspace.setActiveTransferMode(mode)
                        } label: {
                            HStack {
                                Text(mode.localizedTitle)
                                if activeWorkspace.v3UIStore.activeTransferMode == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Button(activeWorkspace.isQueuePaused
                       ? L10n.tr("恢复传输队列", "Resume Queue")
                       : L10n.tr("暂停传输队列", "Pause Queue")) {
                    activeWorkspace.toggleQueuePause()
                }

                Button(L10n.tr("清除已完成任务", "Clear Completed")) {
                    activeWorkspace.clearCompletedTransfers()
                }

                Button(L10n.tr("取消所有传输", "Cancel All Transfers")) {
                    activeWorkspace.cancelAllTransfers()
                }
                .disabled(activeWorkspace.activeTransferCount == 0)
            }

            CommandMenu(L10n.tr("服务器", "Server")) {
                Button(L10n.tr("快速连接 / 服务器…", "Quick Connect / Servers…")) {
                    activeWorkspace.requestQuickConnect()
                }
                .keyboardShortcut("k", modifiers: [.command])

                Button(L10n.tr("断开当前连接", "Disconnect")) {
                    activeWorkspace.disconnect()
                }
                .disabled(activeWorkspace.connectedProfile == nil)

                Divider()

                Button(L10n.tr("发送原始服务器命令…", "Send Raw Server Command…")) {
                    activeWorkspace.v3UIStore.showRawCommandSheet = true
                }
                .disabled(activeWorkspace.connectedProfile == nil)

                Button(L10n.tr("证书详细信息…", "Certificate Details…")) {
                    activeWorkspace.showCertificateSheet = true
                }
                .disabled(activeWorkspace.connectedProfile == nil)

                Button(L10n.tr("列举 S3 存储桶…", "Browse S3 Buckets…")) {
                    if let profile = activeWorkspace.connectedProfile, profile.protocolKind == .s3 {
                        activeWorkspace.browseS3Buckets(for: profile, credentials: activeWorkspace.loadCredentials(for: profile))
                    }
                }
                .disabled(activeWorkspace.connectedProfile?.protocolKind != .s3)

                Button(L10n.tr("导入服务器书签…", "Import Servers…")) {
                    activeWorkspace.v3UIStore.showImportServersSheet = true
                }

                if !activeWorkspace.profiles.isEmpty {
                    Divider()
                    Menu(L10n.tr("连接已保存书签", "Connect to Bookmark")) {
                        ForEach(activeWorkspace.profiles) { profile in
                            Button(profile.name.isEmpty ? profile.host : profile.name) {
                                activeWorkspace.connectSaved(profile)
                            }
                        }
                    }
                }
            }
            CommandGroup(after: .windowList) {
                Button(L10n.tr("显示传输窗口", "Show Transfers Window")) {
                    openWindow(id: "transfers-window")
                }
                Button(L10n.tr("显示传输日志窗口", "Show Transcript Window")) {
                    openWindow(id: "transcript-window")
                }
            }
        }

        WindowGroup(id: "workspace-window", for: WindowLaunchRequest.self) { $request in
            SecondaryWorkspaceWindowView(request: request)
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unifiedCompact)

        Window(L10n.tr("传输", "Transfers"), id: "transfers-window") {
            TransfersWindowView(workspace: activeWorkspace)
        }
        .defaultSize(width: 620, height: 420)

        Window(L10n.tr("传输日志", "Transcript"), id: "transcript-window") {
            TranscriptWindowView(workspace: activeWorkspace)
        }
        .defaultSize(width: 720, height: 460)

        Settings {
            SettingsView(workspace: activeWorkspace)
        }

        MenuBarExtra("AetherTransfer", systemImage: "arrow.up.arrow.down.circle.fill") {
            MenuBarDropletView(workspace: activeWorkspace)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct SecondaryWorkspaceWindowView: View {
    let request: WindowLaunchRequest?
    @StateObject private var workspace = Workspace()
    @State private var didApplyLaunchRequest = false

    var body: some View {
        MainView(workspace: workspace)
            .frame(minWidth: 1040, minHeight: 680)
            .onAppear {
                guard !didApplyLaunchRequest else { return }
                didApplyLaunchRequest = true
                workspace.applyWindowLaunchRequest(request)
            }
    }
}
