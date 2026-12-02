import SwiftUI
import AppKit
import AetherTransferCore

// MARK: - Pinned Place Model

struct PinnedPlace: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var path: String
    var systemImage: String
    var isRemote: Bool
    var profileID: UUID?
    var isDefault: Bool

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        systemImage: String = "folder.fill",
        isRemote: Bool = false,
        profileID: UUID? = nil,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.systemImage = systemImage
        self.isRemote = isRemote
        self.profileID = profileID
        self.isDefault = isDefault
    }

    init(customPlace: CustomPlaceItem) {
        self.id = customPlace.id
        self.name = customPlace.name
        self.path = customPlace.path
        self.systemImage = customPlace.systemImage
        self.isRemote = customPlace.isRemote
        self.profileID = customPlace.profileId
        self.isDefault = false
    }

    var asCustomPlaceItem: CustomPlaceItem {
        CustomPlaceItem(
            id: id,
            name: name,
            path: path,
            isRemote: isRemote,
            profileId: profileID,
            systemImage: systemImage
        )
    }

    static func defaultLocalPlaces() -> [PinnedPlace] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads")
        let desktop = home.appendingPathComponent("Desktop")
        return [
            PinnedPlace(
                name: home.lastPathComponent,
                path: home.path,
                systemImage: "house.fill",
                isRemote: false,
                profileID: nil,
                isDefault: true
            ),
            PinnedPlace(
                name: L10n.tr("下载", "Downloads"),
                path: downloads.path,
                systemImage: "arrow.down.circle.fill",
                isRemote: false,
                profileID: nil,
                isDefault: true
            ),
            PinnedPlace(
                name: L10n.tr("桌面", "Desktop"),
                path: desktop.path,
                systemImage: "menubar.dock.rectangle",
                isRemote: false,
                profileID: nil,
                isDefault: true
            )
        ]
    }
}

// MARK: - Pane Source Option

struct PaneSourceOption: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let systemImage: String
    let isSelected: Bool
}

// MARK: - Transmit 5 Compact Places Bar (26pt)

struct TransmitPlacesBar: View {
    let places: [PinnedPlace]
    let currentPath: String
    let currentIsRemote: Bool
    let onSelectPlace: (PinnedPlace) -> Void
    let onRemovePlace: (PinnedPlace) -> Void
    let onPinDroppedItems: ([DroppedItem]) -> Bool

    @State private var isDropTargeted = false

    init(
        places: [PinnedPlace],
        currentPath: String = "",
        currentIsRemote: Bool = false,
        onSelectPlace: @escaping (PinnedPlace) -> Void,
        onRemovePlace: @escaping (PinnedPlace) -> Void,
        onPinDroppedItems: @escaping ([DroppedItem]) -> Bool
    ) {
        self.places = places
        self.currentPath = currentPath
        self.currentIsRemote = currentIsRemote
        self.onSelectPlace = onSelectPlace
        self.onRemovePlace = onRemovePlace
        self.onPinDroppedItems = onPinDroppedItems
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(places) { place in
                    placeButton(for: place)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1)
                    .padding(1)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: DroppedItem.self) { items, _ in
            onPinDroppedItems(items)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    @ViewBuilder
    private func placeButton(for place: PinnedPlace) -> some View {
        let isActive = !currentPath.isEmpty
            && place.isRemote == currentIsRemote
            && RemotePath.normalize(place.path) == RemotePath.normalize(currentPath)

        Button {
            onSelectPlace(place)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: place.systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isActive ? Color.accentColor : (place.isRemote ? Color.accentColor : Color.secondary))
                Text(place.name)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isActive ? Color.primary.opacity(0.09) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(place.path)
        .contextMenu {
            if !place.isDefault {
                Button(L10n.tr("从常用位置移除", "Remove from Places"), role: .destructive) {
                    onRemovePlace(place)
                }
            }
        }
    }
}

// MARK: - Transmit 5 Compact Pane Header Bar (28pt)

struct TransmitPaneHeaderBar: View {
    let isRemote: Bool
    let currentPath: String
    let isLoading: Bool
    let sourceOptions: [PaneSourceOption]
    let profiles: [ServerProfile]
    let connectedProfileID: UUID?
    @Binding var displayMode: BrowserDisplayMode
    @Binding var showHidden: Bool
    @Binding var showPermissionsColumn: Bool
    @Binding var showKindColumn: Bool

    let onSelectSource: (String) -> Void
    let onConnectProfile: ((ServerProfile) -> Void)?
    let onNavigate: (String) -> Void
    let onGoToFolder: () -> Void
    let onRefresh: () -> Void
    let onShowViewOptions: () -> Void

