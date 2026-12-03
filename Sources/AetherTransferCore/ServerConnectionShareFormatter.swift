import Foundation

/// Formats a `ServerProfile` into a clean multi-line connection summary suitable for sharing.
/// Passwords/keys are omitted by default and only appended when a non-empty `password` is explicitly provided.
public enum ServerConnectionShareFormatter {
    public static func format(_ profile: ServerProfile, password: String? = nil) -> String {
        var lines: [String] = []

        let name = trimmed(profile.name)
        if !name.isEmpty {
            lines.append("\(L10n.tr("名称", "Name")): \(name)")
        }

        lines.append("\(L10n.tr("协议", "Protocol")): \(protocolDisplay(for: profile))")

        let host = resolvedHost(for: profile)
        if !host.isEmpty {
            lines.append("\(L10n.tr("主机", "Host")): \(host)")
        }

        let effectivePort = (1...65535).contains(profile.port) ? profile.port : profile.protocolKind.defaultPort
        lines.append("\(L10n.tr("端口", "Port")): \(effectivePort)")

        appendIdentityAndProtocolFields(for: profile, into: &lines)

        let pathDisplay = normalizedPath(profile.initialPath)
        lines.append("\(L10n.tr("初始路径", "Initial Path")): \(pathDisplay)")

        if let urlString = nonSecretConnectionURL(for: profile, host: host, port: effectivePort, path: pathDisplay) {
            lines.append("\(L10n.tr("连接地址 (URL)", "Connection URL")): \(urlString)")
        }

        if let password, !password.isEmpty {
            lines.append("\(secretLabel(for: profile)): \(password)")
        }

        return lines.joined(separator: "\n")
    }

    private static func protocolDisplay(for profile: ServerProfile) -> String {
        switch profile.protocolKind {
        case .ftp, .ftps, .ftpsExplicit:
            let mode = profile.ftpPassiveMode
                ? L10n.tr("被动模式 (PASV)", "Passive (PASV)")
                : L10n.tr("主动模式 (PORT)", "Active (PORT)")
            return "\(profile.protocolKind.title) (\(mode))"
        case .sftp, .webdav, .webdavs, .s3, .b2, .azureBlob, .openstackSwift:
            return profile.protocolKind.title
        }
    }

    private static func appendIdentityAndProtocolFields(for profile: ServerProfile, into lines: inout [String]) {
        let username = trimmed(profile.username)

        switch profile.protocolKind {
        case .s3:
            if !username.isEmpty {
                lines.append("\(L10n.tr("用户名 (Access Key ID)", "Username (Access Key ID)")): \(username)")
            }
            let bucket = trimmed(profile.s3Bucket)
            if !bucket.isEmpty {
                lines.append("\(L10n.tr("存储桶 (Bucket)", "Bucket")): \(bucket)")
            }
            let region = trimmed(profile.s3Region)
            if !region.isEmpty {
                lines.append("\(L10n.tr("区域 (Region)", "Region")): \(region)")
            }
            if profile.s3PathStyle {
                lines.append("\(L10n.tr("寻址方式", "Addressing")): Path-Style")
            }

        case .b2:
            if !username.isEmpty {
                lines.append("\(L10n.tr("用户名 (Key ID)", "Username (Key ID)")): \(username)")
            }
            let bucketName = trimmed(profile.b2BucketName)
            if !bucketName.isEmpty {
                lines.append("\(L10n.tr("存储桶 (Bucket)", "Bucket")): \(bucketName)")
            }
            let bucketId = trimmed(profile.b2BucketId)
            if !bucketId.isEmpty {
                lines.append("Bucket ID: \(bucketId)")
            }

        case .azureBlob:
            let account = trimmed(profile.azureAccountName)
            if !account.isEmpty {
                lines.append("\(L10n.tr("存储账户 (Account)", "Account")): \(account)")
            }
            if !username.isEmpty && username != account {
                lines.append("\(L10n.tr("用户名", "Username")): \(username)")
            }
            let container = trimmed(profile.azureContainer)
            if !container.isEmpty {
                lines.append("\(L10n.tr("容器 (Container)", "Container")): \(container)")
            }
            if profile.azureUseSAS {
                lines.append("\(L10n.tr("认证方式", "Auth Mode")): SAS Token")
            }

        case .openstackSwift:
            if !username.isEmpty {
                lines.append("\(L10n.tr("用户名", "Username")): \(username)")
            }
            let authURL = trimmed(profile.swiftAuthURL)
            if !authURL.isEmpty {
                lines.append("\(L10n.tr("认证地址 (Auth URL)", "Auth URL")): \(authURL)")
            }
            let container = trimmed(profile.swiftContainer)
            if !container.isEmpty {
                lines.append("\(L10n.tr("容器 (Container)", "Container")): \(container)")
            }
            let tenant = trimmed(profile.swiftTenantOrProject)
            if !tenant.isEmpty {
                lines.append("\(L10n.tr("租户 / 项目", "Tenant / Project")): \(tenant)")
            }

        case .sftp:
            if !username.isEmpty {
                lines.append("\(L10n.tr("用户名", "Username")): \(username)")
            }
            if profile.useSSHAgent {
                lines.append("\(L10n.tr("认证方式", "Authentication")): SSH Agent")
            }
            let keyPath = trimmed(profile.privateKeyPath)
            if !keyPath.isEmpty {
                lines.append("\(L10n.tr("SSH 私钥路径", "Private Key")): \(keyPath)")
            }

        case .ftp, .ftps, .ftpsExplicit, .webdav, .webdavs:
            if !username.isEmpty {
                lines.append("\(L10n.tr("用户名", "Username")): \(username)")
            }
        }
    }

