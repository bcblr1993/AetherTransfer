import Foundation

/// A non-secret rule mapping a path/filename glob pattern to a custom HTTP header on cloud uploads.
public struct CloudHeaderRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var pattern: String
    public var headerName: String
    public var headerValue: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        pattern: String = "*",
        headerName: String,
        headerValue: String,
        enabled: Bool = true
    ) {
        self.id = id
        self.pattern = pattern
        self.headerName = headerName
        self.headerValue = headerValue
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case id, pattern, headerName, headerValue, enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pattern = try container.decodeIfPresent(String.self, forKey: .pattern) ?? "*"
        headerName = try container.decode(String.self, forKey: .headerName)
        headerValue = try container.decodeIfPresent(String.self, forKey: .headerValue) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

/// Output of sanitizing and merging custom cloud upload headers.
public struct CloudHeaderSanitizeResult: Sendable, Equatable, Hashable {
    public let headers: [String: String]
    public let rejectedHeaderNames: [String]

    public init(headers: [String: String], rejectedHeaderNames: [String]) {
        self.headers = headers
        self.rejectedHeaderNames = rejectedHeaderNames
    }
}

/// Validates RFC HTTP header names, blocks forbidden auth/signing/transport headers, strips CR/LF/NUL bytes,
/// and evaluates glob-based upload header rules.
public enum CloudHeaderSanitizer {
    /// Lowercased HTTP headers that must never be overridden by user custom header rules.
    public static let forbiddenHeaderNames: Set<String> = [
        "authorization",
        "host",
        "content-length",
        "transfer-encoding",
        "connection",
        "x-amz-date",
        "x-amz-content-sha256",
        "x-amz-security-token",
        "x-auth-token",
        "x-auth-user",
        "x-auth-key",
        "x-subject-token",
        "x-ms-date",
        "x-ms-version",
        "x-bz-content-sha1",
        "x-bz-part-number",
        "x-bz-file-name"
    ]

    private static let spaceTabSet = CharacterSet(charactersIn: " \t")

    public static func isForbiddenHeader(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: spaceTabSet).lowercased()
        return forbiddenHeaderNames.contains(trimmed)
    }

    /// Validates an HTTP header field-name against RFC 9110 `token` (`1*tchar`).
    public static func isValidRFCFieldName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        for scalar in name.unicodeScalars {
            let v = scalar.value
            let isAlphaNum = (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A)           // A-Z
                || (v >= 0x61 && v <= 0x7A)           // a-z
            if isAlphaNum { continue }
            switch v {
            case 0x21, // !
                 0x23, // #
                 0x24, // $
                 0x25, // %
                 0x26, // &
                 0x27, // '
                 0x2A, // *
                 0x2B, // +
                 0x2D, // -
                 0x2E, // .
                 0x5E, // ^
                 0x5F, // _
                 0x60, // `
                 0x7C, // |
                 0x7E: // ~
                continue
            default:
                return false
            }
        }
        return true
    }

    /// Strips CR, LF, NUL, and unsafe control bytes from a header value to prevent header injection.
    public static func sanitizeValue(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(value.unicodeScalars.count)
        for scalar in value.unicodeScalars {
            let v = scalar.value
            if v == 0x00 || v == 0x0A || v == 0x0D || v == 0x7F {
                continue
            }
            if v < 0x20 && v != 0x09 {
                continue
            }
            scalars.append(scalar)
        }
        return String(scalars).trimmingCharacters(in: spaceTabSet)
    }

    /// Matches a glob pattern (`*`, `?`, e.g. `*.png`, `assets/*`, `*`) against a remote path or file name.
    public static func matchesGlob(pattern: String, target: String) -> Bool {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else { return false }

        let normPattern = stripLeadingSlash(trimmedPattern).lowercased()
        let normTarget = stripLeadingSlash(target.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()

        if normPattern == "*" || normPattern == "**" {
            return true
        }
        if normPattern.contains("/") {
            return globMatch(pattern: Array(normPattern), text: Array(normTarget))
        }
        let baseName = (normTarget as NSString).lastPathComponent
        return globMatch(pattern: Array(normPattern), text: Array(baseName))
            || globMatch(pattern: Array(normPattern), text: Array(normTarget))
    }

    /// Sanitizes an explicit dictionary of custom headers, dropping invalid or forbidden headers
    /// and stripping CR/LF/NUL bytes from header values.
    public static func sanitize(_ rawHeaders: [String: String]) -> CloudHeaderSanitizeResult {
        guard !rawHeaders.isEmpty else {
            return CloudHeaderSanitizeResult(headers: [:], rejectedHeaderNames: [])
        }
        let sortedPairs = rawHeaders.sorted {
            $0.key.localizedCompare($1.key) == .orderedAscending
        }
        return evaluate(pairs: sortedPairs.map { ($0.key, $0.value) })
    }

    /// Evaluates enabled rules matching `remotePath` in order, merging sanitized headers and recording rejected names.
    public static func resolveHeaders(rules: [CloudHeaderRule], for remotePath: String) -> CloudHeaderSanitizeResult {
        var matchedPairs: [(String, String)] = []
        for rule in rules where rule.enabled {
            if matchesGlob(pattern: rule.pattern, target: remotePath) {
                matchedPairs.append((rule.headerName, rule.headerValue))
            }
        }
        return evaluate(pairs: matchedPairs)
    }

    private static func evaluate(pairs: [(String, String)]) -> CloudHeaderSanitizeResult {
        var merged: [String: String] = [:]
        var canonicalKeyByLower: [String: String] = [:]
        var rejected: [String] = []

        for (rawName, rawValue) in pairs {
            let trimmedName = rawName.trimmingCharacters(in: spaceTabSet)
            guard isValidRFCFieldName(trimmedName) else {
                rejected.append(trimmedName.isEmpty ? rawName : trimmedName)
                continue
            }
            let lower = trimmedName.lowercased()
            guard !forbiddenHeaderNames.contains(lower) else {
                rejected.append(trimmedName)
                continue
            }

            let safeValue = sanitizeValue(rawValue)
            if let existingKey = canonicalKeyByLower[lower], existingKey != trimmedName {
                merged.removeValue(forKey: existingKey)
            }
            canonicalKeyByLower[lower] = trimmedName
            merged[trimmedName] = safeValue
        }

        return CloudHeaderSanitizeResult(headers: merged, rejectedHeaderNames: rejected)
    }

    private static func stripLeadingSlash(_ value: String) -> String {
        var result = value
        while result.hasPrefix("/") {
            result.removeFirst()
        }
        return result
    }

    private static func globMatch(pattern: [Character], text: [Character]) -> Bool {
        var pIdx = 0
        var tIdx = 0
        var starIdx: Int?
        var matchIdx = 0

        while tIdx < text.count {
            if pIdx < pattern.count && (pattern[pIdx] == "?" || pattern[pIdx] == text[tIdx]) {
                pIdx += 1
                tIdx += 1
            } else if pIdx < pattern.count && pattern[pIdx] == "*" {
                starIdx = pIdx
                matchIdx = tIdx
                pIdx += 1
            } else if let sIdx = starIdx {
                pIdx = sIdx + 1
                matchIdx += 1
                tIdx = matchIdx
            } else {
                return false
            }
        }

        while pIdx < pattern.count && pattern[pIdx] == "*" {
            pIdx += 1
        }
        return pIdx == pattern.count
    }
}

