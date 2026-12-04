import Foundation
import CryptoKit
import Darwin

// MARK: - OpenSSH ~/.ssh/config Parser
public struct SSHConfigHostEntry: Identifiable, Hashable, Sendable {
    public var id: String { alias }
    public var alias: String
    public var hostName: String?
    public var user: String?
    public var port: Int?
    public var identityFile: String?
    public var proxyJump: String?

    public init(
        alias: String,
        hostName: String? = nil,
        user: String? = nil,
        port: Int? = nil,
        identityFile: String? = nil,
        proxyJump: String? = nil
    ) {
        self.alias = alias
        self.hostName = hostName
        self.user = user
        self.port = port
        self.identityFile = identityFile
        self.proxyJump = proxyJump
    }

    public func toServerProfile() -> ServerProfile {
        let resolvedHost = (hostName?.isEmpty == false) ? hostName! : alias
        let resolvedUser = (user?.isEmpty == false) ? user! : NSUserName()
        let resolvedPort = port ?? 22
        let resolvedKey = SSHConfigParser.expandTilde(identityFile ?? "")
        return ServerProfile(
            name: alias,
            group: "SSH Config",
            host: resolvedHost,
            port: resolvedPort,
            username: resolvedUser,
            protocolKind: .sftp,
            initialPath: "/",
            privateKeyPath: resolvedKey,
            useSSHAgent: resolvedKey.isEmpty
        )
    }
}

public enum SSHConfigParser {
    public static func defaultConfigURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh", isDirectory: true)
            .appendingPathComponent("config", isDirectory: false)
    }

    public static func expandTilde(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard trimmed.hasPrefix("~") else { return trimmed }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if trimmed == "~" { return home }
        if trimmed.hasPrefix("~/") {
            return home + String(trimmed.dropFirst(1))
        }
        return trimmed
    }

    public static func parseDefaultConfig() -> [SSHConfigHostEntry] {
        let url = defaultConfigURL()
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(content)
    }

    public static func parse(_ content: String) -> [SSHConfigHostEntry] {
        var entries: [SSHConfigHostEntry] = []
        var currentAliases: [String] = []
        var currentHostName: String?
        var currentUser: String?
        var currentPort: Int?
        var currentIdentityFile: String?
        var currentProxyJump: String?

        func flushCurrent() {
            for alias in currentAliases where !alias.contains("*") && !alias.contains("?") && !alias.isEmpty {
                entries.append(SSHConfigHostEntry(
                    alias: alias,
                    hostName: currentHostName,
                    user: currentUser,
                    port: currentPort,
                    identityFile: currentIdentityFile.map(expandTilde),
                    proxyJump: currentProxyJump
                ))
            }
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let lineWithoutComment = rawLine.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let trimmed = lineWithoutComment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            var rawValue = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawValue.hasPrefix("=") {
                rawValue = String(rawValue.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let value = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))

            switch key {
            case "host":
                flushCurrent()
                currentAliases = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                currentHostName = nil
                currentUser = nil
                currentPort = nil
                currentIdentityFile = nil
                currentProxyJump = nil
            case "hostname":
                currentHostName = value
            case "user":
                currentUser = value
            case "port":
                if let parsedPort = Int(value), (1...65535).contains(parsedPort) {
                    currentPort = parsedPort
                }
            case "identityfile":
                if currentIdentityFile == nil {
                    currentIdentityFile = value
                }
            case "proxyjump":
                if value.lowercased() == "none" || value.isEmpty {
                    currentProxyJump = nil
                } else {
                    currentProxyJump = value
                }
            default:
                break
            }
        }
        flushCurrent()
        return entries
    }
}

// MARK: - Built-in SSH Key Manager (Transmit Key Manager Parity)
public enum SSHKeyAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case ed25519 = "ed25519"
    case rsa4096 = "rsa"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .ed25519: return "Ed25519 (推荐 · 高性能现代椭圆曲线)"
        case .rsa4096: return "RSA 4096-bit (传统兼容)"
        }
    }
    public var localizedDisplayName: String {
        switch self {
        case .ed25519: return L10n.tr("Ed25519 (推荐 · 现代安全密钥)", "Ed25519 (Recommended · Modern Curve)")
        case .rsa4096: return L10n.tr("RSA 4096 位 (广泛兼容)", "RSA 4096-bit (Legacy Compatible)")
        }
    }
}

