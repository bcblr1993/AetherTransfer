import Foundation

// MARK: - Error Categories & Diagnosis Models

/// Normalized root-cause categories for file transfer and remote connection errors.
public enum ErrorCategory: String, CaseIterable, Equatable, Hashable, Sendable {
    case networkReset
    case timeout
    case authentication
    case hostKeyChanged
    case tlsCertificate
    case permissionDenied
    case conflict
    case notFound
    case quotaOrDiskFull
    case unknown
}

/// User-facing bilingual diagnosis paired with a secret-redacted technical detail string.
public struct ErrorDiagnosis: Equatable, Hashable, Sendable {
    public let category: ErrorCategory
    public let summary: String
    public let suggestion: String
    public let technicalDetail: String

    public init(category: ErrorCategory, summary: String, suggestion: String, technicalDetail: String) {
        self.category = category
        self.summary = summary
        self.suggestion = suggestion
        self.technicalDetail = technicalDetail
    }
}

// MARK: - Transfer Error Diagnostics

/// Maps raw libcurl / SFTP / FTP / TLS / cloud storage / filesystem errors to bilingual diagnoses.
public enum TransferErrorDiagnostics {
    private struct Rule: Sendable {
        let category: ErrorCategory
        let matches: @Sendable (String, TransferProtocol?) -> Bool
    }

