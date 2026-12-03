import Darwin
import Foundation

/// Filter and traversal options for local and remote recursive file searches.
public struct SearchCriteria: Hashable, Sendable {
    public var query: String
    public var caseSensitive: Bool
    public var includeDirectories: Bool
    public var includeHidden: Bool
    public var minBytes: Int64?
    public var maxBytes: Int64?
    public var modifiedWithinSeconds: TimeInterval?
    public var maxDepth: Int
    public var maxResults: Int

    public init(
        query: String = "",
        caseSensitive: Bool = false,
        includeDirectories: Bool = true,
        includeHidden: Bool = false,
        minBytes: Int64? = nil,
        maxBytes: Int64? = nil,
        modifiedWithinSeconds: TimeInterval? = nil,
        maxDepth: Int = 10,
        maxResults: Int = 500
    ) {
        self.query = query
        self.caseSensitive = caseSensitive
        self.includeDirectories = includeDirectories
        self.includeHidden = includeHidden
        self.minBytes = minBytes
        self.maxBytes = maxBytes
        self.modifiedWithinSeconds = modifiedWithinSeconds
        self.maxDepth = maxDepth
        self.maxResults = maxResults
    }
}

/// A single matched item produced by `RecursiveSearchEngine`.
public struct SearchResultItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let entry: FileEntry
    public let parentPath: String
    public let relativePath: String
    public let isRemote: Bool

    public init(
        id: String,
        entry: FileEntry,
        parentPath: String,
        relativePath: String,
        isRemote: Bool
    ) {
        self.id = id
        self.entry = entry
        self.parentPath = parentPath
        self.relativePath = relativePath
        self.isRemote = isRemote
    }
}

/// Performs cancellable, breadth-first recursive searches across local and remote directory trees.
public enum RecursiveSearchEngine {
    /// Matches a query against an entry name or relative path.
    ///
    /// Uses wildcard glob semantics (`*` and `?`) when `query` contains `*` or `?`;
    /// otherwise performs a substring match. An empty query matches everything.
    public static func matches(
        query: String,
        name: String,
        relativePath: String = "",
        caseSensitive: Bool = false
    ) -> Bool {
        guard !query.isEmpty else { return true }

        let useRelativePath = query.contains("/")
        let normalizedQuery = useRelativePath ? stripLeadingSlash(query) : query
        let rawTarget = useRelativePath ? stripLeadingSlash(relativePath.isEmpty ? name : relativePath) : name

        if normalizedQuery.contains("*") || normalizedQuery.contains("?") {
            return globMatch(pattern: normalizedQuery, text: rawTarget, caseSensitive: caseSensitive)
        }

        if caseSensitive {
            return rawTarget.contains(normalizedQuery)
        }
        return rawTarget.range(of: normalizedQuery, options: .caseInsensitive) != nil
    }

    /// Evaluates full `SearchCriteria` against a candidate `FileEntry`.
    public static func matchesCriteria(
        entry: FileEntry,
        relativePath: String,
        criteria: SearchCriteria,
        referenceDate: Date = Date()
    ) -> Bool {
        if !criteria.includeHidden && entry.name.hasPrefix(".") {
            return false
        }

        if entry.isDirectory {
            if !criteria.includeDirectories {
                return false
            }
            // Directories do not have meaningful file byte sizes.
            if criteria.minBytes != nil || criteria.maxBytes != nil {
                return false
            }
        } else {
            if let minBytes = criteria.minBytes, entry.size < minBytes {
                return false
            }
            if let maxBytes = criteria.maxBytes, entry.size > maxBytes {
                return false
            }
        }

        if let withinSeconds = criteria.modifiedWithinSeconds {
            guard let modified = entry.modified else {
                return false
            }
            let cutoff = referenceDate.addingTimeInterval(-max(0, withinSeconds))
            if modified < cutoff {
                return false
            }
        }

        return matches(
            query: criteria.query,
            name: entry.name,
            relativePath: relativePath,
            caseSensitive: criteria.caseSensitive
        )
    }

