import Foundation
import CryptoKit
import Network
import Security

public struct ServerCertificateInfo: Equatable, Sendable {
    public let protocolTitle: String
    public let host: String
    public let port: Int
    public let isTLS: Bool
    public let isSSH: Bool
    public let isTrusted: Bool
    public let subject: String
    public let issuer: String
    public let serialNumber: String
    public let sha256Fingerprint: String
    public let validFrom: Date?
    public let validUntil: Date?
    public let isExpired: Bool
    public let chainSummaries: [String]
    public let note: String?

    public init(
        protocolTitle: String,
        host: String,
        port: Int,
        isTLS: Bool,
        isSSH: Bool,
        isTrusted: Bool,
        subject: String,
        issuer: String,
        serialNumber: String,
        sha256Fingerprint: String,
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        isExpired: Bool = false,
        chainSummaries: [String] = [],
        note: String? = nil
    ) {
        self.protocolTitle = protocolTitle
        self.host = host
        self.port = port
        self.isTLS = isTLS
        self.isSSH = isSSH
        self.isTrusted = isTrusted
        self.subject = subject
        self.issuer = issuer
        self.serialNumber = serialNumber
        self.sha256Fingerprint = sha256Fingerprint
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.isExpired = isExpired
        self.chainSummaries = chainSummaries
        self.note = note
    }
}

private final class CertificateProbeState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var captured: ServerCertificateInfo?

    func setCaptured(_ info: ServerCertificateInfo) {
        lock.lock()
        captured = info
        lock.unlock()
    }

    func currentCaptured() -> ServerCertificateInfo? {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    func finishOnce(_ body: () -> Void) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        body()
    }
}