public struct SSHKeyPairItem: Identifiable, Hashable, Sendable {
    public var id: String { privateKeyPath }
    public let name: String
    public let privateKeyPath: String
    public let publicKeyPath: String
    public let publicKeyContent: String
    public let keyType: String
    public let comment: String
    public let fingerprint: String

    public init(
        name: String,
        privateKeyPath: String,
        publicKeyPath: String,
        publicKeyContent: String,
        keyType: String? = nil,
        comment: String? = nil,
        fingerprint: String? = nil
    ) {
        self.name = name
        self.privateKeyPath = privateKeyPath
        self.publicKeyPath = publicKeyPath
        let trimmed = publicKeyContent.trimmingCharacters(in: .whitespacesAndNewlines)
        self.publicKeyContent = trimmed
        let parts = trimmed.split(separator: " ", maxSplits: 2).map(String.init)
        self.keyType = keyType ?? (parts.first ?? "ssh")
        self.comment = comment ?? (parts.count >= 3 ? parts[2] : "")
        if let fingerprint {
            self.fingerprint = fingerprint
        } else if !trimmed.isEmpty {
            self.fingerprint = SSHKeyManager.fingerprint(forPublicKeyContent: trimmed) ?? ""
        } else {
            self.fingerprint = ""
        }
    }
}

public enum SSHKeyManager: Sendable {
    public static let maxPrivateKeyBytes = 64 * 1024
    private static let nonKeyFileNames: Set<String> = [
        "config",
        "known_hosts",
        "known_hosts.old",
        "authorized_keys",
        "authorized_keys2",
        ".DS_Store"
    ]

