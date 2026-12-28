import Foundation

// MARK: - Bounded Thread-Safe LRU Directory Listing Cache

/// Thread-safe bounded LRU directory listing cache keyed by `(profileID, normalizedPath)` with TTL expiration.
public final class DirectoryListingCache: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let profileID: UUID
        let path: String
    }

    private final class Node {
        let key: CacheKey
        var entries: [FileEntry]
        var storedAt: Date
        weak var prev: Node?
        var next: Node?

        init(key: CacheKey, entries: [FileEntry], storedAt: Date) {
            self.key = key
            self.entries = entries
            self.storedAt = storedAt
        }
    }

    public let maxEntries: Int
    public let ttl: TimeInterval

    private let nowProvider: @Sendable () -> Date
    private let lock = NSLock()
    private var map: [CacheKey: Node] = [:]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used

    /// Creates a bounded directory listing cache.
    public init(
        maxEntries: Int = 128,
        ttl: TimeInterval = 60,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.maxEntries = max(1, maxEntries)
        self.ttl = max(0, ttl)
        self.nowProvider = nowProvider
    }

    deinit {
        // Break singly-linked strong `next` chain cleanly on deallocation.
        var current = head
        while let node = current {
            let next = node.next
            node.next = nil
            node.prev = nil
            current = next
        }
    }

    /// Number of currently cached directory entries (including not-yet-pruned expired items).
    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return map.count
    }

    /// Returns cached entries for `(profileID, path)` if present and within TTL, refreshing recency on hit.
    public func entries(for profileID: UUID, path: String) -> [FileEntry]? {
        let key = CacheKey(profileID: profileID, path: RemotePath.normalize(path))
        let now = nowProvider()

        lock.lock()
        defer { lock.unlock() }

        guard let node = map[key] else { return nil }
        if now.timeIntervalSince(node.storedAt) >= ttl {
            removeNode(node)
            return nil
        }

        moveToHead(node)
        return node.entries
    }

    /// Stores directory entries for `(profileID, path)`, refreshing TTL and evicting least-recently-used entries when full.
    public func store(_ entries: [FileEntry], for profileID: UUID, path: String) {
        guard ttl > 0 else { return }
        let key = CacheKey(profileID: profileID, path: RemotePath.normalize(path))
        let now = nowProvider()

        lock.lock()
        defer { lock.unlock() }

        if let existing = map[key] {
            existing.entries = entries
            existing.storedAt = now
            moveToHead(existing)
            return
        }

        let node = Node(key: key, entries: entries, storedAt: now)
        map[key] = node
        insertAtHead(node)

        while map.count > maxEntries, let lru = tail {
            removeNode(lru)
        }
    }

    /// Invalidates a single normalized path for `profileID`.
    public func invalidate(profileID: UUID, path: String) {
        let key = CacheKey(profileID: profileID, path: RemotePath.normalize(path))

        lock.lock()
        defer { lock.unlock() }

        if let node = map[key] {
            removeNode(node)
        }
    }

    /// Invalidates the normalized `prefix` directory and all descendant directories for `profileID`.
    public func invalidateSubtree(profileID: UUID, prefix: String) {
        let normalizedPrefix = RemotePath.normalize(prefix)
        let slashPrefix = normalizedPrefix == "/" ? "/" : normalizedPrefix + "/"

        lock.lock()
        defer { lock.unlock() }

        let matchingNodes = map.values.filter { node in
            guard node.key.profileID == profileID else { return false }
            if normalizedPrefix == "/" { return true }
            return node.key.path == normalizedPrefix || node.key.path.hasPrefix(slashPrefix)
        }
        for node in matchingNodes {
            removeNode(node)
        }
    }

    /// Invalidates every cached directory entry belonging to `profileID`.
    public func invalidateAll(for profileID: UUID) {
        lock.lock()
        defer { lock.unlock() }

        let matchingNodes = map.values.filter { $0.key.profileID == profileID }
        for node in matchingNodes {
            removeNode(node)
        }
    }

    /// Removes all cached entries across all profiles.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }

        var current = head
        while let node = current {
            let next = node.next
            node.next = nil
            node.prev = nil
            current = next
        }
        head = nil
        tail = nil
        map.removeAll()
    }

    private func insertAtHead(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func moveToHead(_ node: Node) {
        guard head !== node else { return }
        unlink(node)
        insertAtHead(node)
    }

    private func removeNode(_ node: Node) {
        map.removeValue(forKey: node.key)
        unlink(node)
    }

    private func unlink(_ node: Node) {
        let prev = node.prev
        let next = node.next

        if let prev {
            prev.next = next
        } else {
            head = next
        }

        if let next {
            next.prev = prev
        } else {
            tail = prev
        }

        node.prev = nil
        node.next = nil
    }
}

