import Foundation

/// 文件传输冲突策略（对齐 Transmit 5 Downloading / Uploading Files 行为矩阵）。
public enum FileConflictPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case ask
    case replace
    case resume
    case skip
    case keepBoth

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .ask: return L10n.tr("询问", "Ask")
        case .replace: return L10n.tr("替换", "Replace")
        case .resume: return L10n.tr("继续（断点续传）", "Resume")
        case .skip: return L10n.tr("跳过", "Skip")
        case .keepBoth: return L10n.tr("保留两者", "Keep Both")
        }
    }
}

/// 文件夹传输冲突策略（对齐 Transmit 5 Downloading / Uploading Folders 行为矩阵）。
public enum FolderConflictPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case ask
    case replace
    case merge
    case skip

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .ask: return L10n.tr("询问", "Ask")
        case .replace: return L10n.tr("替换", "Replace")
        case .merge: return L10n.tr("合并", "Merge")
        case .skip: return L10n.tr("跳过", "Skip")
        }
    }
}

public enum FileConflictDecision: Equatable, Sendable {
    case ask
    case skip
    case replace(targetName: String)
    case resume(targetName: String)
    case keepBoth(targetName: String)
}

public enum FolderConflictDecision: Equatable, Sendable {
    case ask
    case skip
    case replace
    case merge
}

/// 上传/下载分开配置的 2×2 冲突策略矩阵与出错后继续设置。
public struct TransferConflictMatrix: Codable, Equatable, Sendable {
    public var uploadFile: FileConflictPolicy
    public var uploadFolder: FolderConflictPolicy
    public var downloadFile: FileConflictPolicy
    public var downloadFolder: FolderConflictPolicy
    public var continueAfterError: Bool

    public init(
        uploadFile: FileConflictPolicy = .ask,
        uploadFolder: FolderConflictPolicy = .ask,
        downloadFile: FileConflictPolicy = .ask,
        downloadFolder: FolderConflictPolicy = .ask,
        continueAfterError: Bool = true
    ) {
        self.uploadFile = uploadFile
        self.uploadFolder = uploadFolder
        self.downloadFile = downloadFile
        self.downloadFolder = downloadFolder
        self.continueAfterError = continueAfterError
    }

    public func filePolicy(for direction: TransferDirection) -> FileConflictPolicy {
        switch direction {
        case .upload: return uploadFile
        case .download: return downloadFile
        }
    }

    public func folderPolicy(for direction: TransferDirection) -> FolderConflictPolicy {
        switch direction {
        case .upload: return uploadFolder
        case .download: return downloadFolder
        }
    }

    public static func resolveFileConflict(
        name: String,
        existingNames: [String],
        policy: FileConflictPolicy
    ) -> FileConflictDecision {
        guard existingNames.contains(name) else {
            return .replace(targetName: name)
        }
        switch policy {
        case .ask:
            return .ask
        case .skip:
            return .skip
        case .replace:
            return .replace(targetName: name)
        case .resume:
            return .resume(targetName: name)
        case .keepBoth:
            return .keepBoth(targetName: RemotePath.uniqueName(for: name, existingNames: existingNames))
        }
    }

    public static func resolveFolderConflict(
        name: String,
        existingNames: [String],
        policy: FolderConflictPolicy
    ) -> FolderConflictDecision {
        guard existingNames.contains(name) else {
            return .merge
        }
        switch policy {
        case .ask:
            return .ask
        case .skip:
            return .skip
        case .replace:
            return .replace
        case .merge:
            return .merge
        }
    }
}