    private static let rules: [Rule] = [
        // 1. Host key verification / fingerprint mismatch (checked before generic TLS & auth)
        Rule(category: .hostKeyChanged) { lower, proto in
            if containsAny(lower, [
                "remote host identification has changed",
                "host key verification failed",
                "host key mismatch",
                "host key changed",
                "ssh remote key",
                "known_hosts",
                "主机密钥已变化",
                "主机密钥不匹配",
                "服务器指纹不匹配"
            ]) {
                return true
            }
            if proto == .sftp && containsAny(lower, ["curle_peer_failed_verification", "host key"]) {
                return true
            }
            return false
        },

        // 2. Timeouts (checked before TLS & networkReset so e.g. "SSL connection timeout" classifies as .timeout)
        Rule(category: .timeout) { lower, _ in
            containsAny(lower, [
                "timed out",
                "timeout",
                "time-out",
                "time out",
                "curle_operation_timedout",
                "curle_operation_timeouted",
                "etimedout",
                "nsurlerrortimedout",
                "http 408",
                "http 504",
                "504 gateway",
                "requesttimeout",
                "连接超时",
                "操作超时",
                "读取超时",
                "响应超时",
                "超时"
            ])
        },

        // 3. TLS / SSL certificate errors
        Rule(category: .tlsCertificate) { lower, proto in
            if proto != .sftp && lower.contains("curle_peer_failed_verification") {
                return true
            }
            return containsAny(lower, [
                "ssl certificate",
                "certificate problem",
                "self-signed certificate",
                "self signed certificate",
                "certificate has expired",
                "certificate is not yet valid",
                "certificate verify failed",
                "unable to get local issuer certificate",
                "untrusted certificate",
                "invalid certificate",
                "hostname mismatch",
                "curle_ssl_",
                "nsurlerrorservercertificate",
                "nsurlerrorsecureconnectionfailed",
                "x509",
                "tls handshake",
                "ssl handshake",
                "证书无效",
                "证书已过期",
                "自签名证书",
                "证书不受信任",
                "证书校验失败"
            ])
        },

        // 4. Authentication & credential errors (checked before permissionDenied for SSH publickey & S3 SignatureDoesNotMatch)
        Rule(category: .authentication) { lower, _ in
            containsAny(lower, [
                "authentication failed",
                "auth fail",
                "login incorrect",
                "login failed",
                "bad credentials",
                "invalid credentials",
                "no more authentication methods",
                "permission denied (publickey",
                "permission denied (password",
                "permission denied (keyboard-interactive",
                "curle_login_denied",
                "curle_ftp_weird_pass_reply",
                "libssh2_error_authentication_failed",
                "invalidaccesskeyid",
                "signaturedoesnotmatch",
                "expiredtoken",
                "invalidtoken",
                "authenticationfailed",
                "401 unauthorized",
                "http 401",
                "530 login",
                "530 not logged in",
                "530 authentication",
                "530 user",
                "认证失败",
                "身份验证失败",
                "密码错误",
                "口令错误",
                "登录失败",
                "凭据无效",
                "未授权"
            ])
        },

        // 5. Storage quota or local/remote disk full
        Rule(category: .quotaOrDiskFull) { lower, _ in
            containsAny(lower, [
                "no space left on device",
                "enospc",
                "disk full",
                "not enough space",
                "insufficient space",
                "insufficient storage",
                "quota exceeded",
                "exceeded storage allocation",
                "over quota",
                "storage limit",
                "http 507",
                "507 insufficient storage",
                "552 exceeded",
                "452 insufficient",
                "curle_filesize_exceeded",
                "nsfilewriteoutofspaceerror",
                "磁盘空间不足",
                "设备空间不足",
                "配额已满",
                "超出配额",
                "存储空间不足"
            ])
        },

        // 6. Conflict / already exists / precondition failure
        Rule(category: .conflict) { lower, _ in
            containsAny(lower, [
                "already exists",
                "file exists",
                "target exists",
                "destination exists",
                "eexist",
                "409 conflict",
                "http 409",
                "412 precondition",
                "http 412",
                "preconditionfailed",
                "conditionalrequestconflict",
                "http 423",
                "resource is locked",
                "目标已经存在",
                "文件已存在",
                "名称冲突",
                "版本冲突"
            ])
        },

        // 7. Permission denied / forbidden / read-only filesystem (checked before generic 550 notFound)
        Rule(category: .permissionDenied) { lower, _ in
            containsAny(lower, [
                "ssh_fx_permission_denied",
                "libssh2_fx_permission_denied",
                "550 permission denied",
                "550 access is denied",
                "553 could not create file",
                "permission denied",
                "access denied",
                "access is denied",
                "accessdenied",
                "403 forbidden",
                "http 403",
                "operation not permitted",
                "eacces",
                "eperm",
                "read-only file system",
                "erofs",
                "curle_remote_access_denied",
                "权限不足",
                "拒绝访问",
                "没有权限",
                "只读文件系统"
            ])
        },

        // 8. Not found / missing path / bucket / key
        Rule(category: .notFound) { lower, _ in
            containsAny(lower, [
                "ssh_fx_no_such_file",
                "libssh2_fx_no_such_file",
                "no such file",
                "not found",
                "does not exist",
                "doesn't exist",
                "enoent",
                "cannot find",
                "path not found",
                "404 not found",
                "http 404",
                "nosuchkey",
                "nosuchbucket",
                "containernotfound",
                "blobnotfound",
                "550 failed to open",
                "550 no such",
                "550 file unavailable",
                "550 cwd failed",
                "curle_remote_file_not_found",
                "curle_ftp_couldnt_retr_file",
                "不存在",
                "未找到",
                "找不到文件"
            ])
        },

        // 9. Network drops, resets, refusals, and DNS failures
        Rule(category: .networkReset) { lower, _ in
            containsAny(lower, [
                "connection reset",
                "econnreset",
                "broken pipe",
                "epipe",
                "connection closed",
                "unexpected eof",
                "got nothing",
                "empty reply",
                "connection refused",
                "econnrefused",
                "could not connect",
                "couldn't connect",
                "failed to connect",
                "could not resolve host",
                "couldn't resolve host",
                "name or service not known",
                "nodename nor servname",
                "network is unreachable",
                "host is unreachable",
                "enetunreach",
                "ehostunreach",
                "network connection was lost",
                "curle_couldnt_resolve_host",
                "curle_couldnt_connect",
                "curle_got_nothing",
                "curle_send_error",
                "curle_recv_error",
                "nsurlerrornetworkconnectionlost",
                "nsurlerrorcannotconnecttohost",
                "nsurlerrorcannotfindhost",
                "nsurlerrornotconnectedtointernet",
                "连接被重置",
                "连接已断开",
                "连接被拒绝",
                "无法解析主机",
                "无法连接到服务器",
                "网络不可达"
            ])
        }
    ]

