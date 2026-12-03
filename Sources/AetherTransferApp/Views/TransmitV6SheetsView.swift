import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AetherTransferCore

// MARK: - 1. File Comparison Models & Sheet

/// Semantic line classification inside a line-by-line file comparison.
enum FileDiffLineKind: String, Codable, Hashable, Sendable {
    case unchanged
    case added
    case removed

    var gutterSymbol: String {
        switch self {
        case .unchanged: return " "
        case .added: return "+"
        case .removed: return "-"
        }
    }

    var rowTint: Color {
        switch self {
        case .unchanged: return .clear
        case .added: return Color.green.opacity(0.13)
        case .removed: return Color.red.opacity(0.13)
        }
    }

    var accentColor: Color {
        switch self {
        case .unchanged: return .secondary
        case .added: return .green
        case .removed: return .red
        }
    }
}

/// One diff row produced by line comparison.
struct FileDiffLineItem: Identifiable, Hashable, Sendable {
    typealias Kind = FileDiffLineKind

    let id: UUID
    let kind: FileDiffLineKind
    let leftLineNumber: Int?
    let rightLineNumber: Int?
    let text: String

    init(
        id: UUID = UUID(),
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

/// Complete comparison payload rendered by `FileCompareSheet`.
struct FileComparePayload: Identifiable, Hashable, Sendable {
    let id: UUID
    let leftName: String
    let rightName: String
    let leftPath: String
    let rightPath: String
    let isBinary: Bool
    let leftBytes: Int64
    let rightBytes: Int64
    let leftSHA256: String
    let rightSHA256: String
    let lines: [FileDiffLineItem]
    let addedCount: Int
    let removedCount: Int
    let unchangedCount: Int
    let unifiedPatch: String

    init(
        id: UUID = UUID(),
        leftName: String,
        rightName: String,
        leftPath: String = "",
        rightPath: String = "",
        isBinary: Bool = false,
        leftBytes: Int64 = 0,
        rightBytes: Int64 = 0,
        leftSHA256: String = "",
        rightSHA256: String = "",
        lines: [FileDiffLineItem] = [],
        addedCount: Int? = nil,
        removedCount: Int? = nil,
        unchangedCount: Int? = nil,
        unifiedPatch: String = ""
    ) {
        self.id = id
        self.leftName = leftName
        self.rightName = rightName
        self.leftPath = leftPath
        self.rightPath = rightPath
        self.isBinary = isBinary
        self.leftBytes = leftBytes
        self.rightBytes = rightBytes
        self.leftSHA256 = leftSHA256
        self.rightSHA256 = rightSHA256
        self.lines = lines
        self.addedCount = addedCount ?? lines.filter { $0.kind == .added }.count
        self.removedCount = removedCount ?? lines.filter { $0.kind == .removed }.count
        self.unchangedCount = unchangedCount ?? lines.filter { $0.kind == .unchanged }.count
        self.unifiedPatch = unifiedPatch
    }

    var checksumsMatch: Bool {
        !leftSHA256.isEmpty && leftSHA256.caseInsensitiveCompare(rightSHA256) == .orderedSame
    }

    var isIdentical: Bool {
        if isBinary {
            return leftBytes == rightBytes && checksumsMatch
        }
        return addedCount == 0 && removedCount == 0
    }

    /// Returns supplied unified patch or synthesizes a standard `.diff` patch from `lines`.
    var effectiveUnifiedPatch: String {
        let trimmed = unifiedPatch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return unifiedPatch
        }
        var output: [String] = [
            "--- \(leftName)",
            "+++ \(rightName)",
            "@@ -1,\(removedCount + unchangedCount) +1,\(addedCount + unchangedCount) @@"
        ]
        for line in lines {
            output.append("\(line.kind.gutterSymbol)\(line.text)")
        }
        return output.joined(separator: "\n") + "\n"
    }
}

private enum DiffDisplayMode: String, CaseIterable, Identifiable {
    case unified
    case sideBySide

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .unified: return L10n.tr("统一视图", "Unified")
        case .sideBySide: return L10n.tr("并排对比", "Side-by-Side")
        }
    }
}

private struct SideBySideDiffRow: Identifiable {
    let id: UUID
    let left: FileDiffLineItem?
    let right: FileDiffLineItem?

