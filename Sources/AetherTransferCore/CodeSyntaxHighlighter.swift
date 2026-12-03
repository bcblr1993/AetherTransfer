import Foundation

public enum CodeLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case plainText
    case swift
    case json
    case yaml
    case html
    case xml
    case css
    case javascript
    case typescript
    case python
    case shell
    case markdown
    case sql
    case toml
    case ini
    case nginx

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .plainText: return L10n.tr("纯文本", "Plain Text")
        case .swift: return "Swift"
        case .json: return "JSON"
        case .yaml: return "YAML"
        case .html: return "HTML"
        case .xml: return "XML"
        case .css: return "CSS"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .python: return "Python"
        case .shell: return "Shell"
        case .markdown: return "Markdown"
        case .sql: return "SQL"
        case .toml: return "TOML"
        case .ini: return "INI"
        case .nginx: return "Nginx"
        }
    }

    public static func detect(fromFilename filename: String) -> CodeLanguage {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plainText }

        let lastComponent = URL(fileURLWithPath: trimmed).lastPathComponent.lowercased()
        switch lastComponent {
        case "nginx.conf", "mime.types":
            return .nginx
        case ".bashrc", ".zshrc", ".bash_profile", ".zprofile", ".profile", ".env", "makefile", "gnumakefile", "dockerfile":
            return .shell
        case ".editorconfig", ".gitconfig":
            return .ini
        default:
            break
        }

        if lastComponent.hasSuffix(".nginx.conf") {
            return .nginx
        }

        guard let dotIndex = lastComponent.lastIndex(of: "."), dotIndex != lastComponent.startIndex else {
            return .plainText
        }
        let ext = String(lastComponent[lastComponent.index(after: dotIndex)...])
        switch ext {
        case "swift":
            return .swift
        case "json", "jsonc", "geojson", "webmanifest":
            return .json
        case "yaml", "yml":
            return .yaml
        case "html", "htm", "xhtml":
            return .html
        case "xml", "plist", "svg", "xsd", "xsl", "xslt", "csproj", "xcscheme":
            return .xml
        case "css", "scss", "less":
            return .css
        case "js", "mjs", "cjs", "jsx":
            return .javascript
        case "ts", "mts", "cts", "tsx":
            return .typescript
        case "py", "pyw", "pyi":
            return .python
        case "sh", "bash", "zsh", "fish", "ksh", "env":
            return .shell
        case "md", "markdown", "mdown", "mkd":
            return .markdown
        case "sql", "ddl", "dml":
            return .sql
        case "toml":
            return .toml
        case "ini", "cfg", "cnf", "properties":
            return .ini
        case "nginx", "vhost":
            return .nginx
        default:
            return .plainText
        }
    }
}

public enum SyntaxTokenKind: String, Hashable, Sendable {
    case keyword
    case string
    case comment
    case number
    case type
    case attribute
    case key
    case heading
}

public struct SyntaxToken: Hashable, Sendable {
    public let range: NSRange
    public let kind: SyntaxTokenKind

    public init(range: NSRange, kind: SyntaxTokenKind) {
        self.range = range
        self.kind = kind
    }
}

public enum CodeSyntaxHighlighter {
    private struct LexicalBranch: Sendable {
        let groupIndex: Int
        let kind: SyntaxTokenKind
    }

    private struct CompiledLexicalRule: @unchecked Sendable {
        let regex: NSRegularExpression
        let branches: [LexicalBranch]
    }

    private struct CompiledRule: @unchecked Sendable {
        let regex: NSRegularExpression
        let kind: SyntaxTokenKind
        let captureGroup: Int
    }

    private struct LanguageRules: Sendable {
        let lexicalRule: CompiledLexicalRule?
        let rules: [CompiledRule]
    }

