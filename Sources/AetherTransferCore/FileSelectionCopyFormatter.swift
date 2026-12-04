import Foundation

/// Formats multi-selected local or remote file entries for clipboard copy actions (Copy Paths / Copy URLs).
public enum FileSelectionCopyFormatter: Sendable {
    public static func copyPaths(for entries: [FileEntry]) -> String {
        entries.map(\.path).joined(separator: "\n")
    }

    public static func copyURLs(
        for entries: [FileEntry],
        remote: Bool,
        profile: ServerProfile? = nil
    ) -> String {
        entries
            .map { urlString(for: $0, remote: remote, profile: profile) }
            .joined(separator: "\n")
    }

    public static func urlString(
        for entry: FileEntry,
        remote: Bool,
        profile: ServerProfile? = nil
    ) -> String {
        guard remote else {
            guard !entry.path.isEmpty else { return "" }
            return URL(fileURLWithPath: entry.path, isDirectory: entry.isDirectory).absoluteString
        }
        guard let profile else {
            return entry.path
        }

        let trimmedSiteURL = profile.siteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSiteURL.isEmpty {
            let targetPath = (entry.isDirectory && !entry.path.hasSuffix("/"))
                ? entry.path + "/"
                : entry.path
            if let mapped = WebURLMapper.webURL(forRemotePath: targetPath, profile: profile) {
                return sanitizeNoUserInfo(mapped.absoluteString)
            }
        }

        return nonSecretProtocolURL(for: entry, profile: profile)
    }

    private static func nonSecretProtocolURL(for entry: FileEntry, profile: ServerProfile) -> String {
        if profile.protocolKind == .s3,
           let s3URL = try? S3Client(profile: profile, credentials: Credentials())
            .endpointURL(objectKey: S3Client.s3ObjectKey(for: entry.path, isDirectory: entry.isDirectory)) {
            return sanitizeNoUserInfo(s3URL.absoluteString)
        }

        if let formatted = try? profile.url(path: entry.path, directory: entry.isDirectory) {
            return sanitizeNoUserInfo(formatted)
        }

        let host = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty,
              !host.contains("@"),
              !host.contains("/"),
              !host.contains("?"),
              !host.contains("#"),
              !host.contains(where: { $0.isWhitespace }),
              (1...65535).contains(profile.port),
              (try? RemotePath.validate(entry.path)) != nil else {
            return entry.path
        }

        var components = URLComponents()
        components.scheme = profile.protocolKind.httpScheme
        components.host = host
        components.port = profile.port
        let absolute = RemotePath.normalize(entry.path)
        switch profile.protocolKind {
        case .sftp, .webdav, .webdavs, .s3, .b2, .azureBlob, .openstackSwift:
            components.path = absolute + (entry.isDirectory && absolute != "/" ? "/" : "")
        case .ftp, .ftps, .ftpsExplicit:
            components.path = "/" + absolute + (entry.isDirectory && absolute != "/" ? "/" : "")
        }

        guard let url = components.url else { return entry.path }
        return sanitizeNoUserInfo(url.absoluteString)
    }

    private static func sanitizeNoUserInfo(_ rawURL: String) -> String {
        if var components = URLComponents(string: rawURL) {
            components.user = nil
            components.password = nil
            components.percentEncodedUser = nil
            components.percentEncodedPassword = nil
            if let clean = components.url?.absoluteString {
                return TranscriptRedactor.sanitize(clean)
            }
        }
        return TranscriptRedactor.sanitize(rawURL)
    }
}