    /// Aligns contiguous removed/added hunks side-by-side while preserving unchanged rows across both panes.
    static func buildRows(from lines: [FileDiffLineItem]) -> [SideBySideDiffRow] {
        var rows: [SideBySideDiffRow] = []
        var index = 0

        while index < lines.count {
            let current = lines[index]
            if current.kind == .unchanged {
                rows.append(SideBySideDiffRow(id: current.id, left: current, right: current))
                index += 1
                continue
            }

            var removedBlock: [FileDiffLineItem] = []
            var addedBlock: [FileDiffLineItem] = []

            while index < lines.count, lines[index].kind != .unchanged {
                if lines[index].kind == .removed {
                    removedBlock.append(lines[index])
                } else {
                    addedBlock.append(lines[index])
                }
                index += 1
            }

            let maxCount = max(removedBlock.count, addedBlock.count)
            for offset in 0..<maxCount {
                let leftItem = offset < removedBlock.count ? removedBlock[offset] : nil
                let rightItem = offset < addedBlock.count ? addedBlock[offset] : nil
                rows.append(
                    SideBySideDiffRow(
                        id: leftItem?.id ?? rightItem?.id ?? UUID(),
                        left: leftItem,
                        right: rightItem
                    )
                )
            }
        }

        return rows
    }
}

/// Sheet presenting line-by-line Unified / Side-by-Side text diffs or binary SHA-256 fallback comparisons.
struct FileCompareSheet: View {
    @Environment(\.dismiss) private var dismiss

    let payload: FileComparePayload
    var onCopyPatch: ((String) -> Void)? = nil

    @State private var displayMode: DiffDisplayMode = .unified
    @State private var showOnlyChanges = false
    @State private var copiedPatch = false
    @State private var copiedChecksums = false
    @State private var exportError: String?

    private var visibleLines: [FileDiffLineItem] {
        showOnlyChanges ? payload.lines.filter { $0.kind != .unchanged } : payload.lines
    }

    private var sideBySideRows: [SideBySideDiffRow] {
        SideBySideDiffRow.buildRows(from: visibleLines)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if payload.isBinary {
                binaryComparisonPanel
            } else {
                subToolbar
                Divider()
                textComparisonBody
            }

            Divider()
            footerBar
        }
        .frame(minWidth: 780, idealWidth: 920, minHeight: 520, idealHeight: 620)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.left.arrow.right.square.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(L10n.tr("文件对比", "Compare Files"))
                        .font(.headline)

                    if payload.isBinary {
                        diffBadge(
                            text: L10n.tr("二进制文件", "Binary"),
                            tint: .purple
                        )
                    } else {
                        diffBadge(text: "+\(payload.addedCount)", tint: .green)
                        diffBadge(text: "-\(payload.removedCount)", tint: .red)
                        diffBadge(
                            text: L10n.tr("\(payload.unchangedCount) 未更改", "\(payload.unchangedCount) unchanged"),
                            tint: .secondary
                        )
                    }

