import AppKit
import SwiftUI
import AetherTransferCore

// MARK: - 1. Multi-Window Launch Request

/// Serializable payload passed to SwiftUI `WindowGroup(for: WindowLaunchRequest.self)` when opening
/// a new main browser window, opening a favorite in a new window, or detaching a tab.
struct WindowLaunchRequest: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var favoriteServerID: UUID?
    var initialLocalPath: String?
    var initialRemotePath: String?
    var detachedTabTitle: String?

    init(
        id: UUID = UUID(),
        favoriteServerID: UUID? = nil,
        initialLocalPath: String? = nil,
        initialRemotePath: String? = nil,
        detachedTabTitle: String? = nil
    ) {
        self.id = id
        self.favoriteServerID = favoriteServerID
        self.initialLocalPath = initialLocalPath
        self.initialRemotePath = initialRemotePath
        self.detachedTabTitle = detachedTabTitle
    }
}

// MARK: - 2. Code Editor Highlight Span & Adaptive Syntax Palette

/// Lightweight UTF-16 highlight span consumed by `CodeEditorTextView`.
/// Expected `kind` values: `"keyword"`, `"string"`, `"comment"`, `"number"`, `"type"`, `"attribute"`, `"key"`, `"heading"`.
struct CodeEditorHighlightSpan: Hashable, Sendable {
    var location: Int
    var length: Int
    var kind: String

    init(location: Int, length: Int, kind: String) {
        self.location = location
        self.length = length
        self.kind = kind
    }

    var nsRange: NSRange {
        NSRange(location: location, length: length)
    }
}

private enum CodeEditorSyntaxPalette {
    static func adaptiveColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    static let defaultText = NSColor.textColor

    static let gutterBackground = adaptiveColor(
        light: NSColor(srgbRed: 0.965, green: 0.969, blue: 0.976, alpha: 1.0),
        dark: NSColor(srgbRed: 0.135, green: 0.141, blue: 0.157, alpha: 1.0)
    )

    static let gutterText = adaptiveColor(
        light: NSColor(srgbRed: 0.52, green: 0.55, blue: 0.60, alpha: 1.0),
        dark: NSColor(srgbRed: 0.48, green: 0.51, blue: 0.58, alpha: 1.0)
    )

    static let gutterActiveText = adaptiveColor(
        light: NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 1.0),
        dark: NSColor(srgbRed: 0.88, green: 0.90, blue: 0.94, alpha: 1.0)
    )

    static let keywordColor = adaptiveColor(
        light: NSColor(srgbRed: 0.67, green: 0.05, blue: 0.57, alpha: 1.0),
        dark: NSColor(srgbRed: 0.99, green: 0.37, blue: 0.64, alpha: 1.0)
    )

    static let stringColor = adaptiveColor(
        light: NSColor(srgbRed: 0.77, green: 0.10, blue: 0.09, alpha: 1.0),
        dark: NSColor(srgbRed: 0.99, green: 0.42, blue: 0.36, alpha: 1.0)
    )

    static let commentColor = adaptiveColor(
        light: NSColor(srgbRed: 0.36, green: 0.42, blue: 0.47, alpha: 1.0),
        dark: NSColor(srgbRed: 0.49, green: 0.56, blue: 0.63, alpha: 1.0)
    )

    static let numberColor = adaptiveColor(
        light: NSColor(srgbRed: 0.11, green: 0.00, blue: 0.81, alpha: 1.0),
        dark: NSColor(srgbRed: 0.82, green: 0.75, blue: 0.41, alpha: 1.0)
    )

    static let typeColor = adaptiveColor(
        light: NSColor(srgbRed: 0.07, green: 0.41, blue: 0.55, alpha: 1.0),
        dark: NSColor(srgbRed: 0.40, green: 0.82, blue: 0.88, alpha: 1.0)
    )

    static let attributeColor = adaptiveColor(
        light: NSColor(srgbRed: 0.51, green: 0.26, blue: 0.00, alpha: 1.0),
        dark: NSColor(srgbRed: 0.87, green: 0.61, blue: 0.35, alpha: 1.0)
    )

    static let keyColor = adaptiveColor(
        light: NSColor(srgbRed: 0.04, green: 0.33, blue: 0.65, alpha: 1.0),
        dark: NSColor(srgbRed: 0.47, green: 0.73, blue: 0.99, alpha: 1.0)
    )

    static let headingColor = adaptiveColor(
        light: NSColor(srgbRed: 0.05, green: 0.36, blue: 0.74, alpha: 1.0),
        dark: NSColor(srgbRed: 0.45, green: 0.76, blue: 1.00, alpha: 1.0)
    )

    static func color(for kind: String) -> NSColor {
        switch kind.lowercased() {
        case "keyword": return keywordColor
        case "string": return stringColor
        case "comment": return commentColor
        case "number": return numberColor
        case "type": return typeColor
        case "attribute": return attributeColor
        case "key": return keyColor
        case "heading": return headingColor
        default: return defaultText
        }
    }
}

// MARK: - 3. AppKit Code Editor with Line-Number Gutter

