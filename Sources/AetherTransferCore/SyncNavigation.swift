import Foundation

public struct SyncNavigationManager: Sendable {
    public var localRoot: String
    public var remoteRoot: String
    public var isEnabled: Bool

    public init(localRoot: String, remoteRoot: String, isEnabled: Bool = false) {
        self.localRoot = localRoot
        self.remoteRoot = remoteRoot
        self.isEnabled = isEnabled
    }

    public mutating func updateRoots(localRoot: String, remoteRoot: String) {
        self.localRoot = localRoot
        self.remoteRoot = remoteRoot
    }

    public func remotePathForLocalNavigation(to newLocalPath: String) -> String? {
        guard isEnabled else { return nil }
        let trimmedLocalRoot = localRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLocalRoot.isEmpty else { return nil }
        let normLocalRoot = (trimmedLocalRoot as NSString).standardizingPath
        let normNewLocal = (newLocalPath as NSString).standardizingPath
        let normRemoteRoot = RemotePath.normalize(remoteRoot)

        if normNewLocal == normLocalRoot {
            return normRemoteRoot
        }
        let localPrefix = normLocalRoot == "/" ? "/" : normLocalRoot + "/"
        guard normNewLocal.hasPrefix(localPrefix) else { return nil }
        let relative = String(normNewLocal.dropFirst(localPrefix.count))
        if relative.isEmpty {
            return normRemoteRoot
        }

        if normRemoteRoot == "/" {
            return "/" + relative
        } else {
            return normRemoteRoot + "/" + relative
        }
    }

    public func localPathForRemoteNavigation(to newRemotePath: String) -> String? {
        guard isEnabled else { return nil }
        let trimmedLocalRoot = localRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLocalRoot.isEmpty else { return nil }
        let normRemoteRoot = RemotePath.normalize(remoteRoot)
        let normNewRemote = RemotePath.normalize(newRemotePath)
        let localURL = URL(fileURLWithPath: trimmedLocalRoot)

        if normNewRemote == normRemoteRoot {
            return localURL.standardizedFileURL.path
        }
        let remotePrefix = normRemoteRoot == "/" ? "/" : normRemoteRoot + "/"
        guard normNewRemote.hasPrefix(remotePrefix) else { return nil }
        let relative = String(normNewRemote.dropFirst(remotePrefix.count))
        if relative.isEmpty {
            return localURL.standardizedFileURL.path
        } else {
            return localURL.appendingPathComponent(relative).standardizedFileURL.path
        }
    }
}