    public static func defaultSSHDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
    }

    public static func listKeys(in directory: URL = defaultSSHDirectory()) -> [SSHKeyPairItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants]) else {
            return []
        }
        let pubFiles = urls.filter { $0.pathExtension == "pub" }
        var items: [SSHKeyPairItem] = []
        var seenPrivateKeyNames: Set<String> = []

        for pubURL in pubFiles {
            let baseName = pubURL.deletingPathExtension().lastPathComponent
            let privURL = directory.appendingPathComponent(baseName, isDirectory: false)
            guard isRegularNonSymlinkFile(at: privURL),
                  let pubContent = try? readRegularSmallText(at: pubURL) else {
                continue
            }
            seenPrivateKeyNames.insert(baseName)
            items.append(SSHKeyPairItem(
                name: baseName,
                privateKeyPath: privURL.path,
                publicKeyPath: pubURL.path,
                publicKeyContent: pubContent
            ))
        }

        for url in urls where url.pathExtension != "pub" {
            let fileName = url.lastPathComponent
            guard !seenPrivateKeyNames.contains(fileName),
                  !nonKeyFileNames.contains(fileName),
                  let content = try? readRegularSmallText(at: url),
                  hasPrivateKeyHeader(content) else {
                continue
            }
            let (fp, detectedType) = fingerprintAndTypeViaSSHKeygen(forPrivateKeyAt: url)
            let resolvedType = detectedType ?? inferKeyTypeFromPrivateKeyHeader(content)
            items.append(SSHKeyPairItem(
                name: fileName,
                privateKeyPath: url.path,
                publicKeyPath: "",
                publicKeyContent: "",
                keyType: resolvedType,
                comment: "",
                fingerprint: fp ?? ""
            ))
        }

        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func generateKeyPair(
        name: String,
        algorithm: SSHKeyAlgorithm = .ed25519,
        comment: String = "",
        passphrase: String = "",
        in directory: URL = defaultSSHDirectory()
    ) throws -> SSHKeyPairItem {
        let cleanName = try validateKeyName(name)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let privURL = directory.appendingPathComponent(cleanName, isDirectory: false)
        let pubURL = directory.appendingPathComponent(cleanName + ".pub", isDirectory: false)
        if pathExistsOnDisk(privURL.path) || pathExistsOnDisk(pubURL.path) {
            throw TransferError.conflict(cleanName)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        var args: [String] = []
        switch algorithm {
        case .ed25519:
            args += ["-t", "ed25519"]
        case .rsa4096:
            args += ["-t", "rsa", "-b", "4096"]
        }
        let effectiveComment = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(NSUserName())@AetherTransfer"
            : comment.trimmingCharacters(in: .whitespacesAndNewlines)
        args += ["-C", effectiveComment, "-f", privURL.path, "-N", passphrase, "-q"]
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice

        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ssh-keygen error"
            throw TransferError.remote(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privURL.path)
        let pubContent = try String(contentsOf: pubURL, encoding: .utf8)
        return SSHKeyPairItem(
            name: cleanName,
            privateKeyPath: privURL.path,
            publicKeyPath: pubURL.path,
            publicKeyContent: pubContent
        )
    }

    public static func importKeyFile(
        from sourceURL: URL,
        named name: String? = nil,
        in directory: URL = defaultSSHDirectory()
    ) throws -> SSHKeyPairItem {
        let cleanName = try validateKeyName(name ?? sourceURL.lastPathComponent)
        let keyContent = try readPrivateKeyContent(at: sourceURL)
        guard hasPrivateKeyHeader(keyContent) else {
            throw TransferError.invalidPath
        }

        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let privURL = directory.appendingPathComponent(cleanName, isDirectory: false)
        let pubURL = directory.appendingPathComponent(cleanName + ".pub", isDirectory: false)

        if pathExistsOnDisk(privURL.path) || pathExistsOnDisk(pubURL.path) {
            throw TransferError.conflict(cleanName)
        }

        let keyData = Data(keyContent.utf8)
        try writeNewFile(keyData, to: privURL, permissions: 0o600, conflictName: cleanName)

        var resolvedPubContent = ""
        for candidatePubURL in siblingPublicKeyCandidates(for: sourceURL) {
            if let pubText = try? readRegularSmallText(at: candidatePubURL) {
                let trimmed = pubText.trimmingCharacters(in: .whitespacesAndNewlines)
                if fingerprint(forPublicKeyContent: trimmed) != nil {
                    resolvedPubContent = trimmed
                    break
                }
            }
        }

        if resolvedPubContent.isEmpty,
           let extracted = extractPublicKeyViaSSHKeygen(forPrivateKeyAt: privURL) {
            resolvedPubContent = extracted
        }

        if !resolvedPubContent.isEmpty {
            let pubData = Data((resolvedPubContent + "\n").utf8)
            try writeNewFile(pubData, to: pubURL, permissions: 0o644, conflictName: cleanName)
            return SSHKeyPairItem(
                name: cleanName,
                privateKeyPath: privURL.path,
                publicKeyPath: pubURL.path,
                publicKeyContent: resolvedPubContent
            )
        }

        let (fp, detectedType) = fingerprintAndTypeViaSSHKeygen(forPrivateKeyAt: privURL)
        let resolvedType = detectedType ?? inferKeyTypeFromPrivateKeyHeader(keyContent)
        return SSHKeyPairItem(
            name: cleanName,
            privateKeyPath: privURL.path,
            publicKeyPath: "",
            publicKeyContent: "",
            keyType: resolvedType,
            comment: "",
            fingerprint: fp ?? ""
        )
    }

    public static func deleteKeyPair(_ item: SSHKeyPairItem) throws {
        guard !item.privateKeyPath.isEmpty else {
            throw TransferError.invalidPath
        }
        guard isRegularNonSymlinkFilePath(item.privateKeyPath) else {
            throw TransferError.invalidPath
        }

        let pubPath = item.publicKeyPath.isEmpty ? (item.privateKeyPath + ".pub") : item.publicKeyPath
        let pubExists = pathExistsOnDisk(pubPath)
        if pubExists && !isRegularNonSymlinkFilePath(pubPath) {
            throw TransferError.invalidPath
        }

        let fm = FileManager.default
        try fm.removeItem(atPath: item.privateKeyPath)
        if pubExists {
            try fm.removeItem(atPath: pubPath)
        }
    }

    public static func readPrivateKeyContent(at url: URL) throws -> String {
        try readRegularSmallText(at: url)
    }

    public static func readPrivateKeyContent(at path: String) throws -> String {
        try readRegularSmallText(at: URL(fileURLWithPath: path))
    }

    public static func fingerprint(forPublicKeyContent publicKeyContent: String) -> String? {
        let trimmed = publicKeyContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        let candidate: String
        if tokens.count >= 2 && (tokens[0].hasPrefix("ssh-") || tokens[0].hasPrefix("ecdsa-") || tokens[0].hasPrefix("sk-")) {
            candidate = String(tokens[1])
        } else {
            candidate = trimmed
        }
        guard let data = Data(base64Encoded: candidate), !data.isEmpty else {
            return nil
        }
        let digest = Data(SHA256.hash(data: data))
            .base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        return "SHA256:\(digest)"
    }

    public static func fingerprint(forKeyAt url: URL) -> String? {
        if url.pathExtension == "pub" {
            guard let pubText = try? readRegularSmallText(at: url) else { return nil }
            return fingerprint(forPublicKeyContent: pubText)
        }
        let siblingPub = url.appendingPathExtension("pub")
        if let pubText = try? readRegularSmallText(at: siblingPub),
           let fp = fingerprint(forPublicKeyContent: pubText) {
            return fp
        }
        guard isRegularNonSymlinkFile(at: url) else { return nil }
        return fingerprintAndTypeViaSSHKeygen(forPrivateKeyAt: url).fingerprint
    }

    // MARK: - Private Helpers

    private static func validateKeyName(_ rawName: String) throws -> String {
        let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              cleanName != ".",
              cleanName != "..",
              !cleanName.contains("/"),
              !cleanName.contains("\\"),
              !cleanName.contains(".."),
              !cleanName.contains("\0"),
              !cleanName.contains("\n"),
              !cleanName.contains("\r"),
              !cleanName.hasSuffix(".pub") else {
            throw TransferError.invalidPath
        }
        return cleanName
    }

    private static func pathExistsOnDisk(_ path: String) -> Bool {
        var metadata = stat()
        return lstat(path, &metadata) == 0
    }

    private static func isRegularNonSymlinkFile(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return isRegularNonSymlinkFilePath(url.path)
    }

    private static func isRegularNonSymlinkFilePath(_ path: String) -> Bool {
        var metadata = stat()
        guard lstat(path, &metadata) == 0 else { return false }
        return (metadata.st_mode & S_IFMT) == S_IFREG
    }

    private static func readRegularSmallText(at url: URL) throws -> String {
        guard url.isFileURL else {
            throw TransferError.invalidPath
        }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw TransferError.invalidPath
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size >= 0,
              metadata.st_size <= Int64(maxPrivateKeyBytes) else {
            throw TransferError.invalidPath
        }

        let data = (try? handle.read(upToCount: maxPrivateKeyBytes + 1)) ?? Data()
        guard !data.isEmpty,
              data.count <= maxPrivateKeyBytes,
              let text = String(data: data, encoding: .utf8) else {
            throw TransferError.invalidPath
        }
        return text
    }

    private static func writeNewFile(
        _ data: Data,
        to url: URL,
        permissions: mode_t,
        conflictName: String
    ) throws {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions)
        guard descriptor >= 0 else {
            if errno == EEXIST {
                throw TransferError.conflict(conflictName)
            }
            throw TransferError.invalidPath
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        try FileManager.default.setAttributes([.posixPermissions: Int(permissions)], ofItemAtPath: url.path)
    }

    private static func siblingPublicKeyCandidates(for sourceURL: URL) -> [URL] {
        var candidates = [sourceURL.appendingPathExtension("pub")]
        if !sourceURL.pathExtension.isEmpty {
            let stripped = sourceURL.deletingPathExtension().appendingPathExtension("pub")
            if stripped != candidates[0] {
                candidates.append(stripped)
            }
        }
        return candidates
    }

    private static func hasPrivateKeyHeader(_ content: String) -> Bool {
        content.range(of: #"-----BEGIN (?:[A-Z0-9-]+ )?PRIVATE KEY-----"#, options: .regularExpression) != nil
    }

    private static func inferKeyTypeFromPrivateKeyHeader(_ content: String) -> String {
        if content.contains("BEGIN RSA PRIVATE KEY") { return "ssh-rsa" }
        if content.contains("BEGIN EC PRIVATE KEY") { return "ecdsa" }
        if content.contains("BEGIN DSA PRIVATE KEY") { return "ssh-dss" }
        if content.contains("BEGIN OPENSSH PRIVATE KEY") { return "openssh" }
        return "ssh"
    }

    private static func extractPublicKeyViaSSHKeygen(forPrivateKeyAt url: URL) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-y", "-P", "", "-f", url.path]
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        let raw = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, fingerprint(forPublicKeyContent: trimmed) != nil else {
            return nil
        }
        return trimmed
    }

    private static func fingerprintAndTypeViaSSHKeygen(forPrivateKeyAt url: URL) -> (fingerprint: String?, keyType: String?) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-lf", url.path]
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return (nil, nil) }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return (nil, nil) }
        let raw = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let fp = tokens.first(where: { $0.hasPrefix("SHA256:") })
        let mappedType: String?
        if let last = tokens.last?.uppercased() {
            switch last {
            case "(ED25519)": mappedType = "ssh-ed25519"
            case "(RSA)": mappedType = "ssh-rsa"
            case "(ECDSA)": mappedType = "ecdsa"
            case "(DSA)": mappedType = "ssh-dss"
            default: mappedType = nil
            }
        } else {
            mappedType = nil
        }
        return (fp, mappedType)
    }
}