    // Safe atomic/possessive patterns to avoid catastrophic backtracking on unclosed literals or comments.
    private static let tripleDoubleQuote = "\"\"\""
    private static let closedDoubleQuotedString = #""(?>[^"\\\r\n]++|\\.)*""#
    private static let closedSingleQuotedString = #"'(?>[^'\\\r\n]++|\\.)*'"#
    private static let doubleQuotedString = #""(?>[^"\\\r\n]++|\\.)*(?:"|(?=\r|\n|\z))"#
    private static let singleQuotedString = #"'(?>[^'\\\r\n]++|\\.)*(?:'|(?=\r|\n|\z))"#
    private static let multilineDoubleQuotedString = #""(?>[^"\\]++|\\.)*(?:"|\z)"#
    private static let multilineSingleQuotedString = #"'(?>[^'\\]++|\\.)*(?:'|\z)"#
    private static let tripleDoubleQuotedString = tripleDoubleQuote + #"(?>(?:[^"\\]++|\\.|"(?!"")|""(?!"))*)(?:"# + tripleDoubleQuote + #"|\z)"#
    private static let tripleSingleQuotedString = #"'''(?>(?:[^'\\]++|\\.|'(?!'')|''(?!'))*)(?:'''|\z)"#
    private static let templateString = #"`(?>(?:[^`\\]++|\\.)*)(?:`|\z)"#
    private static let cLineComment = #"//[^\r\n]*"#
    private static let cBlockComment = #"/\*(?>[^*]++|\*(?!/))*(?:\*/|\z)"#
    private static let hashComment = #"#[^\r\n]*"#
    private static let yamlHashComment = #"(?:^|(?<=\s))#[^\r\n]*"#
    private static let htmlComment = #"<!--(?>(?:[^-]++|-(?!->))*)(?:-->|\z)"#
    private static let sqlLineComment = #"--[^\r\n]*"#
    private static let sqlSingleQuotedString = #"'(?>[^']++|'')*(?:'|\z)"#

    private static let cachedRules: [CodeLanguage: LanguageRules] = {
        var map: [CodeLanguage: LanguageRules] = [:]
        for language in CodeLanguage.allCases where language != .plainText {
            map[language] = buildRules(for: language)
        }
        return map
    }()

    public static func tokenize(
        _ text: String,
        language: CodeLanguage,
        maxByteCount: Int = 512 * 1024
    ) -> [SyntaxToken] {
        guard language != .plainText,
              maxByteCount > 0,
              !text.isEmpty,
              text.utf8.count <= maxByteCount,
              let langRules = cachedRules[language] else {
            return []
        }

        let nsText = text as NSString
        let totalLength = nsText.length
        guard totalLength > 0 else { return [] }
        let fullRange = NSRange(location: 0, length: totalLength)

        var occupied = ContiguousArray<Bool>(repeating: false, count: totalLength)
        var tokens: [SyntaxToken] = []

        if let lexical = langRules.lexicalRule {
            let matches = lexical.regex.matches(in: text, options: [], range: fullRange)
            for match in matches {
                for branch in lexical.branches {
                    let groupRange = match.range(at: branch.groupIndex)
                    if groupRange.location != NSNotFound,
                       groupRange.length > 0,
                       claimRange(groupRange, in: &occupied, totalLength: totalLength) {
                        tokens.append(SyntaxToken(range: groupRange, kind: branch.kind))
                        break
                    }
                }
            }
        }

        for rule in langRules.rules {
            let matches = rule.regex.matches(in: text, options: [], range: fullRange)
            for match in matches {
                let targetRange = match.range(at: rule.captureGroup)
                if targetRange.location != NSNotFound,
                   targetRange.length > 0,
                   claimRange(targetRange, in: &occupied, totalLength: totalLength) {
                    tokens.append(SyntaxToken(range: targetRange, kind: rule.kind))
                }
            }
        }

        tokens.sort {
            if $0.range.location != $1.range.location {
                return $0.range.location < $1.range.location
            }
            return $0.range.length < $1.range.length
        }
        return tokens
    }

    private static func claimRange(
        _ range: NSRange,
        in occupied: inout ContiguousArray<Bool>,
        totalLength: Int
    ) -> Bool {
        let start = range.location
        let end = start + range.length
        guard start >= 0, end <= totalLength, start < end else { return false }

        var idx = start
        while idx < end {
            if occupied[idx] {
                return false
            }
            idx += 1
        }
        idx = start
        while idx < end {
            occupied[idx] = true
            idx += 1
        }
        return true
    }

