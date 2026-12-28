import Foundation
import CryptoKit
import Darwin

/// Errors produced by `FileDiffEngine`.
public enum FileDiffError: LocalizedError, Sendable, Equatable {
    case fileTooLarge(name: String, byteCount: Int64, limitBytes: Int64)
    case unreadableFile(name: String)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let name, let byteCount, let limitBytes):
            return L10n.tr(
                "文件“\(name)”大小（\(byteCount) 字节）超过对比上限（\(limitBytes) 字节）。",
                "File \"\(name)\" (\(byteCount) bytes) exceeds the comparison limit (\(limitBytes) bytes)."
            )
        case .unreadableFile(let name):
            return L10n.tr(
                "无法读取用于对比的文件“\(name)”。",
                "Unable to read file \"\(name)\" for comparison."
            )
        }
    }
}

/// Classification of a single line in a line-based diff.
public enum FileDiffLineKind: String, Sendable, Equatable, Hashable, Codable {
    case unchanged
    case added
    case removed
}

/// A single row in a line-based diff result.
public struct FileDiffLine: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: Int
    public let kind: FileDiffLineKind
    public let leftLineNumber: Int?
    public let rightLineNumber: Int?
    public let text: String

    public init(
        id: Int,
        kind: FileDiffLineKind,
        leftLineNumber: Int?,
        rightLineNumber: Int?,
        text: String
    ) {
        self.id = id
        self.kind = kind
        self.leftLineNumber = leftLineNumber
        self.rightLineNumber = rightLineNumber
        self.text = text
    }
}

/// Discriminated payload for `FileDiffResult` supporting both text line diffs and binary SHA-256 fallback.
public enum FileDiffContent: Sendable, Equatable, Hashable {
    case text([FileDiffLine])
    case binary(leftSHA256: String, rightSHA256: String, leftBytes: Int64, rightBytes: Int64)
}

/// Result produced by `FileDiffEngine` for two compared files or buffers.
public struct FileDiffResult: Sendable, Equatable, Hashable {
    public let leftName: String
    public let rightName: String
    public let content: FileDiffContent
    public let lines: [FileDiffLine]
    public let addedCount: Int
    public let removedCount: Int
    public let unchangedCount: Int
    public let isIdentical: Bool
    public let isBinary: Bool
    public let leftSHA256: String
    public let rightSHA256: String
    public let leftBytes: Int64
    public let rightBytes: Int64

    public init(
        leftName: String,
        rightName: String,
        content: FileDiffContent,
        leftSHA256: String,
        rightSHA256: String,
        leftBytes: Int64,
        rightBytes: Int64
    ) {
        self.leftName = leftName
        self.rightName = rightName
        self.content = content
        self.leftSHA256 = leftSHA256
        self.rightSHA256 = rightSHA256
        self.leftBytes = leftBytes
        self.rightBytes = rightBytes

        switch content {
        case .text(let diffLines):
            self.lines = diffLines
            var added = 0
            var removed = 0
            var unchanged = 0
            for line in diffLines {
                switch line.kind {
                case .added: added += 1
                case .removed: removed += 1
                case .unchanged: unchanged += 1
                }
            }
            self.addedCount = added
            self.removedCount = removed
            self.unchangedCount = unchanged
            self.isIdentical = (added == 0 && removed == 0)
            self.isBinary = false
        case .binary(let lHash, let rHash, let lSize, let rSize):
            self.lines = []
            self.addedCount = 0
            self.removedCount = 0
            self.unchangedCount = 0
            self.isIdentical = (lSize == rSize && lHash == rHash)
            self.isBinary = true
        }
    }

    public static func binary(
        leftName: String,
        rightName: String,
        leftSHA256: String,
        rightSHA256: String,
        leftBytes: Int64,
        rightBytes: Int64
    ) -> FileDiffResult {
        FileDiffResult(
            leftName: leftName,
            rightName: rightName,
            content: .binary(
                leftSHA256: leftSHA256,
                rightSHA256: rightSHA256,
                leftBytes: leftBytes,
                rightBytes: rightBytes
            ),
            leftSHA256: leftSHA256,
            rightSHA256: rightSHA256,
            leftBytes: leftBytes,
            rightBytes: rightBytes
        )
    }