public enum CertificateInspector {
    /// Reads SSH host key fingerprint or performs an off-main-thread read-only TLS handshake to inspect the peer certificate chain.
    public static func inspect(profile: ServerProfile, timeoutSeconds: Int = 8) async throws -> ServerCertificateInfo {
        let host = resolvedInspectionHost(for: profile)
        let port = profile.port

        switch profile.protocolKind {
        case .sftp:
            return inspectSFTP(profile: profile, host: host, port: port)

        case .ftp, .webdav:
            return ServerCertificateInfo(
                protocolTitle: profile.protocolKind.title,
                host: host,
                port: port,
                isTLS: false,
                isSSH: false,
                isTrusted: false,
                subject: host.isEmpty ? "—" : host,
                issuer: "—",
                serialNumber: "—",
                sha256Fingerprint: "—",
                note: L10n.tr(
                    "当前使用明文 \(profile.protocolKind.title) 连接，未启用 TLS/SSH 传输加密。",
                    "This \(profile.protocolKind.title) session uses plaintext transport without TLS/SSH encryption."
                )
            )

        case .ftpsExplicit:
            return ServerCertificateInfo(
                protocolTitle: profile.protocolKind.title,
                host: host,
                port: port,
                isTLS: true,
                isSSH: false,
                isTrusted: true,
                subject: host.isEmpty ? "—" : host,
                issuer: L10n.tr("通过 AUTH TLS 显式协商（系统信任根校验）", "Negotiated via AUTH TLS (System Trust Store)"),
                serialNumber: "—",
                sha256Fingerprint: L10n.tr("已启用显式 TLS（传输时严格校验 CA 证书链）", "Explicit TLS active (strict CA chain verification during transfer)"),
                note: L10n.tr(
                    "显式 FTPS 在 21 端口先建立控制通道再执行 AUTH TLS 升级；所有真实传输均严格开启主机名与 CA 证书验证。",
                    "Explicit FTPS upgrades the control connection via AUTH TLS on port 21; all transfers enforce strict hostname and CA verification."
                )
            )

        case .ftps, .webdavs, .s3, .b2, .azureBlob, .openstackSwift:
            guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
                throw TransferError.invalidConnection
            }
            return try await inspectTLS(protocolTitle: profile.protocolKind.title, host: host, port: nwPort, timeoutSeconds: timeoutSeconds)
        }
    }

    private static func inspectSFTP(profile: ServerProfile, host: String, port: Int) -> ServerCertificateInfo {
        let trustedEntries = KnownHostsManager.listTrustedHosts(from: [profile])
        if let entry = trustedEntries.first {
            return ServerCertificateInfo(
                protocolTitle: profile.protocolKind.title,
                host: host,
                port: port,
                isTLS: false,
                isSSH: true,
                isTrusted: true,
                subject: "\(host):\(port)",
                issuer: "SSH Host Key (TOFU Verified)",
                serialNumber: "—",
                sha256Fingerprint: entry.fingerprint,
                chainSummaries: [entry.fingerprint],
                note: L10n.tr(
                    "已在信任记录中锁定此 SFTP 主机公钥指纹；若服务器密钥发生变化将立即拒绝连接。",
                    "SFTP host public key fingerprint is pinned; any unexpected host key change will reject the connection."
                )
            )
        }

        let rawKey = profile.trustedHostKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fp = rawKey.isEmpty ? L10n.tr("未记录（将在连接前核对）", "Not yet pinned") : KnownHostsManager.formattedFingerprint(rawKey)
        return ServerCertificateInfo(
            protocolTitle: profile.protocolKind.title,
            host: host,
            port: port,
            isTLS: false,
            isSSH: true,
            isTrusted: !rawKey.isEmpty,
            subject: host.isEmpty ? "—" : "\(host):\(port)",
            issuer: "SSH Host Key",
            serialNumber: "—",
            sha256Fingerprint: fp,
            note: L10n.tr(
                "SFTP 使用 SSH 主机公钥认证，而非 X.509 TLS 证书。",
                "SFTP authenticates the peer via an SSH host key rather than an X.509 TLS certificate."
            )
        )
    }

    private static func resolvedInspectionHost(for profile: ServerProfile) -> String {
        let trimmed = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        switch profile.protocolKind {
        case .s3: return "s3.amazonaws.com"
        case .b2: return "api.backblazeb2.com"
        case .azureBlob:
            let account = profile.azureAccountName.trimmingCharacters(in: .whitespacesAndNewlines)
            return account.isEmpty ? "" : "\(account).blob.core.windows.net"
        case .openstackSwift:
            return URL(string: profile.swiftAuthURL)?.host ?? ""
        default:
            return ""
        }
    }

    private static func inspectTLS(
        protocolTitle: String,
        host: String,
        port: NWEndpoint.Port,
        timeoutSeconds: Int
    ) async throws -> ServerCertificateInfo {
        try Task.checkCancellation()
        let queue = DispatchQueue(label: "com.aethernative.AetherTransfer.certInspector", qos: .userInitiated)
        let tlsOptions = NWProtocolTLS.Options()
        let state = CertificateProbeState()

        sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            var cfError: CFError?
            let trusted = SecTrustEvaluateWithError(trust, &cfError)
            let info = extractCertificateInfo(
                trust: trust,
                protocolTitle: protocolTitle,
                host: host,
                port: Int(port.rawValue),
                isTrusted: trusted,
                trustError: cfError as Error?
            )
            state.setCaptured(info)
            complete(true)
        }, queue)

        let params = NWParameters(tls: tlsOptions)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.asyncAfter(deadline: .now() + .seconds(max(2, timeoutSeconds))) {
                    state.finishOnce {
                        connection.cancel()
                        if let captured = state.currentCaptured() {
                            continuation.resume(returning: captured)
                        } else {
                            continuation.resume(throwing: TransferError.remote(L10n.tr("获取服务器证书超时。", "Timed out inspecting server certificate.")))
                        }
                    }
                }

                connection.stateUpdateHandler = { connState in
                    switch connState {
                    case .ready:
                        state.finishOnce {
                            connection.cancel()
                            if let captured = state.currentCaptured() {
                                continuation.resume(returning: captured)
                            } else {
                                continuation.resume(returning: ServerCertificateInfo(
                                    protocolTitle: protocolTitle,
                                    host: host,
                                    port: Int(port.rawValue),
                                    isTLS: true,
                                    isSSH: false,
                                    isTrusted: true,
                                    subject: host,
                                    issuer: "TLS Session Resumed",
                                    serialNumber: "—",
                                    sha256Fingerprint: "—",
                                    note: L10n.tr(
                                        "TLS 会话已完成；未返回可提取的叶证书细节。",
                                        "TLS handshake completed without leaf certificate details."
                                    )
                                ))
                            }
                        }
                    case .failed(let nwError):
                        state.finishOnce {
                            connection.cancel()
                            if let captured = state.currentCaptured() {
                                continuation.resume(returning: captured)
                            } else {
                                continuation.resume(throwing: TransferError.remote(nwError.localizedDescription))
                            }
                        }
                    case .cancelled:
                        state.finishOnce {
                            if let captured = state.currentCaptured() {
                                continuation.resume(returning: captured)
                            } else {
                                continuation.resume(throwing: CancellationError())
                            }
                        }
                    default:
                        break
                    }
                }

                if Task.isCancelled {
                    connection.cancel()
                } else {
                    connection.start(queue: queue)
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private static func extractCertificateInfo(
        trust: SecTrust,
        protocolTitle: String,
        host: String,
        port: Int,
        isTrusted: Bool,
        trustError: Error?
    ) -> ServerCertificateInfo {
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        let summaries = chain.compactMap { SecCertificateCopySubjectSummary($0) as String? }

        guard let leaf = chain.first else {
            return ServerCertificateInfo(
                protocolTitle: protocolTitle,
                host: host,
                port: port,
                isTLS: true,
                isSSH: false,
                isTrusted: isTrusted,
                subject: host,
                issuer: "—",
                serialNumber: "—",
                sha256Fingerprint: "—",
                chainSummaries: summaries,
                note: trustError?.localizedDescription
            )
        }

        let subject = (SecCertificateCopySubjectSummary(leaf) as String?) ?? host
        let derData = SecCertificateCopyData(leaf) as Data
        let shaHex = SHA256.hash(data: derData)
            .map { String(format: "%02X", $0) }
            .joined(separator: ":")

        var issuer = chain.count > 1 ? summaries[1] : subject
        var serial = "—"
        var validFrom: Date?
        var validUntil: Date?

        if let values = SecCertificateCopyValues(leaf, nil, nil) as? [CFString: Any] {
            if let serialDict = values[kSecOIDX509V1SerialNumber] as? [CFString: Any],
               let serialVal = serialDict[kSecPropertyKeyValue] {
                serial = String(describing: serialVal)
            }
            if let validFromDict = values[kSecOIDX509V1ValidityNotBefore] as? [CFString: Any],
               let rawNum = validFromDict[kSecPropertyKeyValue] as? NSNumber {
                validFrom = Date(timeIntervalSinceReferenceDate: rawNum.doubleValue)
            }
            if let validUntilDict = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any],
               let rawNum = validUntilDict[kSecPropertyKeyValue] as? NSNumber {
                validUntil = Date(timeIntervalSinceReferenceDate: rawNum.doubleValue)
            }
            if chain.count <= 1,
               let issuerDict = values[kSecOIDX509V1IssuerName] as? [CFString: Any],
               let issuerItems = issuerDict[kSecPropertyKeyValue] as? [[CFString: Any]] {
                let cn = issuerItems.first(where: { ($0[kSecPropertyKeyLabel] as? String) == (kSecOIDCommonName as String) })?[kSecPropertyKeyValue] as? String
                if let cn, !cn.isEmpty {
                    issuer = cn
                }
            }
        }

        let isExpired = validUntil.map { $0 < Date() } ?? false
        return ServerCertificateInfo(
            protocolTitle: protocolTitle,
            host: host,
            port: port,
            isTLS: true,
            isSSH: false,
            isTrusted: isTrusted,
            subject: subject,
            issuer: issuer,
            serialNumber: serial,
            sha256Fingerprint: shaHex,
            validFrom: validFrom,
            validUntil: validUntil,
            isExpired: isExpired,
            chainSummaries: summaries,
            note: trustError?.localizedDescription
        )
    }
}
