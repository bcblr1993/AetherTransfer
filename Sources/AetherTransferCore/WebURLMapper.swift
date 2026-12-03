import Foundation

/// Maps remote server paths to safe `http`/`https` web URLs for preview or clipboard sharing.
public enum WebURLMapper: Sendable {
    private static let pathSegmentAllowedCharacters: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return allowed
    }()

    public static func webURL(forRemotePath remotePath: String, profile: ServerProfile) -> URL? {
        guard (try? RemotePath.validate(remotePath)) != nil else {
            return nil
        }

        let trimmedSiteURL = profile.siteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSiteURL.isEmpty {
            return mapUsingSiteURL(trimmedSiteURL, remotePath: remotePath, initialPath: profile.initialPath)
        }

        if profile.protocolKind == .webdav || profile.protocolKind == .webdavs {
            return mapUsingWebDAVFallback(remotePath: remotePath, profile: profile)
        }

        return nil
    }

    private static func mapUsingSiteURL(
        _ rawSiteURL: String,
        remotePath: String,
        initialPath: String
    ) -> URL? {
        guard var components = URLComponents(string: rawSiteURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              !hasUserInfo(components) else {
            return nil
        }

        let trimmedRemote = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteHasTrailingSlash = trimmedRemote.hasSuffix("/")
        let normalizedRemote = RemotePath.normalize(trimmedRemote)
        let normalizedInitial = RemotePath.normalize(initialPath.trimmingCharacters(in: .whitespacesAndNewlines))

        let remoteSegments = pathSegments(fromNormalizedPath: normalizedRemote)
        let initialSegments = pathSegments(fromNormalizedPath: normalizedInitial)

        let relativeSegments: [String]
        if remoteSegments.starts(with: initialSegments) {
            relativeSegments = Array(remoteSegments.dropFirst(initialSegments.count))
        } else {
            relativeSegments = remoteSegments
        }

        let baseEncodedPath = components.percentEncodedPath
        let baseHadTrailingSlash = baseEncodedPath.hasSuffix("/")
        let baseEncodedSegments = baseEncodedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        guard let encodedRelativeSegments = encodeSegments(relativeSegments) else {
            return nil
        }

        let combinedSegments = baseEncodedSegments + encodedRelativeSegments
        let shouldHaveTrailingSlash: Bool
        if combinedSegments.isEmpty {
            shouldHaveTrailingSlash = true
        } else if !encodedRelativeSegments.isEmpty {
            shouldHaveTrailingSlash = remoteHasTrailingSlash
        } else {
            shouldHaveTrailingSlash = baseHadTrailingSlash || remoteHasTrailingSlash
        }

        components.percentEncodedPath = "/" + combinedSegments.joined(separator: "/") + (shouldHaveTrailingSlash && !combinedSegments.isEmpty ? "/" : "")
        return components.url
    }

    private static func mapUsingWebDAVFallback(remotePath: String, profile: ServerProfile) -> URL? {
        let host = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty,
              !host.contains("@"),
              !host.contains("/"),
              !host.contains(where: { $0.isWhitespace }) else {
            return nil
        }

        var components = URLComponents()
        components.scheme = profile.protocolKind == .webdavs ? "https" : "http"
        components.host = host
        let defaultPort = profile.protocolKind.defaultPort
        if profile.port > 0 && profile.port != defaultPort {
            components.port = profile.port
        }

        let trimmedRemote = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteHasTrailingSlash = trimmedRemote.hasSuffix("/")
        let normalizedRemote = RemotePath.normalize(trimmedRemote)
        let remoteSegments = pathSegments(fromNormalizedPath: normalizedRemote)

        guard let encodedSegments = encodeSegments(remoteSegments) else {
            return nil
        }

        if encodedSegments.isEmpty {
            components.percentEncodedPath = "/"
        } else {
            components.percentEncodedPath = "/" + encodedSegments.joined(separator: "/") + (remoteHasTrailingSlash ? "/" : "")
        }

        guard let url = components.url,
              let finalComponents = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !hasUserInfo(finalComponents),
              let finalHost = finalComponents.host,
              !finalHost.isEmpty else {
            return nil
        }
        return url
    }

    private static func hasUserInfo(_ components: URLComponents) -> Bool {
        components.user != nil ||
        components.password != nil ||
        components.percentEncodedUser != nil ||
        components.percentEncodedPassword != nil
    }

    private static func pathSegments(fromNormalizedPath path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    private static func encodeSegments(_ segments: [String]) -> [String]? {
        var encoded: [String] = []
        encoded.reserveCapacity(segments.count)
        for segment in segments {
            guard let escaped = segment.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowedCharacters) else {
                return nil
            }
            encoded.append(escaped)
        }
        return encoded
    }
}