/// Vertical line-number gutter attached to `NSScrollView.verticalRulerView`.
/// Thickness updates are triggered outside `drawHashMarksAndRect:` to avoid layout/constraint recursion.
final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    var editorFont: NSFont {
        didSet {
            if oldValue != editorFont {
                updateRuleThicknessIfNeeded()
                needsDisplay = true
            }
        }
    }
    var activeLineNumber: Int = 1 {
        didSet {
            if oldValue != activeLineNumber {
                needsDisplay = true
            }
        }
    }

    init(scrollView: NSScrollView, textView: NSTextView, font: NSFont) {
        self.textView = textView
        self.editorFont = font
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 42
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func updateRuleThicknessIfNeeded() {
        let totalLines = max(1, logicalLineCount())
        let digitCount = max(2, String(totalLines).count)
        let sample = String(repeating: "8", count: digitCount) as NSString
        let gutterFont = gutterNumberFont(isActive: false)
        let measured = sample.size(withAttributes: [.font: gutterFont]).width
        let desired = max(40, ceil(measured) + 18)
        if abs(ruleThickness - desired) > 0.5 {
            ruleThickness = desired
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        CodeEditorSyntaxPalette.gutterBackground.setFill()
        rect.fill()

        NSColor.separatorColor.setStroke()
        let borderPath = NSBezierPath()
        borderPath.move(to: NSPoint(x: bounds.width - 0.5, y: rect.minY))
        borderPath.line(to: NSPoint(x: bounds.width - 0.5, y: rect.maxY))
        borderPath.lineWidth = 1
        borderPath.stroke()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        let nsString = textView.string as NSString
        let textOrigin = textView.textContainerOrigin
        let visibleRect = textView.visibleRect

        if nsString.length == 0 {
            let lineHeight = layoutManager.defaultLineHeight(for: editorFont)
            let lineRect = NSRect(x: 0, y: textOrigin.y, width: bounds.width, height: lineHeight)
            let converted = convert(lineRect, from: textView)
            drawLineNumber(1, inY: converted.minY, height: converted.height)
            return
        }

        let containerVisibleRect = NSRect(
            x: max(0, visibleRect.origin.x - textOrigin.x),
            y: max(0, visibleRect.origin.y - textOrigin.y),
            width: visibleRect.width,
            height: visibleRect.height
        )
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: containerVisibleRect, in: textContainer)
        guard visibleGlyphRange.length > 0 else {
            drawExtraLineFragmentIfNeeded(layoutManager: layoutManager, textOrigin: textOrigin, nsString: nsString)
            return
        }

        let firstCharIndex = layoutManager.characterIndexForGlyph(at: visibleGlyphRange.location)
        let firstLineRange = nsString.lineRange(for: NSRange(location: firstCharIndex, length: 0))
        var nextLineNumber = countNewlines(in: nsString, upTo: firstLineRange.location) + 1
        if firstCharIndex > firstLineRange.location {
            // Visible range starts inside a wrapped continuation fragment; its logical line already started above.
            nextLineNumber += 1
        }

        var glyphIndex = visibleGlyphRange.location
        let maxGlyph = NSMaxRange(visibleGlyphRange)

        while glyphIndex < maxGlyph {
            var effectiveGlyphRange = NSRange(location: 0, length: 0)
            let fragmentRect = layoutManager.lineFragmentRect(
                forGlyphAt: glyphIndex,
                effectiveRange: &effectiveGlyphRange,
                withoutAdditionalLayout: true
            )

            let charIndex = layoutManager.characterIndexForGlyph(at: effectiveGlyphRange.location)
            let lineRange = nsString.lineRange(for: NSRange(location: charIndex, length: 0))
            if charIndex == lineRange.location {
                let targetRect = NSRect(
                    x: 0,
                    y: fragmentRect.minY + textOrigin.y,
                    width: bounds.width,
                    height: fragmentRect.height
                )
                let converted = convert(targetRect, from: textView)
                drawLineNumber(nextLineNumber, inY: converted.minY, height: converted.height)
                nextLineNumber += 1
            }

            let nextIndex = NSMaxRange(effectiveGlyphRange)
            if nextIndex <= glyphIndex {
                break
            }
            glyphIndex = nextIndex
        }

        drawExtraLineFragmentIfNeeded(layoutManager: layoutManager, textOrigin: textOrigin, nsString: nsString)
    }

    private func drawExtraLineFragmentIfNeeded(
        layoutManager: NSLayoutManager,
        textOrigin: NSPoint,
        nsString: NSString
    ) {
        let extraRect = layoutManager.extraLineFragmentRect
        guard !extraRect.isEmpty else { return }

        let targetRect = NSRect(
            x: 0,
            y: extraRect.minY + textOrigin.y,
            width: bounds.width,
            height: extraRect.height
        )
        let converted = convert(targetRect, from: textView)
        guard converted.maxY >= bounds.minY, converted.minY <= bounds.maxY else { return }

        let trailingLineNumber = countNewlines(in: nsString, upTo: nsString.length) + 1
        drawLineNumber(trailingLineNumber, inY: converted.minY, height: converted.height)
    }

    private func drawLineNumber(_ number: Int, inY minY: CGFloat, height: CGFloat) {
        let isActive = (number == activeLineNumber)
        let font = gutterNumberFont(isActive: isActive)
        let color = isActive ? CodeEditorSyntaxPalette.gutterActiveText : CodeEditorSyntaxPalette.gutterText
        let label = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let size = label.size(withAttributes: attributes)
        let drawX = max(4, bounds.width - size.width - 8)
        let drawY = minY + max(0, (height - size.height) * 0.5)
        label.draw(at: NSPoint(x: drawX, y: drawY), withAttributes: attributes)
    }

    private func gutterNumberFont(isActive: Bool) -> NSFont {
        let baseSize = max(9.5, editorFont.pointSize - 1.5)
        return NSFont.monospacedDigitSystemFont(ofSize: baseSize, weight: isActive ? .semibold : .regular)
    }

    private func logicalLineCount() -> Int {
        guard let textView else { return 1 }
        let nsString = textView.string as NSString
        return countNewlines(in: nsString, upTo: nsString.length) + 1
    }

    private func countNewlines(in string: NSString, upTo limit: Int) -> Int {
        let bounded = min(max(0, limit), string.length)
        guard bounded > 0 else { return 0 }
        var count = 0
        for index in 0..<bounded {
            if string.character(at: index) == 0x0A {
                count += 1
            }
        }
        return count
    }
}

/// `NSTextView` subclass that refreshes dynamic colors and gutter when macOS Light/Dark appearance changes.
final class CodeEditorNSTextView: NSTextView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }
}

