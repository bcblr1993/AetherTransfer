import Foundation
import Testing
@testable import AetherTransferCore

@Suite("CodeSyntaxHighlighter & EditorPreferences")
struct CodeEditorAndPrefsTests {
    private func substring(of text: String, token: SyntaxToken) -> String {
        (text as NSString).substring(with: token.range)
    }

    private func assertNonOverlapping(_ tokens: [SyntaxToken]) {
        for i in 1..<tokens.count {
            let prev = tokens[i - 1].range
            let curr = tokens[i].range
            #expect(prev.location + prev.length <= curr.location)
        }
    }

    @Test func languageDetectionAndTitles() {
        #expect(CodeLanguage.detect(fromFilename: "App.swift") == .swift)
        #expect(CodeLanguage.detect(fromFilename: "/Users/dev/Sources/App.SWIFT") == .swift)
        #expect(CodeLanguage.detect(fromFilename: "package.json") == .json)
        #expect(CodeLanguage.detect(fromFilename: "docker-compose.yml") == .yaml)
        #expect(CodeLanguage.detect(fromFilename: "config.yaml") == .yaml)
        #expect(CodeLanguage.detect(fromFilename: "index.html") == .html)
        #expect(CodeLanguage.detect(fromFilename: "page.htm") == .html)
        #expect(CodeLanguage.detect(fromFilename: "Info.plist") == .xml)
        #expect(CodeLanguage.detect(fromFilename: "styles.css") == .css)
        #expect(CodeLanguage.detect(fromFilename: "app.js") == .javascript)
        #expect(CodeLanguage.detect(fromFilename: "component.tsx") == .typescript)
        #expect(CodeLanguage.detect(fromFilename: "script.py") == .python)
        #expect(CodeLanguage.detect(fromFilename: "deploy.sh") == .shell)
        #expect(CodeLanguage.detect(fromFilename: ".zshrc") == .shell)
        #expect(CodeLanguage.detect(fromFilename: "README.md") == .markdown)
        #expect(CodeLanguage.detect(fromFilename: "schema.sql") == .sql)
        #expect(CodeLanguage.detect(fromFilename: "Cargo.toml") == .toml)
        #expect(CodeLanguage.detect(fromFilename: "php.ini") == .ini)
        #expect(CodeLanguage.detect(fromFilename: ".editorconfig") == .ini)
        #expect(CodeLanguage.detect(fromFilename: "/etc/nginx/nginx.conf") == .nginx)
        #expect(CodeLanguage.detect(fromFilename: "site.nginx.conf") == .nginx)
        #expect(CodeLanguage.detect(fromFilename: "notes.txt") == .plainText)
        #expect(CodeLanguage.detect(fromFilename: "archive.bin") == .plainText)
        #expect(CodeLanguage.detect(fromFilename: "") == .plainText)

        for lang in CodeLanguage.allCases {
            #expect(!lang.localizedTitle.isEmpty)
        }
        for behavior in StartupBehavior.allCases {
            #expect(!behavior.localizedTitle.isEmpty)
        }
    }

    @Test func jsonTokenization() {
        let json = """
        {
          "host": "example.com",
          "port": 22,
          "enabled": true,
          "notes": null
        }
        """
        let tokens = CodeSyntaxHighlighter.tokenize(json, language: .json)
        assertNonOverlapping(tokens)

        let keys = tokens.filter { $0.kind == .key }.map { substring(of: json, token: $0) }
        let strings = tokens.filter { $0.kind == .string }.map { substring(of: json, token: $0) }
        let numbers = tokens.filter { $0.kind == .number }.map { substring(of: json, token: $0) }
        let keywords = tokens.filter { $0.kind == .keyword }.map { substring(of: json, token: $0) }

        #expect(keys == ["\"host\"", "\"port\"", "\"enabled\"", "\"notes\""])
        #expect(strings == ["\"example.com\""])
        #expect(numbers == ["22"])
        #expect(keywords == ["true", "null"])
    }