    /// Exports a standard unified diff patch (`---`/`+++`/`@@` hunks), or an empty string if identical.
    public func unifiedPatch(contextLines: Int = 3) -> String {
        guard !isIdentical else { return "" }
        if isBinary {
            return [
                "--- \(leftName)",
                "+++ \(rightName)",
                "Binary files \(leftName) (\(leftBytes) bytes, sha256:\(leftSHA256)) and \(rightName) (\(rightBytes) bytes, sha256:\(rightSHA256)) differ"
            ].joined(separator: "\n") + "\n"
        }

        let context = max(0, contextLines)
        let changeIndices = lines.indices.filter { lines[$0].kind != .unchanged }
        guard !changeIndices.isEmpty else { return "" }

        var hunks: [Range<Int>] = []
        var hunkStart = max(0, changeIndices[0] - context)
        var hunkEnd = min(lines.count, changeIndices[0] + context + 1)

        for idx in changeIndices.dropFirst() {
            let nextStart = max(0, idx - context)
            let nextEnd = min(lines.count, idx + context + 1)
            if nextStart <= hunkEnd {
                hunkEnd = max(hunkEnd, nextEnd)
            } else {
                hunks.append(hunkStart..<hunkEnd)
                hunkStart = nextStart
                hunkEnd = nextEnd
            }
        }
        hunks.append(hunkStart..<hunkEnd)

        var output: [String] = [
            "--- \(leftName)",
            "+++ \(rightName)"
        ]

        for range in hunks {
            let slice = Array(lines[range])
            var leftCount = 0
            var rightCount = 0
            var firstLeft: Int?
            var firstRight: Int?

            for row in slice {
                switch row.kind {
                case .unchanged:
                    leftCount += 1
                    rightCount += 1
                    if firstLeft == nil { firstLeft = row.leftLineNumber }
                    if firstRight == nil { firstRight = row.rightLineNumber }
                case .removed:
                    leftCount += 1
                    if firstLeft == nil { firstLeft = row.leftLineNumber }
                case .added:
                    rightCount += 1
                    if firstRight == nil { firstRight = row.rightLineNumber }
                }
            }

            let leftStart = firstLeft ?? precedingLeftLine(before: range.lowerBound)
            let rightStart = firstRight ?? precedingRightLine(before: range.lowerBound)
            output.append("@@ -\(leftStart),\(leftCount) +\(rightStart),\(rightCount) @@")

            for row in slice {
                switch row.kind {
                case .unchanged:
                    output.append(" \(row.text)")
                case .removed:
                    output.append("-\(row.text)")
                case .added:
                    output.append("+\(row.text)")
                }
            }
        }

        return output.joined(separator: "\n") + "\n"
    }

    private func precedingLeftLine(before index: Int) -> Int {
        for idx in stride(from: index - 1, through: 0, by: -1) {
            if let num = lines[idx].leftLineNumber {
                return num
            }
        }
        return 0
    }

    private func precedingRightLine(before index: Int) -> Int {
        for idx in stride(from: index - 1, through: 0, by: -1) {
            if let num = lines[idx].rightLineNumber {
                return num
            }
        }
        return 0
    }
}

/// Off-main-thread async line-based diff engine with 2 MB size cap, binary detection,
/// UTF-8/UTF-16/Latin-1 decoding fallback, Myers/LCS diffing, and unified patch export.
public struct FileDiffEngine: Sendable {
    public static let defaultMaxBytes: Int = 2 * 1024 * 1024

    public init() {}