                    if payload.isIdentical {
                        diffBadge(
                            text: L10n.tr("内容一致", "Identical"),
                            tint: .green
                        )
                    }
                }

                HStack(spacing: 6) {
                    Text(payload.leftName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(payload.leftPath.isEmpty ? payload.leftName : payload.leftPath)

                    Text("vs")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Text(payload.rightName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(payload.rightPath.isEmpty ? payload.rightName : payload.rightPath)
                }
                .foregroundStyle(.secondary)
            }

            Spacer()

            if !payload.isBinary {
                Picker("", selection: $displayMode) {
                    ForEach(DiffDisplayMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
                .accessibilityLabel(L10n.tr("对比视图模式", "Diff Display Mode"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var subToolbar: some View {
        HStack(spacing: 12) {
            Text(
                L10n.tr(
                    "左侧: \(L10n.formatByteCount(payload.leftBytes)) · 右侧: \(L10n.formatByteCount(payload.rightBytes))",
                    "Left: \(L10n.formatByteCount(payload.leftBytes)) · Right: \(L10n.formatByteCount(payload.rightBytes))"
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()

            Toggle(L10n.tr("仅显示差异行", "Changes Only"), isOn: $showOnlyChanges)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(payload.isIdentical)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
    }

    @ViewBuilder
    private var textComparisonBody: some View {
        if visibleLines.isEmpty {
            ContentUnavailableView {
                Label(
                    L10n.tr("两个文件内容完全一致", "Files Are Identical"),
                    systemImage: "checkmark.circle.fill"
                )
            } description: {
                Text(
                    L10n.tr(
                        "未检测到任何文本行差异。",
                        "No line differences were detected between these files."
                    )
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayMode == .unified {
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleLines) { line in
                        unifiedDiffRow(line)
                    }
                }
                .frame(minWidth: 740, alignment: .leading)
                .padding(.vertical, 6)
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sideBySideColumnHeader(
                        title: L10n.tr("左侧 · \(payload.leftName)", "Left · \(payload.leftName)")
                    )
                    Divider()
                    sideBySideColumnHeader(
                        title: L10n.tr("右侧 · \(payload.rightName)", "Right · \(payload.rightName)")
                    )
                }
                .background(.bar)

                Divider()

                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sideBySideRows) { row in
                            HStack(alignment: .top, spacing: 0) {
                                sideBySideCell(line: row.left, isLeftPane: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Divider()

                                sideBySideCell(line: row.right, isLeftPane: false)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private func unifiedDiffRow(_ line: FileDiffLineItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            lineNumberCell(line.leftLineNumber)
            lineNumberCell(line.rightLineNumber)

            Text(line.kind.gutterSymbol)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(line.kind.accentColor)
                .frame(width: 20, alignment: .center)

            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
        }
        .padding(.vertical, 1.5)
        .background(line.kind.rowTint)
    }

    private func sideBySideColumnHeader(title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sideBySideCell(line: FileDiffLineItem?, isLeftPane: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let line {
                let number = isLeftPane ? line.leftLineNumber : line.rightLineNumber
                lineNumberCell(number)

                Text(line.kind.gutterSymbol)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(line.kind.accentColor)
                    .frame(width: 16, alignment: .center)

                Text(line.text.isEmpty ? " " : line.text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
            } else {
                Text(" ")
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }
        }
        .padding(.vertical, 1.5)
        .background(
            line?.kind.rowTint ?? Color.primary.opacity(0.025)
        )
    }

    private func lineNumberCell(_ number: Int?) -> some View {
        Text(number.map(String.init) ?? "")
            .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
            .foregroundStyle(.tertiary)
            .frame(width: 44, alignment: .trailing)
            .padding(.trailing, 6)
    }

    private var binaryComparisonPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: payload.checksumsMatch ? "checkmark.shield.fill" : "doc.badge.ellipsis")
                    .font(.system(size: 28))
                    .foregroundStyle(payload.checksumsMatch ? Color.green : Color.orange)

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        payload.checksumsMatch
                            ? L10n.tr("二进制文件校验一致", "Binary Files Match")
                            : L10n.tr("二进制文件存在差异", "Binary Files Differ")
                    )
                    .font(.title3.weight(.semibold))

                    Text(
                        L10n.tr(
                            "检测到二进制内容，无法显示逐行文本差异。以下展示精确字节大小与 SHA-256 摘要对比。",
                            "Binary content detected; line-by-line text diff is unavailable. Byte sizes and SHA-256 checksums are shown below."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()
            }

            HStack(alignment: .top, spacing: 14) {
                binaryFileCard(
                    sideLabel: L10n.tr("左侧文件", "Left File"),
                    name: payload.leftName,
                    path: payload.leftPath,
                    byteCount: payload.leftBytes,
                    sha256: payload.leftSHA256
                )

                binaryFileCard(
                    sideLabel: L10n.tr("右侧文件", "Right File"),
                    name: payload.rightName,
                    path: payload.rightPath,
                    byteCount: payload.rightBytes,
                    sha256: payload.rightSHA256
                )
            }

            HStack(spacing: 10) {
                let delta = payload.rightBytes - payload.leftBytes
                Text(
                    L10n.tr(
                        "大小差异：\(delta == 0 ? "0 字节" : "\(delta > 0 ? "+" : "")\(delta) 字节")",
                        "Size delta: \(delta == 0 ? "0 bytes" : "\(delta > 0 ? "+" : "")\(delta) bytes")"
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    let summary = """
                    \(payload.leftName): \(payload.leftBytes) bytes · SHA-256 \(payload.leftSHA256)
                    \(payload.rightName): \(payload.rightBytes) bytes · SHA-256 \(payload.rightSHA256)
                    """
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary, forType: .string)
                    copiedChecksums = true
                } label: {
                    Label(
                        copiedChecksums
                            ? L10n.tr("已复制校验摘要", "Checksums Copied")
                            : L10n.tr("复制 SHA-256 对比", "Copy Checksums"),
                        systemImage: copiedChecksums ? "checkmark" : "doc.on.doc"
                    )
                }
                .controlSize(.small)
            }

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func binaryFileCard(
        sideLabel: String,
        name: String,
        path: String,
        byteCount: Int64,
        sha256: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sideLabel)
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            Text(name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            if !path.isEmpty {
                Text(path)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("文件大小", "Size"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("\(L10n.formatByteCount(byteCount)) (\(byteCount) \(L10n.tr("字节", "bytes")))")
                    .font(.callout.monospacedDigit())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("SHA-256")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(sha256.isEmpty ? "—" : sha256)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                let patch = payload.effectiveUnifiedPatch
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(patch, forType: .string)
                copiedPatch = true
                onCopyPatch?(patch)
            } label: {
                Label(
                    copiedPatch
                        ? L10n.tr("已复制补丁", "Copied Patch")
                        : L10n.tr("复制补丁", "Copy Patch"),
                    systemImage: copiedPatch ? "checkmark" : "doc.on.doc"
                )
            }
            .disabled(payload.isBinary || payload.lines.isEmpty)

            Button {
                exportPatchWithSavePanel()
            } label: {
                Label(L10n.tr("导出 .diff…", "Export .diff…"), systemImage: "square.and.arrow.up")
            }
            .disabled(payload.isBinary || payload.lines.isEmpty)

            if let exportError {
                Text(exportError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }

            Spacer()

            Button(L10n.tr("关闭", "Close")) {
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func diffBadge(text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.14)))
            .foregroundStyle(tint)
    }

    private func exportPatchWithSavePanel() {
        exportError = nil
        let panel = NSSavePanel()
        let diffType = UTType(filenameExtension: "diff") ?? .plainText
        panel.allowedContentTypes = [diffType, .plainText]
        panel.canCreateDirectories = true

        let leftStem = (payload.leftName as NSString).deletingPathExtension
        let rightStem = (payload.rightName as NSString).deletingPathExtension
        let baseName = leftStem == rightStem ? leftStem : "\(leftStem)-vs-\(rightStem)"
        panel.nameFieldStringValue = "\(baseName.isEmpty ? "compare" : baseName).diff"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try payload.effectiveUnifiedPatch.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

// MARK: - 2. Cloud Upload Header Rules

/// Editable rule draft for injecting HTTP headers during cloud uploads matching a glob pattern.
struct CloudHeaderRuleDraft: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var pattern: String
    var headerName: String
    var headerValue: String
    var enabled: Bool

    static let blockedSecurityHeaders: Set<String> = [
        "authorization",
        "host",
        "content-length",
        "x-amz-date",
        "x-amz-content-sha256",
        "x-amz-security-token",
        "x-auth-token",
        "cookie",
        "proxy-authorization",
        "transfer-encoding"
    ]

    init(
        id: UUID = UUID(),
        pattern: String = "*",
        headerName: String = "",
        headerValue: String = "",
        enabled: Bool = true
    ) {
        self.id = id
        self.pattern = pattern
        self.headerName = headerName
        self.headerValue = headerValue
        self.enabled = enabled
    }

    var isBlockedSecurityHeader: Bool {
        let normalized = headerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.blockedSecurityHeaders.contains(normalized)
    }

    var hasControlCharacters: Bool {
        let forbidden: (UnicodeScalar) -> Bool = { $0 == "\n" || $0 == "\r" || $0 == "\0" }
        return headerName.unicodeScalars.contains(where: forbidden)
            || headerValue.unicodeScalars.contains(where: forbidden)
    }
}

private enum CloudHeaderPreset: CaseIterable, Identifiable {
    case cacheOneYear
    case cacheNoCache
    case contentDispositionAttachment
    case s3PublicRead

    var id: String { headerName + "|" + headerValue }

    var menuTitle: String {
        switch self {
        case .cacheOneYear:
            return L10n.tr("Cache-Control: 缓存 1 年", "Cache-Control: 1 year")
        case .cacheNoCache:
            return L10n.tr("Cache-Control: 禁用缓存 (no-cache)", "Cache-Control: no-cache")
        case .contentDispositionAttachment:
            return L10n.tr("Content-Disposition: 强制下载 (attachment)", "Content-Disposition: attachment")
        case .s3PublicRead:
            return L10n.tr("x-amz-acl: 公开可读 (public-read)", "x-amz-acl: public-read")
        }
    }

    var pattern: String {
        switch self {
        case .cacheOneYear: return "*.{css,js,png,jpg,webp,woff2}"
        case .cacheNoCache: return "*.html"
        case .contentDispositionAttachment: return "*"
        case .s3PublicRead: return "*"
        }
    }

    var headerName: String {
        switch self {
        case .cacheOneYear, .cacheNoCache: return "Cache-Control"
        case .contentDispositionAttachment: return "Content-Disposition"
        case .s3PublicRead: return "x-amz-acl"
        }
    }

    var headerValue: String {
        switch self {
        case .cacheOneYear: return "public, max-age=31536000, immutable"
        case .cacheNoCache: return "no-cache, no-store, must-revalidate"
        case .contentDispositionAttachment: return "attachment"
        case .s3PublicRead: return "public-read"
        }
    }

    func makeDraft() -> CloudHeaderRuleDraft {
        CloudHeaderRuleDraft(
            pattern: pattern,
            headerName: headerName,
            headerValue: headerValue,
            enabled: true
        )
    }
}

/// Settings `Section` for configuring custom cloud upload HTTP headers (S3/R2, B2, Azure, Swift).
struct CloudHeaderRulesSection: View {
    @Binding var rules: [CloudHeaderRuleDraft]
    var onResetDefaults: (() -> Void)? = nil

    var body: some View {
        Section {
            if rules.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "tag.square")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("暂无云端上传请求头规则", "No Cloud Upload Header Rules"))
                            .font(.subheadline.weight(.medium))
                        Text(
                            L10n.tr(
                                "为匹配通配符的文件自动附加 Cache-Control、Content-Disposition 等自定义响应头。",
                                "Automatically attach custom headers such as Cache-Control or Content-Disposition to matching uploads."
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    columnLabelsRow

                    ForEach($rules) { $rule in
                        ruleRow(rule: $rule)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            HStack(spacing: 8) {
                Text(L10n.tr("云存储上传请求头规则", "Cloud Upload Header Rules"))

                Spacer()

                if let onResetDefaults {
                    Button(L10n.tr("恢复默认", "Reset")) {
                        onResetDefaults()
                    }
                    .controlSize(.small)
                }

                Menu {
                    ForEach(CloudHeaderPreset.allCases) { preset in
                        Button(preset.menuTitle) {
                            rules.append(preset.makeDraft())
                        }
                    }
                } label: {
                    Label(L10n.tr("快速预设", "Presets"), systemImage: "wand.and.stars")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)

                Button {
                    rules.append(
                        CloudHeaderRuleDraft(
                            pattern: "*",
                            headerName: "Cache-Control",
                            headerValue: "public, max-age=3600",
                            enabled: true
                        )
                    )
                } label: {
                    Label(L10n.tr("添加规则", "Add Rule"), systemImage: "plus")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
            }
        } footer: {
            Label(
                L10n.tr(
                    "安全限制：Authorization、Host、Content-Length、x-amz-date、x-amz-content-sha256、x-amz-security-token 及 x-auth-token 等认证与传输关键头会被自动拦截，无法覆盖。",
                    "Security notice: Protected headers such as Authorization, Host, Content-Length, x-amz-date, x-amz-content-sha256, x-amz-security-token, and x-auth-token are automatically blocked and cannot be overridden."
                ),
                systemImage: "exclamationmark.shield"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var columnLabelsRow: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("启用", "On"))
                .frame(width: 28, alignment: .center)
            Text(L10n.tr("匹配模式", "Pattern"))
                .frame(width: 120, alignment: .leading)
            Text(L10n.tr("请求头名称", "Header Name"))
                .frame(width: 150, alignment: .leading)
            Text(L10n.tr("请求头值", "Value"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
                .frame(width: 44)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func ruleRow(rule: Binding<CloudHeaderRuleDraft>) -> some View {
        let draft = rule.wrappedValue
        return HStack(spacing: 8) {
            Toggle("", isOn: rule.enabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .frame(width: 28, alignment: .center)
                .accessibilityLabel(L10n.tr("启用规则 \(draft.headerName)", "Enable rule \(draft.headerName)"))

            TextField("*.png", text: rule.pattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
                .frame(width: 120)
                .disabled(!draft.enabled)

            TextField("Cache-Control", text: rule.headerName)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .frame(width: 150)
                .disabled(!draft.enabled)

            TextField("public, max-age=31536000", text: rule.headerValue)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .frame(maxWidth: .infinity)
                .disabled(!draft.enabled)

            if draft.isBlockedSecurityHeader || draft.hasControlCharacters {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(
                        draft.isBlockedSecurityHeader
                            ? L10n.tr("该安全请求头受保护，发送时将被拦截。", "This protected security header will be blocked.")
                            : L10n.tr("请求头不允许包含换行或控制字符。", "Headers cannot contain newline or control characters.")
                    )
                    .frame(width: 18)
            } else {
                Spacer()
                    .frame(width: 18)
            }

            Button(role: .destructive) {
                rules.removeAll { $0.id == draft.id }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L10n.tr("删除规则", "Delete Rule"))
            .accessibilityLabel(L10n.tr("删除规则", "Delete Rule"))
            .frame(width: 20)
        }
        .opacity(draft.enabled ? 1.0 : 0.65)
    }
}

// MARK: - 3. Network Proxy, Keep-Alive & Default Handler Settings

/// Supported proxy protocol types mapped cleanly to libcurl & URLSession proxy dictionaries.
enum NetworkProxyProtocolOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case http
    case https
    case socks4
    case socks5
    case socks5h

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .http: return "HTTP"
        case .https: return "HTTPS"
        case .socks4: return "SOCKS4"
        case .socks5: return "SOCKS5"
        case .socks5h: return L10n.tr("SOCKS5h（远程 DNS）", "SOCKS5h (Remote DNS)")
        }
    }

    var defaultPort: Int {
        switch self {
        case .http, .https: return 8080
        case .socks4, .socks5, .socks5h: return 1080
        }
    }
}

/// UI draft for network proxy, TCP keep-alive, and default URL scheme handler configuration.
/// Note: `password` is bound to a Keychain-backed field in memory and intentionally excluded from `Codable`.
struct NetworkProxySettingsDraft: Equatable, Hashable, Sendable {
    var enabled: Bool
    var kind: NetworkProxyProtocolOption
    var host: String
    var port: Int
    var username: String
    var password: String
    var bypassHosts: [String]
    var tcpKeepAliveEnabled: Bool
    var tcpKeepIdleSeconds: Int
    var tcpKeepIntervalSeconds: Int
    var defaultHandlerScheme: String

    init(
        enabled: Bool = false,
        kind: NetworkProxyProtocolOption = .http,
        host: String = "",
        port: Int = 8080,
        username: String = "",
        password: String = "",
        bypassHosts: [String] = ["localhost", "127.0.0.1", "::1"],
        tcpKeepAliveEnabled: Bool = true,
        tcpKeepIdleSeconds: Int = 60,
        tcpKeepIntervalSeconds: Int = 15,
        defaultHandlerScheme: String = "sftp"
    ) {
        self.enabled = enabled
        self.kind = kind
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.bypassHosts = bypassHosts
        self.tcpKeepAliveEnabled = tcpKeepAliveEnabled
        self.tcpKeepIdleSeconds = tcpKeepIdleSeconds
        self.tcpKeepIntervalSeconds = tcpKeepIntervalSeconds
        self.defaultHandlerScheme = defaultHandlerScheme
    }

    var bypassHostsListText: String {
        get { bypassHosts.joined(separator: ", ") }
        set {
            bypassHosts = newValue
                .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
    }
}

private enum DefaultHandlerSchemeOption: String, CaseIterable, Identifiable {
    case sftp = "sftp"
    case ftp = "ftp"
    case ftps = "ftps"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .sftp: return "SFTP (sftp://)"
        case .ftp: return "FTP (ftp://)"
        case .ftps: return "FTPS (ftps://)"
        }
    }
}

/// Settings sections for Network Proxy, TCP Keep-Alive, and Default FTP/SFTP Handler picker.
struct NetworkProxySettingsSection: View {
    @Binding var draft: NetworkProxySettingsDraft
    var currentDefaultHandlers: [String: String] = [:]
    var onSetDefaultHandler: (String) -> Void

    var body: some View {
        proxySection
        keepAliveSection
        defaultHandlerSection
    }

    private var proxySection: some View {
        Section {
            Toggle(
                L10n.tr("通过代理服务器连接远程主机", "Route connections through network proxy"),
                isOn: $draft.enabled
            )

            Picker(L10n.tr("代理协议", "Proxy Protocol"), selection: $draft.kind) {
                ForEach(NetworkProxyProtocolOption.allCases) { kind in
                    Text(kind.displayTitle).tag(kind)
                }
            }
            .onChange(of: draft.kind) { oldValue, newValue in
                if draft.port == oldValue.defaultPort || draft.port <= 0 {
                    draft.port = newValue.defaultPort
                }
            }
            .disabled(!draft.enabled)

            HStack(spacing: 10) {
                TextField(
                    L10n.tr("代理主机", "Proxy Host"),
                    text: $draft.host,
                    prompt: Text("127.0.0.1 / proxy.company.com")
                )
                .disabled(!draft.enabled)

                TextField(
                    L10n.tr("端口", "Port"),
                    value: $draft.port,
                    format: .number.grouping(.never)
                )
                .frame(width: 90)
                .disabled(!draft.enabled)
            }

            TextField(
                L10n.tr("用户名（可选）", "Username (Optional)"),
                text: $draft.username,
                prompt: Text(L10n.tr("无认证可留空", "Leave blank if unauthenticated"))
            )
            .disabled(!draft.enabled)

            RevealableSecureField(
                title: L10n.tr("密码（钥匙串加密存储）", "Password (Keychain)"),
                text: $draft.password,
                prompt: Text(L10n.tr("安全存入 macOS Keychain", "Stored securely in macOS Keychain"))
            )
            .disabled(!draft.enabled)

            VStack(alignment: .leading, spacing: 4) {
                TextField(
                    L10n.tr("忽略代理的主机列表", "Bypass Proxy Hosts"),
                    text: $draft.bypassHostsListText,
                    prompt: Text("localhost, 127.0.0.1, *.internal")
                )
                .font(.system(.body, design: .monospaced))
                .disabled(!draft.enabled)

                Text(
                    L10n.tr(
                        "使用逗号分隔无需经过代理的域名或 IP（支持通配符，例如 *.local）。",
                        "Comma-separated hostnames or IPs that bypass the proxy (e.g. localhost, *.local)."
                    )
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.tr("网络代理 (Proxy)", "Network Proxy"))
        } footer: {
            Text(
                L10n.tr(
                    "代理凭据仅保存在系统钥匙串中，绝不会明文写入配置文件或传输日志。",
                    "Proxy credentials are stored exclusively in the macOS Keychain and never logged or saved in plain text."
                )
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var keepAliveSection: some View {
        Section {
            Toggle(
                L10n.tr("启用 TCP Keep-Alive 心跳保活", "Enable TCP Keep-Alive"),
                isOn: $draft.tcpKeepAliveEnabled
            )

            Stepper(value: $draft.tcpKeepIdleSeconds, in: 10...600, step: 5) {
                HStack {
                    Text(L10n.tr("空闲探测延迟", "Keep-Alive Idle Time"))
                    Spacer()
                    Text("\(draft.tcpKeepIdleSeconds) \(L10n.tr("秒", "sec"))")
                        .font(.body.monospacedDigit().bold())
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!draft.tcpKeepAliveEnabled)

            Stepper(value: $draft.tcpKeepIntervalSeconds, in: 5...120, step: 5) {
                HStack {
                    Text(L10n.tr("探测间隔周期", "Keep-Alive Probe Interval"))
                    Spacer()
                    Text("\(draft.tcpKeepIntervalSeconds) \(L10n.tr("秒", "sec"))")
                        .font(.body.monospacedDigit().bold())
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!draft.tcpKeepAliveEnabled)
        } header: {
            Text(L10n.tr("连接保活 (TCP Keep-Alive)", "Connection Keep-Alive"))
        } footer: {
            Text(
                L10n.tr(
                    "防止 NAT 或防火墙在长时间静默或大文件传输间隙断开 FTP / SFTP 控制连接。",
                    "Prevents NAT routers or firewalls from dropping idle FTP / SFTP sessions during long pauses."
                )
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var defaultHandlerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "link.badge.plus")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("默认 FTP / SFTP 协议处理程序", "Default FTP / SFTP URL Handler"))
                            .font(.subheadline.weight(.medium))
                        Text(
                            L10n.tr(
                                "当前 \(draft.defaultHandlerScheme):// 默认应用：\(resolvedHandlerName(for: draft.defaultHandlerScheme))",
                                "Current \(draft.defaultHandlerScheme):// handler: \(resolvedHandlerName(for: draft.defaultHandlerScheme))"
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()
                }

                HStack(spacing: 10) {
                    Picker(
                        L10n.tr("URL 协议", "URL Scheme"),
                        selection: $draft.defaultHandlerScheme
                    ) {
                        ForEach(DefaultHandlerSchemeOption.allCases) { scheme in
                            Text(scheme.localizedTitle).tag(scheme.rawValue)
                        }
                    }
                    .frame(maxWidth: 260)

                    Spacer()

                    Button(L10n.tr("全部设为默认", "Set FTP & SFTP")) {
                        onSetDefaultHandler("ftp")
                        onSetDefaultHandler("sftp")
                    }
                    .controlSize(.small)

                    Button(L10n.tr("设为默认处理程序", "Set as Default")) {
                        onSetDefaultHandler(draft.defaultHandlerScheme)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text(L10n.tr("系统协议关联", "System URL Handler"))
        }
    }

    private func resolvedHandlerName(for scheme: String) -> String {
        if let custom = currentDefaultHandlers[scheme], !custom.isEmpty {
            return custom
        }
        guard let sampleURL = URL(string: "\(scheme)://example.com"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: sampleURL) else {
            return L10n.tr("未设置", "Not Configured")
        }
        return appURL.deletingPathExtension().lastPathComponent
    }
}

// MARK: - 4. Finder Tags Picker

/// Standard 7 macOS Finder color tags in Finder's canonical order.
enum FinderTagOption: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case red = "Red"
    case orange = "Orange"
    case yellow = "Yellow"
    case green = "Green"
    case blue = "Blue"
    case purple = "Purple"
    case gray = "Gray"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .red: return L10n.tr("红色", "Red")
        case .orange: return L10n.tr("橙色", "Orange")
        case .yellow: return L10n.tr("黄色", "Yellow")
        case .green: return L10n.tr("绿色", "Green")
        case .blue: return L10n.tr("蓝色", "Blue")
        case .purple: return L10n.tr("紫色", "Purple")
        case .gray: return L10n.tr("灰色", "Gray")
        }
    }

    var color: Color {
        switch self {
        case .red: return Color(nsColor: .systemRed)
        case .orange: return Color(nsColor: .systemOrange)
        case .yellow: return Color(nsColor: .systemYellow)
        case .green: return Color(nsColor: .systemGreen)
        case .blue: return Color(nsColor: .systemBlue)
        case .purple: return Color(nsColor: .systemPurple)
        case .gray: return Color(nsColor: .systemGray)
        }
    }

    /// Matches either standard English Finder tag names or localized Chinese names case-insensitively.
    init?(tagName: String) {
        let normalized = tagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "red", "红色": self = .red
        case "orange", "橙色": self = .orange
        case "yellow", "黄色": self = .yellow
        case "green", "绿色": self = .green
        case "blue", "蓝色": self = .blue
        case "purple", "紫色": self = .purple
        case "gray", "grey", "灰色": self = .gray
        default: return nil
        }
    }
}

/// Native macOS Finder-style popover for toggling standard color tags on local files.
struct FinderTagPopoverView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var selectedTags: Set<FinderTagOption>
    var targetSummary: String? = nil
    var onChange: ((Set<FinderTagOption>) -> Void)? = nil

    @State private var hoveredTag: FinderTagOption?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("访达标签", "Finder Tags"))
                    .font(.headline)

                if let targetSummary, !targetSummary.isEmpty {
                    Text(targetSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            // Quick color dot strip
            HStack(spacing: 8) {
                ForEach(FinderTagOption.allCases) { tag in
                    let isSelected = selectedTags.contains(tag)
                    Button {
                        toggleTag(tag)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(tag.color)
                                .frame(width: 16, height: 16)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.75)
                                )

                            if isSelected {
                                Circle()
                                    .strokeBorder(Color.primary, lineWidth: 2)
                                    .frame(width: 21, height: 21)
                            }
                        }
                        .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(tag.localizedTitle)
                    .accessibilityLabel(tag.localizedTitle)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)

            Divider()

            VStack(spacing: 2) {
                ForEach(FinderTagOption.allCases) { tag in
                    let isSelected = selectedTags.contains(tag)
                    Button {
                        toggleTag(tag)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(tag.color)
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                                )

                            Text(tag.localizedTitle)
                                .font(.callout)
                                .foregroundStyle(.primary)

                            Spacer()

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(hoveredTag == tag ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTag = hovering ? tag : (hoveredTag == tag ? nil : hoveredTag)
                    }
                }
            }

            Divider()

            HStack {
                Button(L10n.tr("清除标签", "Clear All")) {
                    selectedTags.removeAll()
                    onChange?(selectedTags)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
                .disabled(selectedTags.isEmpty)

                Spacer()

                Button(L10n.tr("完成", "Done")) {
                    dismiss()
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 6)
        }
        .padding(12)
        .frame(width: 230)
    }

    private func toggleTag(_ tag: FinderTagOption) {
        if selectedTags.contains(tag) {
            selectedTags.remove(tag)
        } else {
            selectedTags.insert(tag)
        }
        onChange?(selectedTags)
    }
}