    /// Matches a wildcard glob pattern (`*` for zero or more characters, `?` for any single character).
    public static func globMatch(pattern: String, text: String, caseSensitive: Bool = false) -> Bool {
        let pChars = Array(caseSensitive ? pattern : pattern.lowercased())
        let tChars = Array(caseSensitive ? text : text.lowercased())

        var pIdx = 0
        var tIdx = 0
        var starIdx: Int?
        var matchIdx = 0

        while tIdx < tChars.count {
            if pIdx < pChars.count && (pChars[pIdx] == "?" || pChars[pIdx] == tChars[tIdx]) {
                pIdx += 1
                tIdx += 1
            } else if pIdx < pChars.count && pChars[pIdx] == "*" {
                starIdx = pIdx
                matchIdx = tIdx
                pIdx += 1
            } else if let sIdx = starIdx {
                pIdx = sIdx + 1
                matchIdx += 1
                tIdx = matchIdx
            } else {
                return false
            }
        }

        while pIdx < pChars.count && pChars[pIdx] == "*" {
            pIdx += 1
        }
        return pIdx == pChars.count
    }

    /// Streams matching local filesystem items under `rootPath` using breadth-first traversal.
    public static func searchLocal(
        rootPath: String,
        criteria: SearchCriteria
    ) -> AsyncThrowingStream<SearchResultItem, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    try runLocalSearch(
                        rootPath: rootPath,
                        criteria: criteria,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                worker.cancel()
            }
        }
    }

    /// Streams matching remote items under `rootPath` using breadth-first traversal over `listDirectory`.
    public static func searchRemote(
        rootPath: String,
        criteria: SearchCriteria,
        listDirectory: @escaping @Sendable (String) async throws -> [FileEntry]
    ) -> AsyncThrowingStream<SearchResultItem, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    try await runRemoteSearch(
                        rootPath: rootPath,
                        criteria: criteria,
                        listDirectory: listDirectory,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                worker.cancel()
            }
        }
    }

    // MARK: - Private Traversal Helpers

    private static func runLocalSearch(
        rootPath: String,
        criteria: SearchCriteria,
        continuation: AsyncThrowingStream<SearchResultItem, Error>.Continuation
    ) throws {
        try Task.checkCancellation()

        let fileManager = FileManager()
        let rootURL = URL(fileURLWithPath: rootPath)
        var isRootDir: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isRootDir) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: rootPath])
        }
        guard isRootDir.boolValue else {
            throw POSIXError(.ENOTDIR)
        }

        guard criteria.maxDepth > 0, criteria.maxResults > 0 else {
            return
        }

        let referenceDate = Date()
        let rootCanonical = canonicalRealPath(rootURL.path) ?? rootURL.standardizedFileURL.path
        var visitedRealPaths: Set<String> = [rootCanonical]

        struct LocalQueueNode {
            let url: URL
            let canonicalDirPath: String
            let relativePrefix: String
            let depth: Int
        }

        var queue: [LocalQueueNode] = [
            LocalQueueNode(
                url: rootURL,
                canonicalDirPath: rootCanonical,
                relativePrefix: "",
                depth: 0
            )
        ]
        var queueIndex = 0
        var emittedCount = 0

        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let enumOptions: FileManager.DirectoryEnumerationOptions = criteria.includeHidden ? [] : [.skipsHiddenFiles]

        while queueIndex < queue.count {
            try Task.checkCancellation()

            let current = queue[queueIndex]
            queueIndex += 1

            let childURLs: [URL]
            do {
                childURLs = try fileManager.contentsOfDirectory(
                    at: current.url,
                    includingPropertiesForKeys: resourceKeys,
                    options: enumOptions
                )
            } catch {
                if current.depth == 0 {
                    throw error
                }
                continue
            }

            let sortedChildren = childURLs.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }

            for childURL in sortedChildren {
                try Task.checkCancellation()

                let name = childURL.lastPathComponent
                if name.isEmpty || name == "." || name == ".." {
                    continue
                }

                let values = try? childURL.resourceValues(forKeys: Set(resourceKeys))
                let isHidden = name.hasPrefix(".") || (values?.isHidden == true)
                if !criteria.includeHidden && isHidden {
                    continue
                }

                let isSymLink = values?.isSymbolicLink == true
                let isDir: Bool
                if isSymLink {
                    var targetIsDir: ObjCBool = false
                    let targetExists = fileManager.fileExists(atPath: childURL.path, isDirectory: &targetIsDir)
                    isDir = targetExists && targetIsDir.boolValue
                } else {
                    isDir = values?.isDirectory == true
                }

                let size = Int64(values?.fileSize ?? 0)
                let modified = values?.contentModificationDate

                let relativePath = current.relativePrefix.isEmpty ? name : "\(current.relativePrefix)/\(name)"
                let canonicalItemID = current.canonicalDirPath == "/"
                    ? "/\(name)"
                    : "\(current.canonicalDirPath)/\(name)"

                let entry = FileEntry(
                    name: name,
                    path: childURL.path,
                    isDirectory: isDir,
                    isSymbolicLink: isSymLink,
                    size: size,
                    modified: modified
                )

                if matchesCriteria(
                    entry: entry,
                    relativePath: relativePath,
                    criteria: criteria,
                    referenceDate: referenceDate
                ) {
                    let item = SearchResultItem(
                        id: canonicalItemID,
                        entry: entry,
                        parentPath: current.url.path,
                        relativePath: relativePath,
                        isRemote: false
                    )
                    continuation.yield(item)
                    emittedCount += 1
                    if emittedCount >= criteria.maxResults {
                        return
                    }
                }

                if isDir, current.depth + 1 < criteria.maxDepth {
                    if let canonicalChild = canonicalRealPath(childURL.path),
                       visitedRealPaths.insert(canonicalChild).inserted {
                        queue.append(
                            LocalQueueNode(
                                url: childURL,
                                canonicalDirPath: canonicalChild,
                                relativePrefix: relativePath,
                                depth: current.depth + 1
                            )
                        )
                    }
                }
            }
        }
    }

    private static func runRemoteSearch(
        rootPath: String,
        criteria: SearchCriteria,
        listDirectory: @escaping @Sendable (String) async throws -> [FileEntry],
        continuation: AsyncThrowingStream<SearchResultItem, Error>.Continuation
    ) async throws {
        try Task.checkCancellation()
        try RemotePath.validate(rootPath)

        guard criteria.maxDepth > 0, criteria.maxResults > 0 else {
            return
        }

        let referenceDate = Date()
        let normalizedRoot = RemotePath.normalize(rootPath)
        var visitedPaths: Set<String> = [normalizedRoot]

        struct RemoteQueueNode {
            let path: String
            let relativePrefix: String
            let depth: Int
        }

        var queue: [RemoteQueueNode] = [
            RemoteQueueNode(path: normalizedRoot, relativePrefix: "", depth: 0)
        ]
        var queueIndex = 0
        var emittedCount = 0

        while queueIndex < queue.count {
            try Task.checkCancellation()

            let current = queue[queueIndex]
            queueIndex += 1

            let entries = try await listDirectory(current.path)
            try Task.checkCancellation()

            for entry in entries {
                try Task.checkCancellation()

                if entry.name.isEmpty || entry.name == "." || entry.name == ".." {
                    continue
                }
                if !criteria.includeHidden && entry.name.hasPrefix(".") {
                    continue
                }

                let childPath: String
                if let joined = try? RemotePath.join(current.path, entry.name) {
                    childPath = joined
                } else {
                    childPath = RemotePath.normalize(entry.path)
                }

                let relativePath = current.relativePrefix.isEmpty
                    ? entry.name
                    : "\(current.relativePrefix)/\(entry.name)"

                if matchesCriteria(
                    entry: entry,
                    relativePath: relativePath,
                    criteria: criteria,
                    referenceDate: referenceDate
                ) {
                    let item = SearchResultItem(
                        id: childPath,
                        entry: entry,
                        parentPath: current.path,
                        relativePath: relativePath,
                        isRemote: true
                    )
                    continuation.yield(item)
                    emittedCount += 1
                    if emittedCount >= criteria.maxResults {
                        return
                    }
                }

                if entry.isDirectory, current.depth + 1 < criteria.maxDepth {
                    let targetPath = entry.isSymbolicLink && entry.path.hasPrefix("/")
                        ? RemotePath.normalize(entry.path)
                        : childPath
                    if !visitedPaths.contains(targetPath), visitedPaths.insert(childPath).inserted {
                        visitedPaths.insert(targetPath)
                        queue.append(
                            RemoteQueueNode(
                                path: childPath,
                                relativePrefix: relativePath,
                                depth: current.depth + 1
                            )
                        )
                    }
                }
            }
        }
    }

    private static func canonicalRealPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func stripLeadingSlash(_ value: String) -> String {
        var result = value
        while result.hasPrefix("/") {
            result.removeFirst()
        }
        return result
    }
}
