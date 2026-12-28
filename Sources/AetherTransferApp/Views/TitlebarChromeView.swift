import AppKit
import SwiftUI
import AetherTransferCore

// MARK: - Window Titlebar Configurator (Transmit 5 Unified Compact 38pt Chrome)

struct WindowTitlebarConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarConfiguratorNSView {
        TitlebarConfiguratorNSView()
    }

    func updateNSView(_ nsView: TitlebarConfiguratorNSView, context: Context) {
        nsView.applyConfiguration()
    }
}

@MainActor
final class TitlebarConfiguratorNSView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyConfiguration()
    }

    func applyConfiguration() {
        guard let window else { return }
        if window.titleVisibility != .hidden {
            window.titleVisibility = .hidden
        }
        if window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = false
        }
        if window.toolbarStyle != .unifiedCompact {
            window.toolbarStyle = .unifiedCompact
        }
        if let toolbar = window.toolbar, toolbar.allowsUserCustomization {
            toolbar.allowsUserCustomization = false
        }
    }
}

// MARK: - Integrated Titlebar Tab Strip (.navigation placement)

struct TitlebarTabStripView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var workspace: Workspace
    @State private var hoveredTabId: UUID?

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(workspace.tabManager.tabs) { tab in
                        tabPill(for: tab)
                    }
                }
            }
            .frame(maxWidth: 640)

            Button {
                workspace.addNewTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("新建标签页 (⌘T)", "New Tab (⌘T)"))
            .accessibilityLabel(L10n.tr("新建标签页", "New Tab"))
        }
    }

    private func tabDisplayTitle(for tab: TabSession) -> String {
        let serverTitle: String? = {
            guard tab.connectedProfileId != nil else { return nil }
            if let name = tab.connectedProfileName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return name
            }
            return tab.title
        }()

        let folderTitle: String = {
            let path = tab.connectedProfileId != nil ? tab.remotePath : tab.localPath
            let normalized = RemotePath.normalize(path)
            if normalized == "/" { return "/" }
            let last = (normalized as NSString).lastPathComponent
            return last.isEmpty ? normalized : last
        }()

        switch workspace.tabTitleStyle {
        case .server:
            return serverTitle ?? L10n.tr("服务器", "Servers")
        case .folder:
            return folderTitle
        case .serverAndFolder:
            if let serverTitle {
                return "\(serverTitle) — \(folderTitle)"
            }
            return folderTitle
        }
    }

    private func tabSymbolName(for tab: TabSession) -> String {
        if let pid = tab.connectedProfileId,
           let profile = workspace.profiles.first(where: { $0.id == pid }),
           !profile.iconName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return profile.iconName
        }
        return tab.connectedProfileId != nil ? "globe" : "server.rack"
    }

    @ViewBuilder
    private func tabPill(for tab: TabSession) -> some View {
        let isActive = tab.id == workspace.tabManager.activeTabId
        let canClose = workspace.tabManager.tabs.count > 1
        let isHovered = hoveredTabId == tab.id

        HStack(spacing: 5) {
            Image(systemName: tabSymbolName(for: tab))
                .font(.system(size: 10.5, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? Color.primary : Color.secondary)

            Text(tabDisplayTitle(for: tab))
                .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if canClose && isHovered {
                Button {
                    workspace.closeTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("关闭标签页 (⌘W)", "Close Tab (⌘W)"))
                .accessibilityLabel(L10n.tr("关闭标签页", "Close Tab"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .frame(maxWidth: 185)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? Color.primary.opacity(0.13) : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isActive ? Color.primary.opacity(0.14) : Color.clear, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredTabId = tab.id
            } else if hoveredTabId == tab.id {
                hoveredTabId = nil
            }
        }
        .onTapGesture {
            workspace.selectTab(tab.id)
        }
        .contextMenu {
            Button(L10n.tr("新建标签页 (⌘T)", "New Tab (⌘T)")) {
                workspace.addNewTab()
            }
            Button(L10n.tr("复制标签页", "Duplicate Tab")) {
                workspace.duplicateTab(tab.id)
            }
            Button(L10n.tr("将标签页移至新窗口", "Move Tab to New Window")) {
                workspace.moveTabToNewWindow(tab.id) { request in
                    openWindow(id: "workspace-window", value: request)
                }
            }
            .disabled(!canClose)
            Divider()
            Button(L10n.tr("关闭标签页 (⌘W)", "Close Tab (⌘W)")) {
                workspace.closeTab(tab.id)
            }
            .disabled(!canClose)
            Button(L10n.tr("关闭其他标签页", "Close Other Tabs")) {
                workspace.closeOtherTabs(keeping: tab.id)
            }
            .disabled(!canClose)
        }
    }
}

// MARK: - Titlebar Trailing Controls (Strictly 4 Monochrome Controls: ⇅ ⚙️ ⓘ 🔍)

struct TitlebarTrailingControls: ToolbarContent {
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    @ObservedObject var v3Store: TransmitV3UIStore
    @Binding var searchQuery: String
    let focusedPaneRole: BrowserPaneRole
    let canUploadSelection: Bool
    let canDownloadSelection: Bool
    let onUploadSelection: () -> Void
    let onDownloadSelection: () -> Void
    let onRefreshAll: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            TitlebarTransferButton(workspace: workspace)

            TitlebarActionMenuButton(
                workspace: workspace,
                layout: layout,
                v3Store: v3Store,
                focusedPaneRole: focusedPaneRole,
                canUploadSelection: canUploadSelection,
                canDownloadSelection: canDownloadSelection,
                onUploadSelection: onUploadSelection,
                onDownloadSelection: onDownloadSelection,
                onRefreshAll: onRefreshAll
            )

            Button {
                workspace.showInspector.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(workspace.showInspector ? Color.accentColor : Color.primary)
            }
            .help(L10n.tr("显示/隐藏检查器 (⌘I)", "Toggle Inspector (⌘I)"))
            .accessibilityLabel(L10n.tr("检查器", "Inspector"))

            TitlebarCollapsibleSearchField(query: $searchQuery)
        }
    }
}