// MARK: - Inline Rename Helper

/// Utilities for selecting editable filename stems and validating inline rename proposals.
public enum InlineRenameHelper {
    /// Returns the UTF-16 `NSRange` of the editable stem for inline renaming.
    /// - Directories, extensionless files, and single-dot dotfiles (`.gitignore`) select the entire string.
    /// - Files with a non-empty stem and extension (including multi-dot dotfiles like `.env.local`) select the stem before the last `.`.
    public static func editableStemRange(for filename: String, isDirectory: Bool) -> NSRange {
        let fullRange = NSRange(filename.startIndex..<filename.endIndex, in: filename)
        guard !isDirectory, !filename.isEmpty else {
            return fullRange
        }
        guard let lastDot = filename.lastIndex(of: "."),
              lastDot > filename.startIndex,
              filename.index(after: lastDot) < filename.endIndex else {
            return fullRange
        }
        return NSRange(filename.startIndex..<lastDot, in: filename)
    }

    /// Trims and validates a proposed filename; returns `nil` if invalid or unchanged from `original`.
    public static func validateRenamedName(_ proposed: String, original: String) -> String? {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            return nil
        }
        guard !trimmed.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" || $0 == "\n" || $0 == "\r" }) else {
            return nil
        }
        guard trimmed != original else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Type-Ahead File List Matcher

/// Stateful type-ahead matcher with a rolling buffer, timeout reset, prefix-over-substring priority,
/// case/diacritic insensitivity, and wrap-around search after the current selection.
public final class TypeAheadMatcher: @unchecked Sendable {
    public let timeout: TimeInterval

    private let nowProvider: @Sendable () -> Date
    private let lock = NSLock()
    private var buffer: String = ""
    private var lastInputDate: Date?

    /// Creates a type-ahead matcher with the given buffer reset timeout and clock provider.
    public init(
        timeout: TimeInterval = 1.0,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.timeout = max(0, timeout)
        self.nowProvider = nowProvider
    }

    /// Current buffered query string (empty if never typed or reset).
    public var currentBuffer: String {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    /// Clears the accumulated type-ahead buffer.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        buffer = ""
        lastInputDate = nil
    }

    /// Appends `input` (resetting if `timeout` has elapsed) and returns the best matching index in `names`,
    /// preferring prefix matches over substring matches and wrapping around after `currentSelectionIndex`.
    public func matchIndex(
        forInput input: String,
        in names: [String],
        currentSelectionIndex: Int? = nil
    ) -> Int? {
        guard !input.isEmpty else { return nil }

        let now = nowProvider()
        let query: String

        lock.lock()
        if let last = lastInputDate, now.timeIntervalSince(last) >= timeout {
            buffer = ""
        }
        buffer.append(input)
        lastInputDate = now
        query = buffer
        lock.unlock()

        guard !names.isEmpty else { return nil }

        let count = names.count
        let startIndex: Int
        if let current = currentSelectionIndex, current >= 0, current < count {
            startIndex = query.count > 1 ? current : (current + 1) % count
        } else {
            startIndex = 0
        }

        let orderedIndices = (startIndex..<count).map { $0 } + (0..<startIndex).map { $0 }
        let prefixOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
        let substringOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        for idx in orderedIndices {
            if names[idx].range(of: query, options: prefixOptions) != nil {
                return idx
            }
        }
        for idx in orderedIndices {
            if names[idx].range(of: query, options: substringOptions) != nil {
                return idx
            }
        }
        return nil
    }

    /// Convenience overload matching against `FileEntry` names.
    public func matchIndex(
        forInput input: String,
        in entries: [FileEntry],
        currentSelectionIndex: Int? = nil
    ) -> Int? {
        matchIndex(forInput: input, in: entries.map(\.name), currentSelectionIndex: currentSelectionIndex)
    }
}