/// Native AppKit `NSScrollView` + `NSTextView` + `LineNumberRulerView` code editor wrapper for SwiftUI.
struct CodeEditorTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var cursorLine: Int
    @Binding var cursorColumn: Int

    var highlights: [CodeEditorHighlightSpan] = []
    var fontName: String = "SF Mono"
    var fontSize: Double = 13.0
    var wordWrap: Bool = true
    var showLineNumbers: Bool = true
    var tabWidth: Int = 4
    var jumpToLineRequest: Int? = nil
    var jumpRequestToken: Int = 0
    var isEditable: Bool = true

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !wordWrap
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let initialWidth = max(400, scrollView.contentSize.width)
        let textContainer = NSTextContainer(
            size: NSSize(
                width: wordWrap ? initialWidth : CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
        )
        textContainer.widthTracksTextView = wordWrap
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = CodeEditorNSTextView(frame: NSRect(x: 0, y: 0, width: initialWidth, height: 400), textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = !wordWrap
        textView.autoresizingMask = wordWrap ? [.width] : []
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textColor = .textColor
        textView.insertionPointColor = .controlAccentColor
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.delegate = context.coordinator

        scrollView.documentView = textView

        let font = Self.resolvedFont(name: fontName, size: fontSize)
        let rulerView = LineNumberRulerView(scrollView: scrollView, textView: textView, font: font)
        scrollView.verticalRulerView = rulerView
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = showLineNumbers

        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.attach(scrollView: scrollView, textView: textView, rulerView: rulerView)
        context.coordinator.applyInitialState(from: self)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.synchronize(with: self)
    }

    static func resolvedFont(name: String, size: Double) -> NSFont {
        let clampedSize = CGFloat(min(max(size, 9.0), 32.0))
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty
            || trimmed.caseInsensitiveCompare("SF Mono") == .orderedSame
            || trimmed.caseInsensitiveCompare("System Mono") == .orderedSame {
            return NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .regular)
        }
        return NSFont(name: trimmed, size: clampedSize)
            ?? NSFont.monospacedSystemFont(ofSize: clampedSize, weight: .regular)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditorTextView

        private weak var scrollView: NSScrollView?
        private weak var textView: CodeEditorNSTextView?
        private weak var rulerView: LineNumberRulerView?

        private var isUpdatingFromSwiftUI = false
        private var lastAppliedHighlights: [CodeEditorHighlightSpan] = []
        private var lastAppliedFontName: String = ""
        private var lastAppliedFontSize: Double = 0
        private var lastAppliedTabWidth: Int = 0
        private var lastAppliedWordWrap: Bool?
        private var lastAppliedShowLineNumbers: Bool?
        private var lastAppliedJumpToken: Int = 0

        init(parent: CodeEditorTextView) {
            self.parent = parent
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func attach(scrollView: NSScrollView, textView: CodeEditorNSTextView, rulerView: LineNumberRulerView) {
            self.scrollView = scrollView
            self.textView = textView
            self.rulerView = rulerView

            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipViewBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        func applyInitialState(from view: CodeEditorTextView) {
            synchronize(with: view, forceAttributeRefresh: true)
            lastAppliedJumpToken = view.jumpRequestToken
            if let line = view.jumpToLineRequest, line >= 1 {
                jumpToLine(line)
            }
        }

        func synchronize(with view: CodeEditorTextView, forceAttributeRefresh: Bool = false) {
            guard let scrollView, let textView, let rulerView else { return }

            isUpdatingFromSwiftUI = true
            defer { isUpdatingFromSwiftUI = false }

            if textView.isEditable != view.isEditable {
                textView.isEditable = view.isEditable
            }

            if lastAppliedWordWrap != view.wordWrap {
                applyWordWrap(view.wordWrap, scrollView: scrollView, textView: textView)
                lastAppliedWordWrap = view.wordWrap
            }

            if lastAppliedShowLineNumbers != view.showLineNumbers {
                scrollView.rulersVisible = view.showLineNumbers
                lastAppliedShowLineNumbers = view.showLineNumbers
            }

            var didReplaceText = false
            // Never clobber active IME marked composition text or redundantly rewrite identical strings.
            if !textView.hasMarkedText(), textView.string != view.text {
                let previousSelection = textView.selectedRange()
                let previousVisibleOrigin = scrollView.contentView.bounds.origin
                textView.string = view.text
                let newLength = (view.text as NSString).length
                let clampedLocation = min(max(0, previousSelection.location), newLength)
                let clampedLength = min(max(0, previousSelection.length), newLength - clampedLocation)
                textView.setSelectedRange(NSRange(location: clampedLocation, length: clampedLength))
                scrollView.contentView.scroll(to: previousVisibleOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                didReplaceText = true
            }

            let fontChanged = (lastAppliedFontName != view.fontName || lastAppliedFontSize != view.fontSize)
            let tabChanged = (lastAppliedTabWidth != view.tabWidth)
            let highlightsChanged = (lastAppliedHighlights != view.highlights)

            if !textView.hasMarkedText(),
               (forceAttributeRefresh || didReplaceText || fontChanged || tabChanged || highlightsChanged) {
                let font = CodeEditorTextView.resolvedFont(name: view.fontName, size: view.fontSize)
                applyAttributesAndHighlights(
                    to: textView,
                    font: font,
                    tabWidth: view.tabWidth,
                    highlights: view.highlights
                )
                rulerView.editorFont = font
                rulerView.updateRuleThicknessIfNeeded()
                rulerView.needsDisplay = true

                lastAppliedFontName = view.fontName
                lastAppliedFontSize = view.fontSize
                lastAppliedTabWidth = view.tabWidth
                lastAppliedHighlights = view.highlights
            }

            if view.jumpRequestToken != lastAppliedJumpToken {
                lastAppliedJumpToken = view.jumpRequestToken
                if let targetLine = view.jumpToLineRequest, targetLine >= 1 {
                    jumpToLine(targetLine)
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI, let textView else { return }
            // Wait until IME composition commits before syncing back to SwiftUI state.
            guard !textView.hasMarkedText() else {
                rulerView?.needsDisplay = true
                return
            }

            let currentString = textView.string
            if parent.text != currentString {
                parent.text = currentString
            }

            updateCursorPosition(from: textView)
            rulerView?.updateRuleThicknessIfNeeded()
            rulerView?.needsDisplay = true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI, let textView else { return }
            guard !textView.hasMarkedText() else { return }
            updateCursorPosition(from: textView)
        }

        @objc private func clipViewBoundsDidChange(_ notification: Notification) {
            rulerView?.needsDisplay = true
        }

        private func applyWordWrap(_ enabled: Bool, scrollView: NSScrollView, textView: NSTextView) {
            scrollView.hasHorizontalScroller = !enabled
            textView.isHorizontallyResizable = !enabled
            textView.autoresizingMask = enabled ? [.width] : []
            if let container = textView.textContainer {
                container.widthTracksTextView = enabled
                if enabled {
                    let width = max(120, scrollView.contentSize.width)
                    container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
                    textView.frame.size.width = width
                } else {
                    container.containerSize = NSSize(
                        width: CGFloat.greatestFiniteMagnitude,
                        height: CGFloat.greatestFiniteMagnitude
                    )
                }
            }
        }

        private func applyAttributesAndHighlights(
            to textView: NSTextView,
            font: NSFont,
            tabWidth: Int,
            highlights: [CodeEditorHighlightSpan]
        ) {
            guard let textStorage = textView.textStorage else { return }

            let paragraphStyle = NSMutableParagraphStyle()
            let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
            let tabAdvance = max(8.0, spaceWidth * CGFloat(min(max(tabWidth, 2), 12)))
            paragraphStyle.defaultTabInterval = tabAdvance
            paragraphStyle.tabStops = []

            let baseAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: CodeEditorSyntaxPalette.defaultText,
                .paragraphStyle: paragraphStyle
            ]

            textView.font = font
            textView.typingAttributes = baseAttributes

            let fullLength = textStorage.length
            guard fullLength > 0 else { return }

            let savedSelection = textView.selectedRanges
            let savedScrollOrigin = scrollView?.contentView.bounds.origin

            textStorage.beginEditing()
            let fullRange = NSRange(location: 0, length: fullLength)
            textStorage.setAttributes(baseAttributes, range: fullRange)

            for span in highlights {
                guard span.location >= 0,
                      span.length > 0,
                      span.location + span.length <= fullLength else {
                    continue
                }
                let color = CodeEditorSyntaxPalette.color(for: span.kind)
                textStorage.addAttribute(.foregroundColor, value: color, range: span.nsRange)
            }
            textStorage.endEditing()

            // Restore selection and viewport origin so syntax updates never jump the user's cursor or scroll position.
            if !savedSelection.isEmpty {
                textView.selectedRanges = savedSelection
            }
            if let scrollView, let savedScrollOrigin {
                scrollView.contentView.scroll(to: savedScrollOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }

        private func updateCursorPosition(from textView: NSTextView) {
            let nsString = textView.string as NSString
            let selectionLoc = min(max(0, textView.selectedRange().location), nsString.length)

            let currentLineRange = nsString.lineRange(for: NSRange(location: selectionLoc, length: 0))
            let column = (selectionLoc - currentLineRange.location) + 1

            var line = 1
            for idx in 0..<currentLineRange.location {
                if nsString.character(at: idx) == 0x0A {
                    line += 1
                }
            }

            rulerView?.activeLineNumber = line
            if parent.cursorLine != line {
                parent.cursorLine = line
            }
            if parent.cursorColumn != column {
                parent.cursorColumn = column
            }
        }

        private func jumpToLine(_ targetLine: Int) {
            guard let textView else { return }
            let nsString = textView.string as NSString
            let lineRange = rangeForLine(targetLine, in: nsString)

            if let layoutManager = textView.layoutManager, let textContainer = textView.textContainer {
                layoutManager.ensureLayout(for: textContainer)
            }

            textView.setSelectedRange(lineRange)
            textView.scrollRangeToVisible(lineRange)
            textView.window?.makeFirstResponder(textView)

            let lineNumber = max(1, min(targetLine, totalLineCount(in: nsString)))
            rulerView?.activeLineNumber = lineNumber
            rulerView?.needsDisplay = true

            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.parent.cursorLine != lineNumber {
                    self.parent.cursorLine = lineNumber
                }
                if self.parent.cursorColumn != 1 {
                    self.parent.cursorColumn = 1
                }
            }
        }

        private func totalLineCount(in string: NSString) -> Int {
            var lines = 1
            for idx in 0..<string.length where string.character(at: idx) == 0x0A {
                lines += 1
            }
            return lines
        }

        private func rangeForLine(_ targetLine: Int, in string: NSString) -> NSRange {
            guard string.length > 0 else { return NSRange(location: 0, length: 0) }

            var currentLine = 1
            var lineStart = 0

            while lineStart <= string.length {
                let lineRange = string.lineRange(for: NSRange(location: min(lineStart, max(0, string.length - 1)), length: 0))
                if currentLine >= targetLine || NSMaxRange(lineRange) >= string.length {
                    var contentLength = lineRange.length
                    while contentLength > 0 {
                        let lastChar = string.character(at: lineRange.location + contentLength - 1)
                        if lastChar == 0x0A || lastChar == 0x0D {
                            contentLength -= 1
                        } else {
                            break
                        }
                    }
                    return NSRange(location: lineRange.location, length: contentLength)
                }
                lineStart = NSMaxRange(lineRange)
                currentLine += 1
            }

            return NSRange(location: string.length, length: 0)
        }
    }
}

// MARK: - 4. Recursive Search Models & Sheet

enum RecursiveSearchScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case local
    case remote

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .local: return L10n.tr("本地目录", "Local")
        case .remote: return L10n.tr("远程服务器", "Remote")
        }
    }

    var systemImage: String {
        switch self {
        case .local: return "folder.fill"
        case .remote: return "globe"
        }
    }
}

enum RecursiveSearchModifiedFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case any
    case lastHour
    case last24Hours
    case last7Days
    case last30Days
    case last90Days

    var id: String { rawValue }

    var seconds: TimeInterval? {
        switch self {
        case .any: return nil
        case .lastHour: return 3_600
        case .last24Hours: return 86_400
        case .last7Days: return 7 * 86_400
        case .last30Days: return 30 * 86_400
        case .last90Days: return 90 * 86_400
        }
    }

    var localizedTitle: String {
        switch self {
        case .any: return L10n.tr("不限时间", "Any Time")
        case .lastHour: return L10n.tr("最近 1 小时", "Last Hour")
        case .last24Hours: return L10n.tr("最近 24 小时", "Last 24 Hours")
        case .last7Days: return L10n.tr("最近 7 天", "Last 7 Days")
        case .last30Days: return L10n.tr("最近 30 天", "Last 30 Days")
        case .last90Days: return L10n.tr("最近 90 天", "Last 90 Days")
        }
    }
}