    private static func resolvedHost(for profile: ServerProfile) -> String {
        let explicit = trimmed(profile.host)
        if !explicit.isEmpty {
            return explicit
        }
        switch profile.protocolKind {
        case .s3:
            let region = trimmed(profile.s3Region)
            return region.isEmpty ? "s3.amazonaws.com" : "s3.\(region).amazonaws.com"
        case .b2:
            return "api.backblazeb2.com"
        case .azureBlob:
            let account = trimmed(profile.azureAccountName)
            return account.isEmpty ? "blob.core.windows.net" : "\(account).blob.core.windows.net"
        case .openstackSwift:
            if let authURL = URL(string: trimmed(profile.swiftAuthURL)),
               let authHost = authURL.host, !authHost.isEmpty {
                return authHost
            }
            return ""
        case .sftp, .ftp, .ftps, .ftpsExplicit, .webdav, .webdavs:
            return ""
        }
    }

    private static func nonSecretConnectionURL(
        for profile: ServerProfile,
        host: String,
        port: Int,
        path: String
    ) -> String? {
        guard !host.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = urlScheme(for: profile)
        components.host = host
        components.port = port

        switch profile.protocolKind {
        case .sftp, .ftp, .ftps, .ftpsExplicit, .webdav, .webdavs:
            let username = trimmed(profile.username)
            if !username.isEmpty {
                components.user = username
            }
            components.path = path
        case .s3:
            components.path = containerURLPath(bucketOrContainer: profile.s3Bucket, prefixPath: path)
        case .b2:
            components.path = containerURLPath(bucketOrContainer: profile.b2BucketName, prefixPath: path)
        case .azureBlob:
            components.path = containerURLPath(bucketOrContainer: profile.azureContainer, prefixPath: path)
        case .openstackSwift:
            components.path = containerURLPath(bucketOrContainer: profile.swiftContainer, prefixPath: path)
        }

        // Explicitly ensure no secret ever enters URL userinfo.
        components.password = nil
        return components.url?.absoluteString
    }

    private static func urlScheme(for profile: ServerProfile) -> String {
        switch profile.protocolKind {
        case .sftp: return "sftp"
        case .ftp: return "ftp"
        case .ftps: return "ftps"
        case .ftpsExplicit: return "ftpes"
        case .webdav: return "http"
        case .webdavs, .s3, .b2, .azureBlob: return "https"
        case .openstackSwift:
            if let authScheme = URL(string: trimmed(profile.swiftAuthURL))?.scheme?.lowercased(),
               authScheme == "http" || authScheme == "https" {
                return authScheme
            }
            return "https"
        }
    }

    private static func containerURLPath(bucketOrContainer: String, prefixPath: String) -> String {
        let name = trimmed(bucketOrContainer)
        guard !name.isEmpty else { return prefixPath }
        let suffix = prefixPath == "/" ? "" : prefixPath
        return "/\(name)\(suffix)"
    }

    private static func secretLabel(for profile: ServerProfile) -> String {
        switch profile.protocolKind {
        case .s3:
            return L10n.tr("Secret Access Key", "Secret Access Key")
        case .b2:
            return L10n.tr("Application Key", "Application Key")
        case .azureBlob:
            return profile.azureUseSAS ? "SAS Token" : "Account Key"
        case .openstackSwift:
            return L10n.tr("API Key / 密码", "API Key / Password")
        case .sftp, .ftp, .ftps, .ftpsExplicit, .webdav, .webdavs:
            return L10n.tr("密码", "Password")
        }
    }

    private static func normalizedPath(_ raw: String) -> String {
        let value = trimmed(raw)
        if value.isEmpty { return "/" }
        return value.hasPrefix("/") ? value : "/\(value)"
    }

    private static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