    @Test func yamlTokenization() {
        let yaml = """
        # Server config
        server:
          host: "10.0.0.1"
          port: 8080
          tls: true
          "quoted-key": 'ok'
        """
        let tokens = CodeSyntaxHighlighter.tokenize(yaml, language: .yaml)
        assertNonOverlapping(tokens)

        let comments = tokens.filter { $0.kind == .comment }.map { substring(of: yaml, token: $0) }
        let keys = tokens.filter { $0.kind == .key }.map { substring(of: yaml, token: $0) }
        let strings = tokens.filter { $0.kind == .string }.map { substring(of: yaml, token: $0) }
        let numbers = tokens.filter { $0.kind == .number }.map { substring(of: yaml, token: $0) }
        let keywords = tokens.filter { $0.kind == .keyword }.map { substring(of: yaml, token: $0) }

        #expect(comments == ["# Server config"])
        #expect(keys.contains("server"))
        #expect(keys.contains("host"))
        #expect(keys.contains("port"))
        #expect(keys.contains("tls"))
        #expect(keys.contains("\"quoted-key\""))
        #expect(strings == ["\"10.0.0.1\"", "'ok'"])
        #expect(numbers == ["8080"])
        #expect(keywords == ["true"])
    }

    @Test func swiftTokenizationAndOverlapSafety() {
        let swift = """
        // Comment with "string" and func
        /* Block * comment */
        @MainActor
        struct Demo {
            let url: String = "https://example.com//path"
            let count: Int = 42
            let multi = \"\"\"
            line 1
            line 2
            \"\"\"
        }
        """
        let tokens = CodeSyntaxHighlighter.tokenize(swift, language: .swift)
        assertNonOverlapping(tokens)

        let comments = tokens.filter { $0.kind == .comment }.map { substring(of: swift, token: $0) }
        let attributes = tokens.filter { $0.kind == .attribute }.map { substring(of: swift, token: $0) }
        let keywords = tokens.filter { $0.kind == .keyword }.map { substring(of: swift, token: $0) }
        let types = tokens.filter { $0.kind == .type }.map { substring(of: swift, token: $0) }
        let strings = tokens.filter { $0.kind == .string }.map { substring(of: swift, token: $0) }
        let numbers = tokens.filter { $0.kind == .number }.map { substring(of: swift, token: $0) }

        #expect(comments == ["// Comment with \"string\" and func", "/* Block * comment */"])
        #expect(attributes == ["@MainActor"])
        #expect(keywords == ["struct", "let", "let", "let"])
        #expect(types.contains("Demo"))
        #expect(types.contains("String"))
        #expect(types.contains("Int"))
        #expect(strings.contains("\"https://example.com//path\""))
        #expect(strings.contains(where: { $0.hasPrefix("\"\"\"") && $0.contains("line 2") }))
        #expect(numbers == ["42"])
    }

    @Test func pythonTokenization() {
        let python = """
        # Compute greeting
        @staticmethod
        def greet(name: str) -> int:
            \"\"\"Docstring here\"\"\"
            msg = f"Hi {name}"
            return 100
        """
        let tokens = CodeSyntaxHighlighter.tokenize(python, language: .python)
        assertNonOverlapping(tokens)

        #expect(tokens.contains(where: { $0.kind == .comment && substring(of: python, token: $0) == "# Compute greeting" }))
        #expect(tokens.contains(where: { $0.kind == .attribute && substring(of: python, token: $0) == "@staticmethod" }))
        #expect(tokens.contains(where: { $0.kind == .keyword && substring(of: python, token: $0) == "def" }))
        #expect(tokens.contains(where: { $0.kind == .keyword && substring(of: python, token: $0) == "return" }))
        #expect(tokens.contains(where: { $0.kind == .type && substring(of: python, token: $0) == "str" }))
        #expect(tokens.contains(where: { $0.kind == .type && substring(of: python, token: $0) == "int" }))
        #expect(tokens.contains(where: { $0.kind == .string && substring(of: python, token: $0) == "\"\"\"Docstring here\"\"\"" }))
        #expect(tokens.contains(where: { $0.kind == .string && substring(of: python, token: $0) == "f\"Hi {name}\"" }))
        #expect(tokens.contains(where: { $0.kind == .number && substring(of: python, token: $0) == "100" }))
    }

