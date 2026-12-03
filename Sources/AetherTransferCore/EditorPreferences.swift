import Combine
import Foundation

public enum StartupBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case showServersLaunchpad
    case openLastLocalFolder
    case autoConnectFavorite

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .showServersLaunchpad:
            return L10n.tr("显示服务器启动台", "Show Servers Launchpad")
        case .openLastLocalFolder:
            return L10n.tr("打开上次的本地文件夹", "Open Last Local Folder")
        case .autoConnectFavorite:
            return L10n.tr("自动连接收藏服务器", "Auto-Connect Favorite Server")
        }
    }
}

@MainActor
public final class FilesPreferencesStore: ObservableObject {
    public static let shared = FilesPreferencesStore()

    private enum DefaultsKey {
        static let doubleClickAction = "com.aethernative.AetherTransfer.filesPrefs.doubleClickAction"
        static let defaultExternalEditorPath = "com.aethernative.AetherTransfer.filesPrefs.defaultExternalEditorPath"
        static let customEditors = "com.aethernative.AetherTransfer.filesPrefs.customEditors"
        static let askBeforeDeleting = "com.aethernative.AetherTransfer.filesPrefs.askBeforeDeleting"
        static let transferMode = "com.aethernative.AetherTransfer.filesPrefs.transferMode"
        static let notifyOnTransferComplete = "com.aethernative.AetherTransfer.filesPrefs.notifyOnTransferComplete"
        static let playSoundOnTransferComplete = "com.aethernative.AetherTransfer.filesPrefs.playSoundOnTransferComplete"
        static let startupBehavior = "com.aethernative.AetherTransfer.filesPrefs.startupBehavior"
        static let startupFavoriteServerID = "com.aethernative.AetherTransfer.filesPrefs.startupFavoriteServerID"
        static let lastLocalPath = "com.aethernative.AetherTransfer.filesPrefs.lastLocalPath"
        static let editorFontName = "com.aethernative.AetherTransfer.filesPrefs.editorFontName"
        static let editorFontSize = "com.aethernative.AetherTransfer.filesPrefs.editorFontSize"
        static let editorWordWrap = "com.aethernative.AetherTransfer.filesPrefs.editorWordWrap"
        static let editorShowLineNumbers = "com.aethernative.AetherTransfer.filesPrefs.editorShowLineNumbers"
        static let editorTabWidth = "com.aethernative.AetherTransfer.filesPrefs.editorTabWidth"
    }

    private let userDefaults: UserDefaults

    @Published public var doubleClickAction: DoubleClickAction {
        didSet {
            userDefaults.set(doubleClickAction.rawValue, forKey: DefaultsKey.doubleClickAction)
        }
    }

    @Published public var defaultExternalEditorPath: String {
        didSet {
            userDefaults.set(defaultExternalEditorPath, forKey: DefaultsKey.defaultExternalEditorPath)
        }
    }

    @Published public var customEditors: [CustomEditorMapping] {
        didSet {
            persistCustomEditors()
        }
    }

    @Published public var askBeforeDeleting: Bool {
        didSet {
            userDefaults.set(askBeforeDeleting, forKey: DefaultsKey.askBeforeDeleting)
        }
    }

    @Published public var transferMode: TransferMode {
        didSet {
            userDefaults.set(transferMode.rawValue, forKey: DefaultsKey.transferMode)
        }
    }

    @Published public var notifyOnTransferComplete: Bool {
        didSet {
            userDefaults.set(notifyOnTransferComplete, forKey: DefaultsKey.notifyOnTransferComplete)
        }
    }

    @Published public var playSoundOnTransferComplete: Bool {
        didSet {
            userDefaults.set(playSoundOnTransferComplete, forKey: DefaultsKey.playSoundOnTransferComplete)
        }
    }

    @Published public var startupBehavior: StartupBehavior {
        didSet {
            userDefaults.set(startupBehavior.rawValue, forKey: DefaultsKey.startupBehavior)
        }
    }