    init(
        isRemote: Bool,
        currentPath: String,
        isLoading: Bool = false,
        sourceOptions: [PaneSourceOption] = [],
        profiles: [ServerProfile] = [],
        connectedProfileID: UUID? = nil,
        displayMode: Binding<BrowserDisplayMode>,
        showHidden: Binding<Bool>,
        showPermissionsColumn: Binding<Bool>,
        showKindColumn: Binding<Bool>,
        onSelectSource: @escaping (String) -> Void,
        onConnectProfile: ((ServerProfile) -> Void)? = nil,
        onNavigate: @escaping (String) -> Void,
        onGoToFolder: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onShowViewOptions: @escaping () -> Void
    ) {
        self.isRemote = isRemote
        self.currentPath = currentPath
        self.isLoading = isLoading
        self.sourceOptions = sourceOptions
        self.profiles = profiles
        self.connectedProfileID = connectedProfileID
        self._displayMode = displayMode
        self._showHidden = showHidden
        self._showPermissionsColumn = showPermissionsColumn
        self._showKindColumn = showKindColumn
        self.onSelectSource = onSelectSource
        self.onConnectProfile = onConnectProfile
        self.onNavigate = onNavigate
        self.onGoToFolder = onGoToFolder
        self.onRefresh = onRefresh
        self.onShowViewOptions = onShowViewOptions
    }

    private var currentFolderTitle: String {
        let normalized = RemotePath.normalize(currentPath)
        if normalized == "/" { return "/" }
        let last = (normalized as NSString).lastPathComponent
        return last.isEmpty ? normalized : last
    }

    private var reversedBreadcrumbs: [BreadcrumbItem] {
        RemotePath.breadcrumbs(for: currentPath).reversed()
    }

    var body: some View {
        HStack(spacing: 6) {
            sourceMenu

            Rectangle()
                .fill(Color.primary.opacity(0.15))
                .frame(width: 1, height: 12)

            folderBreadcrumbMenu

            if isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.leading, 2)
            }

            Spacer(minLength: 6)

            displayOptionsMenu
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }

    private var sourceMenu: some View {
        Menu {
            if !sourceOptions.isEmpty {
                ForEach(sourceOptions) { option in
                    Button {
                        onSelectSource(option.id)
                    } label: {
                        HStack {
                            Label(option.title, systemImage: option.systemImage)
                            if option.isSelected {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            if !profiles.isEmpty, let onConnectProfile {
                if !sourceOptions.isEmpty {
                    Divider()
                }
                Section(L10n.tr("快速连接书签", "Bookmarks")) {
                    ForEach(profiles) { profile in
                        Button {
                            onConnectProfile(profile)
                        } label: {
                            HStack {
                                Text(profile.name.isEmpty ? profile.host : profile.name)
                                if connectedProfileID == profile.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: isRemote ? "globe" : "laptopcomputer")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isRemote ? Color.accentColor : Color.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.tr("切换面板来源或连接服务器", "Switch pane source or connect bookmark"))
        .accessibilityLabel(L10n.tr("切换面板来源", "Switch Pane Source"))
    }

    private var folderBreadcrumbMenu: some View {
        Menu {
            ForEach(reversedBreadcrumbs) { crumb in
                Button {
                    onNavigate(crumb.path)
                } label: {
                    Label(crumb.name, systemImage: crumb.path == "/" ? "externaldrive" : "folder")
                }
            }

            Divider()

            Button {
                onGoToFolder()
            } label: {
                Label(L10n.tr("前往文件夹… (⇧⌘G)", "Go to Folder… (⇧⌘G)"), systemImage: "arrow.turn.down.right")
            }

            Button {
                onRefresh()
            } label: {
                Label(L10n.tr("刷新 (⌘R)", "Refresh (⌘R)"), systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 4) {
                Text(currentFolderTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help(currentPath)
        .accessibilityLabel(L10n.tr("当前文件夹：\(currentFolderTitle)", "Current Folder: \(currentFolderTitle)"))
    }

    private var displayOptionsMenu: some View {
        Menu {
            ForEach(BrowserDisplayMode.allCases) { mode in
                Button {
                    displayMode = mode
                } label: {
                    HStack {
                        Label(mode.localizedTitle, systemImage: mode.systemImage)
                        if displayMode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            Toggle(L10n.tr("显示隐藏文件 (⇧⌘.)", "Show Hidden Files (⇧⌘.)"), isOn: $showHidden)
            Toggle(L10n.tr("显示「权限」列", "Show Permissions Column"), isOn: $showPermissionsColumn)
            Toggle(L10n.tr("显示「种类」列", "Show Kind Column"), isOn: $showKindColumn)

            Divider()

            Button(L10n.tr("显示选项…", "View Options…")) {
                onShowViewOptions()
            }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.tr("视图与列显示选项", "View and Column Options"))
        .accessibilityLabel(L10n.tr("视图与列显示选项", "View and Column Options"))
    }
}
