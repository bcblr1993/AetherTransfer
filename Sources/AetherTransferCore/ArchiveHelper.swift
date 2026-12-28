import Foundation

public enum ArchiveError: Error, LocalizedError, Sendable {
    case compressionFailed(String)
    case extractionFailed(String)
    case unsafeArchive(String)
    case emptySource

    public var errorDescription: String? {
        switch self {
        case .compressionFailed(let msg):
            return L10n.tr("压缩文件失败：\(msg)", "Archive compression failed: \(msg)")
        case .extractionFailed(let msg):
            return L10n.tr("解压文件失败：\(msg)", "Archive extraction failed: \(msg)")
        case .unsafeArchive(let msg):
            return L10n.tr("压缩包包含不安全的路径或符号链接：\(msg)", "Unsafe archive entry rejected: \(msg)")
        case .emptySource:
            return L10n.tr("未指定需要压缩的文件。", "No source files specified for archiving.")
        }
    }
}

public enum ArchiveHelper {
    public static func createZip(from sourceURLs: [URL], destinationZipURL: URL) throws {
        guard !sourceURLs.isEmpty else { throw ArchiveError.emptySource }

        let destDir = destinationZipURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let tempZipURL = destDir.appendingPathComponent(".aethertransfer-zip-\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: tempZipURL) }

        if sourceURLs.count == 1, let singleURL = sourceURLs.first {
            // Single file or directory: preserve root
            let (status, _, stderr) = try runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", singleURL.path, tempZipURL.path]
            )
            if status != 0 {
                throw ArchiveError.compressionFailed(stderr.isEmpty ? "ditto exit \(status)" : stderr)
            }
        } else {
            // Multiple items: stage into a temporary directory
            let stageDir = FileManager.default.temporaryDirectory.appendingPathComponent("aether-stage-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stageDir) }

            var usedNames: [String] = []
            for url in sourceURLs {
                let unique = RemotePath.uniqueName(for: url.lastPathComponent, existingNames: usedNames)
                usedNames.append(unique)
                let target = stageDir.appendingPathComponent(unique)
                try FileManager.default.copyItem(at: url, to: target)
            }

            let (status, _, stderr) = try runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", stageDir.path, tempZipURL.path]
            )
            if status != 0 {
                throw ArchiveError.compressionFailed(stderr.isEmpty ? "ditto exit \(status)" : stderr)
            }
        }

        try LocalFileCommit.commitSync(tempZipURL, to: destinationZipURL, overwrite: true)
    }

    /// Safely extracts a ZIP archive off the main thread after pre-scanning entries to block Zip-Slip and symlink escapes.
    public static func extractZip(at zipURL: URL, to destinationDir: URL) async throws -> [URL] {
        try Task.checkCancellation()
        let task = Task.detached { () -> [URL] in
            try Task.checkCancellation()
            guard FileManager.default.fileExists(atPath: zipURL.path) else {
                throw ArchiveError.extractionFailed("Archive not found: \(zipURL.lastPathComponent)")
            }

            let entryNames = try listZipEntryNames(at: zipURL)
            try validateNoUnsafeFileModes(at: zipURL)

            let standardizedDest = destinationDir.standardizedFileURL
            let destPrefix = standardizedDest.path.hasSuffix("/") ? standardizedDest.path : standardizedDest.path + "/"

            var topLevelOrder: [String] = []
            var seenTopLevel = Set<String>()

            for rawEntry in entryNames {
                try Task.checkCancellation()
                try validateZipEntryPath(rawEntry, destinationURL: standardizedDest, destinationPrefix: destPrefix)

                let trimmedSlashes = rawEntry.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if let firstComponent = trimmedSlashes.split(separator: "/").first {
                    let top = String(firstComponent)
                    if !top.isEmpty && top != "__MACOSX" && seenTopLevel.insert(top).inserted {
                        topLevelOrder.append(top)
                    }
                }
            }

            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: standardizedDest, withIntermediateDirectories: true)

            let (status, _, stderr) = try runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", zipURL.path, standardizedDest.path]
            )
            if status != 0 {
                throw ArchiveError.extractionFailed(stderr.isEmpty ? "ditto exit \(status)" : stderr)
            }