private final class CloudHeaderDefaultsBox: @unchecked Sendable {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }
}

/// Persists non-secret custom cloud upload header rules as JSON in `UserDefaults`.
public final class CloudHeaderRuleStore: @unchecked Sendable {
    public static let defaultRulesKey = "com.aethernative.AetherTransfer.cloudUploadHeaderRules"
    public static let shared = CloudHeaderRuleStore()

    private let lock = NSLock()
    private let defaultsBox: CloudHeaderDefaultsBox
    public let rulesKey: String

    public init(
        suiteName: String? = nil,
        rulesKey: String = CloudHeaderRuleStore.defaultRulesKey
    ) {
        let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? UserDefaults.standard
        self.defaultsBox = CloudHeaderDefaultsBox(defaults)
        self.rulesKey = rulesKey
    }

    public init(
        userDefaults: UserDefaults,
        rulesKey: String = CloudHeaderRuleStore.defaultRulesKey
    ) {
        self.defaultsBox = CloudHeaderDefaultsBox(userDefaults)
        self.rulesKey = rulesKey
    }

    public func loadRules() -> [CloudHeaderRule] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaultsBox.defaults.data(forKey: rulesKey),
              let decoded = try? JSONDecoder().decode([CloudHeaderRule].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveRules(_ rules: [CloudHeaderRule]) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(rules) {
            defaultsBox.defaults.set(data, forKey: rulesKey)
        }
    }

    public func clearRules() {
        lock.lock()
        defer { lock.unlock() }
        defaultsBox.defaults.removeObject(forKey: rulesKey)
    }

    public func resolvedHeaders(for remotePath: String) -> CloudHeaderSanitizeResult {
        CloudHeaderSanitizer.resolveHeaders(rules: loadRules(), for: remotePath)
    }
}