    private static func compile(
        _ pattern: String,
        options: NSRegularExpression.Options = []
    ) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Invalid regex pattern in CodeSyntaxHighlighter: \(pattern) -> \(error)")
        }
    }

    private static func makeLexicalRule(
        _ branches: [(pattern: String, kind: SyntaxTokenKind)],
        options: NSRegularExpression.Options = []
    ) -> CompiledLexicalRule {
        var groupPatterns: [String] = []
        var compiledBranches: [LexicalBranch] = []
        for (index, item) in branches.enumerated() {
            groupPatterns.append("(\(item.pattern))")
            compiledBranches.append(LexicalBranch(groupIndex: index + 1, kind: item.kind))
        }
        let combined = groupPatterns.joined(separator: "|")
        return CompiledLexicalRule(regex: compile(combined, options: options), branches: compiledBranches)
    }

    private static func rule(
        _ pattern: String,
        kind: SyntaxTokenKind,
        captureGroup: Int = 0,
        options: NSRegularExpression.Options = []
    ) -> CompiledRule {
        CompiledRule(regex: compile(pattern, options: options), kind: kind, captureGroup: captureGroup)
    }

    private static func buildRules(for language: CodeLanguage) -> LanguageRules {
        switch language {
        case .plainText:
            return LanguageRules(lexicalRule: nil, rules: [])

        case .swift:
            let lexical = makeLexicalRule([
                ("\(cLineComment)|\(cBlockComment)", .comment),
                ("\(tripleDoubleQuotedString)|\(doubleQuotedString)", .string)
            ])
            let keywords = #"\b(?:actor|as|associatedtype|async|await|break|case|catch|class|continue|default|defer|deinit|do|else|enum|extension|fallthrough|false|fileprivate|for|func|guard|if|import|in|init|inout|internal|is|let|mutating|nil|nonisolated|nonmutating|open|operator|override|precedencegroup|private|protocol|public|repeat|required|rethrows|return|self|Self|static|struct|subscript|super|switch|throw|throws|true|try|typealias|unowned|var|weak|where|while|sending|consuming|borrowing)\b"#
            let numbers = #"\b(?:0x[0-9A-Fa-f_]+|0b[01_]+|0o[0-7_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"@[A-Za-z_][A-Za-z0-9_]*"#, kind: .attribute),
                rule(keywords, kind: .keyword),
                rule(#"\b[A-Z][A-Za-z0-9_]*\b"#, kind: .type),
                rule(numbers, kind: .number)
            ])

        case .json:
            let lexical = makeLexicalRule([
                ("\(closedDoubleQuotedString)(?=\\s*:)", .key),
                (doubleQuotedString, .string)
            ])
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"\b(?:true|false|null)\b"#, kind: .keyword),
                rule(#"-?\b[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\b"#, kind: .number)
            ])

        case .yaml:
            let lexical = makeLexicalRule([
                (yamlHashComment, .comment),
                ("(?>\(closedDoubleQuotedString)|\(closedSingleQuotedString))(?=\\s*:)", .key),
                ("\(doubleQuotedString)|\(singleQuotedString)", .string)
            ], options: [.anchorsMatchLines])
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"^[ \t]*(?:-[ \t]+)?([A-Za-z0-9_.\-/]+)(?=[ \t]*:(?:\s|$))"#, kind: .key, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"^(?:---|\.\.\.)(?=\s|$)"#, kind: .keyword, options: [.anchorsMatchLines]),
                rule(#"(?:&|\*)[A-Za-z0-9_-]+|!![A-Za-z0-9_-]+"#, kind: .attribute),
                rule(#"(?i)\b(?:true|false|null|yes|no|on|off)\b"#, kind: .keyword),
                rule(#"-?\b[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\b"#, kind: .number)
            ])

        case .html, .xml:
            let lexical = makeLexicalRule([
                (htmlComment, .comment),
                ("\(multilineDoubleQuotedString)|\(multilineSingleQuotedString)", .string)
            ])
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"</?([A-Za-z_][A-Za-z0-9_:.-]*)"#, kind: .keyword, captureGroup: 1),
                rule(#"(?<=\s)([A-Za-z_:][A-Za-z0-9_:.-]*)(?=\s*=)"#, kind: .attribute, captureGroup: 1),
                rule(#"<!DOCTYPE\b[^>]*>"#, kind: .attribute, options: [.caseInsensitive])
            ])

        case .css:
            let lexical = makeLexicalRule([
                (cBlockComment, .comment),
                ("\(doubleQuotedString)|\(singleQuotedString)", .string)
            ])
            let keywords = #"\b(?:important|inherit|initial|unset|none|auto|block|inline|flex|grid|absolute|relative|fixed|sticky|solid|dashed|dotted)\b"#
            let numbers = #"#[0-9A-Fa-f]{3,8}\b|-?\b[0-9]+(?:\.[0-9]+)?(?:px|em|rem|vh|vw|%|s|ms|deg|fr)?\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"@[A-Za-z-]+|:{1,2}[A-Za-z-]+"#, kind: .attribute),
                rule(#"([A-Za-z-]+)(?=\s*:)"#, kind: .key, captureGroup: 1),
                rule(keywords, kind: .keyword),
                rule(numbers, kind: .number)
            ])

        case .javascript:
            let lexical = makeLexicalRule([
                ("\(cLineComment)|\(cBlockComment)", .comment),
                ("\(templateString)|\(doubleQuotedString)|\(singleQuotedString)", .string)
            ])
            let keywords = #"\b(?:async|await|break|case|catch|class|const|continue|debugger|default|delete|do|else|export|extends|false|finally|for|from|function|if|import|in|instanceof|let|new|null|of|return|static|super|switch|this|throw|true|try|typeof|undefined|var|void|while|with|yield)\b"#
            let numbers = #"\b(?:0x[0-9A-Fa-f_]+|0b[01_]+|0o[0-7_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?n?)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(keywords, kind: .keyword),
                rule(#"\b[A-Z][A-Za-z0-9_$]*\b"#, kind: .type),
                rule(numbers, kind: .number)
            ])

        case .typescript:
            let lexical = makeLexicalRule([
                ("\(cLineComment)|\(cBlockComment)", .comment),
                ("\(templateString)|\(doubleQuotedString)|\(singleQuotedString)", .string)
            ])
            let keywords = #"\b(?:abstract|as|asserts|async|await|break|case|catch|class|const|continue|debugger|declare|default|delete|do|else|enum|export|extends|false|finally|for|from|function|if|implements|import|in|infer|instanceof|interface|is|keyof|let|module|namespace|new|null|of|override|private|protected|public|readonly|require|return|satisfies|static|super|switch|this|throw|true|try|type|typeof|undefined|var|void|while|with|yield)\b"#
            let types = #"\b(?:any|bigint|boolean|never|number|object|string|symbol|unknown)\b|\b[A-Z][A-Za-z0-9_$]*\b"#
            let numbers = #"\b(?:0x[0-9A-Fa-f_]+|0b[01_]+|0o[0-7_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?n?)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"@[A-Za-z_$][A-Za-z0-9_$]*"#, kind: .attribute),
                rule(keywords, kind: .keyword),
                rule(types, kind: .type),
                rule(numbers, kind: .number)
            ])

        case .python:
            let lexical = makeLexicalRule([
                (hashComment, .comment),
                ("(?:[fFrRbBuU]{0,2})(?>\(tripleDoubleQuotedString)|\(tripleSingleQuotedString)|\(doubleQuotedString)|\(singleQuotedString))", .string)
            ])
            let keywords = #"\b(?:False|None|True|and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield|match|case)\b"#
            let types = #"\b(?:int|float|str|bool|list|dict|set|tuple|bytes|object|Exception)\b|\b[A-Z][A-Za-z0-9_]*\b"#
            let numbers = #"\b(?:0x[0-9A-Fa-f_]+|0b[01_]+|0o[0-7_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?[jJ]?)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"^[ \t]*(@[A-Za-z_][A-Za-z0-9_.]*)"#, kind: .attribute, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(keywords, kind: .keyword),
                rule(types, kind: .type),
                rule(numbers, kind: .number)
            ])

        case .shell:
            let lexical = makeLexicalRule([
                (yamlHashComment, .comment),
                (#""(?>[^"\\]++|\\.)*(?:"|\z)|'(?>[^']++)*(?:'|\z)"#, .string)
            ], options: [.anchorsMatchLines])
            let keywords = #"\b(?:if|then|else|elif|fi|case|esac|for|select|while|until|do|done|in|function|time|return|exit|break|continue|export|local|readonly|declare|unset|source|shift|trap|eval|exec|true|false)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?|\$[0-9@*#?$!-]"#, kind: .attribute),
                rule(keywords, kind: .keyword),
                rule(#"\b[0-9]+\b"#, kind: .number)
            ])

        case .markdown:
            let fencedCode = #"^[ \t]*```[^\r\n]*(?>(?:\r?\n(?![ \t]*```)[^\r\n]*)*)(?:\r?\n[ \t]*```)?"#
            let inlineCode = #"`(?>[^`\r\n]+)`"#
            let lexical = makeLexicalRule([
                ("\(fencedCode)|\(inlineCode)", .string)
            ], options: [.anchorsMatchLines])
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"^[ \t]{0,3}#{1,6}[ \t]+[^\r\n]+"#, kind: .heading, options: [.anchorsMatchLines]),
                rule(#"\[[^\]\r\n]+\]\([^)\r\n]+\)"#, kind: .attribute),
                rule(#"^[ \t]*>(?:[ \t>])*[^\r\n]*"#, kind: .comment, options: [.anchorsMatchLines]),
                rule(#"(?:\*\*|__)(?>[^*\r\n_]+)(?:\*\*|__)"#, kind: .keyword)
            ])

        case .sql:
            let lexical = makeLexicalRule([
                ("\(sqlLineComment)|\(cBlockComment)", .comment),
                (sqlSingleQuotedString, .string)
            ])
            let keywords = #"\b(?:SELECT|FROM|WHERE|INSERT|INTO|VALUES|UPDATE|SET|DELETE|CREATE|ALTER|DROP|TABLE|INDEX|VIEW|DATABASE|JOIN|INNER|LEFT|RIGHT|FULL|OUTER|CROSS|ON|AS|AND|OR|NOT|IN|IS|NULL|LIKE|ILIKE|BETWEEN|ORDER|BY|GROUP|HAVING|LIMIT|OFFSET|UNION|ALL|DISTINCT|CASE|WHEN|THEN|ELSE|END|PRIMARY|KEY|FOREIGN|REFERENCES|UNIQUE|CHECK|DEFAULT|CONSTRAINT|BEGIN|COMMIT|ROLLBACK|TRANSACTION|TRUE|FALSE|ASC|DESC|EXISTS|COUNT|SUM|AVG|MIN|MAX)\b"#
            let types = #"\b(?:INT|INTEGER|BIGINT|SMALLINT|TINYINT|DECIMAL|NUMERIC|FLOAT|DOUBLE|REAL|BOOLEAN|BOOL|CHAR|VARCHAR|TEXT|BLOB|DATE|TIME|TIMESTAMP|DATETIME|JSON|JSONB|UUID)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(keywords, kind: .keyword, options: [.caseInsensitive]),
                rule(types, kind: .type, options: [.caseInsensitive]),
                rule(#"-?\b[0-9]+(?:\.[0-9]+)?\b"#, kind: .number)
            ])

        case .toml:
            let lexical = makeLexicalRule([
                (hashComment, .comment),
                ("\(tripleDoubleQuotedString)|\(tripleSingleQuotedString)|\(doubleQuotedString)|'(?>[^'\r\n]++)*(?:'|(?=\\r|\\n|\\z))", .string)
            ])
            let numbers = #"-?\b(?:0x[0-9A-Fa-f_]+|0o[0-7_]+|0b[01_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"^[ \t]*(\[\[?[^\]\r\n]+\]\]?)"#, kind: .heading, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"^[ \t]*([A-Za-z0-9_.-]+)(?=[ \t]*=)"#, kind: .key, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"\b(?:true|false)\b"#, kind: .keyword),
                rule(numbers, kind: .number)
            ])

        case .ini:
            let lexical = makeLexicalRule([
                (#"(?:^|(?<=\s))[#;][^\r\n]*"#, .comment),
                ("\(doubleQuotedString)|\(singleQuotedString)", .string)
            ], options: [.anchorsMatchLines])
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"^[ \t]*(\[[^\]\r\n]+\])"#, kind: .heading, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"^[ \t]*([A-Za-z0-9_.-]+)(?=[ \t]*[=:])"#, kind: .key, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"\b(?:true|false|yes|no|on|off)\b"#, kind: .keyword, options: [.caseInsensitive]),
                rule(#"-?\b[0-9]+(?:\.[0-9]+)?\b"#, kind: .number)
            ])

        case .nginx:
            let lexical = makeLexicalRule([
                (hashComment, .comment),
                ("\(doubleQuotedString)|\(singleQuotedString)", .string)
            ])
            let keywords = #"\b(?:http|server|location|upstream|events|stream|map|geo|types|if|return|rewrite|break|try_files|on|off)\b"#
            return LanguageRules(lexicalRule: lexical, rules: [
                rule(#"\$[A-Za-z_][A-Za-z0-9_]*"#, kind: .attribute),
                rule(keywords, kind: .keyword),
                rule(#"^[ \t]*([a-z_][a-z0-9_]*)(?=[ \t]*\{|[ \t]+[^;{}\r\n]+[{;])"#, kind: .key, captureGroup: 1, options: [.anchorsMatchLines]),
                rule(#"\b[0-9]+(?:\.[0-9]+)?[kKmMgGsShHdD]?\b"#, kind: .number)
            ])
        }
    }
}