    /// Diagnoses a raw error string into a categorized bilingual summary, actionable suggestion,
    /// and secret-redacted `technicalDetail`.
    public static func diagnose(_ rawError: String, protocolKind: TransferProtocol? = nil) -> ErrorDiagnosis {
        let sanitizedDetail = TranscriptRedactor.sanitize(rawError.trimmingCharacters(in: .whitespacesAndNewlines))
        let lower = sanitizedDetail.lowercased()

        let category = rules.first(where: { $0.matches(lower, protocolKind) })?.category ?? .unknown
        let copy = localizedCopy(for: category, protocolKind: protocolKind)

        return ErrorDiagnosis(
            category: category,
            summary: copy.summary,
            suggestion: copy.suggestion,
            technicalDetail: sanitizedDetail
        )
    }

    /// Convenience overload diagnosing any `Error` (recognizing typed `TransferError` cases directly).
    public static func diagnose(_ error: any Error, protocolKind: TransferProtocol? = nil) -> ErrorDiagnosis {
        if let transferError = error as? TransferError {
            switch transferError {
            case .hostKeyRequired(_, let changed):
                let category: ErrorCategory = changed ? .hostKeyChanged : .authentication
                let copy = localizedCopy(for: category, protocolKind: protocolKind)
                return ErrorDiagnosis(
                    category: category,
                    summary: copy.summary,
                    suggestion: copy.suggestion,
                    technicalDetail: TranscriptRedactor.sanitize(transferError.localizedDescription)
                )
            case .conflict(let name):
                let copy = localizedCopy(for: .conflict, protocolKind: protocolKind)
                return ErrorDiagnosis(
                    category: .conflict,
                    summary: copy.summary,
                    suggestion: copy.suggestion,
                    technicalDetail: TranscriptRedactor.sanitize("Conflict: \(name)")
                )
            default:
                break
            }
        }
        return diagnose(error.localizedDescription, protocolKind: protocolKind)
    }

    private static func containsAny(_ haystack: String, _ needles: [String]) -> Bool {
        needles.contains { haystack.contains($0) }
    }

    private static func localizedCopy(
        for category: ErrorCategory,
        protocolKind: TransferProtocol?
    ) -> (summary: String, suggestion: String) {
        switch category {
        case .networkReset:
            return (
                L10n.tr("网络连接中断或无法建立连接", "Network connection was reset or unreachable"),
                networkResetSuggestion(for: protocolKind)
            )
        case .timeout:
            return (
                L10n.tr("服务器响应或传输操作超时", "Server response or transfer operation timed out"),
                timeoutSuggestion(for: protocolKind)
            )
        case .authentication:
            return (
                L10n.tr("身份验证失败，凭据被拒绝", "Authentication failed; credentials were rejected"),
                authenticationSuggestion(for: protocolKind)
            )
        case .hostKeyChanged:
            return (
                L10n.tr("SSH 主机密钥发生变化，连接已被安全拦截", "SSH host key changed; connection blocked for security"),
                L10n.tr(
                    "请与服务器管理员核对最新主机指纹；确认非中间人攻击后，再更新受信任的主机密钥。",
                    "Verify the new host fingerprint with your server administrator before trusting the updated key."
                )
            )
        case .tlsCertificate:
            return (
                L10n.tr("TLS/SSL 证书校验失败", "TLS/SSL certificate verification failed"),
                L10n.tr(
                    "请检查服务器证书是否过期、域名是否匹配，或将受信任的根证书添加到系统钥匙串。",
                    "Verify that the server certificate is valid, unexpired, and matches the hostname, or trust its CA in Keychain."
                )
            )
        case .permissionDenied:
            return (
                L10n.tr("权限不足，服务器或本地拒绝操作", "Permission denied by the remote server or local filesystem"),
                permissionSuggestion(for: protocolKind)
            )
        case .conflict:
            return (
                L10n.tr("目标路径已存在同名项目或发生版本冲突", "Target already exists or a resource conflict occurred"),
                L10n.tr(
                    "请选择覆盖、保留两者（重命名）或跳过冲突项目后再试。",
                    "Choose Overwrite, Keep Both, or Skip for the conflicting item and retry."
                )
            )
        case .notFound:
            return (
                L10n.tr("未找到目标文件、目录或存储路径", "Target file, directory, or storage path was not found"),
                L10n.tr(
                    "请刷新目录列表确认路径拼写正确且文件未被移动或删除。",
                    "Refresh the directory listing to verify the path spelling and confirm the item still exists."
                )
            )
        case .quotaOrDiskFull:
            return (
                L10n.tr("磁盘空间不足或已超出账户存储配额", "Disk space is full or storage quota was exceeded"),
                L10n.tr(
                    "请清理本地或服务器多余文件释放空间，或联系管理员扩容配额后重试。",
                    "Free up local or remote storage space, or increase your account quota before retrying."
                )
            )
        case .unknown:
            return (
                L10n.tr("传输或远程操作发生未知错误", "An unexpected transfer or remote error occurred"),
                L10n.tr(
                    "请查看下方脱敏后的技术详情及传输日志，确认服务器状态后重试。",
                    "Review the redacted technical details and protocol transcript, verify server status, and retry."
                )
            )
        }
    }

