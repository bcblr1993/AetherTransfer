import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AetherTransferCore

struct ProtocolBadge: View {
    let protocolKind: TransferProtocol

    var badgeColor: Color {
        switch protocolKind {
        case .sftp: return .blue
        case .ftps, .ftpsExplicit: return .green
        case .ftp: return .orange
        case .webdav, .webdavs: return .purple
        case .s3: return .pink
        case .b2: return .red
        case .azureBlob: return .cyan
        case .openstackSwift: return .indigo
        }
    }

    var body: some View {
        Text(protocolKind.title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(badgeColor.opacity(0.15))
            .foregroundStyle(badgeColor)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - Lightweight Display Models for Shared Servers & Connection History

struct LaunchpadSharedServerItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let protocolKind: TransferProtocol
    let host: String
    let port: Int

    init(
        id: String,
        name: String,
        subtitle: String = "",
        protocolKind: TransferProtocol = .sftp,
        host: String,
        port: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.protocolKind = protocolKind
        self.host = host
        self.port = port ?? protocolKind.defaultPort
    }
}

struct LaunchpadHistoryItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let profileId: UUID?
    let name: String
    let host: String
    let dateLabel: String
    let colorTag: String
    let protocolKind: TransferProtocol
    let profileSnapshot: ServerProfile?

    init(
        id: UUID = UUID(),
        profileId: UUID? = nil,
        name: String,
        host: String,
        dateLabel: String,
        colorTag: String = "",
        protocolKind: TransferProtocol = .sftp,
        profileSnapshot: ServerProfile? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.name = name
        self.host = host
        self.dateLabel = dateLabel
        self.colorTag = colorTag
        self.protocolKind = protocolKind
        self.profileSnapshot = profileSnapshot
    }
}

// MARK: - Disconnected State View (Compatible Entry Point for BrowserPaneViews)

struct DisconnectedStateView: View {
    @Binding var showConnect: Bool
    var workspace: Workspace?
    var externalSearchQuery: String
    var extraSharedServers: [LaunchpadSharedServerItem]
    var extraHistory: [LaunchpadHistoryItem]
    var onSwitchPaneSource: (() -> Void)?
    var onConnectSharedServer: ((LaunchpadSharedServerItem) -> Void)?
    var onDropWithoutConnection: () -> Void

    init(
        showConnect: Binding<Bool>,
        workspace: Workspace? = nil,
        externalSearchQuery: String = "",
        extraSharedServers: [LaunchpadSharedServerItem] = [],
        extraHistory: [LaunchpadHistoryItem] = [],
        onSwitchPaneSource: (() -> Void)? = nil,
        onConnectSharedServer: ((LaunchpadSharedServerItem) -> Void)? = nil,
        onDropWithoutConnection: @escaping () -> Void = {}
    ) {
        self._showConnect = showConnect
        self.workspace = workspace
        self.externalSearchQuery = externalSearchQuery
        self.extraSharedServers = extraSharedServers
        self.extraHistory = extraHistory
        self.onSwitchPaneSource = onSwitchPaneSource
        self.onConnectSharedServer = onConnectSharedServer
        self.onDropWithoutConnection = onDropWithoutConnection
    }

    var body: some View {
        ServersLaunchpadView(
            workspace: workspace,
            showConnect: $showConnect,
            externalSearchQuery: externalSearchQuery,
            extraSharedServers: extraSharedServers,
            extraHistory: extraHistory,
            onSwitchPaneSource: onSwitchPaneSource,
            onConnectSharedServer: onConnectSharedServer,
            onDropWithoutConnection: onDropWithoutConnection
        )
    }
}

// MARK: - Transmit 5 Server Rack Icon

struct ServerRackIcon: View {
    let colorTag: String
    var size: CGFloat = 16
    var isSelected: Bool = false

    private var tagColor: Color? {
        ServerColorTag(tagString: colorTag).color
    }

    var body: some View {
        let cornerRadius = max(2.5, size * 0.18)
        let rackWidth = size * 0.88
        let rackHeight = size
        let bayCount = size >= 30 ? 3 : 2
        let baySpacing = max(1, size * 0.09)
        let bayHeight = max(2, (rackHeight - size * 0.28 - CGFloat(bayCount - 1) * baySpacing) / CGFloat(bayCount))

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(chassisFill)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(chassisBorder, lineWidth: size >= 30 ? 1 : 0.75)
                )