    public static func diff(
        leftURL: URL,
        rightURL: URL,
        leftName: String? = nil,
        rightName: String? = nil,
        maxBytes: Int = defaultMaxBytes
    ) async throws -> FileDiffResult {
        let resolvedLeftName = leftName ?? leftURL.lastPathComponent
        let resolvedRightName = rightName ?? rightURL.lastPathComponent
        return try await runDetached {
            let leftData = try readCappedData(at: leftURL, displayName: resolvedLeftName, maxBytes: maxBytes)
            try Task.checkCancellation()
            let rightData = try readCappedData(at: rightURL, displayName: resolvedRightName, maxBytes: maxBytes)
            try Task.checkCancellation()
            return try computeDiff(
                leftData: leftData,
                rightData: rightData,
                leftName: resolvedLeftName,
                rightName: resolvedRightName,
                maxBytes: maxBytes
            )
        }
    }

    public static func diff(
        leftData: Data,
        rightData: Data,
        leftName: String = "left",
        rightName: String = "right",
        maxBytes: Int = defaultMaxBytes
    ) async throws -> FileDiffResult {
        try await runDetached {
            try computeDiff(
                leftData: leftData,
                rightData: rightData,
                leftName: leftName,
                rightName: rightName,
                maxBytes: maxBytes
            )
        }
    }

    public static func diff(
        leftText: String,
        rightText: String,
        leftName: String = "left",
        rightName: String = "right",
        maxBytes: Int = defaultMaxBytes
    ) async throws -> FileDiffResult {
        try await diff(
            leftData: Data(leftText.utf8),
            rightData: Data(rightText.utf8),
            leftName: leftName,
            rightName: rightName,
            maxBytes: maxBytes
        )
    }

