import AppKit
import SwiftUI
import AetherTransferCore

// MARK: - Certificate Details & SSH Fingerprint Sheet (Transmit 5 Server Menu Parity)

struct CertificateDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: ServerProfile

    @State private var info: ServerCertificateInfo?
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var copiedFingerprint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: statusIconName)
                    .font(.system(size: 24))
                    .foregroundStyle(statusColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("证书与连接安全信息", "Certificate & Security Details"))
                        .font(.headline)
                    Text("\(profile.protocolKind.title) · \(profile.host):\(profile.port)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !isLoading {
                    Button {
                        Task { await loadInfo() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("重新检查证书", "Re-inspect Certificate"))
                    .accessibilityLabel(L10n.tr("重新检查证书", "Re-inspect Certificate"))
                }
            }

            Divider()

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.tr("正在获取服务器证书信息…", "Inspecting server certificate…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else if let errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else if let info {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        badgeSummaryRow(info: info)

                        detailRow(label: L10n.tr("主体 (Subject)", "Subject"), value: info.subject)
                        detailRow(label: L10n.tr("签发者 (Issuer)", "Issuer"), value: info.issuer)
                        detailRow(label: L10n.tr("序列号 (Serial)", "Serial Number"), value: info.serialNumber)

                        if let from = info.validFrom {
                            detailRow(
                                label: L10n.tr("生效日期", "Valid From"),
                                value: L10n.formatTimestamp(from)
                            )
                        }
                        if let until = info.validUntil {
                            detailRow(
                                label: L10n.tr("过期日期", "Expires"),
                                value: L10n.formatTimestamp(until) + (info.isExpired ? L10n.tr(" (已过期)", " (Expired)") : "")
                            )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.tr("SHA-256 指纹", "SHA-256 Fingerprint"))
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if info.sha256Fingerprint != "—" {
                                    Button(copiedFingerprint ? L10n.tr("已复制", "Copied") : L10n.tr("复制指纹", "Copy")) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(info.sha256Fingerprint, forType: .string)
                                        copiedFingerprint = true
                                    }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                                }
                            }
                            Text(info.sha256Fingerprint)
                                .font(.system(size: 11, design: .monospaced))
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                                .textSelection(.enabled)
                        }

                        if !info.chainSummaries.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.tr("信任链 / 密钥摘要", "Chain / Key Summary"))
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                ForEach(Array(info.chainSummaries.enumerated()), id: \.offset) { idx, item in
                                    Text("\(idx + 1). \(item)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }

                        if let note = info.note, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                        }
                    }
                }
                .frame(minHeight: 200, maxHeight: 300)
            }

            Divider()

            HStack {
                Spacer()
                Button(L10n.tr("关闭", "Close")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
        .task {
            await loadInfo()
        }
    }

    private var statusIconName: String {
        guard let info else { return "lock.shield.fill" }
        if info.isExpired || (!info.isTLS && !info.isSSH) || !info.isTrusted {
            return "exclamationmark.triangle.fill"
        }
        return "checkmark.shield.fill"
    }

    private var statusColor: Color {
        guard let info else { return Color.accentColor }
        if info.isExpired || (!info.isTLS && !info.isSSH) { return .orange }
        return info.isTrusted ? .green : .orange
    }

    @ViewBuilder
    private func badgeSummaryRow(info: ServerCertificateInfo) -> some View {
        let label: String = {
            if info.isSSH {
                return info.isTrusted
                    ? L10n.tr("SSH 主机密钥已固定", "SSH Host Key Pinned")
                    : L10n.tr("SSH 主机密钥待确认", "SSH Host Key Unpinned")
            }
            if !info.isTLS {
                return L10n.tr("未加密明文连接", "Unencrypted Plaintext Connection")
            }
            if info.isExpired {
                return L10n.tr("证书已过期", "Certificate Expired")
            }
            return info.isTrusted
                ? L10n.tr("TLS 证书受系统信任", "TLS Certificate Trusted")
                : L10n.tr("TLS 证书未通过默认系统信任", "TLS Certificate Untrusted")
        }()

        Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(statusColor.opacity(0.16)))
            .foregroundStyle(statusColor)
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadInfo() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await CertificateInspector.inspect(profile: profile)
            self.info = result
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Move Items Sheet (Transmit 5 File -> Move… Parity)

struct MoveItemsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    @ObservedObject var layout: PaneLayoutController
    let entries: [FileEntry]
    let role: BrowserPaneRole
    @State private var destinationPath: String

    init(
        workspace: Workspace,
        layout: PaneLayoutController,
        entries: [FileEntry],
        role: BrowserPaneRole,
        initialDirectory: String
    ) {
        self.workspace = workspace
        self.layout = layout
        self.entries = entries
        self.role = role
        self._destinationPath = State(initialValue: initialDirectory)
    }

    private var summaryTitle: String {
        if entries.count == 1, let first = entries.first {
            return L10n.tr("移动「\(first.name)」", "Move \"\(first.name)\"")
        }
        return L10n.tr("移动所选 \(entries.count) 项", "Move \(entries.count) Items")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(summaryTitle, systemImage: "folder.badge.gearshape")
                .font(.headline)

            Text(L10n.tr("输入目标文件夹路径：", "Enter destination folder path:"))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField(
                    L10n.tr("目标目录路径", "Destination Folder"),
                    text: $destinationPath
                )
                .textFieldStyle(.roundedBorder)

                if !role.isRemote {
                    Button(L10n.tr("选取…", "Choose…")) {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        panel.directoryURL = URL(fileURLWithPath: destinationPath)
                        if panel.runModal() == .OK, let url = panel.url {
                            destinationPath = url.path
                        }
                    }
                }
            }

            HStack {
                Button(L10n.tr("取消", "Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(L10n.tr("移动", "Move")) {
                    let target = destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !target.isEmpty else { return }
                    workspace.moveEntries(entries, toDirectory: target, in: role, layout: layout)
                    dismiss()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(destinationPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || entries.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

// MARK: - Transmit 5 Slim 24pt Activity Bar (View -> Show Activity Bar)

struct ActivityBarView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: RulesAndTranscriptStore

    init(workspace: Workspace) {
        self.workspace = workspace
        self._store = ObservedObject(wrappedValue: workspace.rulesAndTranscriptStore)
    }

    private var activeTask: TransferTaskItem? {
        workspace.transferTasks.first(where: { $0.state == .inProgress })
            ?? workspace.transferTasks.first(where: { $0.state == .queued })
    }

    private var latestFailedTask: TransferTaskItem? {
        workspace.transferTasks.first(where: { $0.state == .failed })
    }

    var body: some View {
        HStack(spacing: 10) {
            if let task = activeTask {
                Image(systemName: task.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(task.direction == .upload ? Color.blue : Color.orange)

                Text(task.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if workspace.activeTransferCount > 1 {
                    Text(L10n.tr("等 \(workspace.activeTransferCount) 项", "+\(workspace.activeTransferCount - 1) more"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                ProgressView(value: task.progress)
                    .progressViewStyle(.linear)
                    .frame(width: 120)

                Text("\(workspace.overallTransferSpeed)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    workspace.cancelAllTransfers()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("取消全部传输", "Cancel All Transfers"))
                .accessibilityLabel(L10n.tr("取消全部传输", "Cancel All Transfers"))
            } else if let failed = latestFailedTask {
                let sanitized = TranscriptRedactor.sanitize(failed.error ?? "")
                let diagnosis = TransferErrorDiagnostics.diagnose(sanitized, protocolKind: workspace.connectedProfile?.protocolKind)
                let summary = diagnosis.category == .unknown ? diagnosis.technicalDetail : diagnosis.summary
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
                Text("\(failed.name): \(summary.isEmpty ? L10n.tr("传输失败", "Transfer failed") : summary)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(summary)\n\(diagnosis.suggestion)")
                Spacer()
                Button(L10n.tr("查看队列…", "View Queue…")) {
                    store.activeDrawerTab = .queue
                    store.isActivityDrawerVisible = true
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            } else {
                Image(systemName: "arrow.up.arrow.down.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                Text(L10n.tr("活动栏 · 无正在进行的传输", "Activity Bar · Idle"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("传输日志…", "Transcript…")) {
                    store.activeDrawerTab = .transcript
                    store.isActivityDrawerVisible = true
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(.bar)
    }
}

// MARK: - Detached Auxiliary Windows (Transfers & Transcript Windows)

struct TransfersWindowView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: RulesAndTranscriptStore
    @State private var selectedFilter: TransferFilter = .all

    init(workspace: Workspace) {
        self.workspace = workspace
        self._store = ObservedObject(wrappedValue: workspace.rulesAndTranscriptStore)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L10n.tr("传输队列", "Transfers"))
                    .font(.headline)

                if workspace.activeTransferCount > 0 {
                    Text("\(workspace.activeTransferCount) · \(workspace.overallTransferSpeed)")
                        .font(.caption.monospacedDigit().bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                Picker("", selection: $selectedFilter) {
                    ForEach([TransferFilter.all, .active, .failed, .completed], id: \.self) { filter in
                        Text("\(filter.localizedTitle) (\(store.count(for: filter)))").tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)

                Button {
                    workspace.toggleQueuePause()
                } label: {
                    Image(systemName: workspace.isQueuePaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.borderless)
                .disabled(workspace.activeTransferCount == 0 && !workspace.isQueuePaused)
                .help(workspace.isQueuePaused ? L10n.tr("恢复", "Resume") : L10n.tr("暂停", "Pause"))

                Button {
                    workspace.clearCompletedTransfers()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(store.count(for: .completed) == 0)
                .help(L10n.tr("清除已完成", "Clear Completed"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            let items = store.filteredTransferTasks(selectedFilter)
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(L10n.tr("暂无传输任务", "No Transfers"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(item.direction == .upload ? Color.blue : Color.orange)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            if item.state == .inProgress {
                                ProgressView(value: item.progress)
                                    .progressViewStyle(.linear)
                            } else if let err = item.error {
                                Text(TranscriptRedactor.sanitize(err))
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Text(item.state.localizedTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if item.state == .inProgress || item.state == .queued {
                            Button {
                                workspace.cancelTransfer(item.id)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                        } else if item.state == .failed || item.state == .cancelled {
                            Button {
                                workspace.retryTransfer(item.id)
                            } label: {
                                Image(systemName: "arrow.clockwise.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            }
        }
        .frame(minWidth: 540, minHeight: 340)
    }
}

struct TranscriptWindowView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: RulesAndTranscriptStore
    @State private var selectedCategory: TranscriptCategory? = nil
    @State private var searchText: String = ""

    init(workspace: Workspace) {
        self.workspace = workspace
        self._store = ObservedObject(wrappedValue: workspace.rulesAndTranscriptStore)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.tr("传输日志 (Transcript)", "Transcript"))
                    .font(.headline)

                Picker("", selection: $selectedCategory) {
                    Text(L10n.tr("全部", "All")).tag(Optional<TranscriptCategory>.none)
                    ForEach(TranscriptCategory.allCases) { cat in
                        Text(cat.localizedTitle).tag(Optional(cat))
                    }
                }
                .labelsHidden()
                .frame(width: 130)

                TextField(L10n.tr("搜索脱敏日志…", "Filter sanitized transcript…"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Spacer()

                Button {
                    store.copyTranscript(category: selectedCategory, search: searchText)
                    workspace.flashNotice(L10n.tr("已复制脱敏日志", "Copied Sanitized Transcript"))
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("复制日志", "Copy Transcript"))

                Button {
                    store.exportSanitizedTranscriptWithSavePanel(category: selectedCategory, search: searchText)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("导出日志…", "Export Transcript…"))

                Button {
                    store.clearTranscript()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("清空日志", "Clear Transcript"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            let entries = store.filteredTranscriptEntries(category: selectedCategory, search: searchText)
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(L10n.tr("暂无脱敏日志记录", "No Transcript Entries"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(L10n.formatTimestamp(entry.timestamp))
                                    .foregroundStyle(.tertiary)
                                Text("[\(entry.category.localizedTitle)]")
                                    .foregroundStyle(.secondary)
                                Text(TranscriptRedactor.sanitize(entry.message))
                                    .foregroundStyle(entry.category == .error ? Color.red : Color.primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(minWidth: 640, minHeight: 360)
    }
}