            VStack(spacing: baySpacing) {
                ForEach(0..<bayCount, id: \.self) { index in
                    HStack(spacing: max(1, size * 0.08)) {
                        Circle()
                            .fill(ledColor(for: index))
                            .frame(width: max(1.5, size * 0.11), height: max(1.5, size * 0.11))

                        Capsule()
                            .fill(slotFill)
                            .frame(height: max(1, bayHeight * 0.42))
                    }
                    .padding(.horizontal, max(2, size * 0.14))
                    .frame(height: bayHeight)
                    .background(
                        RoundedRectangle(cornerRadius: max(1, size * 0.06), style: .continuous)
                            .fill(bayBackground)
                    )
                }
            }
            .padding(.horizontal, max(1.5, size * 0.1))
            .padding(.vertical, max(1.5, size * 0.12))
        }
        .frame(width: rackWidth, height: rackHeight)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var chassisFill: LinearGradient {
        if let tagColor {
            return LinearGradient(
                colors: [tagColor.opacity(0.92), tagColor],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if isSelected {
            return LinearGradient(
                colors: [Color.white.opacity(0.95), Color.white.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color(nsColor: .systemGray).opacity(0.45), Color(nsColor: .systemGray).opacity(0.72)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var chassisBorder: Color {
        if tagColor != nil {
            return Color.white.opacity(isSelected ? 0.65 : 0.25)
        }
        return isSelected ? Color.white.opacity(0.55) : Color.primary.opacity(0.22)
    }

    private var bayBackground: Color {
        if tagColor != nil {
            return Color.black.opacity(0.22)
        }
        return isSelected ? Color.black.opacity(0.16) : Color.black.opacity(0.18)
    }

    private var slotFill: Color {
        if tagColor != nil {
            return Color.white.opacity(0.55)
        }
        return isSelected ? Color.white.opacity(0.7) : Color.white.opacity(0.45)
    }

    private func ledColor(for index: Int) -> Color {
        if let tagColor {
            return index == 0 ? Color.white.opacity(0.92) : tagColor.opacity(0.45)
        }
        return index == 0 ? Color.white.opacity(0.85) : Color.white.opacity(0.4)
    }
}

// MARK: - Transmit 5 Servers Launchpad & Quick Connect

private enum LaunchpadSegment: String, CaseIterable, Identifiable {
    case favorites
    case quickConnect

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .favorites: return L10n.tr("服务器", "Servers")
        case .quickConnect: return L10n.tr("快速连接", "Quick Connect")
        }
    }

    var systemImage: String {
        switch self {
        case .favorites: return "globe"
        case .quickConnect: return "bolt.fill"
        }
    }
}

private enum LaunchpadViewMode: String {
    case list
    case grid
}

private enum LaunchpadSelection: Hashable {
    case bookmark(UUID)
    case shared(String)
    case history(UUID)
}

private enum ServerSortOrder: String, CaseIterable, Identifiable {
    case name
    case address
    case protocolKind
    case colorTag

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .name: return L10n.tr("按名称", "Name")
        case .address: return L10n.tr("按地址", "Address")
        case .protocolKind: return L10n.tr("按协议", "Protocol")
        case .colorTag: return L10n.tr("按标签颜色", "Color Tag")
        }
    }
}

private struct LaunchpadServerGlyph: View {
    let iconName: String
    let colorTag: String
    var size: CGFloat = 16
    var isSelected: Bool = false

    private var tagColor: Color? {
        ServerColorTag(tagString: colorTag).color
    }

    var body: some View {
        let trimmed = iconName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            ServerRackIcon(colorTag: colorTag, size: size, isSelected: isSelected)
        } else {
            Image(systemName: trimmed)
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : (tagColor ?? Color.accentColor))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

struct ServersLaunchpadView: View {
    @Environment(\.openWindow) private var openWindow
    var workspace: Workspace?
    @Binding var showConnect: Bool
    var externalSearchQuery: String
    var extraSharedServers: [LaunchpadSharedServerItem]
    var extraHistory: [LaunchpadHistoryItem]
    var onSwitchPaneSource: (() -> Void)?
    var onConnectSharedServer: ((LaunchpadSharedServerItem) -> Void)?
    var onDropWithoutConnection: () -> Void

    @State private var activeTab: LaunchpadSegment = .favorites
    @State private var viewMode: LaunchpadViewMode = .list
    @State private var sortOrder: ServerSortOrder = .name
    @State private var searchText = ""
    @State private var showInlineSearch = false
    @State private var fallbackProfiles: [ServerProfile] = []

    @State private var selectedBookmarkID: UUID?
    @State private var activeSelection: LaunchpadSelection?
    @State private var collapsedGroups: Set<String> = []
    @State private var isSharedExpanded = false
    @State private var isHistoryExpanded = false

    @State private var showNewGroupPopover = false
    @State private var newGroupName = ""
    @State private var moveSelectedIntoNewGroup = false
    @State private var fallbackCustomFolders: [String] = ServerFolderManager.loadFolders()
    @State private var renamingFolderTarget: String?
    @State private var renameFolderInput = ""
    @State private var deletingFolderTarget: String?
    @State private var showExportOptionsDialog = false
    @State private var deletingProfile: ServerProfile?
    @State private var copyPasswordProfile: ServerProfile?
    @State private var copyFeedbackMessage: String?
    @State private var copyFeedbackToken = 0

    @FocusState private var isOutlineFocused: Bool
    @FocusState private var isSearchFieldFocused: Bool

    // Quick Connect state
    @State private var qcProfile: ServerProfile
    @State private var qcPassword = ""
    @State private var qcPassphrase = ""
    @State private var qcSessionToken = ""
    @State private var qcSaveToBookmarks = false
    @State private var qcRememberCredentials = true
    @State private var qcError: String?

    init(
        workspace: Workspace? = nil,
        showConnect: Binding<Bool>,
        externalSearchQuery: String = "",
        extraSharedServers: [LaunchpadSharedServerItem] = [],
        extraHistory: [LaunchpadHistoryItem] = [],
        onSwitchPaneSource: (() -> Void)? = nil,
        onConnectSharedServer: ((LaunchpadSharedServerItem) -> Void)? = nil,
        onDropWithoutConnection: @escaping () -> Void = {}
    ) {
        self.workspace = workspace
        self._showConnect = showConnect
        self.externalSearchQuery = externalSearchQuery
        self.extraSharedServers = extraSharedServers
        self.extraHistory = extraHistory
        self.onSwitchPaneSource = onSwitchPaneSource
        self.onConnectSharedServer = onConnectSharedServer
        self.onDropWithoutConnection = onDropWithoutConnection
        let savedProtocol = QuickConnectPreferences.loadLastProtocol()
        self._qcProfile = State(initialValue: ServerProfile(protocolKind: savedProtocol))
    }

    private var allProfiles: [ServerProfile] {
        workspace?.profiles ?? fallbackProfiles
    }

    private var customFolders: [String] {
        workspace?.customServerFolders ?? fallbackCustomFolders
    }

    private var allAvailableFolderNames: [String] {
        let profileGroups = allProfiles.compactMap { ServerFolderManager.normalizedFolderName($0.group) }
        return Array(Set(customFolders + profileGroups)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private var effectiveSearchQuery: String {
        let external = externalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !external.isEmpty { return external }
        return showInlineSearch ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private var filteredProfiles: [ServerProfile] {
        let query = effectiveSearchQuery
        let matching = query.isEmpty
            ? allProfiles
            : allProfiles.filter { LaunchpadInspectorHelpers.matchesSearch($0, query: query) }
        return sortProfiles(matching)
    }

    private func sortProfiles(_ list: [ServerProfile]) -> [ServerProfile] {
        list.sorted { lhs, rhs in
            switch sortOrder {
            case .name:
                let c = displayName(for: lhs).localizedStandardCompare(displayName(for: rhs))
                return c != .orderedSame ? (c == .orderedAscending) : (lhs.id.uuidString < rhs.id.uuidString)
            case .address:
                let c = hostSummary(for: lhs).localizedStandardCompare(hostSummary(for: rhs))
                return c != .orderedSame ? (c == .orderedAscending) : (displayName(for: lhs) < displayName(for: rhs))
            case .protocolKind:
                let c = lhs.protocolKind.title.localizedStandardCompare(rhs.protocolKind.title)
                return c != .orderedSame ? (c == .orderedAscending) : (displayName(for: lhs) < displayName(for: rhs))
            case .colorTag:
                let c = lhs.colorTag.localizedStandardCompare(rhs.colorTag)
                return c != .orderedSame ? (c == .orderedDescending) : (displayName(for: lhs) < displayName(for: rhs))
            }
        }
    }

    private var filteredSharedServers: [LaunchpadSharedServerItem] {
        let query = effectiveSearchQuery
        guard !query.isEmpty else { return extraSharedServers }
        return extraSharedServers.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.host.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
                || $0.protocolKind.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredHistoryItems: [LaunchpadHistoryItem] {
        let query = effectiveSearchQuery
        guard !query.isEmpty else { return extraHistory }
        return extraHistory.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.host.localizedCaseInsensitiveContains(query)
                || $0.protocolKind.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var partitionedGroups: (named: [ServerProfileGroup], ungrouped: [ServerProfile]) {
        ServerFolderManager.mergedGroups(
            profiles: filteredProfiles,
            customFolders: customFolders,
            includeEmptyCustomFolders: effectiveSearchQuery.isEmpty
        )
    }

    private var visibleOrderedBookmarks: [ServerProfile] {
        let parts = partitionedGroups
        var ordered: [ServerProfile] = parts.ungrouped
        for group in parts.named {
            let expanded = !effectiveSearchQuery.isEmpty || !collapsedGroups.contains(group.groupName)
            if expanded {
                ordered.append(contentsOf: group.profiles)
            }
        }
        return ordered
    }

    private var selectedProfile: ServerProfile? {
        guard let selectedBookmarkID else { return nil }
        return allProfiles.first(where: { $0.id == selectedBookmarkID })
    }

    var body: some View {
        VStack(spacing: 0) {
            launchpadHeader
            Divider()

            if activeTab == .favorites {
                favoritesBody
            } else {
                quickConnectBody
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay {
            if let workspace, workspace.connecting {
                ZStack {
                    Color(nsColor: .textBackgroundColor).opacity(0.88)
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                        if let active = workspace.connectedProfile {
                            Text(L10n.tr(
                                "正在连接到「\(active.name.isEmpty ? active.host : active.name)」…",
                                "Connecting to \"\(active.name.isEmpty ? active.host : active.name)\"…"
                            ))
                            .font(.system(size: 13, weight: .medium))
                        } else {
                            Text(L10n.tr("正在连接服务器…", "Connecting…"))
                                .font(.system(size: 13, weight: .medium))
                        }
                        Button(L10n.tr("取消连接", "Cancel")) {
                            workspace.cancelConnecting()
                        }
                        .controlSize(.small)
                    }
                    .padding(20)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let copyFeedbackMessage {
                Label(copyFeedbackMessage, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .padding(.bottom, 36)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: copyFeedbackMessage)
        .background {
            Button("") {
                guard activeTab == .favorites else { return }
                showInlineSearch = true
                isSearchFieldFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .hidden()
        }
        .task {
            if workspace == nil {
                fallbackProfiles = (try? ProfileStore().load()) ?? []
            }
        }
        .onChange(of: qcProfile.protocolKind) { oldKind, newKind in
            if qcProfile.port == oldKind.defaultPort {
                qcProfile.port = newKind.defaultPort
            }
            QuickConnectPreferences.saveLastProtocol(newKind)
        }
        .dropDestination(for: DroppedItem.self) { _, _ in
            onDropWithoutConnection()
            return false
        }
        .modifier(LaunchpadBucketSheetModifier(workspace: workspace, origin: .quickConnect))
        .alert(
            L10n.tr("复制包含密码的连接信息？", "Copy Connection Info with Password?"),
            isPresented: Binding(
                get: { copyPasswordProfile != nil },
                set: { if !$0 { copyPasswordProfile = nil } }
            ),
            presenting: copyPasswordProfile
        ) { profile in
            Button(L10n.tr("复制（含密码）", "Copy with Password"), role: .destructive) {
                copyPasswordProfile = nil
                copyConnectionInfo(for: profile, includePassword: true)
            }
            Button(L10n.tr("取消", "Cancel"), role: .cancel) {
                copyPasswordProfile = nil
            }
        } message: { profile in
            let label = displayName(for: profile)
            Text(L10n.tr(
                "「\(label)」的密码或访问密钥将以明文复制到系统剪贴板（已标记为隐私内容）。确定要继续吗？",
                "The password or secret key for \"\(label)\" will be copied to the system clipboard (marked as concealed). Continue?"
            ))
        }
        .alert(
            L10n.tr("删除服务器书签？", "Delete Server Bookmark?"),
            isPresented: Binding(
                get: { deletingProfile != nil },
                set: { if !$0 { deletingProfile = nil } }
            ),
            presenting: deletingProfile
        ) { profile in
            Button(L10n.tr("删除", "Delete"), role: .destructive) {
                deleteBookmark(profile)
                deletingProfile = nil
            }
            Button(L10n.tr("取消", "Cancel"), role: .cancel) {
                deletingProfile = nil
            }
        } message: { profile in
            let label = displayName(for: profile)
            Text(L10n.tr("确定要删除书签「\(label)」吗？保存的钥匙串凭据也会一并移除。",
                         "Are you sure you want to delete bookmark \"\(label)\"? Saved Keychain credentials will also be removed."))
        }
        .alert(
            L10n.tr("重命名文件夹", "Rename Folder"),
            isPresented: Binding(
                get: { renamingFolderTarget != nil },
                set: { if !$0 { renamingFolderTarget = nil } }
            ),
            presenting: renamingFolderTarget
        ) { oldName in
            TextField(L10n.tr("文件夹名称", "Folder Name"), text: $renameFolderInput)
            Button(L10n.tr("重命名", "Rename")) {
                let target = renameFolderInput
                renamingFolderTarget = nil
                commitRenameFolder(from: oldName, to: target)
            }
            .disabled(ServerFolderManager.normalizedFolderName(renameFolderInput) == nil)
            Button(L10n.tr("取消", "Cancel"), role: .cancel) {
                renamingFolderTarget = nil
            }
        } message: { oldName in
            Text(L10n.tr("为文件夹「\(oldName)」输入新的名称。", "Enter a new name for folder \"\(oldName)\"."))
        }
        .alert(
            L10n.tr("删除文件夹？", "Delete Folder?"),
            isPresented: Binding(
                get: { deletingFolderTarget != nil },
                set: { if !$0 { deletingFolderTarget = nil } }
            ),
            presenting: deletingFolderTarget
        ) { folderName in
            Button(L10n.tr("删除文件夹", "Delete Folder"), role: .destructive) {
                deletingFolderTarget = nil
                commitDeleteFolder(folderName)
            }
            Button(L10n.tr("取消", "Cancel"), role: .cancel) {
                deletingFolderTarget = nil
            }
        } message: { folderName in
            Text(L10n.tr(
                "确定要删除文件夹「\(folderName)」吗？其中的服务器书签将移至未分组，不会被删除。",
                "Delete folder \"\(folderName)\"? Bookmarks inside will move to Ungrouped and will not be deleted."
            ))
        }
        .confirmationDialog(
            L10n.tr("导出服务器", "Export Servers"),
            isPresented: $showExportOptionsDialog,
            titleVisibility: .visible
        ) {
            if let workspace {
                Button(L10n.tr("不导出密码 (JSON)", "Without Passwords (JSON)")) {
                    exportBookmarksJSON(workspace: workspace)
                }
                Button(L10n.tr("导出密码 (加密 .aethersync)", "With Passwords (Encrypted .aethersync)")) {
                    workspace.showEncryptedSyncSheet = true
                }
            }
            Button(L10n.tr("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.tr(
                "选择导出的格式：纯 JSON 仅包含非秘密配置；加密保险箱 (.aethersync) 可安全包含密码与密钥口令。",
                "Choose an export format: JSON excludes passwords; encrypted .aethersync securely includes saved passwords."
            ))
        }
    }

    // MARK: - Top 28pt Header Bar

    private var launchpadHeader: some View {
        HStack(spacing: 0) {
            // Leading globe / pane-source switch
            Group {
                if let onSwitchPaneSource {
                    Button {
                        onSwitchPaneSource()
                    } label: {
                        Image(systemName: "globe")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("切换右侧面板来源", "Switch Right Pane Source"))
                    .accessibilityLabel(L10n.tr("切换右侧面板来源", "Switch Right Pane Source"))
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 8)

            Spacer(minLength: 4)

            // Center flat underline tabs
            HStack(spacing: 14) {
                ForEach(LaunchpadSegment.allCases) { tab in
                    headerTabButton(tab)
                }
            }

            Spacer(minLength: 4)

            // Trailing List <-> Icon Grid toggle
            Group {
                if activeTab == .favorites {
                    Button {
                        viewMode = (viewMode == .list) ? .grid : .list
                    } label: {
                        Image(systemName: viewMode == .list ? "square.grid.2x2" : "list.bullet")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(viewMode == .list
                          ? L10n.tr("切换到图标网格视图", "Switch to Icon Grid View")
                          : L10n.tr("切换到列表视图", "Switch to List View"))
                    .accessibilityLabel(viewMode == .list
                                        ? L10n.tr("图标网格视图", "Icon Grid View")
                                        : L10n.tr("列表视图", "List View"))
                } else {
                    Color.clear
                        .frame(width: 24, height: 24)
                }
            }
            .padding(.trailing, 8)
        }
        .frame(height: 28)
        .background(.bar)
    }

    private func headerTabButton(_ tab: LaunchpadSegment) -> some View {
        let isActive = activeTab == tab
        return Button {
            activeTab = tab
        } label: {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                    Text(tab.localizedTitle)
                        .font(.system(size: 12, weight: isActive ? .medium : .regular))
                }
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .padding(.horizontal, 6)
                Spacer(minLength: 0)
                Rectangle()
                    .fill(isActive ? Color.accentColor : Color.clear)
                    .frame(height: 2)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Favorites Tab

    private var favoritesBody: some View {
        VStack(spacing: 0) {
            if showInlineSearch {
                inlineSearchBar
                Divider()
            }

            Group {
                if viewMode == .list {
                    favoritesOutlineList
                } else {
                    favoritesIconGrid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .focused($isOutlineFocused)
            .focusEffectDisabled()
            .onKeyPress(.return) {
                guard !showInlineSearch, !showNewGroupPopover, let selectedProfile else {
                    return .ignored
                }
                connectBookmark(selectedProfile)
                return .handled
            }
            .onKeyPress(.upArrow) {
                guard !showInlineSearch, !showNewGroupPopover else { return .ignored }
                moveBookmarkSelection(delta: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard !showInlineSearch, !showNewGroupPopover else { return .ignored }
                moveBookmarkSelection(delta: 1)
                return .handled
            }

            Divider()
            bottomActionStrip
        }
    }

    private var inlineSearchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(
                L10n.tr("过滤服务器…", "Filter servers…"),
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .focused($isSearchFieldFocused)
            .onExitCommand {
                searchText = ""
                showInlineSearch = false
            }

            Button {
                searchText = ""
                showInlineSearch = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("关闭搜索", "Close Search"))
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - High-Density Outline List (Default)

    private var favoritesOutlineList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                let parts = partitionedGroups
                let isSearching = !effectiveSearchQuery.isEmpty
                let hasBookmarks = !parts.ungrouped.isEmpty || !parts.named.isEmpty

                if hasBookmarks {
                    ForEach(parts.ungrouped) { profile in
                        outlineBookmarkRow(profile, indentLevel: 0)
                        hairlineRowDivider
                    }

                    ForEach(parts.named) { group in
                        let isExpanded = isSearching || !collapsedGroups.contains(group.groupName)
                        outlineGroupRow(groupName: group.groupName, count: group.profiles.count, isExpanded: isExpanded)
                        hairlineRowDivider

                        if isExpanded {
                            ForEach(group.profiles) { profile in
                                outlineBookmarkRow(profile, indentLevel: 1)
                                hairlineRowDivider
                            }
                        }
                    }
                } else if isSearching && filteredSharedServers.isEmpty && filteredHistoryItems.isEmpty {
                    searchEmptyPlaceholder
                    hairlineRowDivider
                } else if allProfiles.isEmpty {
                    emptyBookmarksHintRow
                    hairlineRowDivider
                }

                // Bottom Smart Rows: Shared Servers & History
                sharedServersOutlineSection(isSearching: isSearching)
                hairlineRowDivider
                historyOutlineSection(isSearching: isSearching)
                hairlineRowDivider
            }
        }
    }

    private var hairlineRowDivider: some View {
        Divider()
            .opacity(0.45)
    }

    private func outlineGroupRow(groupName: String, count: Int, isExpanded: Bool) -> some View {
        Button {
            if collapsedGroups.contains(groupName) {
                collapsedGroups.remove(groupName)
            } else {
                collapsedGroups.insert(groupName)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)

                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)

                Text(groupName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text("\(count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            folderContextMenu(for: groupName)
        }
    }

    private func outlineBookmarkRow(_ profile: ServerProfile, indentLevel: Int) -> some View {
        let isSelected = selectedBookmarkID == profile.id && activeSelection == .bookmark(profile.id)
        return LaunchpadOutlineServerRow(
            profile: profile,
            displayName: displayName(for: profile),
            subtitle: hostSummary(for: profile),
            indentLevel: indentLevel,
            isSelected: isSelected,
            onSelect: {
                selectBookmark(profile)
            },
            onConnect: {
                selectBookmark(profile)
                connectBookmark(profile)
            }
        )
        .contextMenu {
            bookmarkContextMenu(for: profile)
        }
    }

    @ViewBuilder
    private func sharedServersOutlineSection(isSearching: Bool) -> some View {
        let expanded = isSharedExpanded || (isSearching && !filteredSharedServers.isEmpty)
        let count = filteredSharedServers.count

        Button {
            isSharedExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)

                Image(systemName: "folder.badge.person.crop")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)

                Text(L10n.tr("共享服务器", "Shared Servers"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(L10n.tr("\(count) 个服务器", "\(count) Servers"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
            if filteredSharedServers.isEmpty {
                HStack {
                    Text(L10n.tr("未发现局域网共享服务器", "No local shared servers discovered"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 38)
                    Spacer()
                }
                .frame(height: 26)
            } else {
                ForEach(filteredSharedServers) { item in
                    hairlineRowDivider
                    sharedServerRow(item)
                }
            }
        }
    }

    private func sharedServerRow(_ item: LaunchpadSharedServerItem) -> some View {
        let isSelected = activeSelection == .shared(item.id)
        return HStack(spacing: 7) {
            ServerRackIcon(colorTag: "", size: 16, isSelected: isSelected)

            Text(item.name)
                .font(.system(size: 12.5))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(item.subtitle.isEmpty ? "\(item.host):\(item.port)" : item.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
        }
        .padding(.leading, 34)
        .padding(.trailing, 12)
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor : Color.clear)
        .contentShape(Rectangle())
        .help("\(item.protocolKind.title) · \(item.host):\(item.port)")
        .onTapGesture(count: 2) {
            activeSelection = .shared(item.id)
            selectedBookmarkID = nil
            connectSharedServer(item)
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                activeSelection = .shared(item.id)
                selectedBookmarkID = nil
                isOutlineFocused = true
            }
        )
    }

    @ViewBuilder
    private func historyOutlineSection(isSearching: Bool) -> some View {
        let expanded = isHistoryExpanded || (isSearching && !filteredHistoryItems.isEmpty)
        let latestLabel = filteredHistoryItems.first?.dateLabel ?? L10n.tr("暂无", "None")

        HStack(spacing: 6) {
            Button {
                isHistoryExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 12)

                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)

                    Text(L10n.tr("历史记录", "History"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !extraHistory.isEmpty, let workspace {
                Button(L10n.tr("清除历史记录", "Clear History")) {
                    workspace.clearConnectionHistory()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Text(latestLabel)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 29)
        .contextMenu {
            if let workspace {
                Button(L10n.tr("清除历史记录", "Clear History"), role: .destructive) {
                    workspace.clearConnectionHistory()
                }
                .disabled(extraHistory.isEmpty)
            }
        }

        if expanded {
            if filteredHistoryItems.isEmpty {
                HStack {
                    Text(L10n.tr("暂无最近连接记录", "No recent connection history"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 38)
                    Spacer()
                }
                .frame(height: 26)
            } else {
                ForEach(filteredHistoryItems) { item in
                    hairlineRowDivider
                    historyItemRow(item)
                }
            }
        }
    }

    private func historyItemRow(_ item: LaunchpadHistoryItem) -> some View {
        let isSelected = activeSelection == .history(item.id)
        return HStack(spacing: 7) {
            ServerRackIcon(colorTag: item.colorTag, size: 16, isSelected: isSelected)

            Text(item.name.isEmpty ? item.host : item.name)
                .font(.system(size: 12.5))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(item.host) · \(item.dateLabel)")
                .font(.system(size: 11.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
        }
        .padding(.leading, 34)
        .padding(.trailing, 12)
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor : Color.clear)
        .contentShape(Rectangle())
        .help("\(item.protocolKind.title) · \(item.host)")
        .onTapGesture(count: 2) {
            activeSelection = .history(item.id)
            selectedBookmarkID = item.profileId
            connectHistoryItem(item)
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                activeSelection = .history(item.id)
                selectedBookmarkID = item.profileId
                isOutlineFocused = true
            }
        )
        .contextMenu {
            Button(L10n.tr("连接", "Connect")) {
                activeSelection = .history(item.id)
                selectedBookmarkID = item.profileId
                connectHistoryItem(item)
            }
            if let workspace {
                Button(L10n.tr("从历史记录移除", "Remove from History")) {
                    workspace.removeConnectionHistoryEntry(id: item.id)
                }
                Divider()
                Button(L10n.tr("清除历史记录", "Clear History"), role: .destructive) {
                    workspace.clearConnectionHistory()
                }
            }
        }
    }

    private var emptyBookmarksHintRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            Text(L10n.tr("暂无服务器书签 — 点击左下角「+」添加，或切换到「快速连接」",
                         "No server bookmarks yet — click '+' below to add one or use Quick Connect"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    private var searchEmptyPlaceholder: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(L10n.tr("没有匹配的服务器", "No matching servers"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if showInlineSearch {
                Button(L10n.tr("清除", "Clear")) {
                    searchText = ""
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    // MARK: - Icon Grid View

    private var favoritesIconGrid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                let parts = partitionedGroups
                let isSearching = !effectiveSearchQuery.isEmpty
                let gridColumns = [GridItem(.adaptive(minimum: 104, maximum: 128), spacing: 12)]

                if !parts.ungrouped.isEmpty {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(parts.ungrouped) { profile in
                            gridBookmarkItem(profile)
                        }
                    }
                }

                ForEach(parts.named) { group in
                    let expanded = isSearching || !collapsedGroups.contains(group.groupName)
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if collapsedGroups.contains(group.groupName) {
                                collapsedGroups.remove(group.groupName)
                            } else {
                                collapsedGroups.insert(group.groupName)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                                Image(systemName: "folder.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                Text(group.groupName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text("\(group.profiles.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            folderContextMenu(for: group.groupName)
                        }

                        if expanded {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(group.profiles) { profile in
                                    gridBookmarkItem(profile)
                                }
                            }
                        }
                    }
                }

                if parts.ungrouped.isEmpty && parts.named.isEmpty {
                    if isSearching {
                        searchEmptyPlaceholder
                    } else {
                        emptyBookmarksHintRow
                    }
                }

                Divider().opacity(0.45)

                VStack(spacing: 0) {
                    sharedServersOutlineSection(isSearching: isSearching)
                    hairlineRowDivider
                    historyOutlineSection(isSearching: isSearching)
                }
            }
            .padding(12)
        }
    }

    private func gridBookmarkItem(_ profile: ServerProfile) -> some View {
        let isSelected = selectedBookmarkID == profile.id && activeSelection == .bookmark(profile.id)
        return LaunchpadGridServerItem(
            profile: profile,
            displayName: displayName(for: profile),
            subtitle: hostSummary(for: profile),
            isSelected: isSelected,
            onSelect: {
                selectBookmark(profile)
            },
            onConnect: {
                selectBookmark(profile)
                connectBookmark(profile)
            }
        )
        .contextMenu {
            bookmarkContextMenu(for: profile)
        }
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func bookmarkContextMenu(for profile: ServerProfile) -> some View {
        Button(L10n.tr("连接", "Connect")) {
            selectBookmark(profile)
            connectBookmark(profile)
        }
        if let workspace {
            Button(L10n.tr("在新标签页中打开", "Open in New Tab")) {
                selectBookmark(profile)
                workspace.connectSavedInNewTab(profile)
            }
        }
        Button(L10n.tr("在新窗口中打开", "Open in New Window")) {
            selectBookmark(profile)
            openWindow(
                id: "workspace-window",
                value: WindowLaunchRequest(
                    favoriteServerID: profile.id,
                    initialRemotePath: profile.initialPath
                )
            )
        }
        Button(L10n.tr("编辑…", "Edit…")) {
            editBookmark(profile)
        }
        Button(L10n.tr("复制服务器", "Duplicate Server")) {
            duplicateBookmark(profile)
        }
        Button(L10n.tr("复制自动化 URL", "Copy Automation URL")) {
            let url = AutomationURLRouter.automationURL(forServer: profile)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            workspace?.flashNotice(L10n.tr("已复制自动化连接 URL", "Copied automation URL"))
        }
        Button(L10n.tr("复制连接信息", "Copy Connection Info")) {
            copyConnectionInfo(for: profile, includePassword: false)
        }
        Button(L10n.tr("复制连接信息（含密码）…", "Copy Connection Info (with Password)…")) {
            copyPasswordProfile = profile
        }

        Menu(L10n.tr("移至文件夹", "Move to Folder")) {
            let currentGroup = ServerFolderManager.normalizedFolderName(profile.group)
            Button {
                moveBookmark(profile, toFolder: "")
            } label: {
                HStack {
                    if currentGroup == nil {
                        Image(systemName: "checkmark")
                    }
                    Text(L10n.tr("未分组", "Ungrouped"))
                }
            }
            if !allAvailableFolderNames.isEmpty {
                Divider()
                ForEach(allAvailableFolderNames, id: \.self) { folderName in
                    Button {
                        moveBookmark(profile, toFolder: folderName)
                    } label: {
                        HStack {
                            if currentGroup == folderName {
                                Image(systemName: "checkmark")
                            }
                            Text(folderName)
                        }
                    }
                }
            }
        }

        Menu(L10n.tr("颜色标签", "Color Tag")) {
            let currentTag = ServerColorTag(tagString: profile.colorTag)
            ForEach(ServerColorTag.allCases) { tag in
                Button {
                    setColorTag(tag, for: profile)
                } label: {
                    HStack {
                        if currentTag == tag {
                            Image(systemName: "checkmark")
                        }
                        Text(tag.localizedTitle)
                    }
                }
            }
        }

        Button(L10n.tr("导出 Droplet…", "Export Droplet…")) {
            exportDroplet(profile)
        }

        Divider()

        Button(L10n.tr("删除…", "Delete…"), role: .destructive) {
            deletingProfile = profile
        }
    }

    // MARK: - Bottom 28pt Action Strip

    private var bottomActionStrip: some View {
        HStack(spacing: 4) {
            Button {
                workspace?.editingProfile = nil
                showConnect = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L10n.tr("添加服务器书签…", "Add Server Bookmark…"))
            .accessibilityLabel(L10n.tr("添加服务器书签", "Add Server Bookmark"))

            Button {
                newGroupName = ""
                moveSelectedIntoNewGroup = (selectedProfile != nil)
                showNewGroupPopover = true
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L10n.tr("新建文件夹…", "New Folder…"))
            .accessibilityLabel(L10n.tr("新建文件夹", "New Folder"))
            .popover(isPresented: $showNewGroupPopover, arrowEdge: .top) {
                newGroupPopoverContent
            }

            Button {
                if let selectedProfile {
                    editBookmark(selectedProfile)
                }
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(selectedProfile == nil)
            .help(L10n.tr("编辑所选服务器…", "Edit Selected Server…"))
            .accessibilityLabel(L10n.tr("编辑所选服务器", "Edit Selected Server"))

            Spacer()

            Menu {
                Menu(L10n.tr("排列方式", "Arrange By")) {
                    ForEach(ServerSortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            HStack {
                                Text(order.localizedTitle)
                                if sortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                if let workspace {
                    Divider()
                    Button(L10n.tr("新建文件夹…", "New Folder…")) {
                        newGroupName = ""
                        moveSelectedIntoNewGroup = false
                        showNewGroupPopover = true
                    }
                    Button(L10n.tr("导入服务器书签…", "Import Server Bookmarks…")) {
                        workspace.v3UIStore.showImportServersSheet = true
                    }
                    Button(L10n.tr("从 ~/.ssh/config 导入主机", "Import ~/.ssh/config Hosts")) {
                        _ = workspace.importSSHConfigHosts()
                    }
                    Button(L10n.tr("导出服务器…", "Export Servers…")) {
                        showExportOptionsDialog = true
                    }
                    Divider()
                    Button(L10n.tr("SSH 密钥管理器…", "SSH Key Manager…")) {
                        workspace.showSSHKeyManager = true
                    }
                } else {
                    Button(L10n.tr("添加服务器书签…", "Add Server Bookmark…")) {
                        showConnect = true
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26)
            .help(L10n.tr("更多书签操作", "More Bookmark Actions"))
            .accessibilityLabel(L10n.tr("更多书签操作", "More Bookmark Actions"))
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .background(.bar)
    }

    private var newGroupPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.tr("新建文件夹", "New Folder"))
                .font(.headline)

            TextField(
                L10n.tr("文件夹名称（例如：生产环境）", "Folder name (e.g. Production)"),
                text: $newGroupName
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 240)
            .onSubmit {
                commitNewGroup()
            }

            if let selectedProfile {
                Toggle(
                    L10n.tr("将「\(displayName(for: selectedProfile))」移入此文件夹",
                            "Move \"\(displayName(for: selectedProfile))\" into this folder"),
                    isOn: $moveSelectedIntoNewGroup
                )
                .toggleStyle(.checkbox)
                .font(.caption)
            }

            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    showNewGroupPopover = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(L10n.tr("创建文件夹", "Create Folder")) {
                    commitNewGroup()
                }
                .buttonStyle(.glassProminent)
                .disabled(ServerFolderManager.normalizedFolderName(newGroupName) == nil)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private func folderContextMenu(for folderName: String) -> some View {
        if let workspace {
            Button(L10n.tr("在此文件夹新建服务器…", "New Server in Folder…")) {
                workspace.editingProfile = ServerProfile(
                    group: folderName,
                    protocolKind: QuickConnectPreferences.loadLastProtocol()
                )
                showConnect = true
            }
        }
        Button(L10n.tr("重命名文件夹…", "Rename Folder…")) {
            renameFolderInput = folderName
            renamingFolderTarget = folderName
        }
        Divider()
        Button(L10n.tr("删除文件夹", "Delete Folder"), role: .destructive) {
            deletingFolderTarget = folderName
        }
    }

    // MARK: - Quick Connect Tab

    private var quickConnectBody: some View {
        VStack(spacing: 0) {
            Form {
                Section(L10n.tr("即时连接 (支持全部 10 种协议)", "Quick Connect (All 10 Protocols)")) {
                    ProtocolConnectionFieldsView(
                        profile: $qcProfile,
                        password: $qcPassword,
                        passphrase: $qcPassphrase,
                        sessionToken: $qcSessionToken,
                        workspace: workspace,
                        bucketPickerOrigin: .quickConnect,
                        onOpenKeyManager: workspace.map { ws in { ws.showSSHKeyManager = true } }
                    )
                }

                Section(L10n.tr("可选保存设置", "Bookmark Options")) {
                    Toggle(L10n.tr("连接时保存到收藏书签", "Save to Bookmarks"), isOn: $qcSaveToBookmarks)
                    if qcSaveToBookmarks {
                        TextField(
                            L10n.tr("书签名称", "Bookmark Name"),
                            text: $qcProfile.name,
                            prompt: Text(L10n.tr("留空则使用主机名", "Defaults to host if empty"))
                        )
                        TextField(
                            L10n.tr("分组", "Group"),
                            text: $qcProfile.group,
                            prompt: Text(L10n.tr("例如：生产环境", "e.g. Production"))
                        )
                        Toggle(
                            L10n.tr("将凭据保存到系统钥匙串 (Keychain)", "Save credentials in macOS Keychain"),
                            isOn: $qcRememberCredentials
                        )
                    }
                }

                if let qcError {
                    Section {
                        Text(qcError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button(L10n.tr("重置表单", "Reset")) {
                    let restoredProtocol = QuickConnectPreferences.loadLastProtocol()
                    qcProfile = ServerProfile(protocolKind: restoredProtocol)
                    qcPassword = ""
                    qcPassphrase = ""
                    qcSessionToken = ""
                    qcError = nil
                }

                Spacer()

                Button(L10n.tr("高级书签弹窗…", "Full Bookmark Editor…")) {
                    workspace?.editingProfile = nil
                    showConnect = true
                }

                Button(L10n.tr("立即连接", "Connect")) {
                    connectQuickForm()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            .background(.bar)
        }
    }

    // MARK: - Helpers & Actions

    private func displayName(for profile: ServerProfile) -> String {
        let trimmedName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedHost = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHost.isEmpty { return trimmedHost }
        return LaunchpadInspectorHelpers.endpointSummary(for: profile)
    }

    private func hostSummary(for profile: ServerProfile) -> String {
        let trimmedHost = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedHost.isEmpty ? LaunchpadInspectorHelpers.endpointSummary(for: profile) : trimmedHost
    }

    private func selectBookmark(_ profile: ServerProfile) {
        selectedBookmarkID = profile.id
        activeSelection = .bookmark(profile.id)
        isOutlineFocused = true
    }

    private func moveBookmarkSelection(delta: Int) {
        let items = visibleOrderedBookmarks
        guard !items.isEmpty else { return }
        if let current = selectedBookmarkID,
           let idx = items.firstIndex(where: { $0.id == current }) {
            let nextIdx = max(0, min(items.count - 1, idx + delta))
            selectBookmark(items[nextIdx])
        } else {
            selectBookmark(items[0])
        }
    }

    private func commitNewGroup() {
        guard let cleanName = ServerFolderManager.normalizedFolderName(newGroupName) else { return }
        showNewGroupPopover = false

        if let workspace {
            _ = workspace.createServerFolder(cleanName)
            if moveSelectedIntoNewGroup,
               let selectedProfile,
               let idx = workspace.profiles.firstIndex(where: { $0.id == selectedProfile.id }) {
                workspace.profiles[idx].group = cleanName
                workspace.persist()
            }
        } else {
            _ = ServerFolderManager.addFolder(cleanName, folders: &fallbackCustomFolders)
            ServerFolderManager.saveFolders(fallbackCustomFolders)
        }
        collapsedGroups.remove(cleanName)
    }

    private func commitRenameFolder(from oldName: String, to newName: String) {
        guard let cleanNew = ServerFolderManager.normalizedFolderName(newName) else { return }
        if let workspace {
            _ = workspace.renameServerFolder(from: oldName, to: cleanNew)
        } else {
            var emptyProfiles = fallbackProfiles
            if ServerFolderManager.renameFolder(from: oldName, to: cleanNew, folders: &fallbackCustomFolders, profiles: &emptyProfiles) {
                fallbackProfiles = emptyProfiles
                ServerFolderManager.saveFolders(fallbackCustomFolders)
            }
        }
        if collapsedGroups.remove(oldName) != nil {
            collapsedGroups.insert(cleanNew)
        }
    }

    private func commitDeleteFolder(_ folderName: String) {
        if let workspace {
            _ = workspace.deleteServerFolder(folderName)
        } else {
            var emptyProfiles = fallbackProfiles
            if ServerFolderManager.deleteFolder(folderName, folders: &fallbackCustomFolders, profiles: &emptyProfiles) {
                fallbackProfiles = emptyProfiles
                ServerFolderManager.saveFolders(fallbackCustomFolders)
            }
        }
        collapsedGroups.remove(folderName)
    }

    private func moveBookmark(_ profile: ServerProfile, toFolder folderName: String) {
        guard let workspace else { return }
        if let idx = workspace.profiles.firstIndex(where: { $0.id == profile.id }) {
            workspace.profiles[idx].group = folderName
            if !folderName.isEmpty {
                _ = workspace.createServerFolder(folderName)
            }
            workspace.persist()
        }
    }

    private func setColorTag(_ tag: ServerColorTag, for profile: ServerProfile) {
        guard let workspace else { return }
        if let idx = workspace.profiles.firstIndex(where: { $0.id == profile.id }) {
            workspace.profiles[idx].colorTag = tag.rawValue
            workspace.persist()
        }
    }

    private func connectBookmark(_ profile: ServerProfile) {
        if let workspace {
            workspace.connectSavedApplyingFolderLink(profile)
        } else {
            showConnect = true
        }
    }

    private func connectSharedServer(_ item: LaunchpadSharedServerItem) {
        if let onConnectSharedServer {
            onConnectSharedServer(item)
            return
        }
        qcProfile = ServerProfile(
            name: item.name,
            host: item.host,
            port: item.port,
            protocolKind: item.protocolKind
        )
        activeTab = .quickConnect
    }

    private func connectHistoryItem(_ item: LaunchpadHistoryItem) {
        if let profileId = item.profileId,
           let matched = allProfiles.first(where: { $0.id == profileId }) {
            connectBookmark(matched)
            return
        }
        if let snapshot = item.profileSnapshot {
            connectBookmark(snapshot)
            return
        }
        qcProfile = ServerProfile(
            name: item.name,
            host: item.host,
            protocolKind: item.protocolKind
        )
        activeTab = .quickConnect
    }

    private func editBookmark(_ profile: ServerProfile) {
        workspace?.editingProfile = profile
        showConnect = true
    }

    private func duplicateBookmark(_ profile: ServerProfile) {
        workspace?.duplicateServer(profile)
    }

    private func copyConnectionInfo(for profile: ServerProfile, includePassword: Bool) {
        let secret: String?
        if includePassword {
            let creds = workspace?.loadCredentials(for: profile)
                ?? (try? CredentialStore.loadCredentials(id: profile.id))
                ?? Credentials()
            if profile.protocolKind == .azureBlob && profile.azureUseSAS && !creds.sessionToken.isEmpty {
                secret = creds.sessionToken
            } else if !creds.password.isEmpty {
                secret = creds.password
            } else if profile.protocolKind == .sftp && !creds.passphrase.isEmpty {
                secret = creds.passphrase
            } else {
                secret = nil
            }
        } else {
            secret = nil
        }

        let formatted = ServerConnectionShareFormatter.format(profile, password: secret)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(formatted, forType: .string)
        if includePassword, let secret, !secret.isEmpty {
            pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        }

        let feedback: String
        if includePassword {
            if let secret, !secret.isEmpty {
                feedback = L10n.tr("已复制连接信息（含密码）", "Copied connection info (with password)")
            } else {
                feedback = L10n.tr("已复制连接信息（钥匙串中无保存的密码）", "Copied connection info (no saved password in Keychain)")
            }
        } else {
            feedback = L10n.tr("已复制连接信息", "Copied connection info")
        }

        workspace?.flashNotice(feedback)
        copyFeedbackToken += 1
        let token = copyFeedbackToken
        copyFeedbackMessage = feedback
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if copyFeedbackToken == token {
                copyFeedbackMessage = nil
            }
        }
    }

    private func exportDroplet(_ profile: ServerProfile) {
        if let workspace {
            workspace.saveBookmarkAsDroplet(profile)
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(profile.name.isEmpty ? profile.host : profile.name) Droplet.app"
            panel.allowedContentTypes = [.applicationBundle]
            if panel.runModal() == .OK, let url = panel.url {
                try? LaunchpadInspectorHelpers.exportDropletBundle(
                    for: profile,
                    remotePath: profile.initialPath,
                    destinationAppURL: url
                )
            }
        }
    }

    private func deleteBookmark(_ profile: ServerProfile) {
        if selectedBookmarkID == profile.id {
            selectedBookmarkID = nil
            activeSelection = nil
        }
        workspace?.deleteProfile(profile)
    }

    private func exportBookmarksJSON(workspace: Workspace) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "AetherBookmarks.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url, let data = workspace.exportBookmarksJSON() {
            do {
                try data.write(to: url)
            } catch {
                workspace.error = L10n.tr(
                    "导出书签失败: \(error.localizedDescription)",
                    "Failed to export bookmarks: \(error.localizedDescription)"
                )
            }
        }
    }

    private func connectQuickForm() {
        qcError = nil
        do {
            var targetProfile = qcProfile
            targetProfile.id = UUID()
            try targetProfile.validate()
            QuickConnectPreferences.saveLastProtocol(targetProfile.protocolKind)
            let creds = Credentials(
                password: qcPassword,
                passphrase: qcPassphrase,
                sessionToken: qcSessionToken
            )
            if let workspace {
                if qcSaveToBookmarks {
                    if targetProfile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        targetProfile.name = LaunchpadInspectorHelpers.endpointSummary(for: targetProfile)
                    }
                    try workspace.save(targetProfile, credentials: creds, remember: qcRememberCredentials)
                }
                workspace.connectWithOptionalMFAPrompt(targetProfile, credentials: creds)
            } else {
                showConnect = true
            }
        } catch {
            qcError = error.localizedDescription
        }
    }
}

// MARK: - High-Density Outline Server Row

private struct LaunchpadOutlineServerRow: View {
    let profile: ServerProfile
    let displayName: String
    let subtitle: String
    let indentLevel: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onConnect: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            LaunchpadServerGlyph(iconName: profile.iconName, colorTag: profile.colorTag, size: 16, isSelected: isSelected)

            Text(displayName)
                .font(.system(size: 12.5))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, indentLevel > 0 ? 32 : 12)
        .padding(.trailing, 12)
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor : Color.clear)
        .contentShape(Rectangle())
        .help("\(profile.protocolKind.title) · \(LaunchpadInspectorHelpers.endpointSummary(for: profile))")
        .onTapGesture(count: 2) {
            onConnect()
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                onSelect()
            }
        )
    }
}

// MARK: - Icon Grid Server Item

private struct LaunchpadGridServerItem: View {
    let profile: ServerProfile
    let displayName: String
    let subtitle: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onConnect: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.1) : Color.clear)
                    .frame(width: 60, height: 56)

                LaunchpadServerGlyph(iconName: profile.iconName, colorTag: profile.colorTag, size: 42, isSelected: isSelected)
            }

            Text(displayName)
                .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )

            if !subtitle.isEmpty && subtitle != displayName {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help("\(profile.protocolKind.title) · \(LaunchpadInspectorHelpers.endpointSummary(for: profile))")
        .onTapGesture(count: 2) {
            onConnect()
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                onSelect()
            }
        )
    }
}

// MARK: - Bucket Picker Sheet Modifier for Optional Workspace

private struct LaunchpadBucketSheetModifier: ViewModifier {
    var workspace: Workspace?
    let origin: S3BucketPickerOrigin

    func body(content: Content) -> some View {
        if let workspace {
            content.modifier(BoundBucketSheetModifier(workspace: workspace, origin: origin))
        } else {
            content
        }
    }
}

private struct BoundBucketSheetModifier: ViewModifier {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var v3Store: TransmitV3UIStore
    let origin: S3BucketPickerOrigin

    init(workspace: Workspace, origin: S3BucketPickerOrigin) {
        self.workspace = workspace
        self._v3Store = ObservedObject(wrappedValue: workspace.v3UIStore)
        self.origin = origin
    }

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { v3Store.showBucketPickerSheet && v3Store.bucketPickerOrigin == origin },
                set: { newValue in
                    if !newValue && v3Store.bucketPickerOrigin == origin {
                        v3Store.showBucketPickerSheet = false
                    }
                }
            )
        ) {
            S3BucketPickerSheet(workspace: workspace)
        }
    }
}

// MARK: - Revealable Secure Field

struct RevealableSecureField: View {
    let title: String
    @Binding var text: String
    var prompt: Text? = nil

    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 6) {
            if isRevealed {
                TextField(title, text: $text, prompt: prompt)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .autocorrectionDisabled()
            } else {
                SecureField(title, text: $text, prompt: prompt)
            }

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(isRevealed ? L10n.tr("隐藏密码", "Hide Password") : L10n.tr("显示密码", "Show Password"))
            .accessibilityLabel(isRevealed ? L10n.tr("隐藏密码", "Hide Password") : L10n.tr("显示密码", "Show Password"))
        }
    }
}

// MARK: - Shared Protocol Fields Form Section (Used by Quick Connect & Bookmark Editor)

private struct ProtocolConnectionFieldsView: View {
    @Binding var profile: ServerProfile
    @Binding var password: String
    @Binding var passphrase: String
    @Binding var sessionToken: String
    var workspace: Workspace?
    var bucketPickerOrigin: S3BucketPickerOrigin = .quickConnect
    var onOpenKeyManager: (() -> Void)?

    @State private var selectedS3Preset: S3ProviderPreset = .awsS3
    @State private var showIAMRoleSection: Bool = false

    private static let s3StorageClasses = [
        "STANDARD",
        "STANDARD_IA",
        "ONEZONE_IA",
        "INTELLIGENT_TIERING",
        "GLACIER",
        "DEEP_ARCHIVE",
        "REDUCED_REDUNDANCY"
    ]

    init(
        profile: Binding<ServerProfile>,
        password: Binding<String>,
        passphrase: Binding<String>,
        sessionToken: Binding<String>,
        workspace: Workspace? = nil,
        bucketPickerOrigin: S3BucketPickerOrigin = .quickConnect,
        onOpenKeyManager: (() -> Void)? = nil
    ) {
        self._profile = profile
        self._password = password
        self._passphrase = passphrase
        self._sessionToken = sessionToken
        self.workspace = workspace
        self.bucketPickerOrigin = bucketPickerOrigin
        self.onOpenKeyManager = onOpenKeyManager

        let current = profile.wrappedValue
        let inferred = Self.inferS3Preset(from: current)
        self._selectedS3Preset = State(initialValue: inferred)
        self._showIAMRoleSection = State(
            initialValue: inferred == .awsS3IAMRole || !current.s3IAMRoleARN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private static func inferS3Preset(from profile: ServerProfile) -> S3ProviderPreset {
        if !profile.s3IAMRoleARN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .awsS3IAMRole
        }
        let lowerHost = profile.host.lowercased()
        if lowerHost.contains("r2.cloudflarestorage.com") { return .cloudflareR2 }
        if lowerHost.contains("wasabisys.com") { return .wasabi }
        if lowerHost.contains("digitaloceanspaces.com") { return .digitalOceanSpaces }
        if lowerHost.contains("dream.io") { return .dreamObjects }
        if !lowerHost.isEmpty && !lowerHost.contains("amazonaws.com") { return .minio }
        return .awsS3
    }

    var body: some View {
        Picker(L10n.tr("传输协议", "Protocol"), selection: $profile.protocolKind) {
            ForEach(TransferProtocol.allCases, id: \.self) { kind in
                Text(kind.title).tag(kind)
            }
        }

        switch profile.protocolKind {
        case .s3:
            Picker(L10n.tr("S3 服务预设", "S3 Provider Preset"), selection: $selectedS3Preset) {
                ForEach(S3ProviderPreset.allCases) { preset in
                    Text(preset.localizedTitle).tag(preset)
                }
            }
            .onChange(of: selectedS3Preset) { _, newPreset in
                profile.host = newPreset.defaultHost(region: profile.s3Region)
                profile.s3PathStyle = newPreset.defaultPathStyle
                if newPreset == .awsS3IAMRole {
                    showIAMRoleSection = true
                }
            }

            HStack(spacing: 8) {
                TextField(L10n.tr("S3 Bucket 名称", "S3 Bucket Name"), text: $profile.s3Bucket, prompt: Text("my-production-bucket"))
                Button(L10n.tr("浏览存储桶…", "Browse Buckets…")) {
                    guard let workspace else { return }
                    let creds = Credentials(password: password, passphrase: passphrase, sessionToken: sessionToken)
                    workspace.browseS3Buckets(for: profile, credentials: creds, origin: bucketPickerOrigin) { chosenBucket in
                        profile.s3Bucket = chosenBucket
                    }
                }
                .disabled(workspace == nil)
            }

            TextField(L10n.tr("AWS Region 区域", "AWS Region"), text: $profile.s3Region, prompt: Text("us-east-1 / auto"))
            TextField(L10n.tr("Endpoint 终端节点", "Custom Endpoint (Optional)"), text: $profile.host, prompt: Text(L10n.tr("留空默认 AWS S3，或填 R2 / MinIO 域名", "s3.amazonaws.com or <id>.r2.cloudflarestorage.com")))
            TextField(L10n.tr("端口号", "Port"), value: $profile.port, format: .number.grouping(.never))
            TextField(L10n.tr("Access Key ID", "Access Key ID"), text: $profile.username)
            RevealableSecureField(title: L10n.tr("Secret Access Key", "Secret Access Key"), text: $password)
            Toggle(L10n.tr("使用 Path-Style 路径寻址 (MinIO / 私有云)", "Use Path-Style Addressing (MinIO / Self-hosted)"), isOn: $profile.s3PathStyle)

            Picker(L10n.tr("默认存储类型 (Storage Class)", "Storage Class"), selection: $profile.s3StorageClass) {
                ForEach(Self.s3StorageClasses, id: \.self) { cls in
                    Text(cls).tag(cls)
                }
            }

            Toggle(L10n.tr("使用临时 STS Session Token", "Use STS Session Token"), isOn: $profile.s3UseSessionToken)
            if profile.s3UseSessionToken {
                RevealableSecureField(title: L10n.tr("Session Token (存入钥匙串)", "Session Token (Keychain)"), text: $sessionToken)
            }

            DisclosureGroup(
                L10n.tr("S3 IAM 角色 / STS 临时凭证 (可选)", "S3 IAM Role (STS)"),
                isExpanded: $showIAMRoleSection
            ) {
                TextField(
                    L10n.tr("IAM Role ARN", "IAM Role ARN"),
                    text: $profile.s3IAMRoleARN,
                    prompt: Text("arn:aws:iam::123456789012:role/MyRole")
                )
                TextField(
                    L10n.tr("STS Endpoint (可选)", "STS Endpoint (Optional)"),
                    text: $profile.s3STSEndpoint,
                    prompt: Text("https://sts.amazonaws.com")
                )
                TextField(
                    L10n.tr("External ID (可选)", "External ID (Optional)"),
                    text: $profile.s3STSExternalID,
                    prompt: Text(L10n.tr("跨账号外部 ID", "Cross-account External ID"))
                )
                TextField(
                    L10n.tr("MFA 设备序列号 (可选)", "MFA Serial ARN (Optional)"),
                    text: $profile.s3MFASerial,
                    prompt: Text("arn:aws:iam::123456789012:mfa/user")
                )
            }

            TextField(L10n.tr("初始前缀路径", "Initial Prefix Path"), text: $profile.initialPath)

        case .b2:
            TextField(L10n.tr("B2 Bucket 名称", "Bucket Name"), text: $profile.b2BucketName, prompt: Text("my-b2-bucket"))
            TextField(L10n.tr("Bucket ID (可选)", "Bucket ID (Optional)"), text: $profile.b2BucketId, prompt: Text("4a48fe8875c6214145260818"))
            TextField(L10n.tr("自定义 Endpoint (可选)", "Custom Endpoint (Optional)"), text: $profile.host, prompt: Text("api.backblazeb2.com"))
            TextField(L10n.tr("端口号", "Port"), value: $profile.port, format: .number.grouping(.never))
            TextField(L10n.tr("Key ID", "Key ID"), text: $profile.username)
            RevealableSecureField(title: L10n.tr("Application Key", "Application Key"), text: $password)
            TextField(L10n.tr("初始前缀路径", "Initial Prefix Path"), text: $profile.initialPath)

        case .azureBlob:
            TextField(L10n.tr("存储账户名 (Account Name)", "Account Name"), text: $profile.azureAccountName, prompt: Text("mystorageaccount"))
            TextField(L10n.tr("容器名 (Container)", "Container"), text: $profile.azureContainer, prompt: Text("assets"))
            TextField(L10n.tr("自定义 Endpoint (可选)", "Custom Endpoint (Optional)"), text: $profile.host, prompt: Text("<account>.blob.core.windows.net"))
            TextField(L10n.tr("端口号", "Port"), value: $profile.port, format: .number.grouping(.never))
            Toggle(L10n.tr("使用 SAS 令牌认证 (Shared Access Signature)", "Use SAS Token Authentication"), isOn: $profile.azureUseSAS)

            if profile.azureUseSAS {
                RevealableSecureField(title: L10n.tr("SAS Token (存入钥匙串)", "SAS Token (Keychain)"), text: $sessionToken)
            } else {
                RevealableSecureField(title: L10n.tr("Account Key (存入钥匙串)", "Account Key (Keychain)"), text: $password)
            }
            TextField(L10n.tr("初始前缀路径", "Initial Prefix Path"), text: $profile.initialPath)

        case .openstackSwift:
            TextField(L10n.tr("认证 URL (Auth URL)", "Auth URL"), text: $profile.swiftAuthURL, prompt: Text("https://identity.example.com/v3/auth/tokens"))
            TextField(L10n.tr("容器名 (Container)", "Container"), text: $profile.swiftContainer, prompt: Text("my-container"))
            TextField(L10n.tr("租户 / 项目 (Tenant / Project)", "Tenant / Project"), text: $profile.swiftTenantOrProject, prompt: Text("prod-project"))
            TextField(L10n.tr("用户名", "Username"), text: $profile.username)
            RevealableSecureField(title: L10n.tr("API Key / 密码", "API Key / Password"), text: $password)
            TextField(L10n.tr("自定义主机 (可选)", "Custom Host (Optional)"), text: $profile.host, prompt: Text(L10n.tr("留空则从 Auth URL 解析", "Derived from Auth URL if empty")))
            TextField(L10n.tr("端口号", "Port"), value: $profile.port, format: .number.grouping(.never))
            TextField(L10n.tr("初始前缀路径", "Initial Prefix Path"), text: $profile.initialPath)

        case .sftp, .ftp, .ftps, .ftpsExplicit, .webdav, .webdavs:
            TextField(L10n.tr("服务器地址 (Host)", "Host"), text: $profile.host)
            TextField(L10n.tr("端口号", "Port"), value: $profile.port, format: .number.grouping(.never))
            TextField(L10n.tr("用户名", "Username"), text: $profile.username)
            RevealableSecureField(title: L10n.tr("登录密码", "Password"), text: $password)
            TextField(L10n.tr("初始远程路径", "Initial Remote Path"), text: $profile.initialPath)

            if profile.protocolKind == .sftp {
                Toggle(L10n.tr("优先使用 macOS SSH Agent 免密认证", "Use macOS SSH Agent Authentication"), isOn: $profile.useSSHAgent)

                HStack {
                    TextField(L10n.tr("SSH 私钥文件", "SSH Private Key"), text: $profile.privateKeyPath)
                    Button(L10n.tr("选择…", "Choose…")) {
                        let panel = NSOpenPanel()
                        panel.showsHiddenFiles = true
                        if panel.runModal() == .OK {
                            profile.privateKeyPath = panel.url?.path ?? ""
                        }
                    }
                    if let onOpenKeyManager {
                        Button(L10n.tr("密钥管理…", "Keys…")) {
                            onOpenKeyManager()
                        }
                    }
                }
                RevealableSecureField(title: L10n.tr("私钥解密口令 (Passphrase)", "Private Key Passphrase"), text: $passphrase)
            } else if profile.protocolKind == .ftp || profile.protocolKind == .ftps || profile.protocolKind == .ftpsExplicit {
                Toggle(
                    L10n.tr("使用被动模式 (PASV / EPSV)", "Use Passive Mode (PASV / EPSV)"),
                    isOn: $profile.ftpPassiveMode
                )

                Picker(L10n.tr("默认传输模式", "Default Transfer Mode"), selection: $profile.defaultTransferMode) {
                    ForEach(TransferMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }

                if profile.protocolKind == .ftp {
                    Text(L10n.tr("提示：FTP 会以明文传输凭据和文件内容。生产环境推荐选择 SFTP 或 FTPS。",
                                 "Note: FTP transmits credentials and data in cleartext. Prefer SFTP or FTPS for production."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if profile.protocolKind == .ftpsExplicit {
                    Text(L10n.tr("显式 TLS (AUTH TLS) 通过端口 21 协商加密传输，严格校验证书。",
                                 "Explicit AUTH TLS upgrades port 21 with strict certificate verification."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        Stepper(value: $profile.connectTimeoutSeconds, in: 5...120, step: 5) {
            HStack {
                Text(L10n.tr("连接超时", "Connection Timeout"))
                Spacer()
                Text(L10n.tr("\(profile.connectTimeoutSeconds) 秒", "\(profile.connectTimeoutSeconds)s"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Host Challenge Dialog

struct HostChallengeDialog: View {
    let challenge: Workspace.HostChallenge
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(L10n.tr("核对服务器安全指纹", "Verify Server Host Key Fingerprint"), systemImage: "lock.shield")
                .font(.title2.bold())

            Text(L10n.tr("首次连接至服务器「\(challenge.profile.host)」需要验证其公钥指纹。确认可信后才会建立加密会话：",
                         "First connection to \"\(challenge.profile.host)\". Verify its public key fingerprint before establishing an encrypted session:"))
                .font(.body)

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("SHA-256 指纹：", "SHA-256 Fingerprint:"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(RemoteClient.fingerprint(challenge.key))
                    .font(.system(.body, design: .monospaced))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(6)
                    .textSelection(.enabled)
            }

            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    workspace.hostChallenge = nil
                    workspace.disconnect(confirmActiveTransfers: false)
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(L10n.tr("信任并连接", "Trust & Connect")) {
                    workspace.approveHostKey()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 580)
    }
}

// MARK: - Password Prompt (saved bookmark without a stored password)

struct PasswordPromptSheet: View {
    let profile: ServerProfile
    @ObservedObject var workspace: Workspace
    @State private var password = ""
    @State private var remember = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.tr("输入密码", "Enter Password"), systemImage: "key.fill")
                .font(.title2.bold())
            Text(L10n.tr("钥匙串中没有「\(profile.username)@\(profile.host)」的密码。",
                         "No password for \"\(profile.username)@\(profile.host)\" is stored in Keychain."))
                .foregroundStyle(.secondary)
            RevealableSecureField(title: L10n.tr("登录密码", "Password"), text: $password)
                .textFieldStyle(.roundedBorder)
            Toggle(L10n.tr("将密码保存到系统钥匙串 (Keychain)", "Save password in macOS Keychain"), isOn: $remember)
            HStack {
                Button(L10n.tr("取消", "Cancel")) { workspace.passwordPrompt = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.tr("连接", "Connect")) {
                    let localTarget = profile.defaultLocalPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !localTarget.isEmpty {
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: localTarget, isDirectory: &isDir), isDir.boolValue {
                            workspace.navigateLocal(to: localTarget)
                        }
                    }
                    workspace.connectWithPromptedPassword(profile, password: password, remember: remember)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

// MARK: - Connection View (Full Bookmark Editor)

struct ConnectionView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    let isEditing: Bool
    @State private var profile: ServerProfile
    @State private var password: String
    @State private var passphrase: String
    @State private var sessionToken: String
    @State private var remember: Bool
    @State private var save: Bool
    @State private var error: String?

    init(workspace: Workspace, existingProfile: ServerProfile? = nil) {
        self.workspace = workspace
        if let existing = existingProfile {
            self.isEditing = true
            self._profile = State(initialValue: existing)
            let creds = workspace.loadCredentials(for: existing)
            self._password = State(initialValue: creds.password)
            self._passphrase = State(initialValue: creds.passphrase)
            self._sessionToken = State(initialValue: creds.sessionToken)
            self._remember = State(initialValue: true)
            self._save = State(initialValue: true)
        } else {
            self.isEditing = false
            self._profile = State(initialValue: ServerProfile(protocolKind: QuickConnectPreferences.loadLastProtocol()))
            self._password = State(initialValue: "")
            self._passphrase = State(initialValue: "")
            self._sessionToken = State(initialValue: "")
            self._remember = State(initialValue: true)
            self._save = State(initialValue: true)
        }
    }

    private var selectedColorTagBinding: Binding<ServerColorTag> {
        Binding(
            get: { ServerColorTag(tagString: profile.colorTag) },
            set: { profile.colorTag = $0.rawValue }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isEditing ? L10n.tr("编辑服务器书签", "Edit Server Bookmark") : L10n.tr("服务器设置", "Server Settings")) {
                    TextField(L10n.tr("书签名称", "Bookmark Name"), text: $profile.name, prompt: Text(L10n.tr("例如：生产环境 Web 服务器", "e.g. Production Web Server")))
                    TextField(L10n.tr("分组", "Group"), text: $profile.group, prompt: Text(L10n.tr("例如：项目 A、客户…", "e.g. Project A, Clients…")))

                    ProtocolConnectionFieldsView(
                        profile: $profile,
                        password: $password,
                        passphrase: $passphrase,
                        sessionToken: $sessionToken,
                        workspace: workspace,
                        bucketPickerOrigin: .connectionSheet,
                        onOpenKeyManager: { workspace.showSSHKeyManager = true }
                    )
                }

                Section(L10n.tr("文件夹关联与站点元数据", "Folder Linking & Metadata")) {
                    HStack {
                        TextField(
                            L10n.tr("默认本地文件夹", "Default Local Folder"),
                            text: $profile.defaultLocalPath,
                            prompt: Text(L10n.tr("连接后自动切换本地面板路径", "Optional local folder to open on connect"))
                        )
                        Button(L10n.tr("选择…", "Choose…")) {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url {
                                profile.defaultLocalPath = url.path
                            }
                        }
                    }

                    TextField(
                        L10n.tr("站点 / 公开 Web URL", "Site / Public Web URL"),
                        text: $profile.siteURL,
                        prompt: Text("https://cdn.example.com")
                    )

                    Picker(L10n.tr("颜色标签", "Color Tag"), selection: selectedColorTagBinding) {
                        ForEach(ServerColorTag.allCases) { tag in
                            HStack(spacing: 6) {
                                if let dotColor = tag.color {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 10, height: 10)
                                }
                                Text(tag.localizedTitle)
                            }
                            .tag(tag)
                        }
                    }

                    Picker(
                        L10n.tr("服务器图标", "Bookmark Icon"),
                        selection: Binding(
                            get: { ServerIconPreset(rawValue: profile.iconName) ?? .defaultRack },
                            set: { profile.iconName = $0.rawValue }
                        )
                    ) {
                        ForEach(ServerIconPreset.allCases) { preset in
                            Label(preset.localizedTitle, systemImage: preset.symbolName).tag(preset)
                        }
                    }

                    Toggle(
                        L10n.tr("启用 DockSend（将文件拖至程序坞图标自动上传）", "Use DockSend (Upload files dropped on Dock icon)"),
                        isOn: $profile.useDockSend
                    )

                    Toggle(
                        L10n.tr("下载时保留服务器文件修改日期", "Preserve Modification Dates"),
                        isOn: $profile.preserveModificationDate
                    )
                }

                Section {
                    Toggle(L10n.tr("保存到书签列表", "Save to Bookmarks"), isOn: $save)
                    Toggle(L10n.tr("将凭据保存到系统钥匙串 (Keychain)", "Save credentials in macOS Keychain"), isOn: $remember)

                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    workspace.editingProfile = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if isEditing {
                    Button(L10n.tr("仅保存修改", "Save Only")) {
                        do {
                            let credentials = currentCredentials()
                            try workspace.save(profile, credentials: credentials, remember: remember)
                            workspace.editingProfile = nil
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }

                Button(isEditing ? L10n.tr("保存并连接", "Save & Connect") : L10n.tr("连接", "Connect")) {
                    do {
                        let credentials = currentCredentials()
                        try profile.validate()
                        if !isEditing {
                            QuickConnectPreferences.saveLastProtocol(profile.protocolKind)
                        }
                        if save {
                            try workspace.save(profile, credentials: credentials, remember: remember)
                        }
                        workspace.editingProfile = nil
                        workspace.connectWithOptionalMFAPrompt(profile, credentials: credentials)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 590, height: 700)
        .modifier(LaunchpadBucketSheetModifier(workspace: workspace, origin: .connectionSheet))
        .onChange(of: profile.protocolKind) { oldKind, newKind in
            if !isEditing || profile.port == oldKind.defaultPort {
                profile.port = newKind.defaultPort
            }
            if !isEditing {
                QuickConnectPreferences.saveLastProtocol(newKind)
            }
        }
    }

    private func currentCredentials() -> Credentials {
        Credentials(
            password: password,
            passphrase: passphrase,
            sessionToken: sessionToken
        )
    }
}