    private static func runDetached<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try operation()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func readCappedData(at url: URL, displayName: String, maxBytes: Int) throws -> Data {
        let safeMaxBytes = max(0, min(maxBytes, Int.max - 1))
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw FileDiffError.unreadableFile(name: displayName)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              (metadata.st_mode & S_IFMT) == S_IFREG else {
            throw FileDiffError.unreadableFile(name: displayName)
        }
        if metadata.st_size > Int64(safeMaxBytes) {
            throw FileDiffError.fileTooLarge(name: displayName, byteCount: metadata.st_size, limitBytes: Int64(safeMaxBytes))
        }

        var collected = Data()
        collected.reserveCapacity(Int(max(0, metadata.st_size)))
        let chunkSize = 256 * 1024
        while collected.count <= safeMaxBytes {
            try Task.checkCancellation()
            let remaining = (safeMaxBytes + 1) - collected.count
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: min(chunkSize, remaining)) ?? Data()
            } catch {
                throw FileDiffError.unreadableFile(name: displayName)
            }
            if chunk.isEmpty { break }
            collected.append(chunk)
        }
        if collected.count > safeMaxBytes {
            throw FileDiffError.fileTooLarge(name: displayName, byteCount: Int64(collected.count), limitBytes: Int64(safeMaxBytes))
        }
        return collected
    }

    private static func computeDiff(
        leftData: Data,
        rightData: Data,
        leftName: String,
        rightName: String,
        maxBytes: Int
    ) throws -> FileDiffResult {
        if leftData.count > maxBytes {
            throw FileDiffError.fileTooLarge(name: leftName, byteCount: Int64(leftData.count), limitBytes: Int64(maxBytes))
        }
        if rightData.count > maxBytes {
            throw FileDiffError.fileTooLarge(name: rightName, byteCount: Int64(rightData.count), limitBytes: Int64(maxBytes))
        }
        try Task.checkCancellation()

        let leftSHA256 = sha256Hex(leftData)
        let rightSHA256 = sha256Hex(rightData)
        let leftBytes = Int64(leftData.count)
        let rightBytes = Int64(rightData.count)

        guard let leftText = decodeTextIfNotBinary(leftData),
              let rightText = decodeTextIfNotBinary(rightData) else {
            return FileDiffResult.binary(
                leftName: leftName,
                rightName: rightName,
                leftSHA256: leftSHA256,
                rightSHA256: rightSHA256,
                leftBytes: leftBytes,
                rightBytes: rightBytes
            )
        }

        try Task.checkCancellation()
        let leftLines = splitLines(leftText)
        let rightLines = splitLines(rightText)
        let diffLines = try computeLineDiff(left: leftLines, right: rightLines)

        return FileDiffResult(
            leftName: leftName,
            rightName: rightName,
            content: .text(diffLines),
            leftSHA256: leftSHA256,
            rightSHA256: rightSHA256,
            leftBytes: leftBytes,
            rightBytes: rightBytes
        )
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Decodes UTF-8, UTF-16 (with BOM), or printable ISO-8859-1 text; returns `nil` for binary data.
    static func decodeTextIfNotBinary(_ data: Data) -> String? {
        if data.isEmpty { return "" }

        // 1. UTF-16 with BOM (must check before NUL-byte scan because UTF-16 ASCII contains 0x00 bytes).
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            let isUTF16LEBOM = (b0 == 0xFF && b1 == 0xFE)
            let isUTF16BEBOM = (b0 == 0xFE && b1 == 0xFF)
            // Exclude UTF-32 LE BOM (FF FE 00 00)
            let isUTF32LEBOM = isUTF16LEBOM && data.count >= 4
                && data[data.index(data.startIndex, offsetBy: 2)] == 0x00
                && data[data.index(data.startIndex, offsetBy: 3)] == 0x00
            if (isUTF16LEBOM && !isUTF32LEBOM) || isUTF16BEBOM {
                if let decoded = String(data: data, encoding: .utf16), !decoded.contains("\0") {
                    return decoded
                }
                return nil
            }
        }

        // 2. NUL byte indicates binary data for non-UTF-16 byte streams.
        if data.contains(0x00) {
            return nil
        }

        // 3. UTF-8 (strict) provided no disallowed binary C0 control bytes exist.
        if let utf8 = String(data: data, encoding: .utf8) {
            if hasSuspiciousControlBytes(data, allowC1Bytes: true) {
                return nil
            }
            return utf8
        }

        // 4. ISO-8859-1 (Latin-1) fallback when bytes contain no C0/C1 control characters.
        if !hasSuspiciousControlBytes(data, allowC1Bytes: false),
           let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }

        return nil
    }

    private static func hasSuspiciousControlBytes(_ data: Data, allowC1Bytes: Bool) -> Bool {
        for byte in data {
            if byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C || byte == 0x1B {
                continue
            }
            if byte < 0x20 || byte == 0x7F {
                return true
            }
            if !allowC1Bytes && (byte >= 0x80 && byte <= 0x9F) {
                return true
            }
        }
        return false
    }

    static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    private enum EditOp {
        case equal
        case remove
        case add
    }

    private static func computeLineDiff(left: [String], right: [String]) throws -> [FileDiffLine] {
        // Trim common prefix and common suffix in O(min(N, M)) before running Myers.
        let minCount = min(left.count, right.count)
        var prefixCount = 0
        while prefixCount < minCount && left[prefixCount] == right[prefixCount] {
            prefixCount += 1
        }

        var suffixCount = 0
        while suffixCount < (minCount - prefixCount)
                && left[left.count - 1 - suffixCount] == right[right.count - 1 - suffixCount] {
            suffixCount += 1
        }

        var result: [FileDiffLine] = []
        result.reserveCapacity(max(left.count, right.count))

        var rowID = 0
        var leftNum = 1
        var rightNum = 1

        for idx in 0..<prefixCount {
            result.append(FileDiffLine(
                id: rowID,
                kind: .unchanged,
                leftLineNumber: leftNum,
                rightLineNumber: rightNum,
                text: left[idx]
            ))
            rowID += 1
            leftNum += 1
            rightNum += 1
        }

        let leftMidRange = prefixCount..<(left.count - suffixCount)
        let rightMidRange = prefixCount..<(right.count - suffixCount)

        if !leftMidRange.isEmpty || !rightMidRange.isEmpty {
            let leftMid = Array(left[leftMidRange])
            let rightMid = Array(right[rightMidRange])
            let ops = try myersEditScript(left: leftMid, right: rightMid)

            var li = 0
            var ri = 0
            for op in ops {
                switch op {
                case .equal:
                    result.append(FileDiffLine(
                        id: rowID,
                        kind: .unchanged,
                        leftLineNumber: leftNum,
                        rightLineNumber: rightNum,
                        text: leftMid[li]
                    ))
                    li += 1
                    ri += 1
                    leftNum += 1
                    rightNum += 1
                case .remove:
                    result.append(FileDiffLine(
                        id: rowID,
                        kind: .removed,
                        leftLineNumber: leftNum,
                        rightLineNumber: nil,
                        text: leftMid[li]
                    ))
                    li += 1
                    leftNum += 1
                case .add:
                    result.append(FileDiffLine(
                        id: rowID,
                        kind: .added,
                        leftLineNumber: nil,
                        rightLineNumber: rightNum,
                        text: rightMid[ri]
                    ))
                    ri += 1
                    rightNum += 1
                }
                rowID += 1
            }
        }

        let leftSuffixStart = left.count - suffixCount
        for offset in 0..<suffixCount {
            result.append(FileDiffLine(
                id: rowID,
                kind: .unchanged,
                leftLineNumber: leftNum,
                rightLineNumber: rightNum,
                text: left[leftSuffixStart + offset]
            ))
            rowID += 1
            leftNum += 1
            rightNum += 1
        }

        return result
    }

    /// Myers O((N+M)*D) shortest edit script with line interning and bounded edit-distance fallback.
    private static func myersEditScript(left: [String], right: [String]) throws -> [EditOp] {
        let n = left.count
        let m = right.count
        if n == 0 { return Array(repeating: .add, count: m) }
        if m == 0 { return Array(repeating: .remove, count: n) }

        var internTable: [String: Int] = [:]
        internTable.reserveCapacity(n + m)
        var nextID = 0

        func intern(_ line: String) -> Int {
            if let existing = internTable[line] { return existing }
            let id = nextID
            nextID += 1
            internTable[line] = id
            return id
        }

        let a = left.map(intern)
        let b = right.map(intern)

        let maxPossibleD = n + m
        let maxD = min(maxPossibleD, 4096)
        let offset = maxD
        var v = [Int](repeating: 0, count: 2 * maxD + 1)
        var trace: [[Int]] = []
        trace.reserveCapacity(min(maxD + 1, 256))

        for d in 0...maxD {
            if d % 64 == 0 {
                try Task.checkCancellation()
            }
            trace.append(v)

            for k in stride(from: -d, through: d, by: 2) {
                let kIdx = k + offset
                var x: Int
                if k == -d || (k != d && v[kIdx - 1] < v[kIdx + 1]) {
                    x = v[kIdx + 1]
                } else {
                    x = v[kIdx - 1] + 1
                }
                var y = x - k
                while x < n && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[kIdx] = x

                if x >= n && y >= m {
                    return backtrackMyers(trace: trace, n: n, m: m, offset: offset)
                }
            }
        }

        // Fallback when differing lines exceed maxD (> 4096 edits) to keep latency bounded.
        return Array(repeating: .remove, count: n) + Array(repeating: .add, count: m)
    }

    private static func backtrackMyers(trace: [[Int]], n: Int, m: Int, offset: Int) -> [EditOp] {
        var x = n
        var y = m
        var reversed: [EditOp] = []
        reversed.reserveCapacity(n + m)

        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            if d == 0 {
                while x > 0 && y > 0 {
                    reversed.append(.equal)
                    x -= 1
                    y -= 1
                }
                break
            }
            let v = trace[d]
            let k = x - y
            let prevK: Int
            if k == -d || (k != d && v[k - 1 + offset] < v[k + 1 + offset]) {
                prevK = k + 1
            } else {
                prevK = k - 1
            }

            let prevX = v[prevK + offset]
            let prevY = prevX - prevK

            while x > prevX && y > prevY {
                reversed.append(.equal)
                x -= 1
                y -= 1
            }

            if d > 0 {
                if x == prevX {
                    reversed.append(.add)
                } else {
                    reversed.append(.remove)
                }
            }
            x = prevX
            y = prevY
        }

        return reversed.reversed()
    }
}