enum RecursiveSearchSizeUnit: String, CaseIterable, Identifiable, Hashable, Sendable {
    case bytes
    case kilobytes
    case megabytes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bytes: return "B"
        case .kilobytes: return "KB"
        case .megabytes: return "MB"
        }
    }

    var multiplier: Int64 {
        switch self {
        case .bytes: return 1
        case .kilobytes: return 1_024
        case .megabytes: return 1_048_576
        }
    }
}

struct RecursiveSearchFilterOptions: Hashable, Sendable {
    var scope: RecursiveSearchScope
    var query: String
    var caseSensitive: Bool
    var includeHidden: Bool
    var includeFolders: Bool
    var minBytes: Int64?
    var maxBytes: Int64?
    var modifiedWithinSeconds: TimeInterval?

    init(
        scope: RecursiveSearchScope = .local,
        query: String = "",
        caseSensitive: Bool = false,
        includeHidden: Bool = false,
        includeFolders: Bool = true,
        minBytes: Int64? = nil,
        maxBytes: Int64? = nil,
        modifiedWithinSeconds: TimeInterval? = nil
    ) {
        self.scope = scope
        self.query = query
        self.caseSensitive = caseSensitive
        self.includeHidden = includeHidden
        self.includeFolders = includeFolders
        self.minBytes = minBytes
        self.maxBytes = maxBytes
        self.modifiedWithinSeconds = modifiedWithinSeconds
    }
}