private struct TitlebarActionMenuButton: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    @ObservedObject var v3Store: TransmitV3UIStore
    let focusedPaneRole: BrowserPaneRole
    let canUploadSelection: Bool
    let canDownloadSelection: Bool
    let onUploadSelection: () -> Void
    let onDownloadSelection: () -> Void
    let onRefreshAll: () -> Void

    var body: some View {
        Menu {
            Button {
                onUploadSelection()
            } label: {
                Label(L10n.tr("上传所选项目 (⇧⌘U)", "Upload Selection (⇧⌘U)"), systemImage: "arrow.up.circle")
            }
            .disabled(!canUploadSelection)

            Button {
                onDownloadSelection()
            } label: {
                Label(L10n.tr("下载所选项目 (⇧⌘D)", "Download Selection (⇧⌘D)"), systemImage: "arrow.down.circle")
            }
            .disabled(!canDownloadSelection)

            Divider()

            Button {
                workspace.startSyncAnalysis()
            } label: {
                Label(L10n.tr("文件夹同步… (⇧⌘S)", "Folder Sync… (⇧⌘S)"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(workspace.connectedProfile == nil || workspace.isAnalyzingSync)

            Button {
                workspace.toggleSyncBrowsing()
            } label: {
                HStack {
                    Label(L10n.tr("同步浏览", "Synchronized Browsing"), systemImage: "link")
                    if workspace.isSyncBrowsingEnabled {
                        Image(systemName: "checkmark")
                    }
                }
            }
            .disabled(workspace.connectedProfile == nil)

            Divider()

            Button {
                workspace.openRecursiveSearch()
            } label: {
                Label(L10n.tr("递归查找… (⇧⌘F)", "Recursive Find… (⇧⌘F)"), systemImage: "doc.text.magnifyingglass")
            }

            Divider()

            Button {
                onRefreshAll()
            } label: {
                Label(L10n.tr("刷新 (⌘R)", "Refresh (⌘R)"), systemImage: "arrow.clockwise")
            }

            Button {
                workspace.createFolder(in: focusedPaneRole, layout: layout)
            } label: {
                Label(L10n.tr("新建文件夹… (⇧⌘N)", "New Folder… (⇧⌘N)"), systemImage: "folder.badge.plus")
            }

            Button {
                workspace.createNewFile(in: focusedPaneRole, layout: layout)
            } label: {
                Label(L10n.tr("新建空文件… (⌥⌘N)", "New Empty File… (⌥⌘N)"), systemImage: "doc.badge.plus")
            }

            Button {
                workspace.requestMoveSelection()
            } label: {
                Label(L10n.tr("移动所选项目…", "Move Selection…"), systemImage: "folder.badge.gearshape")
            }

            Divider()

            Button {
                v3Store.showRawCommandSheet = true
            } label: {
                Label(L10n.tr("发送原始命令…", "Send Raw Command…"), systemImage: "apple.terminal")
            }
            .disabled(workspace.connectedProfile == nil)

            Button {
                workspace.showCertificateSheet = true
            } label: {
                Label(L10n.tr("证书详细信息…", "Certificate Details…"), systemImage: "lock.shield")
            }
            .disabled(workspace.connectedProfile == nil)

            Button {
                if let profile = workspace.connectedProfile, profile.protocolKind == .s3 {
                    workspace.browseS3Buckets(for: profile, credentials: workspace.loadCredentials(for: profile))
                }
            } label: {
                Label(L10n.tr("浏览 S3 存储桶…", "Browse S3 Buckets…"), systemImage: "externaldrive.badge.icloud")
            }
            .disabled(workspace.connectedProfile?.protocolKind != .s3)

            Button {
                workspace.openUpdateWindowAndCheck()
            } label: {
                Label(
                    workspace.hasAvailableUpdate
                        ? L10n.tr("发现新版本 — 检查更新… (⌘U)", "Update Available — Check for Updates… (⌘U)")
                        : L10n.tr("检查更新… (⌘U)", "Check for Updates… (⌘U)"),
                    systemImage: "arrow.down.app"
                )
            }

            Divider()

            Button(role: .destructive) {
                workspace.disconnect()
            } label: {
                Label(L10n.tr("断开连接", "Disconnect"), systemImage: "eject")
            }
            .disabled(workspace.connectedProfile == nil)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.primary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.tr("操作与同步", "Actions & Sync"))
        .accessibilityLabel(L10n.tr("操作菜单", "Actions Menu"))
    }
}

private struct TitlebarCollapsibleSearchField: View {
    @Binding var query: String
    @State private var isExpanded = false
    @FocusState private var isFocused: Bool

    var body: some View {
        if isExpanded || !query.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField(L10n.tr("搜索", "Search"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isFocused)
                    .onExitCommand {
                        collapseAndClear()
                    }
                    .onSubmit {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            collapseAndClear()
                        }
                    }

                Button {
                    collapseAndClear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("清除并收起搜索", "Clear & Collapse Search"))
                .accessibilityLabel(L10n.tr("清除搜索", "Clear Search"))
            }
            .padding(.horizontal, 8)
            .frame(width: 165, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .onAppear {
                DispatchQueue.main.async {
                    isFocused = true
                }
            }
        } else {
            Button {
                isExpanded = true
                DispatchQueue.main.async {
                    isFocused = true
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.primary)
            }
            .help(L10n.tr("搜索", "Search"))
            .accessibilityLabel(L10n.tr("搜索", "Search"))
        }
    }

    private func collapseAndClear() {
        query = ""
        isFocused = false
        isExpanded = false
    }
}