    @Test func htmlAndMarkdownTokenization() {
        let html = """
        <!-- Banner -->
        <div class="card" data-id='7'>Hello</div>
        """
        let htmlTokens = CodeSyntaxHighlighter.tokenize(html, language: .html)
        assertNonOverlapping(htmlTokens)

        #expect(htmlTokens.contains(where: { $0.kind == .comment && substring(of: html, token: $0) == "<!-- Banner -->" }))
        #expect(htmlTokens.filter { $0.kind == .keyword }.map { substring(of: html, token: $0) } == ["div", "div"])
        #expect(htmlTokens.filter { $0.kind == .attribute }.map { substring(of: html, token: $0) } == ["class", "data-id"])
        #expect(htmlTokens.filter { $0.kind == .string }.map { substring(of: html, token: $0) } == ["\"card\"", "'7'"])

        let md = """
        # Title One
        ## Subtitle Two

        Some `inline` text and [link](https://example.com).
        ```swift
        # not a heading
        let x = 1
        ```
        """
        let mdTokens = CodeSyntaxHighlighter.tokenize(md, language: .markdown)
        assertNonOverlapping(mdTokens)

        let headings = mdTokens.filter { $0.kind == .heading }.map { substring(of: md, token: $0) }
        #expect(headings == ["# Title One", "## Subtitle Two"])
        #expect(mdTokens.contains(where: { $0.kind == .string && substring(of: md, token: $0) == "`inline`" }))
        #expect(mdTokens.contains(where: { $0.kind == .attribute && substring(of: md, token: $0) == "[link](https://example.com)" }))
    }

    @Test func configAndScriptLanguagesTokenization() {
        let toml = """
        # Package
        [package]
        name = "aether"
        port = 443
        """
        let tomlTokens = CodeSyntaxHighlighter.tokenize(toml, language: .toml)
        assertNonOverlapping(tomlTokens)
        #expect(tomlTokens.contains(where: { $0.kind == .heading && substring(of: toml, token: $0) == "[package]" }))
        #expect(tomlTokens.contains(where: { $0.kind == .key && substring(of: toml, token: $0) == "name" }))
        #expect(tomlTokens.contains(where: { $0.kind == .key && substring(of: toml, token: $0) == "port" }))

        let ini = """
        ; Section comment
        [database]
        host = 127.0.0.1
        """
        let iniTokens = CodeSyntaxHighlighter.tokenize(ini, language: .ini)
        assertNonOverlapping(iniTokens)
        #expect(iniTokens.contains(where: { $0.kind == .comment && substring(of: ini, token: $0) == "; Section comment" }))
        #expect(iniTokens.contains(where: { $0.kind == .heading && substring(of: ini, token: $0) == "[database]" }))
        #expect(iniTokens.contains(where: { $0.kind == .key && substring(of: ini, token: $0) == "host" }))

        let nginx = """
        server {
            listen 443;
            server_name example.com;
            return 200 "ok";
        }
        """
        let nginxTokens = CodeSyntaxHighlighter.tokenize(nginx, language: .nginx)
        assertNonOverlapping(nginxTokens)
        #expect(nginxTokens.contains(where: { $0.kind == .keyword && substring(of: nginx, token: $0) == "server" }))
        #expect(nginxTokens.contains(where: { $0.kind == .key && substring(of: nginx, token: $0) == "listen" }))
        #expect(nginxTokens.contains(where: { $0.kind == .key && substring(of: nginx, token: $0) == "server_name" }))

        let sql = "SELECT id FROM users WHERE name = 'O''Reilly'; -- note"
        let sqlTokens = CodeSyntaxHighlighter.tokenize(sql, language: .sql)
        assertNonOverlapping(sqlTokens)
        #expect(sqlTokens.contains(where: { $0.kind == .string && substring(of: sql, token: $0) == "'O''Reilly'" }))
        #expect(sqlTokens.contains(where: { $0.kind == .comment && substring(of: sql, token: $0) == "-- note" }))

        let css = "/* style */ .btn { color: #ff00aa; margin: 12px; }"
        let cssTokens = CodeSyntaxHighlighter.tokenize(css, language: .css)
        assertNonOverlapping(cssTokens)
        #expect(cssTokens.contains(where: { $0.kind == .comment && substring(of: css, token: $0) == "/* style */" }))
        #expect(cssTokens.contains(where: { $0.kind == .key && substring(of: css, token: $0) == "color" }))
        #expect(cssTokens.contains(where: { $0.kind == .number && substring(of: css, token: $0) == "#ff00aa" }))
    }