/// View-layer row model representing a matched local or remote entry from recursive search.
struct RecursiveSearchDraftRow: Identifiable, Hashable, Sendable {
    var id: String
    var entry: FileEntry
    var parentPath: String
    var relativePath: String
    var isRemote: Bool

    init(
        id: String? = nil,
        entry: FileEntry,
        parentPath: String,
        relativePath: String,
        isRemote: Bool
    ) {
        self.id = id ?? "\(isRemote ? "remote" : "local"):\(entry.path)"
        self.entry = entry
        self.parentPath = parentPath
        self.relativePath = relativePath
        self.isRemote = isRemote
    }
}

/// Recursive file search sheet supporting Local & Remote trees, `*`/`?` glob queries,
/// collapsible advanced filters, live streaming results, and row actions.
struct RecursiveSearchSheet: View {
    @Environment(\.dismiss) private var dismiss

    let localRootPath: String
    let remoteRootPath: String?
    let isRemoteConnected: Bool
    let results: [RecursiveSearchDraftRow]
    let isScanning: Bool
    var statusMessage: String? = nil
    var errorMessage: String? = nil

    var onStartSearch: (RecursiveSearchFilterOptions) -> Void
    var onCancelSearch: () -> Void
    var onOpenOrReveal: (RecursiveSearchDraftRow) -> Void
    var onQuickLook: (RecursiveSearchDraftRow) -> Void
    var onTransfer: (RecursiveSearchDraftRow) -> Void
    var onCopyPath: ((RecursiveSearchDraftRow) -> Void)? = nil

    @State private var scope: RecursiveSearchScope
    @State private var query: String
    @State private var showAdvancedFilters: Bool = false
    @State private var caseSensitive: Bool = false
    @State private var includeHidden: Bool = false
    @State private var includeFolders: Bool = true
    @State private var minSizeText: String = ""
    @State private var maxSizeText: String = ""
    @State private var sizeUnit: RecursiveSearchSizeUnit = .kilobytes
    @State private var modifiedWithin: RecursiveSearchModifiedFilter = .any

    @State private var selectedRowID: String?
    @State private var hoveredRowID: String?
    @State private var copiedRowID: String?
    @FocusState private var isQueryFocused: Bool

    init(
        localRootPath: String,
        remoteRootPath: String? = nil,
        isRemoteConnected: Bool? = nil,
        initialScope: RecursiveSearchScope = .local,
        initialQuery: String = "",
        results: [RecursiveSearchDraftRow] = [],
        isScanning: Bool = false,
        statusMessage: String? = nil,
        errorMessage: String? = nil,
        onStartSearch: @escaping (RecursiveSearchFilterOptions) -> Void,
        onCancelSearch: @escaping () -> Void,
        onOpenOrReveal: @escaping (RecursiveSearchDraftRow) -> Void,
        onQuickLook: @escaping (RecursiveSearchDraftRow) -> Void,
        onTransfer: @escaping (RecursiveSearchDraftRow) -> Void,
        onCopyPath: ((RecursiveSearchDraftRow) -> Void)? = nil
    ) {
        let remoteAvailable = isRemoteConnected ?? (remoteRootPath?.isEmpty == false)
        self.localRootPath = localRootPath
        self.remoteRootPath = remoteRootPath
        self.isRemoteConnected = remoteAvailable
        self.results = results
        self.isScanning = isScanning
        self.statusMessage = statusMessage
        self.errorMessage = errorMessage
        self.onStartSearch = onStartSearch
        self.onCancelSearch = onCancelSearch
        self.onOpenOrReveal = onOpenOrReveal
        self.onQuickLook = onQuickLook
        self.onTransfer = onTransfer
        self.onCopyPath = onCopyPath

        let resolvedScope: RecursiveSearchScope = (initialScope == .remote && remoteAvailable) ? .remote : .local
        self._scope = State(initialValue: resolvedScope)
        self._query = State(initialValue: initialQuery)
    }

    private var activeRootDisplay: String {
        switch scope {
        case .local:
            return localRootPath.isEmpty ? "~" : localRootPath
        case .remote:
            return (remoteRootPath?.isEmpty == false) ? (remoteRootPath ?? "/") : L10n.tr("未连接远程服务器", "Remote Not Connected")
        }
    }

    private var activeAdvancedFilterCount: Int {
        var count = 0
        if caseSensitive { count += 1 }
        if includeHidden { count += 1 }
        if !includeFolders { count += 1 }
        if parsedByteValue(from: minSizeText) != nil { count += 1 }
        if parsedByteValue(from: maxSizeText) != nil { count += 1 }
        if modifiedWithin != .any { count += 1 }
        return count
    }

    private var selectedRow: RecursiveSearchDraftRow? {
        guard let selectedRowID else { return nil }
        return results.first { $0.id == selectedRowID }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchBar
            if showAdvancedFilters {
                Divider()
                advancedFilterBar
            }
            Divider()
            scanStatusBar
            Divider()
            resultsBody
            Divider()
            footerBar
        }
        .frame(minWidth: 780, idealWidth: 880, minHeight: 540, idealHeight: 640)
        .onAppear {
            isQueryFocused = true
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("递归查找文件", "Recursive File Search"))
                    .font(.headline)