    @Published public var startupFavoriteServerID: UUID? {
        didSet {
            if let startupFavoriteServerID {
                userDefaults.set(startupFavoriteServerID.uuidString, forKey: DefaultsKey.startupFavoriteServerID)
            } else {
                userDefaults.removeObject(forKey: DefaultsKey.startupFavoriteServerID)
            }
        }
    }

    @Published public var lastLocalPath: String {
        didSet {
            userDefaults.set(lastLocalPath, forKey: DefaultsKey.lastLocalPath)
        }
    }

    @Published public var editorFontName: String {
        didSet {
            userDefaults.set(editorFontName, forKey: DefaultsKey.editorFontName)
        }
    }

    @Published public var editorFontSize: Double {
        didSet {
            let clamped = Self.clampEditorFontSize(editorFontSize)
            if editorFontSize != clamped {
                editorFontSize = clamped
            }
            userDefaults.set(clamped, forKey: DefaultsKey.editorFontSize)
        }
    }

    @Published public var editorWordWrap: Bool {
        didSet {
            userDefaults.set(editorWordWrap, forKey: DefaultsKey.editorWordWrap)
        }
    }

    @Published public var editorShowLineNumbers: Bool {
        didSet {
            userDefaults.set(editorShowLineNumbers, forKey: DefaultsKey.editorShowLineNumbers)
        }
    }