// MARK: - Trusted SSH Host Keys (Known Hosts Manager)

public struct TrustedHostKeyEntry: Identifiable, Hashable, Sendable {
    public var id: UUID { profileId }
    public let profileId: UUID
    public let profileName: String
    public let host: String
    public let port: Int
    public let protocolKind: TransferProtocol
    public let rawHostKey: String
    public let fingerprint: String

    public init(
        profileId: UUID,
        profileName: String,
        host: String,
        port: Int,
        protocolKind: TransferProtocol,
        rawHostKey: String,
        fingerprint: String
    ) {
        self.profileId = profileId
        self.profileName = profileName
        self.host = host
        self.port = port
        self.protocolKind = protocolKind
        self.rawHostKey = rawHostKey
        self.fingerprint = fingerprint
    }
}

public enum KnownHostsManager {
    public static func listTrustedHosts(from profiles: [ServerProfile]) -> [TrustedHostKeyEntry] {
        profiles.compactMap { profile in
            guard let rawKey = profile.trustedHostKey?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawKey.isEmpty else {
                return nil
            }
            let displayName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? profile.host
                : profile.name
            return TrustedHostKeyEntry(
                profileId: profile.id,
                profileName: displayName,
                host: profile.host,
                port: profile.port,
                protocolKind: profile.protocolKind,
                rawHostKey: rawKey,
                fingerprint: formattedFingerprint(rawKey)
            )
        }
        .sorted {
            let lhsName = $0.profileName
            let rhsName = $1.profileName
            let cmp = lhsName.localizedStandardCompare(rhsName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.host.localizedStandardCompare($1.host) == .orderedAscending
        }
    }

    @discardableResult
    public static func revokeHostKey(profileId: UUID, in profiles: inout [ServerProfile]) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == profileId }),
              profiles[index].trustedHostKey != nil else {
            return false
        }
        profiles[index].trustedHostKey = nil
        return true
    }

    public static func formattedFingerprint(_ rawKey: String) -> String {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Invalid key" }
        if trimmed.hasPrefix("SHA256:") {
            return trimmed
        }
        let base64Candidate: String
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        if tokens.count >= 2 && (tokens[0].hasPrefix("ssh-") || tokens[0].hasPrefix("ecdsa-")) {
            base64Candidate = String(tokens[1])
        } else {
            base64Candidate = trimmed
        }
        guard let data = Data(base64Encoded: base64Candidate), !data.isEmpty else {
            return "Invalid key"
        }
        let digest = Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(digest)"
    }
}