                Text("\(scope.localizedTitle): \(activeRootDisplay)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Picker("", selection: $scope) {
                Text(RecursiveSearchScope.local.localizedTitle)
                    .tag(RecursiveSearchScope.local)
                Text(RecursiveSearchScope.remote.localizedTitle)
                    .tag(RecursiveSearchScope.remote)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            .onChange(of: scope) { _, newScope in
                if newScope == .remote && !isRemoteConnected {
                    scope = .local
                }
            }
            .help(
                isRemoteConnected
                    ? L10n.tr("选择在本地目录或远程目录中递归搜索", "Choose Local or Remote tree to search recursively")
                    : L10n.tr("请先连接远程服务器后再搜索远程目录", "Connect to a remote server to enable remote search")
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.callout)

                    TextField(
                        L10n.tr("输入文件名或通配符（例如 *.swift, config?.json）…", "Search filename or glob (e.g. *.swift, config?.json)…"),
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .focused($isQueryFocused)
                    .onSubmit {
                        triggerSearch()
                    }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.tr("清除搜索词", "Clear Search Query"))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showAdvancedFilters.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(L10n.tr("过滤条件", "Filters"))
                        if activeAdvancedFilterCount > 0 {
                            Text("\(activeAdvancedFilterCount)")
                                .font(.caption2.bold().monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                                .foregroundStyle(Color.accentColor)
                        }
                        Image(systemName: showAdvancedFilters ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                    }
                }
                .controlSize(.regular)

                if isScanning {
                    Button(role: .cancel) {
                        onCancelSearch()
                    } label: {
                        Label(L10n.tr("停止", "Cancel"), systemImage: "stop.circle.fill")
                    }
                    .controlSize(.regular)
                } else {
                    Button {
                        triggerSearch()
                    } label: {
                        Label(L10n.tr("开始搜索", "Search"), systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(scope == .remote && !isRemoteConnected)
                }
            }

            HStack(spacing: 8) {
                Label(
                    L10n.tr(
                        "通配符提示：支持 *（任意字符）与 ?（单个字符），例如 *.png 或 report-202?.pdf；普通关键词执行子串匹配。",
                        "Glob hint: use * (any characters) and ? (single character), e.g. *.png or report-202?.pdf; plain text performs substring match."
                    ),
                    systemImage: "sparkles"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)

                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var advancedFilterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Toggle(L10n.tr("包含隐藏文件 (.*)", "Include Hidden"), isOn: $includeHidden)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Toggle(L10n.tr("包含文件夹", "Include Folders"), isOn: $includeFolders)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Toggle(L10n.tr("区分大小写", "Case Sensitive"), isOn: $caseSensitive)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Spacer()

                if activeAdvancedFilterCount > 0 {
                    Button(L10n.tr("重置过滤", "Reset Filters")) {
                        caseSensitive = false
                        includeHidden = false
                        includeFolders = true
                        minSizeText = ""
                        maxSizeText = ""
                        modifiedWithin = .any
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text(L10n.tr("最小大小", "Min Size"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("0", text: $minSizeText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .frame(width: 68)
                }

                HStack(spacing: 6) {
                    Text(L10n.tr("最大大小", "Max Size"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("∞", text: $maxSizeText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .frame(width: 68)
                }

                Picker("", selection: $sizeUnit) {
                    ForEach(RecursiveSearchSizeUnit.allCases) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
                .labelsHidden()
                .frame(width: 64)

                Divider()
                    .frame(height: 16)

                Picker(L10n.tr("修改时间", "Modified Within"), selection: $modifiedWithin) {
                    ForEach(RecursiveSearchModifiedFilter.allCases) { preset in
                        Text(preset.localizedTitle).tag(preset)
                    }
                }
                .frame(maxWidth: 230)

                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.025))
    }

    private var scanStatusBar: some View {
        HStack(spacing: 10) {
            if isScanning {
                ProgressView()
                    .controlSize(.small)
                Text(
                    L10n.tr(
                        "正在递归扫描… 已匹配 \(results.count) 项",
                        "Scanning directory tree… \(results.count) matches"
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text(
                    L10n.tr(
                        "共找到 \(results.count) 项结果",
                        "\(L10n.itemsCount(results.count)) found"
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            if let statusMessage, !statusMessage.isEmpty {
                Text("· \(statusMessage)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            if let errorMessage, !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            if isScanning {
                Button(L10n.tr("取消扫描", "Cancel")) {
                    onCancelSearch()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.02))
    }

    @ViewBuilder
    private var resultsBody: some View {
        if results.isEmpty {
            ContentUnavailableView {
                Label(
                    isScanning
                        ? L10n.tr("正在搜索匹配文件…", "Searching Files…")
                        : L10n.tr("暂无搜索结果", "No Search Results"),
                    systemImage: isScanning ? "hourglass" : "doc.text.magnifyingglass"
                )
            } description: {
                Text(
                    isScanning
                        ? L10n.tr("结果将在扫描过程中实时显示。", "Matches will appear live as directories are scanned.")
                        : L10n.tr(
                            "输入关键字或 * / ? 通配符并点击「开始搜索」。",
                            "Enter a filename or * / ? glob pattern and press Search."
                        )
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(results) { row in
                        searchResultRow(row)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private func searchResultRow(_ row: RecursiveSearchDraftRow) -> some View {
        let isSelected = selectedRowID == row.id
        let isHovered = hoveredRowID == row.id
        let isCopied = copiedRowID == row.id

        return HStack(spacing: 10) {
            Image(systemName: iconName(for: row.entry))
                .font(.system(size: 16))
                .foregroundStyle(row.entry.isDirectory ? Color.accentColor : Color.secondary)
                .frame(width: 22, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.entry.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(row.isRemote ? L10n.tr("远程", "Remote") : L10n.tr("本地", "Local"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill((row.isRemote ? Color.blue : Color.green).opacity(0.14)))
                        .foregroundStyle(row.isRemote ? Color.blue : Color.green)
                }

                Text(row.relativePath.isEmpty ? row.entry.path : row.relativePath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            // Size & Modified Date badges
            HStack(spacing: 6) {
                badgePill(
                    text: row.entry.isDirectory ? L10n.tr("文件夹", "Folder") : L10n.formatByteCount(row.entry.size),
                    tint: .secondary
                )

                if let modified = row.entry.modified {
                    badgePill(text: L10n.formatDateTime(modified), tint: .secondary)
                }
            }

            // Inline Quick Actions
            HStack(spacing: 4) {
                Button {
                    onOpenOrReveal(row)
                } label: {
                    Image(systemName: row.isRemote ? "arrow.right.circle" : "folder")
                }
                .buttonStyle(.borderless)
                .help(row.isRemote ? L10n.tr("定位到所在目录", "Open / Reveal") : L10n.tr("在访达中显示", "Open / Reveal"))
                .accessibilityLabel(L10n.tr("打开或定位", "Open/Reveal"))

                Button {
                    onQuickLook(row)
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("快速查看 (Quick Look)", "Quick Look"))
                .accessibilityLabel(L10n.tr("快速查看", "Quick Look"))

                Button {
                    onTransfer(row)
                } label: {
                    Image(systemName: row.isRemote ? "arrow.down.circle" : "arrow.up.circle")
                }
                .buttonStyle(.borderless)
                .help(row.isRemote ? L10n.tr("下载到本地", "Transfer (Download)") : L10n.tr("上传到远程", "Transfer (Upload)"))
                .accessibilityLabel(L10n.tr("传输", "Transfer"))

                Button {
                    copyPath(for: row)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(isCopied ? Color.green : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("复制完整路径", "Copy Path"))
                .accessibilityLabel(L10n.tr("复制路径", "Copy Path"))
            }
            .opacity(isHovered || isSelected ? 1.0 : 0.72)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(
                    isSelected
                        ? Color.accentColor.opacity(0.16)
                        : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredRowID = hovering ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID)
        }
        .onTapGesture(count: 2) {
            selectedRowID = row.id
            onOpenOrReveal(row)
        }
        .onTapGesture(count: 1) {
            selectedRowID = row.id
        }
        .contextMenu {
            Button(L10n.tr("打开 / 定位所在位置", "Open / Reveal")) {
                onOpenOrReveal(row)
            }
            Button(L10n.tr("快速查看 (Quick Look)", "Quick Look")) {
                onQuickLook(row)
            }
            Button(row.isRemote ? L10n.tr("传输（下载）", "Transfer (Download)") : L10n.tr("传输（上传）", "Transfer (Upload)")) {
                onTransfer(row)
            }
            Divider()
            Button(L10n.tr("复制路径", "Copy Path")) {
                copyPath(for: row)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            if let selectedRow {
                Button {
                    onOpenOrReveal(selectedRow)
                } label: {
                    Label(L10n.tr("打开 / 定位", "Open/Reveal"), systemImage: selectedRow.isRemote ? "arrow.right.circle" : "folder")
                }

                Button {
                    onQuickLook(selectedRow)
                } label: {
                    Label(L10n.tr("快速查看", "Quick Look"), systemImage: "eye")
                }

                Button {
                    onTransfer(selectedRow)
                } label: {
                    Label(L10n.tr("传输", "Transfer"), systemImage: selectedRow.isRemote ? "arrow.down.circle" : "arrow.up.circle")
                }

                Button {
                    copyPath(for: selectedRow)
                } label: {
                    Label(
                        copiedRowID == selectedRow.id ? L10n.tr("已复制路径", "Path Copied") : L10n.tr("复制路径", "Copy Path"),
                        systemImage: copiedRowID == selectedRow.id ? "checkmark" : "doc.on.doc"
                    )
                }
            } else {
                Text(L10n.tr("双击或选中任意结果可执行打开、Quick Look、传输或复制路径。", "Select or double-click a result to reveal, Quick Look, transfer, or copy its path."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(L10n.tr("关闭", "Close")) {
                if isScanning {
                    onCancelSearch()
                }
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func triggerSearch() {
        let minBytes = parsedByteValue(from: minSizeText)
        let maxBytes = parsedByteValue(from: maxSizeText)
        let options = RecursiveSearchFilterOptions(
            scope: scope,
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            caseSensitive: caseSensitive,
            includeHidden: includeHidden,
            includeFolders: includeFolders,
            minBytes: minBytes,
            maxBytes: maxBytes,
            modifiedWithinSeconds: modifiedWithin.seconds
        )
        onStartSearch(options)
    }

    private func parsedByteValue(from raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed), value >= 0 else {
            return nil
        }
        return Int64(value * Double(sizeUnit.multiplier))
    }

    private func copyPath(for row: RecursiveSearchDraftRow) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.entry.path, forType: .string)
        copiedRowID = row.id
        onCopyPath?(row)
        let capturedID = row.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedRowID == capturedID {
                copiedRowID = nil
            }
        }
    }

    private func badgePill(text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.11)))
            .foregroundStyle(.secondary)
    }

    private func iconName(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        if entry.isSymbolicLink { return "link" }
        switch entry.fileExtension {
        case "swift", "c", "h", "cpp", "py", "sh", "js", "ts", "json", "yaml", "yml", "xml", "html", "css", "sql", "toml":
            return "doc.text.fill"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg":
            return "photo"
        case "zip", "tar", "gz", "bz2", "xz", "7z", "dmg":
            return "doc.zipper"
        default:
            return "doc"
        }
    }
}

// MARK: - 5. Sync Presets Section & Draft Item

/// View-layer representation of a saved folder synchronization preset.
struct SyncPresetDraftItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var favoriteServerID: UUID?
    var serverName: String
    var localPath: String
    var remotePath: String
    var direction: SyncDirection
    var comparisonRule: SyncComparisonRule
    var deleteOrphans: Bool
    var shortcutsURLString: String

    init(
        id: UUID = UUID(),
        name: String,
        favoriteServerID: UUID? = nil,
        serverName: String = "",
        localPath: String,
        remotePath: String,
        direction: SyncDirection = .localToRemote,
        comparisonRule: SyncComparisonRule = .sizeAndDate,
        deleteOrphans: Bool = false,
        shortcutsURLString: String = ""
    ) {
        self.id = id
        self.name = name
        self.favoriteServerID = favoriteServerID
        self.serverName = serverName
        self.localPath = localPath
        self.remotePath = remotePath
        self.direction = direction
        self.comparisonRule = comparisonRule
        self.deleteOrphans = deleteOrphans
        self.shortcutsURLString = shortcutsURLString
    }

    var effectiveShortcutsURLString: String {
        let trimmed = shortcutsURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return "aethertransfer://sync?preset=\(id.uuidString)"
    }
}

/// Reusable saved sync preset card strip with inline "Save Current as Preset…",
/// "Preview & Run", "Copy Shortcuts URL", and "Delete" actions.
struct SyncPresetsSectionView: View {
    let presets: [SyncPresetDraftItem]
    var activePresetID: UUID? = nil
    var currentLocalPath: String = ""
    var currentRemotePath: String = ""
    var currentDirection: SyncDirection = .localToRemote
    var axis: Axis = .horizontal

    var onSaveCurrentAsPreset: (String) -> Void
    var onPreviewAndRun: (SyncPresetDraftItem) -> Void
    var onCopyShortcutsURL: ((SyncPresetDraftItem) -> String?)? = nil
    var onDeletePreset: (SyncPresetDraftItem) -> Void

    @State private var isShowingSavePrompt = false
    @State private var newPresetName = ""
    @State private var copiedPresetID: UUID?
    @FocusState private var isPresetNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if isShowingSavePrompt {
                inlineSavePrompt
            }

            if presets.isEmpty {
                emptyStateCard
            } else {
                presetCardsContainer
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.025))
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Label(L10n.tr("同步预设", "Sync Presets"), systemImage: "bookmark.circle.fill")
                .font(.subheadline.weight(.semibold))

            if !presets.isEmpty {
                Text("\(presets.count)")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isShowingSavePrompt.toggle()
                    if isShowingSavePrompt {
                        newPresetName = ""
                        isPresetNameFocused = true
                    }
                }
            } label: {
                Label(
                    L10n.tr("将当前配置存为预设…", "Save Current as Preset…"),
                    systemImage: isShowingSavePrompt ? "chevron.up" : "plus.circle"
                )
            }
            .controlSize(.small)
        }
    }

    private var inlineSavePrompt: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(
                    L10n.tr("输入预设名称（例如：发布官网构建产物）", "Preset name (e.g., Deploy Static Site)"),
                    text: $newPresetName
                )
                .textFieldStyle(.roundedBorder)
                .focused($isPresetNameFocused)
                .onSubmit {
                    commitSavePreset()
                }

                Button(L10n.tr("保存预设", "Save")) {
                    commitSavePreset()
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(L10n.tr("取消", "Cancel")) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isShowingSavePrompt = false
                        newPresetName = ""
                    }
                }
                .controlSize(.small)
            }

            if !currentLocalPath.isEmpty || !currentRemotePath.isEmpty {
                Text("\(currentDirection.localizedTitle) · \(currentLocalPath) ⇄ \(currentRemotePath)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.18)))
    }

    private var emptyStateCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("暂无已保存的同步预设", "No Saved Sync Presets"))
                    .font(.caption.weight(.medium))
                Text(
                    L10n.tr(
                        "可将常用的本地与远程目录组合保存为预设，并一键复制 Shortcuts 自动化链接。",
                        "Save frequent local/remote sync pairs as presets and copy Shortcuts automation URLs."
                    )
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.07)))
    }

    @ViewBuilder
    private var presetCardsContainer: some View {
        if axis == .horizontal {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(presets) { preset in
                        presetCard(preset)
                            .frame(width: 295)
                    }
                }
                .padding(.vertical, 2)
            }
        } else {
            VStack(spacing: 8) {
                ForEach(presets) { preset in
                    presetCard(preset)
                }
            }
        }
    }

    private func presetCard(_ preset: SyncPresetDraftItem) -> some View {
        let isActive = preset.id == activePresetID
        let isCopied = preset.id == copiedPresetID

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(preset.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                Text(directionShortLabel(preset.direction))
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                if !preset.serverName.isEmpty {
                    Label(preset.serverName, systemImage: "server.rack")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text("\(preset.localPath)  ⇄  \(preset.remotePath)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(preset.localPath) ⇄ \(preset.remotePath)")
            }

            HStack(spacing: 6) {
                Button {
                    onPreviewAndRun(preset)
                } label: {
                    Label(L10n.tr("预览并运行", "Preview & Run"), systemImage: "play.fill")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)

                Button {
                    copyShortcutsURL(for: preset)
                } label: {
                    Label(
                        isCopied ? L10n.tr("已复制", "Copied") : L10n.tr("复制快捷指令 URL", "Copy Shortcuts URL"),
                        systemImage: isCopied ? "checkmark" : "link"
                    )
                }
                .controlSize(.small)
                .help(preset.effectiveShortcutsURLString)

                Spacer()

                Button(role: .destructive) {
                    onDeletePreset(preset)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("删除预设", "Delete"))
                .accessibilityLabel(L10n.tr("删除预设 \(preset.name)", "Delete preset \(preset.name)"))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isActive ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(
                    isActive ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                    lineWidth: isActive ? 1.5 : 1
                )
        )
    }

    private func commitSavePreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSaveCurrentAsPreset(trimmed)
        withAnimation(.easeInOut(duration: 0.15)) {
            isShowingSavePrompt = false
            newPresetName = ""
        }
    }

    private func copyShortcutsURL(for preset: SyncPresetDraftItem) {
        let resolvedURL = onCopyShortcutsURL?(preset) ?? preset.effectiveShortcutsURLString
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(resolvedURL, forType: .string)
        copiedPresetID = preset.id
        let capturedID = preset.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedPresetID == capturedID {
                copiedPresetID = nil
            }
        }
    }

    private func directionShortLabel(_ direction: SyncDirection) -> String {
        switch direction {
        case .localToRemote: return L10n.tr("上传 ➔", "Upload ➔")
        case .remoteToLocal: return L10n.tr("⬅ 下载", "⬅ Download")
        case .bidirectional: return L10n.tr("⇄ 双向", "⇄ Both")
        }
    }
}
