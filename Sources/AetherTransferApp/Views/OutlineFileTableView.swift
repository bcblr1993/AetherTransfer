import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AetherTransferCore

// MARK: - Outline Tree Node

@MainActor
final class OutlineFileNode: NSObject {
    var entry: FileEntry
    var children: [OutlineFileNode]?
    var isLoading: Bool = false
    var didLoadChildren: Bool = false

    init(entry: FileEntry) {
        self.entry = entry
    }
}

// MARK: - Action Callbacks

@MainActor
struct OutlineFileActionCallbacks {
    var transferOppositeTitle: String?
    var canTransferOpposite: Bool
    var canTransferWithoutRules: Bool
    var canCopyURL: Bool
    var canDuplicate: Bool
    var showHidden: Bool

    var onTransferOpposite: (([FileEntry]) -> Void)?
    var onTransferWithoutRules: (([FileEntry]) -> Void)?
    var onQuickLook: ((FileEntry) -> Void)?
    var onOpenOrEdit: ((FileEntry) -> Void)?
    var onEditBuiltIn: ((FileEntry) -> Void)?
    var onExternalEdit: ((FileEntry) -> Void)?
    var canPreviewInBrowser: ((FileEntry) -> Bool)?
    var onPreviewInBrowser: ((FileEntry) -> Void)?
    var onNewFolder: ((String?) -> Void)?
    var onNewFile: ((String?) -> Void)?
    var onRename: ((FileEntry) -> Void)?
    var onMove: (([FileEntry]) -> Void)?
    var onDuplicate: ((FileEntry) -> Void)?
    var onRevealInFinder: (([FileEntry]) -> Void)?
    var onOpenWithDefaultApp: (([FileEntry]) -> Void)?
    var onCopyPath: (([FileEntry]) -> Void)?
    var onCopyURL: (([FileEntry]) -> Void)?
    var canCopyWebURL: ((FileEntry) -> Bool)?
    var onCopyWebURL: ((FileEntry) -> Void)?
    var onGetInfo: ((FileEntry) -> Void)?
    var onDelete: (([FileEntry]) -> Void)?
    var onRefresh: (() -> Void)?
    var onToggleHiddenFiles: (() -> Void)?
    var onPinFolderToPlaces: ((FileEntry?, String) -> Void)?
    var onRecursiveSearchFolder: ((String) -> Void)?
    var canCompare: (([FileEntry]) -> Bool)?
    var onCompare: (([FileEntry]) -> Void)?
    var applicationsForEntries: (([FileEntry]) -> [URL])?
    var onOpenWithApp: (([FileEntry], URL) -> Void)?
    var onOpenWithOtherApp: (([FileEntry]) -> Void)?
    var finderTagsForEntries: (([FileEntry]) -> Set<FinderTagOption>)?
    var onToggleFinderTag: ((FinderTagOption, [FileEntry]) -> Void)?
    var onClearFinderTags: (([FileEntry]) -> Void)?
    var onShare: (([FileEntry], NSView?, NSRect?) -> Void)?

    init(
        transferOppositeTitle: String? = nil,
        canTransferOpposite: Bool = true,
        canTransferWithoutRules: Bool = false,
        canCopyURL: Bool = false,
        canDuplicate: Bool = true,
        showHidden: Bool = false,
        onTransferOpposite: (([FileEntry]) -> Void)? = nil,
        onTransferWithoutRules: (([FileEntry]) -> Void)? = nil,
        onQuickLook: ((FileEntry) -> Void)? = nil,
        onOpenOrEdit: ((FileEntry) -> Void)? = nil,
        onEditBuiltIn: ((FileEntry) -> Void)? = nil,
        onExternalEdit: ((FileEntry) -> Void)? = nil,
        canPreviewInBrowser: ((FileEntry) -> Bool)? = nil,
        onPreviewInBrowser: ((FileEntry) -> Void)? = nil,
        onNewFolder: ((String?) -> Void)? = nil,
        onNewFile: ((String?) -> Void)? = nil,
        onRename: ((FileEntry) -> Void)? = nil,
        onMove: (([FileEntry]) -> Void)? = nil,
        onDuplicate: ((FileEntry) -> Void)? = nil,
        onRevealInFinder: (([FileEntry]) -> Void)? = nil,
        onOpenWithDefaultApp: (([FileEntry]) -> Void)? = nil,
        onCopyPath: (([FileEntry]) -> Void)? = nil,
        onCopyURL: (([FileEntry]) -> Void)? = nil,
        canCopyWebURL: ((FileEntry) -> Bool)? = nil,
        onCopyWebURL: ((FileEntry) -> Void)? = nil,
        onGetInfo: ((FileEntry) -> Void)? = nil,
        onDelete: (([FileEntry]) -> Void)? = nil,
        onRefresh: (() -> Void)? = nil,
        onToggleHiddenFiles: (() -> Void)? = nil,
        onPinFolderToPlaces: ((FileEntry?, String) -> Void)? = nil,
        onRecursiveSearchFolder: ((String) -> Void)? = nil,
        canCompare: (([FileEntry]) -> Bool)? = nil,
        onCompare: (([FileEntry]) -> Void)? = nil,
        applicationsForEntries: (([FileEntry]) -> [URL])? = nil,
        onOpenWithApp: (([FileEntry], URL) -> Void)? = nil,
        onOpenWithOtherApp: (([FileEntry]) -> Void)? = nil,
        finderTagsForEntries: (([FileEntry]) -> Set<FinderTagOption>)? = nil,
        onToggleFinderTag: ((FinderTagOption, [FileEntry]) -> Void)? = nil,
        onClearFinderTags: (([FileEntry]) -> Void)? = nil,
        onShare: (([FileEntry], NSView?, NSRect?) -> Void)? = nil
    ) {
        self.transferOppositeTitle = transferOppositeTitle
        self.canTransferOpposite = canTransferOpposite
        self.canTransferWithoutRules = canTransferWithoutRules
        self.canCopyURL = canCopyURL
        self.canDuplicate = canDuplicate
        self.showHidden = showHidden
        self.onTransferOpposite = onTransferOpposite
        self.onTransferWithoutRules = onTransferWithoutRules
        self.onQuickLook = onQuickLook
        self.onOpenOrEdit = onOpenOrEdit
        self.onEditBuiltIn = onEditBuiltIn
        self.onExternalEdit = onExternalEdit
        self.canPreviewInBrowser = canPreviewInBrowser
        self.onPreviewInBrowser = onPreviewInBrowser
        self.onNewFolder = onNewFolder
        self.onNewFile = onNewFile
        self.onRename = onRename
        self.onMove = onMove
        self.onDuplicate = onDuplicate
        self.onRevealInFinder = onRevealInFinder
        self.onOpenWithDefaultApp = onOpenWithDefaultApp
        self.onCopyPath = onCopyPath
        self.onCopyURL = onCopyURL
        self.canCopyWebURL = canCopyWebURL
        self.onCopyWebURL = onCopyWebURL
        self.onGetInfo = onGetInfo
        self.onDelete = onDelete
        self.onRefresh = onRefresh
        self.onToggleHiddenFiles = onToggleHiddenFiles
        self.onPinFolderToPlaces = onPinFolderToPlaces
        self.onRecursiveSearchFolder = onRecursiveSearchFolder
        self.canCompare = canCompare
        self.onCompare = onCompare
        self.applicationsForEntries = applicationsForEntries
        self.onOpenWithApp = onOpenWithApp
        self.onOpenWithOtherApp = onOpenWithOtherApp
        self.finderTagsForEntries = finderTagsForEntries
        self.onToggleFinderTag = onToggleFinderTag
        self.onClearFinderTags = onClearFinderTags
        self.onShare = onShare
    }
}

// MARK: - OutlineFileTableView

struct OutlineFileTableView: NSViewRepresentable {
    let rootPath: String
    let entries: [FileEntry]
    @Binding var selection: Set<String>
    let isRemote: Bool
    let profileID: UUID?
    let isLoading: Bool
    let showHidden: Bool
    let query: String
    let sortField: FileSortField
    let sortAscending: Bool
    let foldersFirst: Bool
    @Binding var showPermissionsColumn: Bool
    @Binding var showKindColumn: Bool
    let finderTagsRevision: Int
    let callbacks: OutlineFileActionCallbacks
    let onSortChange: (FileSortField) -> Void
    let onFocusPane: () -> Void
    let onActivate: (FileEntry) -> Void
    let onInlineRename: ((FileEntry, String) -> Void)?
    let onGoParent: (() -> Void)?
    let loadChildren: @Sendable (FileEntry) async throws -> [FileEntry]
    let makeDragProvider: (FileEntry) -> NSItemProvider
    let onDropURLs: ([URL], String?) -> Bool
    let onDropDraggedFiles: ([DraggedFile], String?) -> Bool

