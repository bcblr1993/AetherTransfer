import Foundation
import Testing
@testable import AetherTransferCore

private func makeSearchTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("aether-search-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private actor RemoteCallCounter {
    private var visited: [String] = []
    func record(_ path: String) { visited.append(path) }
    func allVisited() -> [String] { visited }
}

@Suite("Recursive Search Engine Tests")
struct RecursiveSearchTests {
    // MARK: - Pattern Matcher Unit Tests

    @Test("Glob patterns support * and ? wildcards and substring matching otherwise")
    func globAndSubstringMatching() {
        #expect(RecursiveSearchEngine.matches(query: "*.swift", name: "RecursiveSearchEngine.swift"))
        #expect(RecursiveSearchEngine.matches(query: "*.swift", name: "App.SWIFT", caseSensitive: false))
        #expect(!RecursiveSearchEngine.matches(query: "*.swift", name: "App.SWIFT", caseSensitive: true))
        #expect(!RecursiveSearchEngine.matches(query: "*.swift", name: "App.swift.bak"))

        #expect(RecursiveSearchEngine.matches(query: "foo?bar", name: "fooxbar"))
        #expect(RecursiveSearchEngine.matches(query: "foo?bar", name: "foo1bar"))
        #expect(!RecursiveSearchEngine.matches(query: "foo?bar", name: "foobar"))
        #expect(!RecursiveSearchEngine.matches(query: "foo?bar", name: "fooxybar"))
        #expect(!RecursiveSearchEngine.matches(query: "foo?bar", name: "zfooxbarz"))

        // Substring matching when no wildcard is present
        #expect(RecursiveSearchEngine.matches(query: "Engine", name: "RecursiveSearchEngine.swift"))
        #expect(RecursiveSearchEngine.matches(query: "engine", name: "RecursiveSearchEngine.swift", caseSensitive: false))
        #expect(!RecursiveSearchEngine.matches(query: "engine", name: "RecursiveSearchEngine.swift", caseSensitive: true))

        // Empty query matches everything
        #expect(RecursiveSearchEngine.matches(query: "", name: "anything.bin"))

        // Path-based glob matching when query contains slash
        #expect(RecursiveSearchEngine.matches(query: "Sources/*.swift", name: "App.swift", relativePath: "Sources/App.swift"))
        #expect(!RecursiveSearchEngine.matches(query: "Sources/*.swift", name: "App.swift", relativePath: "Tests/App.swift"))
    }

    // MARK: - Local Search Tests