    @Published public var editorTabWidth: Int {
        didSet {
            let clamped = Self.clampEditorTabWidth(editorTabWidth)
            if editorTabWidth != clamped {
                editorTabWidth = clamped
            }
            userDefaults.set(clamped, forKey: DefaultsKey.editorTabWidth)
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let rawDoubleClick = userDefaults.string(forKey: DefaultsKey.doubleClickAction) ?? ""
        self.doubleClickAction = DoubleClickAction(rawValue: rawDoubleClick) ?? .transfer

        self.defaultExternalEditorPath = userDefaults.string(forKey: DefaultsKey.defaultExternalEditorPath) ?? ""

        if let data = userDefaults.data(forKey: DefaultsKey.customEditors),
           let decoded = try? JSONDecoder().decode([CustomEditorMapping].self, from: data) {
            self.customEditors = decoded
        } else {
            self.customEditors = []
        }

        if userDefaults.object(forKey: DefaultsKey.askBeforeDeleting) != nil {
            self.askBeforeDeleting = userDefaults.bool(forKey: DefaultsKey.askBeforeDeleting)
        } else {
            self.askBeforeDeleting = true
        }

        let rawMode = userDefaults.string(forKey: DefaultsKey.transferMode) ?? ""
        self.transferMode = TransferMode(rawValue: rawMode) ?? .automatic

        if userDefaults.object(forKey: DefaultsKey.notifyOnTransferComplete) != nil {
            self.notifyOnTransferComplete = userDefaults.bool(forKey: DefaultsKey.notifyOnTransferComplete)
        } else {
            self.notifyOnTransferComplete = true
        }

        if userDefaults.object(forKey: DefaultsKey.playSoundOnTransferComplete) != nil {
            self.playSoundOnTransferComplete = userDefaults.bool(forKey: DefaultsKey.playSoundOnTransferComplete)
        } else {
            self.playSoundOnTransferComplete = false
        }

        let rawStartup = userDefaults.string(forKey: DefaultsKey.startupBehavior) ?? ""
        self.startupBehavior = StartupBehavior(rawValue: rawStartup) ?? .showServersLaunchpad

        if let rawFavoriteID = userDefaults.string(forKey: DefaultsKey.startupFavoriteServerID) {
            self.startupFavoriteServerID = UUID(uuidString: rawFavoriteID)
        } else {
            self.startupFavoriteServerID = nil
        }

        self.lastLocalPath = userDefaults.string(forKey: DefaultsKey.lastLocalPath) ?? ""

        let storedFontName = userDefaults.string(forKey: DefaultsKey.editorFontName)
        self.editorFontName = (storedFontName?.isEmpty == false) ? storedFontName! : "SF Mono"

        if userDefaults.object(forKey: DefaultsKey.editorFontSize) != nil {
            self.editorFontSize = Self.clampEditorFontSize(userDefaults.double(forKey: DefaultsKey.editorFontSize))
        } else {
            self.editorFontSize = 13.0
        }

        if userDefaults.object(forKey: DefaultsKey.editorWordWrap) != nil {
            self.editorWordWrap = userDefaults.bool(forKey: DefaultsKey.editorWordWrap)
        } else {
            self.editorWordWrap = true
        }

        if userDefaults.object(forKey: DefaultsKey.editorShowLineNumbers) != nil {
            self.editorShowLineNumbers = userDefaults.bool(forKey: DefaultsKey.editorShowLineNumbers)
        } else {
            self.editorShowLineNumbers = true
        }

        if userDefaults.object(forKey: DefaultsKey.editorTabWidth) != nil {
            self.editorTabWidth = Self.clampEditorTabWidth(userDefaults.integer(forKey: DefaultsKey.editorTabWidth))
        } else {
            self.editorTabWidth = 4
        }
    }

    private nonisolated static func clampEditorFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return 13.0 }
        return min(max(value, 10.0), 28.0)
    }

    private nonisolated static func clampEditorTabWidth(_ value: Int) -> Int {
        min(max(value, 2), 8)
    }

    public func preferredEditorURL(for filename: String) -> URL? {
        Self.preferredEditorURL(
            for: filename,
            customEditors: customEditors,
            defaultExternalEditorPath: defaultExternalEditorPath
        )
    }

    public nonisolated static func preferredEditorURL(
        for filename: String,
        customEditors: [CustomEditorMapping],
        defaultExternalEditorPath: String
    ) -> URL? {
        let ext = normalizedExtension(fromFilename: filename)
        if !ext.isEmpty {
            if let matched = customEditors.first(where: {
                normalizedExtension($0.fileExtension) == ext &&
                !$0.appPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                return URL(fileURLWithPath: matched.appPath.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        let trimmedDefault = defaultExternalEditorPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDefault.isEmpty else { return nil }
        return URL(fileURLWithPath: trimmedDefault)
    }

    public func upsertCustomEditor(fileExtension: String, appPath: String, appName: String) {
        let normalizedExt = Self.normalizedExtension(fileExtension)
        let trimmedPath = appPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedExt.isEmpty, !trimmedPath.isEmpty else { return }
        let resolvedName = appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? URL(fileURLWithPath: trimmedPath).deletingPathExtension().lastPathComponent
            : appName.trimmingCharacters(in: .whitespacesAndNewlines)

        if let index = customEditors.firstIndex(where: { Self.normalizedExtension($0.fileExtension) == normalizedExt }) {
            customEditors[index].fileExtension = normalizedExt
            customEditors[index].appPath = trimmedPath
            customEditors[index].appName = resolvedName
        } else {
            customEditors.append(
                CustomEditorMapping(
                    fileExtension: normalizedExt,
                    appPath: trimmedPath,
                    appName: resolvedName
                )
            )
        }
    }

    public func removeCustomEditor(id: UUID) {
        customEditors.removeAll { $0.id == id }
    }

    private func persistCustomEditors() {
        if let data = try? JSONEncoder().encode(customEditors) {
            userDefaults.set(data, forKey: DefaultsKey.customEditors)
        }
    }

    private nonisolated static func normalizedExtension(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while trimmed.hasPrefix(".") {
            trimmed.removeFirst()
        }
        return trimmed
    }

    private nonisolated static func normalizedExtension(fromFilename filename: String) -> String {
        let trimmedName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dotIndex = trimmedName.lastIndex(of: "."), dotIndex != trimmedName.startIndex else {
            return ""
        }
        return String(trimmedName[trimmedName.index(after: dotIndex)...]).lowercased()
    }
}