    init(
        rootPath: String,
        entries: [FileEntry],
        selection: Binding<Set<String>>,
        isRemote: Bool,
        profileID: UUID? = nil,
        isLoading: Bool = false,
        showHidden: Bool = false,
        query: String = "",
        sortField: FileSortField,
        sortAscending: Bool,
        foldersFirst: Bool = true,
        showPermissionsColumn: Binding<Bool>,
        showKindColumn: Binding<Bool>,
        finderTagsRevision: Int = 0,
        callbacks: OutlineFileActionCallbacks = OutlineFileActionCallbacks(),
        onSortChange: @escaping (FileSortField) -> Void,
        onFocusPane: @escaping () -> Void,
        onActivate: @escaping (FileEntry) -> Void,
        onInlineRename: ((FileEntry, String) -> Void)? = nil,
        onGoParent: (() -> Void)? = nil,
        loadChildren: @escaping @Sendable (FileEntry) async throws -> [FileEntry],
        makeDragProvider: @escaping (FileEntry) -> NSItemProvider,
        onDropURLs: @escaping ([URL], String?) -> Bool,
        onDropDraggedFiles: @escaping ([DraggedFile], String?) -> Bool
    ) {
        self.rootPath = rootPath
        self.entries = entries
        self._selection = selection
        self.isRemote = isRemote
        self.profileID = profileID
        self.isLoading = isLoading
        self.showHidden = showHidden
        self.query = query
        self.sortField = sortField
        self.sortAscending = sortAscending
        self.foldersFirst = foldersFirst
        self._showPermissionsColumn = showPermissionsColumn
        self._showKindColumn = showKindColumn
        self.finderTagsRevision = finderTagsRevision
        self.callbacks = callbacks
        self.onSortChange = onSortChange
        self.onFocusPane = onFocusPane
        self.onActivate = onActivate
        self.onInlineRename = onInlineRename
        self.onGoParent = onGoParent
        self.loadChildren = loadChildren
        self.makeDragProvider = makeDragProvider
        self.onDropURLs = onDropURLs
        self.onDropDraggedFiles = onDropDraggedFiles
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let outlineView = AetherOutlineView()
        outlineView.style = .plain
        outlineView.rowHeight = 22
        outlineView.intercellSpacing = NSSize(width: 6, height: 2)
        outlineView.indentationPerLevel = 14
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.allowsMultipleSelection = true
        outlineView.allowsEmptySelection = true
        outlineView.allowsColumnReordering = true
        outlineView.allowsColumnResizing = true
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.floatsGroupRows = false
        outlineView.autoresizesOutlineColumn = true

        let headerView = OutlineHeaderView()
        headerView.onBuildHeaderMenu = { [weak coordinator = context.coordinator] in
            coordinator?.buildHeaderContextMenu()
        }
        outlineView.headerView = headerView

        let coordinator = context.coordinator
        coordinator.configureColumns(on: outlineView)

        outlineView.dataSource = coordinator
        outlineView.delegate = coordinator
        outlineView.target = coordinator
        outlineView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy], forLocal: false)
        outlineView.registerForDraggedTypes([
            .fileURL,
            NSPasteboard.PasteboardType(UTType.aetherTransferItem.identifier)
        ])

        outlineView.onFocusPane = { [weak coordinator] in
            coordinator?.parent.onFocusPane()
        }
        outlineView.onQuickLook = { [weak coordinator] in
            coordinator?.triggerQuickLookOnSelection()
        }
        outlineView.onActivateSelected = { [weak coordinator] in
            coordinator?.activateCurrentSelection()
        }
        outlineView.onBeginInlineRename = { [weak coordinator] in
            coordinator?.beginInlineRename() ?? false
        }
        outlineView.isEditingInlineRename = { [weak coordinator] in
            coordinator?.isEditingInlineRename ?? false
        }
        outlineView.onGoParent = { [weak coordinator] in
            coordinator?.parent.onGoParent?()
        }
        outlineView.onTypeAhead = { [weak coordinator] chars in
            coordinator?.handleTypeAhead(chars)
        }
        outlineView.onResetTypeAhead = { [weak coordinator] in
            coordinator?.resetTypeAhead()
        }
        outlineView.onDeleteSelected = { [weak coordinator] in
            coordinator?.deleteCurrentSelection()
        }
        outlineView.onBuildMenu = { [weak coordinator] row in
            coordinator?.buildContextMenu(forClickedRow: row)
        }

        let focusClick = NSClickGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleFocusClick(_:)))
        focusClick.delaysPrimaryMouseButtonEvents = false
        outlineView.addGestureRecognizer(focusClick)

        scrollView.documentView = outlineView
        coordinator.outlineView = outlineView
        coordinator.applyInitialState(from: self)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(from: self)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelAllInFlightLoads()
    }
}

// MARK: - Column Identifiers

private enum OutlineColumnID {
    static let name = NSUserInterfaceItemIdentifier("name")
    static let size = NSUserInterfaceItemIdentifier("size")
    static let date = NSUserInterfaceItemIdentifier("date")
    static let permissions = NSUserInterfaceItemIdentifier("permissions")
    static let kind = NSUserInterfaceItemIdentifier("kind")
}

// MARK: - Custom Subclasses

@MainActor
fileprivate final class OutlineHeaderView: NSTableHeaderView {
    var onBuildHeaderMenu: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildHeaderMenu?() ?? super.menu(for: event)
    }
}

@MainActor
fileprivate final class AetherOutlineView: NSOutlineView {
    var onFocusPane: (() -> Void)?
    var onQuickLook: (() -> Void)?
    var onActivateSelected: (() -> Void)?
    var onBeginInlineRename: (() -> Bool)?
    var isEditingInlineRename: (() -> Bool)?
    var onGoParent: (() -> Void)?
    var onTypeAhead: ((String) -> Void)?
    var onResetTypeAhead: (() -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onBuildMenu: ((Int) -> NSMenu?)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            DispatchQueue.main.async { [weak self] in
                self?.onFocusPane?()
            }
        }
        return accepted
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onFocusPane?()
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        return onBuildMenu?(clickedRow)
    }

    override func keyDown(with event: NSEvent) {
        if isEditingInlineRename?() == true || currentEditor() != nil {
            super.keyDown(with: event)
            return
        }

        let relevantModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if relevantModifiers == .command && event.keyCode == 125 {
            onResetTypeAhead?()
            onActivateSelected?()
            return
        }
        if relevantModifiers == .command && event.keyCode == 126 {
            onResetTypeAhead?()
            onGoParent?()
            return
        }

        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            if relevantModifiers.isEmpty && (event.keyCode == 49 || chars == " ") {
                onResetTypeAhead?()
                onQuickLook?()
                return
            }
            if relevantModifiers.isEmpty && (event.keyCode == 36 || event.keyCode == 76) {
                onResetTypeAhead?()
                if selectedRowIndexes.count == 1, onBeginInlineRename?() == true {
                    return
                }
                onActivateSelected?()
                return
            }
            if (relevantModifiers.isEmpty || relevantModifiers == .command) &&
                (event.keyCode == 51 || event.keyCode == 117 || chars == "\u{7f}") {
                onResetTypeAhead?()
                onDeleteSelected?()
                return
            }
        }

        if event.keyCode == 123 || event.keyCode == 124 || event.keyCode == 125 || event.keyCode == 126 {
            onResetTypeAhead?()
            super.keyDown(with: event)
            return
        }

        if !relevantModifiers.contains(.command),
           !relevantModifiers.contains(.control),
           !relevantModifiers.contains(.option),
           let chars = event.characters,
           Self.isPrintableTypeAhead(chars) {
            onTypeAhead?(chars)
            return
        }

        super.keyDown(with: event)
    }

    private static func isPrintableTypeAhead(_ chars: String) -> Bool {
        guard !chars.isEmpty else { return false }
        for scalar in chars.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                return false
            }
            if (0xF700...0xF8FF).contains(scalar.value) {
                return false
            }
        }
        return chars != " "
    }
}

// MARK: - Custom Cell Views

@MainActor
private final class FinderTagDotsNSView: NSView {
    private var tags: [FinderTagOption] = []
    private var widthConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let wc = widthAnchor.constraint(equalToConstant: 0)
        wc.isActive = true
        widthConstraint = wc
        heightAnchor.constraint(equalToConstant: 12).isActive = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    func update(tags: [FinderTagOption]) {
        let limited = Array(tags.prefix(3))
        guard limited != self.tags else { return }
        self.tags = limited
        isHidden = limited.isEmpty
        let dotDiameter: CGFloat = 8
        let step: CGFloat = 6
        widthConstraint?.constant = limited.isEmpty ? 0 : dotDiameter + CGFloat(max(0, limited.count - 1)) * step
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !tags.isEmpty else { return }
        let diameter: CGFloat = 8
        let step: CGFloat = 6
        let y = (bounds.height - diameter) * 0.5
        for (index, tag) in tags.enumerated() {
            let rect = NSRect(x: CGFloat(index) * step, y: y, width: diameter, height: diameter)
            let path = NSBezierPath(ovalIn: rect)
            Self.nsColor(for: tag).setFill()
            path.fill()
            NSColor.windowBackgroundColor.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 0.8
            path.stroke()
        }
    }