    @Test("searchLocal filters by glob, substring, case sensitivity, and directory toggle")
    func localSearchGlobSubstringAndCaseSensitivity() async throws {
        let root = try makeSearchTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("Sources", isDirectory: true)
        let nested = sub.appendingPathComponent("Core", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        try Data("swift".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try Data("foo".utf8).write(to: sub.appendingPathComponent("fooxbar"))
        try Data("FOO".utf8).write(to: sub.appendingPathComponent("FooYBar"))
        try Data("nested".utf8).write(to: nested.appendingPathComponent("Engine.SWIFT"))
        try Data("readme".utf8).write(to: nested.appendingPathComponent("README.md"))

        // Glob *.swift (case-insensitive)
        var swiftResults: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "*.swift", caseSensitive: false)
        ) {
            swiftResults.append(item)
        }
        #expect(Set(swiftResults.map(\.relativePath)) == ["Package.swift", "Sources/Core/Engine.SWIFT"])
        #expect(swiftResults.allSatisfy { !$0.isRemote })

        // Glob *.swift (case-sensitive)
        var sensitiveSwift: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "*.swift", caseSensitive: true)
        ) {
            sensitiveSwift.append(item)
        }
        #expect(sensitiveSwift.map(\.relativePath) == ["Package.swift"])

        // Glob foo?bar (case-sensitive vs insensitive)
        var insensitiveQ: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "foo?bar", caseSensitive: false)
        ) {
            insensitiveQ.append(item)
        }
        #expect(Set(insensitiveQ.map(\.relativePath)) == ["Sources/fooxbar", "Sources/FooYBar"])

        var sensitiveQ: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "foo?bar", caseSensitive: true)
        ) {
            sensitiveQ.append(item)
        }
        #expect(sensitiveQ.map(\.relativePath) == ["Sources/fooxbar"])

        // Substring query matching directory vs file with includeDirectories toggle
        var withDirs: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "Core", caseSensitive: true, includeDirectories: true)
        ) {
            withDirs.append(item)
        }
        #expect(withDirs.map(\.relativePath) == ["Sources/Core"])

        var withoutDirs: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "Engine", caseSensitive: false, includeDirectories: false)
        ) {
            withoutDirs.append(item)
        }
        #expect(withoutDirs.map(\.relativePath) == ["Sources/Core/Engine.SWIFT"])
    }

    @Test("searchLocal filters by minBytes, maxBytes, modifiedWithinSeconds, and hidden files")
    func localSearchSizeDateAndHiddenFilters() async throws {
        let root = try makeSearchTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("bucket", isDirectory: true)
        let hiddenDir = root.appendingPathComponent(".secret", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        let tiny = root.appendingPathComponent("tiny.bin")
        let medium = sub.appendingPathComponent("medium.bin")
        let huge = sub.appendingPathComponent("huge.bin")
        let oldRecentSize = sub.appendingPathComponent("old.bin")
        let hiddenFile = hiddenDir.appendingPathComponent("token.txt")
        let dotFile = root.appendingPathComponent(".env")

        try Data(repeating: 0x41, count: 10).write(to: tiny)
        try Data(repeating: 0x42, count: 250).write(to: medium)
        try Data(repeating: 0x43, count: 2000).write(to: huge)
        try Data(repeating: 0x44, count: 300).write(to: oldRecentSize)
        try Data("secret".utf8).write(to: hiddenFile)
        try Data("env".utf8).write(to: dotFile)

        // Set old modification date (2 hours ago) on old.bin and tiny.bin
        let twoHoursAgo = Date().addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: oldRecentSize.path)
        try FileManager.default.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: tiny.path)

        // minBytes / maxBytes should exclude directories and out-of-range files
        var sized: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", includeDirectories: true, minBytes: 100, maxBytes: 500)
        ) {
            sized.append(item)
        }
        #expect(Set(sized.map(\.relativePath)) == ["bucket/medium.bin", "bucket/old.bin"])

        // modifiedWithinSeconds should exclude files older than 600s
        var recent: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(
                query: "*.bin",
                includeDirectories: false,
                modifiedWithinSeconds: 600
            )
        ) {
            recent.append(item)
        }
        #expect(Set(recent.map(\.relativePath)) == ["bucket/medium.bin", "bucket/huge.bin"])

        // Hidden items excluded by default, included when includeHidden = true
        var noHidden: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", includeHidden: false)
        ) {
            noHidden.append(item)
        }
        #expect(!noHidden.contains(where: { $0.relativePath.contains(".env") || $0.relativePath.contains(".secret") }))

        var withHidden: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", includeHidden: true)
        ) {
            withHidden.append(item)
        }
        let hiddenRelPaths = Set(withHidden.map(\.relativePath))
        #expect(hiddenRelPaths.contains(".env"))
        #expect(hiddenRelPaths.contains(".secret"))
        #expect(hiddenRelPaths.contains(".secret/token.txt"))
    }

    @Test("searchLocal enforces maxDepth and maxResults in breadth-first order")
    func localSearchMaxDepthAndMaxResults() async throws {
        let root = try makeSearchTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let d1 = root.appendingPathComponent("d1", isDirectory: true)
        let d2 = d1.appendingPathComponent("d2", isDirectory: true)
        let d3 = d2.appendingPathComponent("d3", isDirectory: true)
        try FileManager.default.createDirectory(at: d3, withIntermediateDirectories: true)

        try Data("0".utf8).write(to: root.appendingPathComponent("top.txt"))
        try Data("1".utf8).write(to: d1.appendingPathComponent("mid.txt"))
        try Data("2".utf8).write(to: d2.appendingPathComponent("deep.txt"))
        try Data("3".utf8).write(to: d3.appendingPathComponent("too_deep.txt"))

        // maxDepth = 0 yields nothing
        var depth0: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", maxDepth: 0)
        ) {
            depth0.append(item)
        }
        #expect(depth0.isEmpty)

        // maxDepth = 1 yields only direct children of root
        var depth1: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", maxDepth: 1)
        ) {
            depth1.append(item)
        }
        #expect(Set(depth1.map(\.relativePath)) == ["d1", "top.txt"])

        // maxDepth = 2 includes d1/d2 and d1/mid.txt, but not d1/d2/deep.txt
        var depth2: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", maxDepth: 2)
        ) {
            depth2.append(item)
        }
        #expect(Set(depth2.map(\.relativePath)) == ["d1", "top.txt", "d1/d2", "d1/mid.txt"])

        // maxResults caps output
        var capped: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "", maxDepth: 10, maxResults: 3)
        ) {
            capped.append(item)
        }
        #expect(capped.count == 3)
        // First level items come before deeper levels due to BFS
        #expect(capped[0].relativePath == "d1" || capped[0].relativePath == "top.txt")
        #expect(capped[1].relativePath == "d1" || capped[1].relativePath == "top.txt")
    }

    @Test("searchLocal terminates cleanly when directory symlinks form loops")
    func localSearchSymlinkLoopTermination() async throws {
        let root = try makeSearchTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("dirA", isDirectory: true)
        let dirB = root.appendingPathComponent("dirB", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        try Data("hello".utf8).write(to: dirA.appendingPathComponent("target.txt"))

        // Self-loop back to root and mutual loop between dirA <-> dirB
        try FileManager.default.createSymbolicLink(
            at: dirA.appendingPathComponent("loop_to_root"),
            withDestinationURL: root
        )
        try FileManager.default.createSymbolicLink(
            at: dirA.appendingPathComponent("to_b"),
            withDestinationURL: dirB
        )
        try FileManager.default.createSymbolicLink(
            at: dirB.appendingPathComponent("to_a"),
            withDestinationURL: dirA
        )

        var results: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchLocal(
            rootPath: root.path,
            criteria: SearchCriteria(query: "*.txt", includeDirectories: false, maxDepth: 50, maxResults: 100)
        ) {
            results.append(item)
        }

        // target.txt is discovered once via dirA (before dirB -> to_a -> dirA is visited, or via whichever BFS hits first)
        #expect(results.count == 1)
        #expect(results.first?.entry.name == "target.txt")
        #expect(Set(results.map(\.id)).count == 1)
    }

    @Test("searchLocal and searchRemote honor task cancellation")
    func taskCancellationStopsTraversal() async throws {
        let root = try makeSearchTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        for i in 0..<25 {
            let sub = root.appendingPathComponent("dir_\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data("item \(i)".utf8).write(to: sub.appendingPathComponent("file_\(i).txt"))
        }

        let localTask = Task { () -> Int in
            var count = 0
            for try await _ in RecursiveSearchEngine.searchLocal(
                rootPath: root.path,
                criteria: SearchCriteria(query: "*.txt", includeDirectories: false, maxResults: 500)
            ) {
                count += 1
                if count == 2 {
                    break
                }
            }
            return count
        }
        let earlyBreakCount = try await localTask.value
        #expect(earlyBreakCount == 2)

        // Explicit Task cancellation during slow remote listing
        let counter = RemoteCallCounter()
        let remoteTask = Task { () -> [SearchResultItem] in
            var collected: [SearchResultItem] = []
            for try await item in RecursiveSearchEngine.searchRemote(
                rootPath: "/srv",
                criteria: SearchCriteria(query: "", maxDepth: 10),
                listDirectory: { path in
                    await counter.record(path)
                    if path == "/srv" {
                        return [
                            FileEntry(name: "a.txt", path: "/srv/a.txt", isDirectory: false, size: 10),
                            FileEntry(name: "slow", path: "/srv/slow", isDirectory: true)
                        ]
                    }
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    return [FileEntry(name: "never.txt", path: "/srv/slow/never.txt", isDirectory: false)]
                }
            ) {
                collected.append(item)
            }
            return collected
        }

        // Give the remote search a brief moment to emit a.txt and suspend inside /srv/slow
        try await Task.sleep(nanoseconds: 100_000_000)
        remoteTask.cancel()

        do {
            let result = try await remoteTask.value
            // If loop exited without throwing after receiving partial items, verify it did not emit "never.txt"
            #expect(!result.contains(where: { $0.entry.name == "never.txt" }))
        } catch is CancellationError {
            // Expected cancellation termination
        }

        let visited = await counter.allVisited()
        #expect(visited.contains("/srv"))
    }

    // MARK: - Remote Search Tests

    @Test("searchRemote performs BFS, skips dot entries, prevents path loops, and caps depth/results")
    func remoteSearchBFSAndLoopProtection() async throws {
        let counter = RemoteCallCounter()
        let now = Date()
        let old = now.addingTimeInterval(-3600)

        let tree: [String: [FileEntry]] = [
            "/app": [
                FileEntry(name: ".", path: "/app/.", isDirectory: true),
                FileEntry(name: "..", path: "/app/..", isDirectory: true),
                FileEntry(name: ".git", path: "/app/.git", isDirectory: true),
                FileEntry(name: "Package.swift", path: "/app/Package.swift", isDirectory: false, size: 420, modified: now),
                FileEntry(name: "Sources", path: "/app/Sources", isDirectory: true, modified: now),
                FileEntry(name: "loop", path: "/app", isDirectory: true, isSymbolicLink: true)
            ],
            "/app/.git": [
                FileEntry(name: "config", path: "/app/.git/config", isDirectory: false, size: 100, modified: now)
            ],
            "/app/Sources": [
                FileEntry(name: "Main.swift", path: "/app/Sources/Main.swift", isDirectory: false, size: 1200, modified: now),
                FileEntry(name: "Old.swift", path: "/app/Sources/Old.swift", isDirectory: false, size: 800, modified: old),
                FileEntry(name: "Deep", path: "/app/Sources/Deep", isDirectory: true)
            ],
            "/app/Sources/Deep": [
                FileEntry(name: "Hidden.swift", path: "/app/Sources/Deep/Hidden.swift", isDirectory: false, size: 300, modified: now)
            ]
        ]

        var results: [SearchResultItem] = []
        for try await item in RecursiveSearchEngine.searchRemote(
            rootPath: "/app/",
            criteria: SearchCriteria(
                query: "*.swift",
                includeDirectories: false,
                includeHidden: false,
                modifiedWithinSeconds: 600,
                maxDepth: 2,
                maxResults: 10
            ),
            listDirectory: { path in
                await counter.record(path)
                return tree[path] ?? []
            }
        ) {
            results.append(item)
        }

        // maxDepth: 2 reaches /app/Sources/*.swift (depth 2) and excludes /app/Sources/Deep/Hidden.swift (depth 3)
        // Old.swift is excluded by modifiedWithinSeconds; .git is skipped by includeHidden: false; loop -> /app is skipped
        #expect(results.map(\.relativePath) == ["Package.swift", "Sources/Main.swift"])
        #expect(results.allSatisfy { $0.isRemote })
        #expect(results[0].parentPath == "/app")
        #expect(results[1].parentPath == "/app/Sources")

        let visited = await counter.allVisited()
        #expect(visited == ["/app", "/app/Sources"])
    }
}