    private static func networkResetSuggestion(for protocolKind: TransferProtocol?) -> String {
        switch protocolKind {
        case .ftp, .ftps, .ftpsExplicit:
            return L10n.tr(
                "请检查主机地址、端口、代理及防火墙设置；FTP 传输建议开启被动模式（PASV）后重试。",
                "Check host, port, proxy, and firewall rules; for FTP, ensure Passive Mode (PASV) is enabled and retry."
            )
        default:
            return L10n.tr(
                "请检查网络连接、DNS 解析、代理设置及服务器端口是否可达，然后重试传输。",
                "Check your internet connection, DNS resolution, proxy settings, and server port reachability, then retry."
            )
        }
    }

    private static func timeoutSuggestion(for protocolKind: TransferProtocol?) -> String {
        switch protocolKind {
        case .ftp, .ftps, .ftpsExplicit:
            return L10n.tr(
                "请在连接设置中适当增大超时时间，并检查防火墙是否拦截 FTP 数据端口或尝试切换被动模式。",
                "Increase the connection timeout in profile settings, and check firewall rules or FTP passive mode."
            )
        default:
            return L10n.tr(
                "请在连接设置中适当调高超时秒数，检查网络延迟或服务器负载后重试。",
                "Increase the connection timeout in profile settings and check network latency or server load before retrying."
            )
        }
    }

    private static func authenticationSuggestion(for protocolKind: TransferProtocol?) -> String {
        switch protocolKind {
        case .sftp:
            return L10n.tr(
                "请核对用户名、密码或 SSH 私钥与口令，确认公钥已添加到服务器 authorized_keys。",
                "Verify your username, password, or SSH private key and passphrase, and ensure your public key is authorized."
            )
        case .s3, .b2, .azureBlob, .openstackSwift:
            return L10n.tr(
                "请核对 Access Key / Token 凭据是否有效或过期，并确认系统时间准确无误。",
                "Verify your Access Key or token credentials, check for expiration, and ensure your system clock is accurate."
            )
        default:
            return L10n.tr(
                "请核对用户名、密码或访问令牌是否正确，必要时在连接设置中重新输入凭据。",
                "Verify your username, password, or access token and re-enter credentials in the server profile if needed."
            )
        }
    }

    private static func permissionSuggestion(for protocolKind: TransferProtocol?) -> String {
        switch protocolKind {
        case .s3, .b2, .azureBlob, .openstackSwift:
            return L10n.tr(
                "请检查云存储桶策略或 IAM/ACL 权限，确认当前账号具备读写或删除对应对象的权限。",
                "Check your bucket policy or IAM/ACL permissions to ensure this account can access the target object."
            )
        default:
            return L10n.tr(
                "请检查远程目录或本地目标路径的读写权限，确认账号对目标位置拥有足够的操作权限。",
                "Check read/write permissions on the remote or local target path and confirm your account has sufficient access."
            )
        }
    }
}