    @Test func byteCapPlainTextAndBacktrackingSafety() {
        #expect(CodeSyntaxHighlighter.tokenize("let x = 1", language: .plainText).isEmpty)

        // Default 512 KB cap guard
        let largeSwift = String(repeating: "let x = 1\n", count: 60_000) // ~600 KB
        #expect(largeSwift.utf8.count > 512 * 1024)
        #expect(CodeSyntaxHighlighter.tokenize(largeSwift, language: .swift).isEmpty)

        // Custom cap boundary
        let sample = "let x = 1"
        #expect(CodeSyntaxHighlighter.tokenize(sample, language: .swift, maxByteCount: sample.utf8.count - 1).isEmpty)
        #expect(!CodeSyntaxHighlighter.tokenize(sample, language: .swift, maxByteCount: sample.utf8.count).isEmpty)

        // Pathological unclosed literals/comments should finish rapidly without regex backtracking hang
        let start = Date()
        let unclosedString = "\"" + String(repeating: #"a\"b"#, count: 5_000)
        let unclosedBlockComment = "/*" + String(repeating: " * ", count: 5_000)
        let unclosedHtmlComment = "<!--" + String(repeating: " -- ", count: 5_000)
        let stringTokens = CodeSyntaxHighlighter.tokenize(unclosedString, language: .swift)
        let blockCommentTokens = CodeSyntaxHighlighter.tokenize(unclosedBlockComment, language: .swift)
        let htmlCommentTokens = CodeSyntaxHighlighter.tokenize(unclosedHtmlComment, language: .html)
        let elapsed = Date().timeIntervalSince(start)

        #expect(stringTokens.count == 1 && stringTokens.first?.kind == .string)
        #expect(blockCommentTokens.count == 1 && blockCommentTokens.first?.kind == .comment)
        #expect(htmlCommentTokens.count == 1 && htmlCommentTokens.first?.kind == .comment)
        #expect(elapsed < 1.0)
    }

    @MainActor
    @Test func filesPreferencesStoreStartupAndEditorPersistenceAndClamping() {
        let suiteName = "com.aethernative.AetherTransfer.editorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FilesPreferencesStore(userDefaults: defaults)
        #expect(store.startupBehavior == .showServersLaunchpad)
        #expect(store.startupFavoriteServerID == nil)
        #expect(store.lastLocalPath == "")
        #expect(store.editorFontName == "SF Mono")
        #expect(store.editorFontSize == 13.0)
        #expect(store.editorWordWrap == true)
        #expect(store.editorShowLineNumbers == true)
        #expect(store.editorTabWidth == 4)

        // Clamping checks
        store.editorFontSize = 4.0
        #expect(store.editorFontSize == 10.0)
        store.editorFontSize = 72.0
        #expect(store.editorFontSize == 28.0)
        store.editorFontSize = .nan
        #expect(store.editorFontSize == 13.0)

        store.editorTabWidth = 0
        #expect(store.editorTabWidth == 2)
        store.editorTabWidth = 32
        #expect(store.editorTabWidth == 8)

        // Set persisted values
        let serverID = UUID()
        store.startupBehavior = .autoConnectFavorite
        store.startupFavoriteServerID = serverID
        store.lastLocalPath = "/Users/tester/Projects"
        store.editorFontName = "Menlo"
        store.editorFontSize = 15.5
        store.editorWordWrap = false
        store.editorShowLineNumbers = false
        store.editorTabWidth = 2

        let reloaded = FilesPreferencesStore(userDefaults: defaults)
        #expect(reloaded.startupBehavior == .autoConnectFavorite)
        #expect(reloaded.startupFavoriteServerID == serverID)
        #expect(reloaded.lastLocalPath == "/Users/tester/Projects")
        #expect(reloaded.editorFontName == "Menlo")
        #expect(reloaded.editorFontSize == 15.5)
        #expect(reloaded.editorWordWrap == false)
        #expect(reloaded.editorShowLineNumbers == false)
        #expect(reloaded.editorTabWidth == 2)

        // Clearing optional server ID persists nil
        reloaded.startupFavoriteServerID = nil
        let reloadedCleared = FilesPreferencesStore(userDefaults: defaults)
        #expect(reloadedCleared.startupFavoriteServerID == nil)

        // Out-of-bounds values stored externally in UserDefaults are clamped on init
        defaults.set(99.0, forKey: "com.aethernative.AetherTransfer.filesPrefs.editorFontSize")
        defaults.set(1, forKey: "com.aethernative.AetherTransfer.filesPrefs.editorTabWidth")
        let clampedOnInit = FilesPreferencesStore(userDefaults: defaults)
        #expect(clampedOnInit.editorFontSize == 28.0)
        #expect(clampedOnInit.editorTabWidth == 2)
    }
}