    static func nsColor(for tag: FinderTagOption) -> NSColor {
        switch tag {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .gray: return .systemGray
        }
    }
}

@MainActor
private final class OutlineNameCellView: NSTableCellView {
    let iconView = NSImageView()
    let symlinkBadgeView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")
    let tagDotsView = FinderTagDotsNSView()
    let spinner = NSProgressIndicator()
    var representedPath: String?
    private var editingTrailingConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        setInlineEditing(false)
        nameLabel.delegate = nil
    }

    private func setupViews() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown

        symlinkBadgeView.translatesAutoresizingMaskIntoConstraints = false
        symlinkBadgeView.image = NSImage(systemSymbolName: "arrowshape.turn.up.right.fill", accessibilityDescription: nil)
        symlinkBadgeView.contentTintColor = .secondaryLabelColor
        symlinkBadgeView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 7, weight: .bold)
        symlinkBadgeView.isHidden = true

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = NSFont.systemFont(ofSize: 12.5)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.usesSingleLineMode = true
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false

        addSubview(iconView)
        addSubview(symlinkBadgeView)
        addSubview(nameLabel)
        addSubview(tagDotsView)
        addSubview(spinner)

        self.imageView = iconView
        self.textField = nameLabel

        let editTrailing = nameLabel.trailingAnchor.constraint(equalTo: tagDotsView.leadingAnchor, constant: -4)
        editTrailing.isActive = false
        self.editingTrailingConstraint = editTrailing

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            symlinkBadgeView.leadingAnchor.constraint(equalTo: iconView.leadingAnchor, constant: -1),
            symlinkBadgeView.bottomAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 1),
            symlinkBadgeView.widthAnchor.constraint(equalToConstant: 8),
            symlinkBadgeView.heightAnchor.constraint(equalToConstant: 8),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: tagDotsView.leadingAnchor, constant: -4),

            tagDotsView.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -4),
            tagDotsView.centerYAnchor.constraint(equalTo: centerYAnchor),

            spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 12),
            spinner.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    func setInlineEditing(_ editing: Bool) {
        editingTrailingConstraint?.isActive = editing
        nameLabel.isEditable = editing
        nameLabel.isSelectable = editing
        nameLabel.isBezeled = editing
        nameLabel.drawsBackground = editing
        if editing {
            nameLabel.bezelStyle = .roundedBezel
            nameLabel.lineBreakMode = .byClipping
        } else {
            nameLabel.lineBreakMode = .byTruncatingMiddle
        }
    }

    func configure(with node: OutlineFileNode, icon: NSImage, finderTags: [FinderTagOption]) {
        setInlineEditing(false)
        nameLabel.delegate = nil
        representedPath = node.entry.path
        iconView.image = icon
        symlinkBadgeView.isHidden = !node.entry.isSymbolicLink
        nameLabel.stringValue = node.entry.name
        nameLabel.toolTip = node.entry.path
        tagDotsView.update(tags: finderTags)
        if node.isLoading {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }

    func updateFinderTags(_ finderTags: [FinderTagOption]) {
        tagDotsView.update(tags: finderTags)
    }
}

@MainActor
private final class OutlineTextCellView: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    var representedPath: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.textColor = .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        self.textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}

// MARK: - Closure NSMenuItem

@MainActor
private final class OutlineClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: keyEquivalent)
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke() {
        handler()
    }
}

// MARK: - Remote File Promise Provider

private final class OutlineRemotePromiseProvider: NSFilePromiseProvider, @unchecked Sendable {
    let entry: FileEntry
    let draggedFileData: Data?
    let dragProvider: NSItemProvider

    init(
        fileType: String,
        delegate: NSFilePromiseProviderDelegate,
        entry: FileEntry,
        draggedFileData: Data?,
        dragProvider: NSItemProvider
    ) {
        self.entry = entry
        self.draggedFileData = draggedFileData
        self.dragProvider = dragProvider
        super.init()
        self.fileType = fileType
        self.delegate = delegate
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        if draggedFileData != nil {
            types.insert(NSPasteboard.PasteboardType(UTType.aetherTransferItem.identifier), at: 0)
        }
        return types
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        if type.rawValue == UTType.aetherTransferItem.identifier {
            return []
        }
        return super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type.rawValue == UTType.aetherTransferItem.identifier {
            return draggedFileData
        }
        return super.pasteboardPropertyList(forType: type)
    }
}

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

// MARK: - Coordinator

extension OutlineFileTableView {
    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSFilePromiseProviderDelegate, NSTextFieldDelegate {
        var parent: OutlineFileTableView
        fileprivate weak var outlineView: AetherOutlineView?

        private var rootNodes: [OutlineFileNode] = []
        private var nodesByPath: [String: OutlineFileNode] = [:]
        private var expandedPaths: Set<String> = []
        private var inFlightLoads: [String: Task<Void, Never>] = [:]

        private var inlineRenamingEntry: FileEntry?
        private weak var inlineRenamingTextField: NSTextField?
        private let typeAheadMatcher = TypeAheadMatcher(timeout: 1.0)
        private var typeAheadAnchorIndex: Int?
        private var lastTypeAheadTime: Date?
        private var isApplyingTypeAheadSelection = false

        var isEditingInlineRename: Bool {
            inlineRenamingEntry != nil
        }

        private var lastRootPath: String = ""
        private var lastIsRemote: Bool = false
        private var lastProfileID: UUID?
        private var lastEntriesSignature: [EntrySnapshot] = []
        private var lastShowHidden: Bool = false
        private var lastQuery: String = ""
        private var lastSortField: FileSortField = .name
        private var lastSortAscending: Bool = true
        private var lastFoldersFirst: Bool = true
        private var lastFinderTagsRevision: Int = 0

        private var isProgrammaticUpdate = false
        private let iconCache = NSCache<NSString, NSImage>()
        private let promiseQueue: OperationQueue = {
            let q = OperationQueue()
            q.name = "com.aethernative.AetherTransfer.outlineDragPromise"
            q.maxConcurrentOperationCount = 4
            return q
        }()

        private static let compactDateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale.current
            f.dateFormat = DateFormatter.dateFormat(fromTemplate: "yyyyMMdd", options: 0, locale: Locale.current) ?? "yyyy/MM/dd"
            return f
        }()

        private struct EntrySnapshot: Equatable {
            let path: String
            let size: Int64
            let modifiedStamp: TimeInterval
            let permissions: String
            let isDirectory: Bool
            let isSymbolicLink: Bool

            init(_ entry: FileEntry) {
                self.path = entry.path
                self.size = entry.size
                self.modifiedStamp = entry.modified?.timeIntervalSince1970 ?? -1
                self.permissions = entry.permissions
                self.isDirectory = entry.isDirectory
                self.isSymbolicLink = entry.isSymbolicLink
            }
        }

        init(parent: OutlineFileTableView) {
            self.parent = parent
            self.iconCache.countLimit = 800
            super.init()
        }

        // MARK: - Column Configuration

        func configureColumns(on outlineView: NSOutlineView) {
            let nameCol = NSTableColumn(identifier: OutlineColumnID.name)
            nameCol.title = L10n.tr("名称", "Name")
            nameCol.minWidth = 160
            nameCol.width = 240
            nameCol.resizingMask = .autoresizingMask
            nameCol.sortDescriptorPrototype = NSSortDescriptor(key: "name", ascending: true)

            let sizeCol = NSTableColumn(identifier: OutlineColumnID.size)
            sizeCol.title = L10n.tr("大小", "Size")
            sizeCol.width = 78
            sizeCol.minWidth = 60
            sizeCol.maxWidth = 110
            sizeCol.resizingMask = .userResizingMask
            sizeCol.headerCell.alignment = .right
            sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: "size", ascending: true)

            let dateCol = NSTableColumn(identifier: OutlineColumnID.date)
            dateCol.title = L10n.tr("日期", "Date")
            dateCol.width = 116
            dateCol.minWidth = 90
            dateCol.maxWidth = 150
            dateCol.resizingMask = .userResizingMask
            dateCol.sortDescriptorPrototype = NSSortDescriptor(key: "date", ascending: true)

            let permissionsCol = NSTableColumn(identifier: OutlineColumnID.permissions)
            permissionsCol.title = L10n.tr("权限", "Permissions")
            permissionsCol.width = 86
            permissionsCol.minWidth = 68
            permissionsCol.maxWidth = 120
            permissionsCol.resizingMask = .userResizingMask
            permissionsCol.isHidden = !parent.showPermissionsColumn

            let kindCol = NSTableColumn(identifier: OutlineColumnID.kind)
            kindCol.title = L10n.tr("种类", "Kind")
            kindCol.width = 92
            kindCol.minWidth = 70
            kindCol.maxWidth = 150
            kindCol.resizingMask = .userResizingMask
            kindCol.isHidden = !parent.showKindColumn
            kindCol.sortDescriptorPrototype = NSSortDescriptor(key: "kind", ascending: true)