            let fm = FileManager.default
            return topLevelOrder.compactMap { name in
                let candidate = standardizedDest.appendingPathComponent(name)
                return fm.fileExists(atPath: candidate.path) ? candidate : nil
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func escapedUnzipArchivePath(_ path: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(path.count + 8)
        for ch in path {
            switch ch {
            case "[", "*", "?":
                escaped.append("[")
                escaped.append(ch)
                escaped.append("]")
            default:
                escaped.append(ch)
            }
        }
        return escaped
    }

    private static func listZipEntryNames(at zipURL: URL) throws -> [String] {
        let escapedPath = escapedUnzipArchivePath(zipURL.path)
        let (status, stdout, stderr) = try runProcess(executable: "/usr/bin/unzip", arguments: ["-Z1", escapedPath])
        guard status == 0 else {
            let detail = stderr.isEmpty ? "unzip -Z1 exit \(status)" : stderr
            throw ArchiveError.extractionFailed(detail)
        }
        return stdout
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty }
    }

    private static func validateNoUnsafeFileModes(at zipURL: URL) throws {
        let escapedPath = escapedUnzipArchivePath(zipURL.path)
        let (status, stdout, stderr) = try runProcess(executable: "/usr/bin/unzip", arguments: ["-Z", escapedPath])
        guard status == 0 else {
            let detail = stderr.isEmpty ? "unzip -Z exit \(status)" : stderr
            throw ArchiveError.extractionFailed(detail)
        }
        for line in stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("Archive:") || trimmed.hasPrefix("Zip file size:") {
                continue
            }
            // In `unzip -Z` (ZipInfo), POSIX mode starts the entry line (10 chars). Reject symlinks and special nodes.
            if let modeToken = trimmed.split(whereSeparator: { $0.isWhitespace }).first,
               modeToken.count == 10,
               let fileType = modeToken.first,
               fileType != "-" && fileType != "d" {
                throw ArchiveError.unsafeArchive(trimmed)
            }
        }
    }

    private static func validateZipEntryPath(
        _ entry: String,
        destinationURL: URL,
        destinationPrefix: String
    ) throws {
        guard !entry.contains("\0"),
              !entry.hasPrefix("/"),
              !entry.hasPrefix("\\") else {
            throw ArchiveError.unsafeArchive(entry)
        }
        let normalizedSeparators = entry.replacingOccurrences(of: "\\", with: "/")
        let components = normalizedSeparators.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if components.contains("..") {
            throw ArchiveError.unsafeArchive(entry)
        }
        let resolved = destinationURL.appendingPathComponent(normalizedSeparators).standardizedFileURL
        guard resolved.path == destinationURL.path || resolved.path.hasPrefix(destinationPrefix) else {
            throw ArchiveError.unsafeArchive(entry)
        }
    }

    private final class OutputCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()
        private let maxBytes: Int

        init(maxBytes: Int) {
            self.maxBytes = maxBytes
        }

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            guard storage.count < maxBytes else { return }
            let remaining = maxBytes - storage.count
            if chunk.count <= remaining {
                storage.append(chunk)
            } else {
                storage.append(chunk.prefix(remaining))
            }
        }

        func data() -> Data {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    /// Runs a subprocess while concurrently draining stdout/stderr pipes to avoid 64 KiB pipe buffer deadlocks.
    private static func runProcess(
        executable: String,
        arguments: [String],
        maxOutputBytes: Int = 32 * 1024 * 1024
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let outCollector = OutputCollector(maxBytes: maxOutputBytes)
        let errCollector = OutputCollector(maxBytes: 1024 * 1024)
        let readGroup = DispatchGroup()

        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading

        try process.run()
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { readGroup.leave() }
            while true {
                let chunk = (try? outHandle.read(upToCount: 64 * 1024)) ?? Data()
                if chunk.isEmpty { break }
                outCollector.append(chunk)
            }
        }

        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { readGroup.leave() }
            while true {
                let chunk = (try? errHandle.read(upToCount: 64 * 1024)) ?? Data()
                if chunk.isEmpty { break }
                errCollector.append(chunk)
            }
        }

        while process.isRunning {
            if Task.isCancelled {
                process.terminate()
                process.waitUntilExit()
                readGroup.wait()
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        process.waitUntilExit()
        readGroup.wait()

        let stdout = String(data: outCollector.data(), encoding: .utf8) ?? ""
        let stderr = String(data: errCollector.data(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }
}