            outlineView.addTableColumn(nameCol)
            outlineView.addTableColumn(sizeCol)
            outlineView.addTableColumn(dateCol)
            outlineView.addTableColumn(permissionsCol)
            outlineView.addTableColumn(kindCol)
            outlineView.outlineTableColumn = nameCol
        }

        // MARK: - SwiftUI State Sync

        func applyInitialState(from view: OutlineFileTableView) {
            isProgrammaticUpdate = true
            defer { isProgrammaticUpdate = false }

            parent = view
            lastRootPath = view.rootPath
            lastIsRemote = view.isRemote
            lastProfileID = view.profileID
            lastShowHidden = view.showHidden
            lastQuery = view.query
            lastSortField = view.sortField
            lastSortAscending = view.sortAscending
            lastFoldersFirst = view.foldersFirst
            lastFinderTagsRevision = view.finderTagsRevision
            lastEntriesSignature = view.entries.map(EntrySnapshot.init)

            rebuildTreePreservingNodes(entries: view.entries)
            syncColumnVisibility()
            syncSortDescriptors()
            outlineView?.reloadData()
            applySelectionFromSwiftUI()
            if let ov = outlineView, ov.bounds.width > 0 {
                ov.sizeToFit()
            }
        }

        func update(from view: OutlineFileTableView) {
            let previousRoot = lastRootPath
            let previousIsRemote = lastIsRemote
            let previousProfileID = lastProfileID
            let previousShowHidden = lastShowHidden
            let previousQuery = lastQuery
            let previousSortField = lastSortField
            let previousSortAscending = lastSortAscending
            let previousFoldersFirst = lastFoldersFirst
            let previousTagsRevision = lastFinderTagsRevision
            let newSnapshots = view.entries.map(EntrySnapshot.init)

            parent = view

            let rootChanged = previousRoot != view.rootPath
                || previousIsRemote != view.isRemote
                || previousProfileID != view.profileID
            let entriesChanged = newSnapshots != lastEntriesSignature
            let filterChanged = previousShowHidden != view.showHidden || previousQuery != view.query
            let sortChanged = previousSortField != view.sortField
                || previousSortAscending != view.sortAscending
                || previousFoldersFirst != view.foldersFirst
            let tagsChanged = previousTagsRevision != view.finderTagsRevision

            let columnsChanged = syncColumnVisibility()
            syncSortDescriptors()

            if rootChanged {
                cancelInlineRename()
                resetTypeAhead()
                resetAllStateForNewRoot()
                lastRootPath = view.rootPath
                lastIsRemote = view.isRemote
                lastProfileID = view.profileID
                lastEntriesSignature = newSnapshots
                lastShowHidden = view.showHidden
                lastQuery = view.query
                lastSortField = view.sortField
                lastSortAscending = view.sortAscending
                lastFoldersFirst = view.foldersFirst
                lastFinderTagsRevision = view.finderTagsRevision
                rebuildTreePreservingNodes(entries: view.entries)
                isProgrammaticUpdate = true
                outlineView?.reloadData()
                isProgrammaticUpdate = false
                applySelectionFromSwiftUI()
                if columnsChanged, let ov = outlineView, ov.bounds.width > 0 {
                    ov.sizeToFit()
                }
                return
            }

            if inlineRenamingEntry != nil {
                return
            }

            if entriesChanged || filterChanged || sortChanged {
                lastEntriesSignature = newSnapshots
                lastShowHidden = view.showHidden
                lastQuery = view.query
                lastSortField = view.sortField
                lastSortAscending = view.sortAscending
                lastFoldersFirst = view.foldersFirst
                lastFinderTagsRevision = view.finderTagsRevision

                if previousShowHidden != view.showHidden {
                    handleShowHiddenChanged()
                }

                rebuildTreePreservingNodes(entries: view.entries)
                reloadPreservingExpansionAndSelection()
            } else {
                if tagsChanged {
                    lastFinderTagsRevision = view.finderTagsRevision
                    if let ov = outlineView, ov.numberOfRows > 0 {
                        ov.reloadData(forRowIndexes: IndexSet(integersIn: 0..<ov.numberOfRows), columnIndexes: IndexSet(integer: 0))
                    }
                }
                applySelectionFromSwiftUI()
            }

            if columnsChanged, let ov = outlineView, ov.bounds.width > 0 {
                ov.sizeToFit()
            }
        }

        func cancelAllInFlightLoads() {
            for task in inFlightLoads.values {
                task.cancel()
            }
            inFlightLoads.removeAll()
        }

        private func resetAllStateForNewRoot() {
            for task in inFlightLoads.values {
                task.cancel()
            }
            inFlightLoads.removeAll()
            nodesByPath.removeAll()
            expandedPaths.removeAll()
            rootNodes.removeAll()
        }

        private func handleShowHiddenChanged() {
            for node in nodesByPath.values where node.entry.isDirectory {
                if expandedPaths.contains(node.entry.path) {
                    node.didLoadChildren = false
                    loadChildrenAsync(for: node)
                } else {
                    node.children = nil
                    node.didLoadChildren = false
                }
            }
        }

        private func rebuildTreePreservingNodes(entries: [FileEntry]) {
            let filtered = filterAndSort(entries)
            var nextRootNodes: [OutlineFileNode] = []
            nextRootNodes.reserveCapacity(filtered.count)

            for entry in filtered {
                let node = reuseOrCreateNode(for: entry)
                recursivelySortLoadedChildren(of: node)
                nextRootNodes.append(node)
            }
            rootNodes = nextRootNodes
        }

        private func reuseOrCreateNode(for entry: FileEntry) -> OutlineFileNode {
            if let existing = nodesByPath[entry.path] {
                existing.entry = entry
                if !entry.isDirectory {
                    existing.children = nil
                    existing.didLoadChildren = false
                }
                return existing
            }
            let created = OutlineFileNode(entry: entry)
            nodesByPath[entry.path] = created
            return created
        }

        private func recursivelySortLoadedChildren(of node: OutlineFileNode) {
            guard node.didLoadChildren, let rawChildren = node.children else { return }
            let rawEntries = rawChildren.map(\.entry)
            let sorted = filterAndSort(rawEntries)
            var updatedChildren: [OutlineFileNode] = []
            updatedChildren.reserveCapacity(sorted.count)
            for childEntry in sorted {
                let childNode = reuseOrCreateNode(for: childEntry)
                recursivelySortLoadedChildren(of: childNode)
                updatedChildren.append(childNode)
            }
            node.children = updatedChildren
        }

        private func filterAndSort(_ entries: [FileEntry]) -> [FileEntry] {
            let filtered = entries.filter { entry in
                (parent.showHidden || !entry.name.hasPrefix(".")) &&
                (parent.query.isEmpty || entry.name.localizedCaseInsensitiveContains(parent.query))
            }
            return FileEntry.sorted(
                filtered,
                by: parent.sortField,
                ascending: parent.sortAscending,
                foldersFirst: parent.foldersFirst
            )
        }

        private func reloadPreservingExpansionAndSelection() {
            guard let outlineView else { return }
            isProgrammaticUpdate = true
            outlineView.reloadData()
            restoreExpandedItems(in: rootNodes, outlineView: outlineView)
            isProgrammaticUpdate = false
            applySelectionFromSwiftUI()
        }

        private func restoreExpandedItems(in nodes: [OutlineFileNode], outlineView: NSOutlineView) {
            for node in nodes where node.entry.isDirectory {
                if expandedPaths.contains(node.entry.path) {
                    if !outlineView.isItemExpanded(node) {
                        outlineView.expandItem(node)
                    }
                    if !node.didLoadChildren && !node.isLoading {
                        loadChildrenAsync(for: node)
                    }
                    if let children = node.children {
                        restoreExpandedItems(in: children, outlineView: outlineView)
                    }
                }
            }
        }

        private func applySelectionFromSwiftUI() {
            guard let outlineView else { return }
            let currentIDs = currentSelectedIDs(in: outlineView)
            if currentIDs == parent.selection {
                return
            }

            isProgrammaticUpdate = true
            defer { isProgrammaticUpdate = false }

            if parent.selection.isEmpty {
                outlineView.deselectAll(nil)
                return
            }

            var indexSet = IndexSet()
            for row in 0..<outlineView.numberOfRows {
                if let node = outlineView.item(atRow: row) as? OutlineFileNode,
                   parent.selection.contains(node.entry.id) {
                    indexSet.insert(row)
                }
            }
            outlineView.selectRowIndexes(indexSet, byExtendingSelection: false)
        }

        private func currentSelectedIDs(in outlineView: NSOutlineView) -> Set<String> {
            var ids = Set<String>()
            for row in outlineView.selectedRowIndexes {
                if let node = outlineView.item(atRow: row) as? OutlineFileNode {
                    ids.insert(node.entry.id)
                }
            }
            return ids
        }

        @discardableResult
        private func syncColumnVisibility() -> Bool {
            guard let outlineView else { return false }
            var changed = false
            if let permCol = outlineView.tableColumn(withIdentifier: OutlineColumnID.permissions) {
                let shouldHide = !parent.showPermissionsColumn
                if permCol.isHidden != shouldHide {
                    permCol.isHidden = shouldHide
                    changed = true
                }
            }
            if let kindCol = outlineView.tableColumn(withIdentifier: OutlineColumnID.kind) {
                let shouldHide = !parent.showKindColumn
                if kindCol.isHidden != shouldHide {
                    kindCol.isHidden = shouldHide
                    changed = true
                }
            }
            return changed
        }

        private func syncSortDescriptors() {
            guard let outlineView else { return }
            let key: String
            switch parent.sortField {
            case .name: key = "name"
            case .size: key = "size"
            case .date: key = "date"
            case .kind: key = "kind"
            }
            let target = NSSortDescriptor(key: key, ascending: parent.sortAscending)
            if outlineView.sortDescriptors.first != target {
                isProgrammaticUpdate = true
                outlineView.sortDescriptors = [target]
                isProgrammaticUpdate = false
            }
        }

        // MARK: - Async Folder Expansion

        private func loadChildrenAsync(for node: OutlineFileNode) {
            guard node.entry.isDirectory, !node.isLoading else { return }
            let targetEntry = node.entry
            let path = targetEntry.path
            inFlightLoads[path]?.cancel()
            node.isLoading = true
            refreshRowDisplay(for: node)

            let loader = parent.loadChildren
            inFlightLoads[path] = Task { [weak self, weak node] in
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) {
                        try await loader(targetEntry)
                    }.value
                    guard !Task.isCancelled else { return }
                    guard let self, let node,
                          self.lastRootPath == self.parent.rootPath,
                          self.nodesByPath[path] === node else { return }
                    self.inFlightLoads.removeValue(forKey: path)
                    let sorted = self.filterAndSort(loaded)
                    node.children = sorted.map { self.reuseOrCreateNode(for: $0) }
                    node.isLoading = false
                    node.didLoadChildren = true

                    if let outlineView = self.outlineView {
                        self.isProgrammaticUpdate = true
                        outlineView.reloadItem(node, reloadChildren: true)
                        if self.expandedPaths.contains(path), !outlineView.isItemExpanded(node) {
                            outlineView.expandItem(node)
                        }
                        if let children = node.children {
                            self.restoreExpandedItems(in: children, outlineView: outlineView)
                        }
                        self.isProgrammaticUpdate = false
                        self.applySelectionFromSwiftUI()
                    }
                } catch {
                    guard let self, let node, self.nodesByPath[path] === node else { return }
                    self.inFlightLoads.removeValue(forKey: path)
                    node.isLoading = false
                    self.refreshRowDisplay(for: node)
                }
            }
        }

        private func refreshRowDisplay(for node: OutlineFileNode) {
            guard let outlineView else { return }
            let row = outlineView.row(forItem: node)
            guard row >= 0 else { return }
            outlineView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }

        // MARK: - Icons & Formatting

        private func icon(for entry: FileEntry) -> NSImage {
            let key: String
            if !parent.isRemote {
                key = "local:\(entry.path)"
            } else if entry.isDirectory {
                key = "remote:dir"
            } else {
                key = "remote:ext:\(entry.fileExtension)"
            }
            if let cached = iconCache.object(forKey: key as NSString) {
                return cached
            }
            let image: NSImage
            if !parent.isRemote {
                image = NSWorkspace.shared.icon(forFile: entry.path)
            } else {
                let utType: UTType = entry.isDirectory
                    ? .folder
                    : (UTType(filenameExtension: entry.fileExtension) ?? .data)
                image = NSWorkspace.shared.icon(for: utType)
            }
            image.size = NSSize(width: 16, height: 16)
            iconCache.setObject(image, forKey: key as NSString)
            return image
        }

        // MARK: - Actions & Keyboard Shortcuts

        @objc func handleFocusClick(_ sender: Any?) {
            parent.onFocusPane()
        }

        @objc func handleDoubleClick(_ sender: Any?) {
            guard let outlineView else { return }
            let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
            guard row >= 0, let node = outlineView.item(atRow: row) as? OutlineFileNode else { return }
            parent.onFocusPane()
            parent.onActivate(node.entry)
        }

        func triggerQuickLookOnSelection() {
            guard let entry = selectedEntries().first else { return }
            if let callback = parent.callbacks.onQuickLook {
                callback(entry)
            }
        }

        func activateCurrentSelection() {
            guard let entry = selectedEntries().first else { return }
            parent.onActivate(entry)
        }

        func deleteCurrentSelection() {
            let entries = selectedEntries()
            guard !entries.isEmpty else { return }
            parent.callbacks.onDelete?(entries)
        }

        // MARK: - Inline Rename & Type-Ahead Quick Jump

        @discardableResult
        func beginInlineRename() -> Bool {
            guard parent.onInlineRename != nil,
                  inlineRenamingEntry == nil,
                  let outlineView,
                  outlineView.selectedRowIndexes.count == 1,
                  let row = outlineView.selectedRowIndexes.first,
                  row >= 0,
                  let node = outlineView.item(atRow: row) as? OutlineFileNode else {
                return false
            }

            outlineView.scrollRowToVisible(row)
            let nameColumnIndex = outlineView.column(withIdentifier: OutlineColumnID.name)
            guard nameColumnIndex >= 0,
                  let cell = outlineView.view(atColumn: nameColumnIndex, row: row, makeIfNecessary: false) as? OutlineNameCellView else {
                return false
            }

            inlineRenamingEntry = node.entry
            inlineRenamingTextField = cell.nameLabel
            cell.setInlineEditing(true)
            cell.nameLabel.stringValue = node.entry.name
            cell.nameLabel.delegate = self

            outlineView.window?.makeFirstResponder(cell.nameLabel)
            let stemRange = InlineRenameHelper.editableStemRange(for: node.entry.name, isDirectory: node.entry.isDirectory)
            if let editor = cell.nameLabel.currentEditor() {
                editor.selectedRange = stemRange
            } else {
                DispatchQueue.main.async { [weak field = cell.nameLabel] in
                    field?.currentEditor()?.selectedRange = stemRange
                }
            }
            return true
        }

        func cancelInlineRename() {
            guard let entry = inlineRenamingEntry else { return }
            inlineRenamingEntry = nil
            let field = inlineRenamingTextField
            inlineRenamingTextField = nil
            if let field {
                if let cell = field.superview as? OutlineNameCellView {
                    cell.setInlineEditing(false)
                } else {
                    field.isEditable = false
                    field.isSelectable = false
                    field.isBezeled = false
                    field.drawsBackground = false
                }
                field.delegate = nil
                field.stringValue = entry.name
            }
            if let outlineView {
                outlineView.window?.makeFirstResponder(outlineView)
            }
        }

        private func commitInlineRename(proposedName: String) {
            guard let entry = inlineRenamingEntry else { return }
            inlineRenamingEntry = nil
            let field = inlineRenamingTextField
            inlineRenamingTextField = nil

            let validated = InlineRenameHelper.validateRenamedName(proposedName, original: entry.name)
            if let field {
                if let cell = field.superview as? OutlineNameCellView {
                    cell.setInlineEditing(false)
                } else {
                    field.isEditable = false
                    field.isSelectable = false
                    field.isBezeled = false
                    field.drawsBackground = false
                }
                field.delegate = nil
                field.stringValue = validated ?? entry.name
            }
            if let outlineView {
                outlineView.window?.makeFirstResponder(outlineView)
            }
            if let validated {
                parent.onInlineRename?(entry, validated)
            }
        }

        nonisolated func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let textViewBox = UncheckedSendableBox(value: textView)
            return MainActor.assumeIsolated {
                guard inlineRenamingEntry != nil else { return false }
                if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                    cancelInlineRename()
                    return true
                }
                if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                    commitInlineRename(proposedName: textViewBox.value.string)
                    return true
                }
                return false
            }
        }

        nonisolated func controlTextDidEndEditing(_ obj: Notification) {
            let noteBox = UncheckedSendableBox(value: obj)
            MainActor.assumeIsolated {
                guard inlineRenamingEntry != nil else { return }
                let movement = (noteBox.value.userInfo?["NSTextMovement"] as? Int)
                    .flatMap(NSTextMovement.init(rawValue:))
                if movement == .cancel {
                    cancelInlineRename()
                } else {
                    let proposed = inlineRenamingTextField?.stringValue ?? ""
                    commitInlineRename(proposedName: proposed)
                }
            }
        }

        func resetTypeAhead() {
            typeAheadMatcher.reset()
            typeAheadAnchorIndex = nil
            lastTypeAheadTime = nil
        }

        func handleTypeAhead(_ input: String) {
            guard let outlineView, inlineRenamingEntry == nil else { return }
            let now = Date()
            if typeAheadMatcher.currentBuffer.isEmpty ||
                lastTypeAheadTime.map({ now.timeIntervalSince($0) >= typeAheadMatcher.timeout }) ?? true {
                typeAheadAnchorIndex = outlineView.selectedRow >= 0 ? outlineView.selectedRow : nil
            }
            lastTypeAheadTime = now

            let visibleEntries: [FileEntry] = (0..<outlineView.numberOfRows).compactMap { row in
                (outlineView.item(atRow: row) as? OutlineFileNode)?.entry
            }
            guard let matchedRow = typeAheadMatcher.matchIndex(
                forInput: input,
                in: visibleEntries,
                currentSelectionIndex: typeAheadAnchorIndex
            ) else {
                return
            }

            isApplyingTypeAheadSelection = true
            outlineView.selectRowIndexes(IndexSet(integer: matchedRow), byExtendingSelection: false)
            isApplyingTypeAheadSelection = false
            outlineView.scrollRowToVisible(matchedRow)
        }

        private func selectedEntries() -> [FileEntry] {
            guard let outlineView else { return [] }
            return outlineView.selectedRowIndexes.compactMap { row in
                (outlineView.item(atRow: row) as? OutlineFileNode)?.entry
            }
        }

        // MARK: - Header & Row Context Menus

        func buildHeaderContextMenu() -> NSMenu {
            let menu = NSMenu()
            let permItem = OutlineClosureMenuItem(title: L10n.tr("显示「权限」列", "Show Permissions Column")) { [weak self] in
                self?.parent.showPermissionsColumn.toggle()
            }
            permItem.state = parent.showPermissionsColumn ? .on : .off
            menu.addItem(permItem)

            let kindItem = OutlineClosureMenuItem(title: L10n.tr("显示「种类」列", "Show Kind Column")) { [weak self] in
                self?.parent.showKindColumn.toggle()
            }
            kindItem.state = parent.showKindColumn ? .on : .off
            menu.addItem(kindItem)
            return menu
        }

        func buildContextMenu(forClickedRow clickedRow: Int) -> NSMenu? {
            guard let outlineView else { return nil }
            let callbacks = parent.callbacks

            let targets: [FileEntry]
            if clickedRow >= 0 {
                if !outlineView.isRowSelected(clickedRow) {
                    isProgrammaticUpdate = true
                    outlineView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
                    isProgrammaticUpdate = false
                    parent.selection = currentSelectedIDs(in: outlineView)
                }
                targets = selectedEntries()
            } else {
                targets = []
            }

            let menu = NSMenu()
            menu.autoenablesItems = false

            if targets.count == 1, let entry = targets.first {
                let oppositeTitle = callbacks.transferOppositeTitle
                    ?? (parent.isRemote ? L10n.tr("下载", "Download") : L10n.tr("上传", "Upload"))
                if let onTransfer = callbacks.onTransferOpposite {
                    let item = OutlineClosureMenuItem(title: oppositeTitle) {
                        onTransfer([entry])
                    }
                    item.isEnabled = callbacks.canTransferOpposite
                    menu.addItem(item)
                }

                if callbacks.canTransferWithoutRules, let onTransferNoRules = callbacks.onTransferWithoutRules {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("忽略规则直接传输", "Transfer Without Rules")) {
                        onTransferNoRules([entry])
                    })
                }

                if callbacks.canPreviewInBrowser?(entry) == true, let onPreviewBrowser = callbacks.onPreviewInBrowser {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在浏览器中预览", "Preview in Browser")) {
                        onPreviewBrowser(entry)
                    })
                }

                if let onQuickLook = callbacks.onQuickLook {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("快速查看 (Quick Look)", "Quick Look")) {
                        onQuickLook(entry)
                    })
                }

                if let onOpen = callbacks.onOpenOrEdit {
                    let openTitle = entry.isDirectory
                        ? L10n.tr("打开文件夹", "Open Folder")
                        : (parent.isRemote ? L10n.tr("下载并打开", "Download & Open") : L10n.tr("打开", "Open"))
                    menu.addItem(OutlineClosureMenuItem(title: openTitle) {
                        onOpen(entry)
                    })
                }

                if !entry.isDirectory, TextFileHelper.isTextFileName(entry.name), let onEditBuiltIn = callbacks.onEditBuiltIn {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在内置编辑器中打开…", "Edit in Built-in Editor…")) {
                        onEditBuiltIn(entry)
                    })
                }

                if !entry.isDirectory, let onExternalEdit = callbacks.onExternalEdit {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在外部编辑器中打开", "Open in External Editor")) {
                        onExternalEdit(entry)
                    })
                }
                if !parent.isRemote {
                    if let onOpenDefault = callbacks.onOpenWithDefaultApp {
                        menu.addItem(OutlineClosureMenuItem(title: L10n.tr("使用默认应用打开", "Open with Default App")) {
                            onOpenDefault([entry])
                        })
                    }
                    if let openWithItem = buildOpenWithMenuItem(for: [entry], callbacks: callbacks) {
                        menu.addItem(openWithItem)
                    }
                    if let onReveal = callbacks.onRevealInFinder {
                        menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在访达中显示", "Reveal in Finder")) {
                            onReveal([entry])
                        })
                    }
                }

                if !entry.isDirectory, let onCompare = callbacks.onCompare {
                    let compareItem = OutlineClosureMenuItem(title: L10n.tr("对比文件…", "Compare…")) {
                        onCompare([entry])
                    }
                    compareItem.isEnabled = callbacks.canCompare?([entry]) ?? true
                    menu.addItem(compareItem)
                }

                if !parent.isRemote, let tagsItem = buildTagsMenuItem(for: [entry], callbacks: callbacks) {
                    menu.addItem(tagsItem)
                }

                if let onShare = callbacks.onShare {
                    let anchorRect = clickedRow >= 0 ? outlineView.rect(ofRow: clickedRow) : nil
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("共享…", "Share…")) { [weak outlineView] in
                        onShare([entry], outlineView, anchorRect)
                    })
                }

                menu.addItem(.separator())

                let targetDir = entry.isDirectory ? entry.path : RemotePath.parent(entry.path)
                if let onNewFolder = callbacks.onNewFolder {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("新建文件夹…", "New Folder…")) {
                        onNewFolder(targetDir)
                    })
                }
                if let onNewFile = callbacks.onNewFile {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("新建空文件…", "New Empty File…")) {
                        onNewFile(targetDir)
                    })
                }

                if entry.isDirectory, let onPin = callbacks.onPinFolderToPlaces {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("添加到常用位置", "Add to Places")) {
                        onPin(entry, entry.path)
                    })
                }

                if entry.isDirectory, let onRecursiveSearch = callbacks.onRecursiveSearchFolder {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在文件夹中递归查找…", "Recursive Search in Folder…")) {
                        onRecursiveSearch(entry.path)
                    })
                }

                menu.addItem(.separator())

                if let onRename = callbacks.onRename {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("重命名…", "Rename…")) {
                        onRename(entry)
                    })
                }
                if let onMove = callbacks.onMove {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("移动至…", "Move To…")) {
                        onMove([entry])
                    })
                }
                if callbacks.canDuplicate, let onDuplicate = callbacks.onDuplicate {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("创建副本", "Duplicate")) {
                        onDuplicate(entry)
                    })
                }
                if let onCopyPath = callbacks.onCopyPath {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("复制路径", "Copy Path")) {
                        onCopyPath([entry])
                    })
                }
                if callbacks.canCopyURL, let onCopyURL = callbacks.onCopyURL {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("复制 URL", "Copy URL")) {
                        onCopyURL([entry])
                    })
                }
                if callbacks.canCopyWebURL?(entry) == true, let onCopyWebURL = callbacks.onCopyWebURL {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("复制 Web URL", "Copy Web URL")) {
                        onCopyWebURL(entry)
                    })
                }
                if let onGetInfo = callbacks.onGetInfo {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("显示简介", "Get Info")) {
                        onGetInfo(entry)
                    })
                }

                if let onDelete = callbacks.onDelete {
                    menu.addItem(.separator())
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("删除…", "Delete…")) {
                        onDelete([entry])
                    })
                }
            } else if targets.count > 1 {
                let oppositeTitle = callbacks.transferOppositeTitle
                    ?? (parent.isRemote ? L10n.tr("下载", "Download") : L10n.tr("上传", "Upload"))
                if let onTransfer = callbacks.onTransferOpposite {
                    let item = OutlineClosureMenuItem(title: "\(oppositeTitle) (\(targets.count))") {
                        onTransfer(targets)
                    }
                    item.isEnabled = callbacks.canTransferOpposite
                    menu.addItem(item)
                }
                if callbacks.canTransferWithoutRules, let onTransferNoRules = callbacks.onTransferWithoutRules {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("忽略规则直接传输 (\(targets.count))", "Transfer Without Rules (\(targets.count))")) {
                        onTransferNoRules(targets)
                    })
                }
                if let onMove = callbacks.onMove {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("移动所选 \(targets.count) 项…", "Move \(targets.count) Items…")) {
                        onMove(targets)
                    })
                }
                if targets.filter({ !$0.isDirectory }).count == 2, let onCompare = callbacks.onCompare {
                    let compareItem = OutlineClosureMenuItem(title: L10n.tr("对比所选 2 个文件…", "Compare Selected Files…")) {
                        onCompare(targets)
                    }
                    compareItem.isEnabled = callbacks.canCompare?(targets) ?? true
                    menu.addItem(compareItem)
                }
                if !parent.isRemote {
                    if let openWithItem = buildOpenWithMenuItem(for: targets, callbacks: callbacks) {
                        menu.addItem(openWithItem)
                    }
                    if let tagsItem = buildTagsMenuItem(for: targets, callbacks: callbacks) {
                        menu.addItem(tagsItem)
                    }
                    if let onReveal = callbacks.onRevealInFinder {
                        menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在访达中显示", "Reveal in Finder")) {
                            onReveal(targets)
                        })
                    }
                }
                if let onShare = callbacks.onShare {
                    let anchorRect = clickedRow >= 0 ? outlineView.rect(ofRow: clickedRow) : nil
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("共享…", "Share…")) { [weak outlineView] in
                        onShare(targets, outlineView, anchorRect)
                    })
                }

                if callbacks.onCopyPath != nil || (callbacks.canCopyURL && callbacks.onCopyURL != nil) {
                    menu.addItem(.separator())
                    if let onCopyPath = callbacks.onCopyPath {
                        menu.addItem(OutlineClosureMenuItem(title: L10n.tr("复制路径 (\(targets.count) 项)", "Copy Paths (\(targets.count))")) {
                            onCopyPath(targets)
                        })
                    }
                    if callbacks.canCopyURL, let onCopyURL = callbacks.onCopyURL {
                        menu.addItem(OutlineClosureMenuItem(title: L10n.tr("复制 URL (\(targets.count) 项)", "Copy URLs (\(targets.count))")) {
                            onCopyURL(targets)
                        })
                    }
                }

                if let onDelete = callbacks.onDelete {
                    menu.addItem(.separator())
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("删除所选 \(targets.count) 项…", "Delete \(targets.count) Items…")) {
                        onDelete(targets)
                    })
                }
            } else {
                let rootPath = parent.rootPath
                if let onNewFolder = callbacks.onNewFolder {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("新建文件夹…", "New Folder…")) {
                        onNewFolder(rootPath)
                    })
                }
                if let onNewFile = callbacks.onNewFile {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("新建空文件…", "New Empty File…")) {
                        onNewFile(rootPath)
                    })
                }
                if let onPin = callbacks.onPinFolderToPlaces {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("将当前文件夹添加到常用位置", "Add to Places")) {
                        onPin(nil, rootPath)
                    })
                }
                if let onRecursiveSearch = callbacks.onRecursiveSearchFolder {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("在此文件夹中递归查找…", "Recursive Search in Folder…")) {
                        onRecursiveSearch(rootPath)
                    })
                }
            }

            if callbacks.onRefresh != nil || callbacks.onToggleHiddenFiles != nil {
                if !menu.items.isEmpty {
                    menu.addItem(.separator())
                }
                if let onRefresh = callbacks.onRefresh {
                    menu.addItem(OutlineClosureMenuItem(title: L10n.tr("刷新", "Refresh")) {
                        onRefresh()
                    })
                }
                if let onToggleHidden = callbacks.onToggleHiddenFiles {
                    let hiddenItem = OutlineClosureMenuItem(title: L10n.tr("显示隐藏文件", "Show Hidden Files")) {
                        onToggleHidden()
                    }
                    hiddenItem.state = callbacks.showHidden ? .on : .off
                    menu.addItem(hiddenItem)
                }
            }

            return menu.items.isEmpty ? nil : menu
        }

        private func buildOpenWithMenuItem(
            for entries: [FileEntry],
            callbacks: OutlineFileActionCallbacks
        ) -> NSMenuItem? {
            guard callbacks.onOpenWithApp != nil || callbacks.onOpenWithOtherApp != nil else { return nil }
            let submenu = NSMenu()
            submenu.autoenablesItems = false

            let apps = callbacks.applicationsForEntries?(entries) ?? []
            if let onOpenWithApp = callbacks.onOpenWithApp {
                for (idx, appURL) in apps.enumerated() {
                    let baseTitle = appURL.deletingPathExtension().lastPathComponent
                    let title = idx == 0 ? "\(baseTitle) (\(L10n.tr("默认", "Default")))" : baseTitle
                    let appItem = OutlineClosureMenuItem(title: title) {
                        onOpenWithApp(entries, appURL)
                    }
                    let appIcon = NSWorkspace.shared.icon(forFile: appURL.path)
                    appIcon.size = NSSize(width: 16, height: 16)
                    appItem.image = appIcon
                    submenu.addItem(appItem)
                }
            }
            if !apps.isEmpty && callbacks.onOpenWithOtherApp != nil {
                submenu.addItem(.separator())
            }
            if let onOther = callbacks.onOpenWithOtherApp {
                submenu.addItem(OutlineClosureMenuItem(title: L10n.tr("其他…", "Other…")) {
                    onOther(entries)
                })
            }

            let rootItem = NSMenuItem(title: L10n.tr("打开方式", "Open With"), action: nil, keyEquivalent: "")
            rootItem.submenu = submenu
            return rootItem
        }

        private func buildTagsMenuItem(
            for entries: [FileEntry],
            callbacks: OutlineFileActionCallbacks
        ) -> NSMenuItem? {
            guard let onToggleTag = callbacks.onToggleFinderTag else { return nil }
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            let activeTags = callbacks.finderTagsForEntries?(entries) ?? []

            for tag in FinderTagOption.allCases {
                let tagItem = OutlineClosureMenuItem(title: tag.localizedTitle) {
                    onToggleTag(tag, entries)
                }
                tagItem.state = activeTags.contains(tag) ? .on : .off
                tagItem.image = Self.tagSwatchImage(for: tag)
                submenu.addItem(tagItem)
            }

            if let onClear = callbacks.onClearFinderTags {
                submenu.addItem(.separator())
                let clearItem = OutlineClosureMenuItem(title: L10n.tr("清除所有标签", "Clear All Tags")) {
                    onClear(entries)
                }
                clearItem.isEnabled = !activeTags.isEmpty
                submenu.addItem(clearItem)
            }

            let rootItem = NSMenuItem(title: L10n.tr("访达标签", "Tags"), action: nil, keyEquivalent: "")
            rootItem.submenu = submenu
            return rootItem
        }

        private static func tagSwatchImage(for tag: FinderTagOption) -> NSImage {
            let size = NSSize(width: 10, height: 10)
            return NSImage(size: size, flipped: false) { rect in
                let circleRect = rect.insetBy(dx: 0.5, dy: 0.5)
                let path = NSBezierPath(ovalIn: circleRect)
                FinderTagDotsNSView.nsColor(for: tag).setFill()
                path.fill()
                NSColor.labelColor.withAlphaComponent(0.2).setStroke()
                path.lineWidth = 0.75
                path.stroke()
                return true
            }
        }

        // MARK: - NSOutlineViewDataSource

        nonisolated func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated {
                guard let node = itemBox.value as? OutlineFileNode else {
                    return rootNodes.count
                }
                return node.children?.count ?? 0
            }
        }

        nonisolated func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            let itemBox = UncheckedSendableBox(value: item)
            let node: OutlineFileNode = MainActor.assumeIsolated {
                if let parentNode = itemBox.value as? OutlineFileNode {
                    return parentNode.children?[index] ?? OutlineFileNode(entry: parentNode.entry)
                }
                return rootNodes[index]
            }
            return node
        }

        nonisolated func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated {
                guard let node = itemBox.value as? OutlineFileNode else { return false }
                return node.entry.isDirectory
            }
        }

        nonisolated func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            MainActor.assumeIsolated {
                guard !isProgrammaticUpdate else { return }
                guard let primary = outlineView.sortDescriptors.first, let key = primary.key else { return }
                let field: FileSortField
                switch key {
                case "size": field = .size
                case "date": field = .date
                case "kind": field = .kind
                default: field = .name
                }
                parent.onSortChange(field)
            }
        }

        // MARK: - Drag & Drop (NSOutlineViewDataSource)

        nonisolated func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated { () -> UncheckedSendableBox<(any NSPasteboardWriting)?> in
                guard let node = itemBox.value as? OutlineFileNode else {
                    return UncheckedSendableBox(value: nil)
                }
                let entry = node.entry
                let provider = parent.makeDragProvider(entry)

                let draggedModel = DraggedFile(
                    remote: parent.isRemote,
                    profileID: parent.profileID,
                    path: entry.path,
                    name: entry.name,
                    isDirectory: entry.isDirectory,
                    size: entry.size
                )
                let draggedData = try? JSONEncoder().encode(draggedModel)

                if !parent.isRemote {
                    let pbItem = NSPasteboardItem()
                    if let draggedData {
                        pbItem.setData(draggedData, forType: NSPasteboard.PasteboardType(UTType.aetherTransferItem.identifier))
                    }
                    let fileURL = URL(fileURLWithPath: entry.path)
                    if let urlData = fileURL.absoluteString.data(using: .utf8) {
                        pbItem.setData(urlData, forType: .fileURL)
                    }
                    return UncheckedSendableBox(value: pbItem)
                } else {
                    let utType: UTType = entry.isDirectory
                        ? .folder
                        : (UTType(filenameExtension: entry.fileExtension) ?? .data)
                    let promise = OutlineRemotePromiseProvider(
                        fileType: utType.identifier,
                        delegate: self,
                        entry: entry,
                        draggedFileData: draggedData,
                        dragProvider: provider
                    )
                    return UncheckedSendableBox(value: promise)
                }
            }.value
        }

        nonisolated func outlineView(
            _ outlineView: NSOutlineView,
            validateDrop info: any NSDraggingInfo,
            proposedItem item: Any?,
            proposedChildIndex index: Int
        ) -> NSDragOperation {
            let infoBox = UncheckedSendableBox(value: info)
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated {
                let pb = infoBox.value.draggingPasteboard
                let hasAppItem = pb.canReadItem(withDataConformingToTypes: [UTType.aetherTransferItem.identifier])
                let hasFileURL = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                guard hasAppItem || hasFileURL else { return [] }

                if let node = itemBox.value as? OutlineFileNode {
                    if node.entry.isDirectory {
                        outlineView.setDropRow(outlineView.row(forItem: node), dropOperation: .on)
                    } else {
                        outlineView.setDropRow(-1, dropOperation: .on)
                    }
                } else {
                    outlineView.setDropRow(-1, dropOperation: .on)
                }
                return .copy
            }
        }

        nonisolated func outlineView(
            _ outlineView: NSOutlineView,
            acceptDrop info: any NSDraggingInfo,
            item: Any?,
            childIndex index: Int
        ) -> Bool {
            let infoBox = UncheckedSendableBox(value: info)
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated {
                let targetDir: String?
                if let node = itemBox.value as? OutlineFileNode, node.entry.isDirectory {
                    targetDir = node.entry.path
                } else {
                    targetDir = nil
                }

                let pb = infoBox.value.draggingPasteboard
                let appType = NSPasteboard.PasteboardType(UTType.aetherTransferItem.identifier)
                let decoder = JSONDecoder()

                var draggedFiles: [DraggedFile] = []
                var fallbackURLs: [URL] = []

                if let pbItems = pb.pasteboardItems {
                    for pbItem in pbItems {
                        if let data = pbItem.data(forType: appType),
                           let decoded = try? decoder.decode(DraggedFile.self, from: data) {
                            draggedFiles.append(decoded)
                        } else if let urlString = pbItem.string(forType: .fileURL),
                                  let url = URL(string: urlString), url.isFileURL {
                            fallbackURLs.append(url)
                        }
                    }
                }

                if draggedFiles.isEmpty && fallbackURLs.isEmpty,
                   let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
                    fallbackURLs = urls
                }

                var handled = false
                if !draggedFiles.isEmpty {
                    handled = parent.onDropDraggedFiles(draggedFiles, targetDir) || handled
                }
                if !fallbackURLs.isEmpty {
                    handled = parent.onDropURLs(fallbackURLs, targetDir) || handled
                }
                return handled
            }
        }

        // MARK: - NSFilePromiseProviderDelegate

        nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            if let remoteProvider = filePromiseProvider as? OutlineRemotePromiseProvider {
                return remoteProvider.entry.name
            }
            return "file"
        }

        nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
            promiseQueue
        }

        nonisolated func filePromiseProvider(
            _ filePromiseProvider: NSFilePromiseProvider,
            writePromiseTo url: URL,
            completionHandler: @escaping ((any Error)?) -> Void
        ) {
            guard let remoteProvider = filePromiseProvider as? OutlineRemotePromiseProvider else {
                completionHandler(CocoaError(.fileNoSuchFile))
                return
            }
            let completionBox = UncheckedSendableBox(value: completionHandler)
            remoteProvider.dragProvider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { exportedURL, error in
                if let error {
                    completionBox.value(error)
                    return
                }
                guard let exportedURL else {
                    completionBox.value(CocoaError(.fileReadUnknown))
                    return
                }
                do {
                    if FileManager.default.fileExists(atPath: url.path) {
                        try FileManager.default.removeItem(at: url)
                    }
                    try FileManager.default.copyItem(at: exportedURL, to: url)
                    completionBox.value(nil)
                } catch {
                    completionBox.value(error)
                }
            }
        }

        // MARK: - NSOutlineViewDelegate

        nonisolated func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            let itemBox = UncheckedSendableBox(value: item)
            return MainActor.assumeIsolated {
                guard let tableColumn, let node = itemBox.value as? OutlineFileNode else { return nil }
                let entry = node.entry

                switch tableColumn.identifier {
                case OutlineColumnID.name:
                    let id = NSUserInterfaceItemIdentifier("OutlineNameCell")
                    let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? OutlineNameCellView)
                        ?? OutlineNameCellView()
                    cell.identifier = id
                    let cachedTags: [FinderTagOption]? = parent.isRemote
                        ? []
                        : BrowserMediaCache.shared.cachedFinderTags(forLocalPath: entry.path)
                    cell.configure(with: node, icon: icon(for: entry), finderTags: cachedTags ?? [])
                    if !parent.isRemote && cachedTags == nil {
                        let targetPath = entry.path
                        Task { @MainActor [weak cell] in
                            let loadedTags = await BrowserMediaCache.shared.finderTags(forLocalPath: targetPath)
                            guard let cell, cell.representedPath == targetPath else { return }
                            cell.updateFinderTags(loadedTags)
                        }
                    }
                    return cell

                case OutlineColumnID.size:
                    let id = NSUserInterfaceItemIdentifier("OutlineSizeCell")
                    let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? OutlineTextCellView)
                        ?? OutlineTextCellView()
                    cell.identifier = id
                    cell.representedPath = entry.path
                    cell.label.alignment = .right
                    cell.label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                    cell.label.stringValue = entry.isDirectory
                        ? "—"
                        : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
                    return cell

                case OutlineColumnID.date:
                    let id = NSUserInterfaceItemIdentifier("OutlineDateCell")
                    let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? OutlineTextCellView)
                        ?? OutlineTextCellView()
                    cell.identifier = id
                    cell.representedPath = entry.path
                    cell.label.alignment = .left
                    cell.label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                    if let modified = entry.modified {
                        cell.label.stringValue = Self.compactDateFormatter.string(from: modified)
                        cell.label.toolTip = L10n.formatDateTime(modified)
                    } else {
                        cell.label.stringValue = "—"
                        cell.label.toolTip = nil
                    }
                    return cell

                case OutlineColumnID.permissions:
                    let id = NSUserInterfaceItemIdentifier("OutlinePermissionsCell")
                    let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? OutlineTextCellView)
                        ?? OutlineTextCellView()
                    cell.identifier = id
                    cell.representedPath = entry.path
                    cell.label.alignment = .left
                    cell.label.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
                    if !entry.permissions.isEmpty {
                        cell.label.stringValue = entry.permissions
                    } else if parent.isRemote {
                        cell.label.stringValue = "—"
                    } else {
                        cell.label.stringValue = "—"
                        let isRemote = parent.isRemote
                        let targetPath = entry.path
                        Task { @MainActor [weak cell] in
                            let formatted = await BrowserMediaCache.shared.formattedPermissions(for: entry, remote: isRemote)
                            guard let cell, cell.representedPath == targetPath else { return }
                            cell.label.stringValue = formatted
                        }
                    }
                    return cell

                case OutlineColumnID.kind:
                    let id = NSUserInterfaceItemIdentifier("OutlineKindCell")
                    let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? OutlineTextCellView)
                        ?? OutlineTextCellView()
                    cell.identifier = id
                    cell.representedPath = entry.path
                    cell.label.alignment = .left
                    cell.label.font = NSFont.systemFont(ofSize: 12)
                    cell.label.stringValue = entry.localizedKindDescription
                    return cell

                default:
                    return nil
                }
            }
        }

        nonisolated func outlineViewSelectionDidChange(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard !isProgrammaticUpdate, let outlineView else { return }
                if !isApplyingTypeAheadSelection {
                    resetTypeAhead()
                }
                parent.onFocusPane()
                let nextIDs = currentSelectedIDs(in: outlineView)
                if parent.selection != nextIDs {
                    parent.selection = nextIDs
                }
            }
        }

        nonisolated func outlineViewItemWillExpand(_ notification: Notification) {
            let noteBox = UncheckedSendableBox(value: notification)
            MainActor.assumeIsolated {
                guard let node = noteBox.value.userInfo?["NSObject"] as? OutlineFileNode,
                      node.entry.isDirectory else { return }
                if !isProgrammaticUpdate {
                    expandedPaths.insert(node.entry.path)
                }
                if !node.didLoadChildren && !node.isLoading {
                    loadChildrenAsync(for: node)
                }
            }
        }

        nonisolated func outlineViewItemDidCollapse(_ notification: Notification) {
            let noteBox = UncheckedSendableBox(value: notification)
            MainActor.assumeIsolated {
                guard !isProgrammaticUpdate,
                      let node = noteBox.value.userInfo?["NSObject"] as? OutlineFileNode else { return }
                expandedPaths.remove(node.entry.path)
                node.didLoadChildren = false
            }
        }
    }
}
