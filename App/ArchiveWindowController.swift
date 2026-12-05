import AppKit
import PDFKit
import QuickLookUI
import UniformTypeIdentifiers

private enum NeoColors {
    static let primaryText = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
    }

    static let secondaryText = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.85, green: 0.85, blue: 0.85, alpha: 1.0)
            : NSColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1.0)
    }
}

private final class NeoTableCellView: NSTableCellView {
    var isPrimary: Bool = true

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }

    func updateTextColor() {
        if backgroundStyle == .emphasized {
            textField?.textColor = .white
        } else {
            textField?.textColor = isPrimary ? NeoColors.primaryText : NeoColors.secondaryText
        }
    }
}

private final class NeoActionCellView: NSTableCellView {
    let extractButton = NSButton(title: ArchiveLocalization.isChinese ? "提取" : "Extract", target: nil, action: nil)
    var node: ArchiveNode?
    var onExtract: ((ArchiveNode, NSButton) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        extractButton.translatesAutoresizingMaskIntoConstraints = false
        extractButton.bezelStyle = .rounded
        extractButton.controlSize = .regular
        extractButton.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        extractButton.isHidden = true
        extractButton.target = self
        extractButton.action = #selector(handleClick)
        addSubview(extractButton)

        NSLayoutConstraint.activate([
            extractButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            extractButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            extractButton.widthAnchor.constraint(equalToConstant: 64)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleClick() {
        guard let node else { return }
        onExtract?(node, extractButton)
    }

    func setActionVisible(_ visible: Bool) {
        extractButton.isHidden = !visible
    }

    func resetButtonTitle() {
        extractButton.attributedTitle = NSAttributedString(string: "")
        extractButton.title = ArchiveLocalization.isChinese ? "提取" : "Extract"
        extractButton.bezelColor = nil
        extractButton.isEnabled = true
    }
}

private final class NeoOutlineView: NSOutlineView {
    var onCopy: (() -> Void)?
    var onSpacebar: (() -> Void)?
    var onDeleteKey: (() -> Void)?
    var onReturnKey: (() -> Void)?
    var onHoverRowChanged: ((Int, Int) -> Void)?
    private(set) var hoveredRow: Int = -1
    private var hoverTrackingArea: NSTrackingArea?

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        if !frame.isEmpty {
            frame.origin.x += 5
        }
        return frame
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateHoveredRow(row(at: point))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHoveredRow(-1)
    }

    private func updateHoveredRow(_ newRow: Int) {
        guard newRow != hoveredRow else { return }
        let oldRow = hoveredRow
        hoveredRow = newRow
        onHoverRowChanged?(oldRow, newRow)
    }

    override func keyDown(with event: NSEvent) {
        if event.characters == " " {
            onSpacebar?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Forward Delete
            onDeleteKey?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Numpad Enter
            onReturnKey?()
            return
        }
        super.keyDown(with: event)
    }

    @objc func copy(_ sender: Any?) {
        onCopy?()
    }
}

final class ArchiveWindowController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, NSFilePromiseProviderDelegate, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSMenuItemValidation {

    let archiveURL: URL
    var onClose: ((ArchiveWindowController) -> Void)?

    private var quickLookItems: [URL] = []
    private var quickLookCache: [String: URL] = [:]

    private var passphrase: String?
    private var archiveHasEncryptedEntries = false
    private var archiveIsMetadataEncrypted = false
    private var didPromptMetadataPassword = false
    private var allRootNodes: [ArchiveNode] = []
    private var displayedRootNodes: [ArchiveNode] = []
    private var sortKey: SortKey = .name
    private var sortAscending: Bool = true
    private var tempExtractionDir: URL?
    private var previewedNode: ArchiveNode?
    private var buttonResetWorkItems: [ObjectIdentifier: DispatchWorkItem] = [:]
    private var baseSummaryAttributed: NSAttributedString = NSAttributedString()
    private var archiveTotalItems: Int = 0
    private var archiveFileSize: Int64 = 0

    // Staged ZIP modifications (applied on Save or when user confirms on close)
    private var pendingAdditions: [(sourceURL: URL, targetParentPath: String)] = []
    private var pendingDeletions: [(fullPath: String, isDirectory: Bool)] = []
    private var allowCloseWithoutPrompt = false
    private let archiveUndoManager = UndoManager()

    private struct StagedSnapshot {
        let rootNodes: [ArchiveNode]
        let pendingAdditions: [(sourceURL: URL, targetParentPath: String)]
        let pendingDeletions: [(fullPath: String, isDirectory: Bool)]
    }

    private var hasUnsavedChanges: Bool {
        !pendingAdditions.isEmpty || !pendingDeletions.isEmpty
    }

    private let topBar = NSVisualEffectView()
    private let topDivider = NSBox()
    private let addButton = NSButton(title: ArchiveLocalization.isChinese ? "添加…" : "Add…", target: nil, action: nil)
    private let deleteButton = NSButton(title: ArchiveLocalization.isChinese ? "删除" : "Delete", target: nil, action: nil)
    private let saveButton = NSButton(title: ArchiveLocalization.isChinese ? "保存" : "Save", target: nil, action: nil)
    private let encryptionButton = NSButton(title: ArchiveLocalization.isChinese ? "加密设置" : "Encryption", target: nil, action: nil)
    private let searchField = NSSearchField()

    private let scrollView = NSScrollView()
    private let outlineView = NeoOutlineView()

    private let statusBar = NSVisualEffectView()
    private let statusDivider = NSBox()
    private let statusLabel = NSTextField(labelWithString: "")
    private let extractSelectedButton = NSButton(title: ArchiveLocalization.isChinese ? "提取选中" : "Extract Selected", target: nil, action: nil)
    private let extractAllButton = NSButton(title: ArchiveLocalization.isChinese ? "全部提取" : "Extract All", target: nil, action: nil)

    private let emptyContainer = NSView()
    private let emptyIconView = NSImageView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private let previewOverlay = NSView()
    private let previewTopBar = NSVisualEffectView()
    private let previewBackButton = NSButton(title: ArchiveLocalization.isChinese ? "← 返回列表" : "← Back", target: nil, action: nil)
    private let previewTitleLabel = NSTextField(labelWithString: "")
    private let previewOpenExtButton = NSButton(title: ArchiveLocalization.isChinese ? "用默认应用打开" : "Open", target: nil, action: nil)
    private let previewDivider = NSBox()
    private let previewContentHost = NSView()

    private var dragConflictPrompter: ExtractionConflictPrompter?
    private let toastPresenter = NeoToastPresenter()

    private let dragQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.local.NeoZip.drag"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    private enum SortKey: String {
        case name = "NameColumn"
        case date = "DateColumn"
        case size = "SizeColumn"
        case kind = "KindColumn"
        case action = "ActionColumn"
    }

    init(archiveURL: URL) {
        self.archiveURL = archiveURL
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = archiveURL.lastPathComponent
        win.representedURL = archiveURL
        win.minSize = NSSize(width: 680, height: 420)
        if !win.setFrameUsingName("NeoZipArchiveWindow") {
            win.center()
        }
        win.setFrameAutosaveName("NeoZipArchiveWindow")
        super.init(window: win)
        win.delegate = self

        setupUI(in: win.contentView!)
        reloadArchive()
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if allowCloseWithoutPrompt || !hasUnsavedChanges {
            return true
        }
        let isCN = ArchiveLocalization.isChinese
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isCN
            ? "是否保存对“\(archiveURL.lastPathComponent)”的更改？"
            : "Save changes to \"\(archiveURL.lastPathComponent)\"?"
        alert.informativeText = isCN
            ? "您有尚未写入压缩包的添加或删除操作。"
            : "You have unsaved additions or deletions."
        alert.addButton(withTitle: isCN ? "保存" : "Save")
        alert.addButton(withTitle: isCN ? "不保存" : "Don't Save")
        alert.addButton(withTitle: isCN ? "取消" : "Cancel")

        alert.beginSheetModal(for: sender) { response in
            switch response {
            case .alertFirstButtonReturn:
                self.saveChanges { success in
                    if success {
                        self.allowCloseWithoutPrompt = true
                        sender.close()
                    }
                }
            case .alertSecondButtonReturn:
                self.allowCloseWithoutPrompt = true
                sender.close()
            default:
                break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
    }

    private func setupUI(in root: NSView) {
        setupTopBar(in: root)
        setupOutlineView(in: root)
        setupContextMenu()
        setupStatusBar(in: root)
        setupEmptyView(in: root)
        setupPreviewOverlay(in: root)
        layoutUI(in: root)
    }

    private func setupTopBar(in root: NSView) {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.material = .headerView
        topBar.blendingMode = .withinWindow
        topBar.state = .followsWindowActiveState

        topDivider.translatesAutoresizingMaskIntoConstraints = false
        topDivider.boxType = .separator

        let isZip = ArchiveEngine.isZipArchive(url: archiveURL)

        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.bezelStyle = .rounded
        addButton.controlSize = .large
        addButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        addButton.isHidden = !isZip
        addButton.target = self
        addButton.action = #selector(addFilesAction)

        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.bezelStyle = .rounded
        deleteButton.controlSize = .large
        deleteButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        deleteButton.isHidden = !isZip
        deleteButton.isEnabled = false
        deleteButton.target = self
        deleteButton.action = #selector(deleteSelectedAction)

        saveButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.bezelStyle = .rounded
        saveButton.controlSize = .large
        saveButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        saveButton.bezelColor = .controlAccentColor
        saveButton.isHidden = true
        saveButton.target = self
        saveButton.action = #selector(saveChangesAction)

        encryptionButton.translatesAutoresizingMaskIntoConstraints = false
        encryptionButton.bezelStyle = .rounded
        encryptionButton.controlSize = .large
        encryptionButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        encryptionButton.isHidden = !isZip
        encryptionButton.isEnabled = false
        encryptionButton.target = self
        encryptionButton.action = #selector(encryptionSettingsAction(_:))

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = ArchiveLocalization.isChinese ? "搜索压缩包内容…" : "Filter archive…"
        searchField.delegate = self

        topBar.addSubview(addButton)
        topBar.addSubview(deleteButton)
        topBar.addSubview(saveButton)
        topBar.addSubview(encryptionButton)
        topBar.addSubview(searchField)
        root.addSubview(topBar)
        root.addSubview(topDivider)
    }

    private func setupOutlineView(in root: NSView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.rowHeight = 32
        outlineView.intercellSpacing = NSSize(width: 8, height: 0)
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.autoresizesOutlineColumn = false
        outlineView.allowsMultipleSelection = true
        outlineView.allowsColumnResizing = true
        outlineView.allowsColumnReordering = false
        outlineView.style = .plain
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.target = self
        outlineView.setDraggingSourceOperationMask(.copy, forLocal: false)
        if ArchiveEngine.isZipArchive(url: archiveURL) {
            outlineView.registerForDraggedTypes([.fileURL])
        }

        outlineView.onCopy = { [weak self] in self?.copySelectedItems(nil) }
        outlineView.onSpacebar = { [weak self] in self?.toggleSpacebarPreview() }
        outlineView.onDeleteKey = { [weak self] in self?.deleteSelectedAction() }
        outlineView.onReturnKey = { [weak self] in self?.handleReturnKeyAction() }
        outlineView.onHoverRowChanged = { [weak self] oldRow, newRow in
            self?.updateActionButtonVisibility(forRow: oldRow)
            self?.updateActionButtonVisibility(forRow: newRow)
        }

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
        nameCol.title = ArchiveLocalization.nameColumn
        nameCol.width = 534
        nameCol.minWidth = 240
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.name.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.date.rawValue))
        dateCol.title = ArchiveLocalization.dateColumn
        dateCol.width = 118
        dateCol.minWidth = 114
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.date.rawValue, ascending: false)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.size.rawValue))
        sizeCol.title = ArchiveLocalization.sizeColumn
        sizeCol.width = 66
        sizeCol.minWidth = 60
        sizeCol.headerCell.alignment = .left
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.size.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.kind.rawValue))
        kindCol.title = ArchiveLocalization.kindColumn
        kindCol.width = 86
        kindCol.minWidth = 72
        kindCol.resizingMask = []
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.kind.rawValue, ascending: true)

        let actionCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.action.rawValue))
        actionCol.title = ""
        actionCol.width = 72
        actionCol.minWidth = 72
        actionCol.maxWidth = 72
        actionCol.resizingMask = []

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(dateCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(kindCol)
        outlineView.addTableColumn(actionCol)
        outlineView.outlineTableColumn = nameCol

        scrollView.documentView = outlineView
        root.addSubview(scrollView)
    }

    private func setupContextMenu() {
        let isCN = ArchiveLocalization.isChinese
        let menu = NSMenu()

        let openItem = NSMenuItem(
            title: isCN ? "打开" : "Open",
            action: #selector(openSelectedWithDefaultApp(_:)),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let previewItem = NSMenuItem(
            title: isCN ? "快速查看" : "Quick Look",
            action: #selector(previewSelectedInline(_:)),
            keyEquivalent: " "
        )
        previewItem.keyEquivalentModifierMask = []
        previewItem.target = self
        menu.addItem(previewItem)

        menu.addItem(.separator())

        let copyItem = NSMenuItem(
            title: isCN ? "拷贝" : "Copy",
            action: #selector(copySelectedItems(_:)),
            keyEquivalent: "c"
        )
        copyItem.keyEquivalentModifierMask = [.command]
        copyItem.target = self
        menu.addItem(copyItem)

        let extractHereItem = NSMenuItem(
            title: isCN ? "提取到当前目录" : "Extract Here",
            action: #selector(extractSelectedDirectly(_:)),
            keyEquivalent: "e"
        )
        extractHereItem.keyEquivalentModifierMask = [.command]
        extractHereItem.target = self
        menu.addItem(extractHereItem)

        let extractToItem = NSMenuItem(
            title: isCN ? "提取到…" : "Extract To…",
            action: #selector(extractSelectedWithPanel(_:)),
            keyEquivalent: "e"
        )
        extractToItem.keyEquivalentModifierMask = [.command, .shift]
        extractToItem.target = self
        menu.addItem(extractToItem)

        if ArchiveEngine.isZipArchive(url: archiveURL) {
            menu.addItem(.separator())
            let delItem = NSMenuItem(
                title: isCN ? "删除" : "Delete",
                action: #selector(deleteSelectedAction),
                keyEquivalent: "\u{8}"
            )
            delItem.keyEquivalentModifierMask = []
            delItem.target = self
            menu.addItem(delItem)
        }

        outlineView.menu = menu
    }

    private func setupStatusBar(in root: NSView) {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.material = .headerView
        statusBar.blendingMode = .withinWindow
        statusBar.state = .followsWindowActiveState

        statusDivider.translatesAutoresizingMaskIntoConstraints = false
        statusDivider.boxType = .separator

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        statusLabel.textColor = NeoColors.secondaryText
        statusLabel.alignment = .left
        statusLabel.lineBreakMode = .byTruncatingMiddle

        extractSelectedButton.translatesAutoresizingMaskIntoConstraints = false
        extractSelectedButton.bezelStyle = .rounded
        extractSelectedButton.controlSize = .large
        extractSelectedButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        extractSelectedButton.isEnabled = false
        extractSelectedButton.target = self
        extractSelectedButton.action = #selector(extractSelectedDirectly(_:))

        extractAllButton.translatesAutoresizingMaskIntoConstraints = false
        extractAllButton.bezelStyle = .rounded
        extractAllButton.controlSize = .large
        extractAllButton.bezelColor = .controlAccentColor
        extractAllButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        extractAllButton.target = self
        extractAllButton.action = #selector(extractAllDirectly(_:))

        statusBar.addSubview(statusDivider)
        statusBar.addSubview(statusLabel)
        statusBar.addSubview(extractSelectedButton)
        statusBar.addSubview(extractAllButton)
        root.addSubview(statusBar)
    }

    private func setupEmptyView(in root: NSView) {
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.isHidden = true

        emptyIconView.translatesAutoresizingMaskIntoConstraints = false
        emptyIconView.imageScaling = .scaleProportionallyUpOrDown
        emptyIconView.contentTintColor = .secondaryLabelColor

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        emptyLabel.textColor = NeoColors.primaryText
        emptyLabel.alignment = .center

        emptyContainer.addSubview(emptyIconView)
        emptyContainer.addSubview(emptyLabel)
        root.addSubview(emptyContainer)

        NSLayoutConstraint.activate([
            emptyIconView.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyIconView.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor, constant: -24),
            emptyIconView.widthAnchor.constraint(equalToConstant: 44),
            emptyIconView.heightAnchor.constraint(equalToConstant: 44),

            emptyLabel.topAnchor.constraint(equalTo: emptyIconView.bottomAnchor, constant: 12),
            emptyLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: emptyContainer.widthAnchor, constant: -80)
        ])
    }

    private func setupPreviewOverlay(in root: NSView) {
        previewOverlay.translatesAutoresizingMaskIntoConstraints = false
        previewOverlay.wantsLayer = true
        previewOverlay.isHidden = true

        previewTopBar.translatesAutoresizingMaskIntoConstraints = false
        previewTopBar.material = .headerView
        previewTopBar.blendingMode = .withinWindow
        previewTopBar.state = .followsWindowActiveState

        previewBackButton.translatesAutoresizingMaskIntoConstraints = false
        previewBackButton.bezelStyle = .rounded
        previewBackButton.controlSize = .regular
        previewBackButton.font = NSFont.systemFont(ofSize: 13)
        previewBackButton.keyEquivalent = "\u{1b}"
        previewBackButton.target = self
        previewBackButton.action = #selector(closeFilePreview)

        previewTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTitleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        previewTitleLabel.textColor = NeoColors.primaryText
        previewTitleLabel.alignment = .center
        previewTitleLabel.lineBreakMode = .byTruncatingMiddle

        previewOpenExtButton.translatesAutoresizingMaskIntoConstraints = false
        previewOpenExtButton.bezelStyle = .rounded
        previewOpenExtButton.controlSize = .regular
        previewOpenExtButton.font = NSFont.systemFont(ofSize: 13)
        previewOpenExtButton.target = self
        previewOpenExtButton.action = #selector(openPreviewedNodeExternally)

        previewDivider.translatesAutoresizingMaskIntoConstraints = false
        previewDivider.boxType = .separator

        previewContentHost.translatesAutoresizingMaskIntoConstraints = false

        previewTopBar.addSubview(previewBackButton)
        previewTopBar.addSubview(previewTitleLabel)
        previewTopBar.addSubview(previewOpenExtButton)

        previewOverlay.addSubview(previewTopBar)
        previewOverlay.addSubview(previewDivider)
        previewOverlay.addSubview(previewContentHost)
        root.addSubview(previewOverlay)
    }

    private func layoutUI(in root: NSView) {
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 48),

            addButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 10),
            addButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            addButton.widthAnchor.constraint(equalToConstant: 108),

            deleteButton.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 8),
            deleteButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 108),

            saveButton.leadingAnchor.constraint(equalTo: deleteButton.trailingAnchor, constant: 8),
            saveButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            saveButton.widthAnchor.constraint(equalToConstant: 108),

            encryptionButton.trailingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -8),
            encryptionButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            encryptionButton.widthAnchor.constraint(equalToConstant: 108),

            searchField.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 220),

            topDivider.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 48),

            statusDivider.topAnchor.constraint(equalTo: statusBar.topAnchor),
            statusDivider.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            statusDivider.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            statusDivider.heightAnchor.constraint(equalToConstant: 1),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusLabel.centerYAnchor.constraint(equalTo: extractAllButton.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: extractSelectedButton.leadingAnchor, constant: -12),

            extractAllButton.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            extractAllButton.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor, constant: 0.5),
            extractAllButton.widthAnchor.constraint(equalToConstant: 108),

            extractSelectedButton.trailingAnchor.constraint(equalTo: extractAllButton.leadingAnchor, constant: -8),
            extractSelectedButton.centerYAnchor.constraint(equalTo: extractAllButton.centerYAnchor),
            extractSelectedButton.widthAnchor.constraint(equalToConstant: 108),

            emptyContainer.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            emptyContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            emptyContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            previewOverlay.topAnchor.constraint(equalTo: root.topAnchor),
            previewOverlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            previewOverlay.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            previewOverlay.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            previewTopBar.topAnchor.constraint(equalTo: previewOverlay.topAnchor),
            previewTopBar.leadingAnchor.constraint(equalTo: previewOverlay.leadingAnchor),
            previewTopBar.trailingAnchor.constraint(equalTo: previewOverlay.trailingAnchor),
            previewTopBar.heightAnchor.constraint(equalToConstant: 44),

            previewBackButton.leadingAnchor.constraint(equalTo: previewTopBar.leadingAnchor, constant: 10),
            previewBackButton.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),

            previewOpenExtButton.trailingAnchor.constraint(equalTo: previewTopBar.trailingAnchor, constant: -10),
            previewOpenExtButton.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),

            previewTitleLabel.centerXAnchor.constraint(equalTo: previewTopBar.centerXAnchor),
            previewTitleLabel.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),
            previewTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: previewBackButton.trailingAnchor, constant: 12),
            previewTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: previewOpenExtButton.leadingAnchor, constant: -12),

            previewDivider.topAnchor.constraint(equalTo: previewTopBar.bottomAnchor),
            previewDivider.leadingAnchor.constraint(equalTo: previewOverlay.leadingAnchor),
            previewDivider.trailingAnchor.constraint(equalTo: previewOverlay.trailingAnchor),
            previewDivider.heightAnchor.constraint(equalToConstant: 1),

            previewContentHost.topAnchor.constraint(equalTo: previewDivider.bottomAnchor),
            previewContentHost.leadingAnchor.constraint(equalTo: previewOverlay.leadingAnchor),
            previewContentHost.trailingAnchor.constraint(equalTo: previewOverlay.trailingAnchor),
            previewContentHost.bottomAnchor.constraint(equalTo: previewOverlay.bottomAnchor)
        ])
    }

    // MARK: - Loading

    func reloadArchive() {
        let url = archiveURL
        let pwd = passphrase
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ArchiveEngine.read(url: url, passphrase: pwd)
            DispatchQueue.main.async {
                self.applyResult(result)
            }
        }
    }

    private func applyResult(_ result: ArchiveParseResult) {
        archiveHasEncryptedEntries = result.hasEncryptedEntries
        archiveIsMetadataEncrypted = result.isMetadataEncrypted
        encryptionButton.isEnabled = ArchiveEngine.isZipArchive(url: archiveURL) && !result.rootNodes.isEmpty

        if result.rootNodes.isEmpty {
            scrollView.isHidden = true
            statusBar.isHidden = true
            emptyContainer.isHidden = false

            if result.isMetadataEncrypted {
                emptyIconView.image = NSImage(systemSymbolName: "lock.doc", accessibilityDescription: nil)
                emptyLabel.stringValue = ArchiveLocalization.encryptedArchive
                if !didPromptMetadataPassword {
                    didPromptMetadataPassword = true
                    promptPasswordForMetadataUnlock()
                }
            } else if let err = result.errorMessage, !err.isEmpty {
                emptyIconView.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
                emptyLabel.stringValue = err
            } else {
                emptyIconView.image = NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil)
                emptyLabel.stringValue = ArchiveLocalization.emptyArchive
            }
            return
        }

        scrollView.isHidden = false
        statusBar.isHidden = false
        emptyContainer.isHidden = true

        allRootNodes = result.rootNodes
        applyFilterAndSort()
        archiveTotalItems = result.fileCount + result.folderCount
        archiveFileSize = result.archiveFileSize
        baseSummaryAttributed = ArchiveLocalization.summaryAttributedText(
            archiveSize: result.archiveFileSize,
            originalSize: result.totalUncompressedSize,
            fileCount: result.fileCount,
            folderCount: result.folderCount
        )
        statusLabel.attributedStringValue = baseSummaryAttributed

        if displayedRootNodes.count == 1, displayedRootNodes[0].isDirectory, !displayedRootNodes[0].isAppBundle {
            outlineView.expandItem(displayedRootNodes[0])
        }
        updateSelectionButtons()
    }

    private func updateSelectionButtons() {
        let selectedIndexes = outlineView.selectedRowIndexes
        let hasSelection = !selectedIndexes.isEmpty
        deleteButton.isEnabled = hasSelection && ArchiveEngine.isZipArchive(url: archiveURL)
        updateExtractButtonsForSelection()

        if hasSelection {
            let nodes = selectedIndexes.compactMap { outlineView.item(atRow: $0) as? ArchiveNode }
            let totalSize = nodes.reduce(Int64(0)) { $0 + $1.size }
            statusLabel.attributedStringValue = ArchiveLocalization.selectionAttributedText(
                selectedCount: nodes.count,
                selectedSize: totalSize,
                totalItems: archiveTotalItems,
                archiveSize: archiveFileSize
            )
        } else {
            statusLabel.attributedStringValue = baseSummaryAttributed
        }
    }

    private func updateExtractButtonsForSelection() {
        let hasSelection = !outlineView.selectedRowIndexes.isEmpty
        let isCN = ArchiveLocalization.isChinese

        extractSelectedButton.isEnabled = hasSelection
        extractSelectedButton.keyEquivalent = hasSelection ? "\r" : ""
        extractAllButton.keyEquivalent = hasSelection ? "" : "\r"

        if buttonResetWorkItems[ObjectIdentifier(extractSelectedButton)] == nil {
            extractSelectedButton.attributedTitle = NSAttributedString(string: "")
            extractSelectedButton.title = hasSelection
                ? (isCN ? "提取选中 ↵" : "Extract ↵")
                : (isCN ? "提取选中" : "Extract Selected")
            extractSelectedButton.bezelColor = hasSelection ? .controlAccentColor : nil
        }

        if buttonResetWorkItems[ObjectIdentifier(extractAllButton)] == nil {
            extractAllButton.attributedTitle = NSAttributedString(string: "")
            extractAllButton.title = hasSelection
                ? (isCN ? "全部提取" : "Extract All")
                : (isCN ? "全部提取 ↵" : "Extract All ↵")
            extractAllButton.bezelColor = hasSelection ? nil : .controlAccentColor
        }
    }

    private func handleReturnKeyAction() {
        guard previewOverlay.isHidden, !allRootNodes.isEmpty else { return }
        if !outlineView.selectedRowIndexes.isEmpty {
            extractSelectedDirectly(nil)
        } else {
            extractAllDirectly(nil)
        }
    }

    // MARK: - Search & Sort

    func controlTextDidChange(_ obj: Notification) {
        applyFilterAndSort()
        if !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            outlineView.expandItem(nil, expandChildren: true)
        }
    }

    private func applyFilterAndSort() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            displayedRootNodes = allRootNodes
        } else {
            displayedRootNodes = filterNodes(allRootNodes, query: query)
        }
        sortNodes(&displayedRootNodes)
        outlineView.reloadData()
    }

    private func filterNodes(_ nodes: [ArchiveNode], query: String) -> [ArchiveNode] {
        var result: [ArchiveNode] = []
        for node in nodes {
            let matches = node.name.localizedCaseInsensitiveContains(query)
            if node.isDirectory {
                let kids = filterNodes(node.children, query: query)
                if matches || !kids.isEmpty {
                    let copy = ArchiveNode(
                        name: node.name, fullPath: node.fullPath, isDirectory: true,
                        size: node.size, modifiedDate: node.modifiedDate, isEncrypted: node.isEncrypted
                    )
                    copy.children = matches ? node.children : kids
                    result.append(copy)
                }
            } else if matches {
                result.append(node)
            }
        }
        return result
    }

    private func sortNodes(_ nodes: inout [ArchiveNode]) {
        nodes.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            let ordered: ComparisonResult
            switch sortKey {
            case .name, .action:
                ordered = lhs.name.localizedStandardCompare(rhs.name)
            case .date:
                ordered = (lhs.modifiedDate ?? .distantPast).compare(rhs.modifiedDate ?? .distantPast)
            case .size:
                ordered = lhs.size == rhs.size
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : (lhs.size < rhs.size ? .orderedAscending : .orderedDescending)
            case .kind:
                ordered = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
            }
            return sortAscending ? (ordered == .orderedAscending) : (ordered == .orderedDescending)
        }
        for node in nodes where node.isDirectory {
            sortNodes(&node.children)
        }
    }

    // MARK: - Password Prompt

    private func currentPassphrase() -> String? {
        if Thread.isMainThread { return passphrase }
        var value: String?
        DispatchQueue.main.sync { value = self.passphrase }
        return value
    }

    private func setVerifiedPassphrase(_ pwd: String) {
        if Thread.isMainThread {
            self.passphrase = pwd
        } else {
            DispatchQueue.main.sync {
                self.passphrase = pwd
            }
        }
    }

    private func promptAndStorePassphrase(reason: String? = nil) -> String? {
        guard let verified = ArchivePasswordPrompter.promptAndVerify(
            archiveURL: archiveURL,
            window: window,
            customReason: reason,
            initialValue: nil
        ) else {
            return nil
        }
        setVerifiedPassphrase(verified)
        return verified
    }

    private func runWithPassphraseRetry<T>(_ work: (String?) throws -> T) throws -> T {
        let pwd = currentPassphrase()
        do {
            return try work(pwd)
        } catch is ExtractionCancelledError {
            throw ExtractionCancelledError()
        } catch {
            guard ArchiveEngine.isPasswordError(error) else { throw error }
            let isCN = ArchiveLocalization.isChinese
            let reason = (pwd?.isEmpty == false)
                ? (isCN ? "密码错误，请重新输入。" : "Incorrect password. Please try again.")
                : nil
            guard let verified = promptAndStorePassphrase(reason: reason) else {
                throw ExtractionCancelledError()
            }
            return try work(verified)
        }
    }

    private func promptPasswordForMetadataUnlock() {
        let url = archiveURL
        let win = window
        DispatchQueue.global(qos: .userInitiated).async {
            guard let verified = ArchivePasswordPrompter.promptAndVerify(archiveURL: url, window: win) else { return }
            DispatchQueue.main.async {
                self.passphrase = verified
                self.reloadArchive()
            }
        }
    }

    // MARK: - Change / Remove Password (ZIP)

    private func ensureSavedBeforePasswordChange(then action: @escaping () -> Void) {
        guard hasUnsavedChanges else {
            action()
            return
        }
        let isCN = ArchiveLocalization.isChinese
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isCN ? "请先保存当前更改" : "Save Pending Changes First"
        alert.informativeText = isCN
            ? "修改或删除密码前需要先保存已添加或删除的文件。"
            : "Pending additions or deletions must be saved before changing or removing the password."
        alert.addButton(withTitle: isCN ? "保存并继续" : "Save & Continue")
        alert.addButton(withTitle: isCN ? "取消" : "Cancel")
        let run: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            self.saveChanges { success in
                if success { action() }
            }
        }
        if let win = window {
            alert.beginSheetModal(for: win, completionHandler: run)
        } else {
            run(alert.runModal())
        }
    }

    private func promptNewPasswordDialog(isChanging: Bool) -> String? {
        let isCN = ArchiveLocalization.isChinese
        var errorText: String? = nil

        while true {
            var result: (confirmed: Bool, pwd: String, confirm: String) = (false, "", "")
            let showBlock = {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = isChanging
                    ? (isCN ? "修改压缩包密码" : "Change Archive Password")
                    : (isCN ? "设置压缩包密码" : "Set Archive Password")
                alert.informativeText = errorText ?? ""
                alert.addButton(withTitle: isCN ? "确定" : "OK")
                alert.addButton(withTitle: isCN ? "取消" : "Cancel")

                let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
                let newField = NSSecureTextField(frame: NSRect(x: 0, y: 36, width: 300, height: 24))
                newField.placeholderString = isCN ? "新密码" : "New password"
                let confirmField = NSSecureTextField(frame: NSRect(x: 0, y: 4, width: 300, height: 24))
                confirmField.placeholderString = isCN ? "确认新密码" : "Confirm new password"
                container.addSubview(newField)
                container.addSubview(confirmField)
                alert.accessoryView = container
                alert.window.initialFirstResponder = newField
                NSApp.activate(ignoringOtherApps: true)

                let resp = alert.runModal()
                result = (resp == .alertFirstButtonReturn, newField.stringValue, confirmField.stringValue)
            }
            if Thread.isMainThread {
                showBlock()
            } else {
                DispatchQueue.main.sync(execute: showBlock)
            }

            guard result.confirmed else { return nil }
            if result.pwd.isEmpty {
                errorText = isCN ? "新密码不能为空，请重新输入。" : "New password cannot be empty."
                continue
            }
            if result.pwd != result.confirm {
                errorText = isCN ? "两次输入的密码不一致，请重新输入。" : "Passwords do not match. Please try again."
                continue
            }
            return result.pwd
        }
    }

    @objc private func encryptionSettingsAction(_ sender: NSButton) {
        guard ArchiveEngine.isZipArchive(url: archiveURL), !allRootNodes.isEmpty else { return }
        let isCN = ArchiveLocalization.isChinese
        let isEncrypted = archiveHasEncryptedEntries || archiveIsMetadataEncrypted
        let menu = NSMenu()
        if isEncrypted {
            let changeItem = NSMenuItem(
                title: isCN ? "修改密码…" : "Change Password…",
                action: #selector(changePasswordAction(_:)),
                keyEquivalent: ""
            )
            changeItem.target = self
            menu.addItem(changeItem)

            let removeItem = NSMenuItem(
                title: isCN ? "删除密码…" : "Remove Password…",
                action: #selector(removePasswordAction(_:)),
                keyEquivalent: ""
            )
            removeItem.target = self
            menu.addItem(removeItem)
        } else {
            let setItem = NSMenuItem(
                title: isCN ? "设置密码…" : "Set Password…",
                action: #selector(changePasswordAction(_:)),
                keyEquivalent: ""
            )
            setItem.target = self
            menu.addItem(setItem)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc func changePasswordAction(_ sender: Any?) {
        guard ArchiveEngine.isZipArchive(url: archiveURL), !allRootNodes.isEmpty else { return }
        ensureSavedBeforePasswordChange {
            self.performChangePassword()
        }
    }

    private func performChangePassword() {
        let zipURL = archiveURL
        let isCurrentlyEncrypted = archiveHasEncryptedEntries || archiveIsMetadataEncrypted
        let isCN = ArchiveLocalization.isChinese

        DispatchQueue.global(qos: .userInitiated).async {
            var currentPwd: String? = nil
            if isCurrentlyEncrypted {
                let existing = self.currentPassphrase()
                if let existing, !existing.isEmpty, ArchiveEngine.verifyPassphrase(archiveURL: zipURL, passphrase: existing) {
                    currentPwd = existing
                } else {
                    guard let verified = self.promptAndStorePassphrase() else { return }
                    currentPwd = verified
                }
            }

            guard let newPwd = self.promptNewPasswordDialog(isChanging: isCurrentlyEncrypted) else { return }

            DispatchQueue.main.async {
                if let container = self.window?.contentView {
                    let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
                    self.toastPresenter.show(
                        message: isCN ? "正在更新密码…" : "Updating password…",
                        in: container,
                        bottomOffset: offset
                    )
                }
            }

            do {
                try ArchiveEngine.updateZipPassword(
                    zipURL: zipURL,
                    currentPassphrase: currentPwd,
                    newPassphrase: newPwd
                )
                DispatchQueue.main.async {
                    self.passphrase = newPwd
                    self.quickLookCache.removeAll()
                    self.reloadArchive()
                    if let container = self.window?.contentView {
                        let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
                        let msg = isCurrentlyEncrypted
                            ? (isCN ? "密码已修改" : "Password changed")
                            : (isCN ? "密码已设置" : "Password set")
                        self.toastPresenter.show(message: msg, in: container, bottomOffset: offset)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.showErrorAlert(error)
                }
            }
        }
    }

    @objc func removePasswordAction(_ sender: Any?) {
        guard ArchiveEngine.isZipArchive(url: archiveURL),
              archiveHasEncryptedEntries || archiveIsMetadataEncrypted,
              !allRootNodes.isEmpty else { return }
        ensureSavedBeforePasswordChange {
            self.verifyAndConfirmRemovePassword()
        }
    }

    private func verifyAndConfirmRemovePassword() {
        let zipURL = archiveURL

        DispatchQueue.global(qos: .userInitiated).async {
            var currentPwd: String? = self.currentPassphrase()
            let validExisting = currentPwd.map { !$0.isEmpty && ArchiveEngine.verifyPassphrase(archiveURL: zipURL, passphrase: $0) } ?? false
            if !validExisting {
                guard let verified = self.promptAndStorePassphrase() else { return }
                currentPwd = verified
            }

            DispatchQueue.main.async {
                self.confirmAndRemovePassword(currentPassphrase: currentPwd)
            }
        }
    }

    private func confirmAndRemovePassword(currentPassphrase: String?) {
        let isCN = ArchiveLocalization.isChinese
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = isCN
            ? "确定要删除压缩包密码吗？"
            : "Remove archive password?"
        alert.informativeText = ""
        alert.addButton(withTitle: isCN ? "删除密码" : "Remove Password")
        alert.addButton(withTitle: isCN ? "取消" : "Cancel")

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            self.executeRemovePassword(currentPassphrase: currentPassphrase)
        }
        if let win = window {
            alert.beginSheetModal(for: win, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }

    private func executeRemovePassword(currentPassphrase: String?) {
        let zipURL = archiveURL
        let isCN = ArchiveLocalization.isChinese

        if let container = self.window?.contentView {
            let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
            self.toastPresenter.show(
                message: isCN ? "正在删除密码…" : "Removing password…",
                in: container,
                bottomOffset: offset
            )
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try ArchiveEngine.updateZipPassword(
                    zipURL: zipURL,
                    currentPassphrase: currentPassphrase,
                    newPassphrase: nil
                )
                DispatchQueue.main.async {
                    self.passphrase = nil
                    self.quickLookCache.removeAll()
                    self.reloadArchive()
                    if let container = self.window?.contentView {
                        let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
                        self.toastPresenter.show(
                            message: isCN ? "密码已删除" : "Password removed",
                            in: container,
                            bottomOffset: offset
                        )
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.showErrorAlert(error)
                }
            }
        }
    }

    // MARK: - Staged Edit ZIP (Add / Delete / Undo / Redo / Save)

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        archiveUndoManager
    }

    @objc func undo(_ sender: Any?) {
        if archiveUndoManager.canUndo {
            archiveUndoManager.undo()
        }
    }

    @objc func redo(_ sender: Any?) {
        if archiveUndoManager.canRedo {
            archiveUndoManager.redo()
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let isCN = ArchiveLocalization.isChinese
        if menuItem.action == #selector(undo(_:)) {
            if archiveUndoManager.canUndo {
                let name = archiveUndoManager.undoActionName
                menuItem.title = name.isEmpty ? (isCN ? "撤销" : "Undo") : (isCN ? "撤销\(name)" : "Undo \(name)")
                return true
            }
            menuItem.title = isCN ? "撤销" : "Undo"
            return false
        }
        if menuItem.action == #selector(redo(_:)) {
            if archiveUndoManager.canRedo {
                let name = archiveUndoManager.redoActionName
                menuItem.title = name.isEmpty ? (isCN ? "重做" : "Redo") : (isCN ? "重做\(name)" : "Redo \(name)")
                return true
            }
            menuItem.title = isCN ? "重做" : "Redo"
            return false
        }
        return true
    }

    private func deepCopyNodes(_ nodes: [ArchiveNode]) -> [ArchiveNode] {
        nodes.map { node in
            let copy = ArchiveNode(
                name: node.name,
                fullPath: node.fullPath,
                isDirectory: node.isDirectory,
                size: node.size,
                modifiedDate: node.modifiedDate,
                isEncrypted: node.isEncrypted
            )
            copy.children = deepCopyNodes(node.children)
            return copy
        }
    }

    private func captureSnapshot() -> StagedSnapshot {
        StagedSnapshot(
            rootNodes: deepCopyNodes(allRootNodes),
            pendingAdditions: pendingAdditions,
            pendingDeletions: pendingDeletions
        )
    }

    private func restoreSnapshot(_ snapshot: StagedSnapshot) {
        allRootNodes = deepCopyNodes(snapshot.rootNodes)
        pendingAdditions = snapshot.pendingAdditions
        pendingDeletions = snapshot.pendingDeletions
        applyFilterAndSort()
        updateSelectionButtons()
        updateDirtyState()
    }

    private func registerUndo(from before: StagedSnapshot, to after: StagedSnapshot, actionName: String) {
        archiveUndoManager.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(before)
            target.registerUndo(from: after, to: before, actionName: actionName)
        }
        archiveUndoManager.setActionName(actionName)
    }

    private func updateDirtyState() {
        window?.isDocumentEdited = hasUnsavedChanges
        saveButton.isHidden = !hasUnsavedChanges
    }

    @objc func saveChangesAction() {
        saveChanges(completion: nil)
    }

    private func saveChanges(completion: ((Bool) -> Void)?) {
        guard hasUnsavedChanges else {
            completion?(true)
            return
        }
        let zipURL = archiveURL
        let additions = pendingAdditions
        let deletions = pendingDeletions
        let needsEncryptionPassword = !additions.isEmpty && (archiveHasEncryptedEntries || archiveIsMetadataEncrypted)
        saveButton.isEnabled = false
        saveButton.title = ArchiveLocalization.isChinese ? "保存中…" : "Saving…"

        DispatchQueue.global(qos: .userInitiated).async {
            var effectivePassphrase = self.currentPassphrase()
            if needsEncryptionPassword {
                let validExisting = effectivePassphrase.map { !$0.isEmpty && ArchiveEngine.verifyPassphrase(archiveURL: zipURL, passphrase: $0) } ?? false
                if !validExisting {
                    let isCN = ArchiveLocalization.isChinese
                    let reason = isCN
                        ? "当前压缩包已加密，请输入原密码以加密新添加的文件。"
                        : "This archive is encrypted. Enter its password so added files are also encrypted."
                    guard let verified = self.promptAndStorePassphrase(reason: reason) else {
                        DispatchQueue.main.async {
                            self.saveButton.title = ArchiveLocalization.isChinese ? "保存" : "Save"
                            self.saveButton.isEnabled = true
                            completion?(false)
                        }
                        return
                    }
                    effectivePassphrase = verified
                }
            }

            do {
                try ArchiveEngine.applyZipChanges(
                    zipURL: zipURL,
                    additions: additions,
                    deletions: deletions,
                    passphrase: needsEncryptionPassword ? effectivePassphrase : nil
                )
                DispatchQueue.main.async {
                    self.pendingAdditions.removeAll()
                    self.pendingDeletions.removeAll()
                    self.archiveUndoManager.removeAllActions()
                    self.saveButton.title = ArchiveLocalization.isChinese ? "保存" : "Save"
                    self.saveButton.isEnabled = true
                    self.updateDirtyState()
                    self.reloadArchive()
                    completion?(true)
                }
            } catch {
                DispatchQueue.main.async {
                    self.saveButton.title = ArchiveLocalization.isChinese ? "保存" : "Save"
                    self.saveButton.isEnabled = true
                    self.showErrorAlert(error)
                    completion?(false)
                }
            }
        }
    }

    @objc private func addFilesAction() {
        guard ArchiveEngine.isZipArchive(url: archiveURL) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = ArchiveLocalization.isChinese ? "添加到压缩包" : "Add to Archive"

        // If user currently selected a folder, add inside that folder
        let targetParent: String = {
            if let first = targetNodesForAction().first, first.isDirectory && !first.isAppBundle {
                return first.fullPath
            }
            return ""
        }()

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            self.stageAdditions(panel.urls, intoParentPath: targetParent)
        }
        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }

    private func stageAdditions(_ urls: [URL], intoParentPath parentPath: String) {
        let before = captureSnapshot()
        let fm = FileManager.default
        for url in urls {
            pendingAdditions.append((sourceURL: url, targetParentPath: parentPath))
            let node = buildLocalArchiveNode(from: url, parentPath: parentPath, fm: fm)
            insertStagedNode(node, intoParentPath: parentPath)
        }
        let after = captureSnapshot()
        registerUndo(from: before, to: after, actionName: ArchiveLocalization.isChinese ? "添加" : "Add")
        applyFilterAndSort()
        if !parentPath.isEmpty, let parentNode = findNode(fullPath: parentPath, in: displayedRootNodes) {
            outlineView.expandItem(parentNode)
        }
        updateDirtyState()
    }

    private func buildLocalArchiveNode(from url: URL, parentPath: String, fm: FileManager) -> ArchiveNode {
        var isDirObj: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isDirObj)
        let isDir = isDirObj.boolValue
        let name = url.lastPathComponent
        let fullPath = parentPath.isEmpty ? name : "\(parentPath)/\(name)"
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let mtime = attrs?[.modificationDate] as? Date
        let size = isDir ? 0 : ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        let node = ArchiveNode(name: name, fullPath: fullPath, isDirectory: isDir, size: size, modifiedDate: mtime)
        if isDir, let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            var total: Int64 = 0
            for childURL in items where childURL.lastPathComponent != ".DS_Store" {
                let child = buildLocalArchiveNode(from: childURL, parentPath: fullPath, fm: fm)
                node.children.append(child)
                total += child.size
            }
            node.size = total
        }
        return node
    }

    private func insertStagedNode(_ node: ArchiveNode, intoParentPath parentPath: String) {
        if parentPath.isEmpty {
            allRootNodes.removeAll { $0.fullPath == node.fullPath }
            allRootNodes.append(node)
        } else if let parent = findNode(fullPath: parentPath, in: allRootNodes) {
            parent.children.removeAll { $0.fullPath == node.fullPath }
            parent.children.append(node)
        } else {
            allRootNodes.append(node)
        }
    }

    private func findNode(fullPath: String, in nodes: [ArchiveNode]) -> ArchiveNode? {
        for n in nodes {
            if n.fullPath == fullPath { return n }
            if n.isDirectory, let found = findNode(fullPath: fullPath, in: n.children) {
                return found
            }
        }
        return nil
    }

    @objc private func deleteSelectedAction() {
        guard ArchiveEngine.isZipArchive(url: archiveURL) else { return }
        let nodes = targetNodesForAction()
        guard !nodes.isEmpty else { return }

        let before = captureSnapshot()
        let targetPaths = Set(nodes.map { $0.fullPath })
        for node in nodes {
            // If it was a staged addition, just remove it from pendingAdditions
            let beforeCount = pendingAdditions.count
            pendingAdditions.removeAll { add in
                let full = add.targetParentPath.isEmpty
                    ? add.sourceURL.lastPathComponent
                    : "\(add.targetParentPath)/\(add.sourceURL.lastPathComponent)"
                return full == node.fullPath
            }
            if pendingAdditions.count == beforeCount {
                pendingDeletions.append((fullPath: node.fullPath, isDirectory: node.isDirectory))
            }
        }

        removeNodes(matching: targetPaths, from: &allRootNodes)
        let after = captureSnapshot()
        registerUndo(from: before, to: after, actionName: ArchiveLocalization.isChinese ? "删除" : "Delete")
        applyFilterAndSort()
        updateSelectionButtons()
        updateDirtyState()
    }

    private func removeNodes(matching paths: Set<String>, from nodes: inout [ArchiveNode]) {
        nodes.removeAll { paths.contains($0.fullPath) }
        for node in nodes where node.isDirectory {
            removeNodes(matching: paths, from: &node.children)
        }
    }

    // MARK: - Extraction & Copy

    private func targetNodesForAction() -> [ArchiveNode] {
        let clickedRow = outlineView.clickedRow
        if clickedRow >= 0 && !outlineView.selectedRowIndexes.contains(clickedRow),
           let node = outlineView.item(atRow: clickedRow) as? ArchiveNode {
            return [node]
        }
        return outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? ArchiveNode }
    }

    private func extractToTemp(_ node: ArchiveNode) throws -> URL {
        let baseDir: URL
        if let existing = tempExtractionDir {
            baseDir = existing
        } else {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("NeoZip-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            tempExtractionDir = dir
            baseDir = dir
        }
        let itemDir = baseDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
        let dest = itemDir.appendingPathComponent(node.name)
        do {
            try runWithPassphraseRetry { pwd in
                try ArchiveEngine.extract(archiveURL: self.archiveURL, node: node, to: dest, passphrase: pwd)
            }
            return dest
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    private func cancelButtonReset(for button: NSButton) {
        let key = ObjectIdentifier(button)
        buttonResetWorkItems[key]?.cancel()
        buttonResetWorkItems.removeValue(forKey: key)
    }

    private func showExtractedSuccess(on button: NSButton, originalTitle: String, restoreBezelColor: NSColor? = nil, restoreEnabled: @escaping () -> Bool) {
        cancelButtonReset(for: button)
        let doneText = ArchiveLocalization.isChinese ? "✓ 已提取" : "✓ Done"
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white,
            .font: button.font ?? NSFont.systemFont(ofSize: 13, weight: .medium)
        ]
        button.isEnabled = true
        button.bezelColor = .systemGreen
        button.attributedTitle = NSAttributedString(string: doneText, attributes: attrs)
        let key = ObjectIdentifier(button)
        let work = DispatchWorkItem { [weak self, weak button] in
            guard let button else { return }
            self?.buttonResetWorkItems.removeValue(forKey: key)
            button.attributedTitle = NSAttributedString(string: "")
            button.title = originalTitle
            button.bezelColor = restoreBezelColor
            button.isEnabled = restoreEnabled()
        }
        buttonResetWorkItems[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    @objc func copy(_ sender: Any?) {
        copySelectedItems(sender)
    }

    @objc private func copySelectedItems(_ sender: Any?) {
        let nodes = previewedNode.map { [$0] } ?? targetNodesForAction()
        guard !nodes.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for node in nodes {
                do {
                    urls.append(try self.extractToTemp(node))
                } catch is ExtractionCancelledError {
                    return
                } catch {
                    continue
                }
            }
            guard !urls.isEmpty else { return }
            DispatchQueue.main.async {
                let pb = NSPasteboard.general
                pb.clearContents()
                let items: [NSPasteboardItem] = urls.map { url in
                    let item = NSPasteboardItem()
                    item.setString(url.absoluteString, forType: .fileURL)
                    return item
                }
                pb.writeObjects(items)
                pb.setPropertyList(urls.map { $0.path }, forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
                if let container = self.window?.contentView {
                    let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
                    self.toastPresenter.show(
                        message: ArchiveLocalization.copiedToastMessage(urls: urls),
                        in: container,
                        bottomOffset: offset
                    )
                }
            }
        }
    }

    @objc private func extractSelectedDirectly(_ sender: Any?) {
        let selected = targetNodesForAction()
        guard !selected.isEmpty else { return }
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "提取选中" : "Extract Selected"

        cancelButtonReset(for: extractSelectedButton)
        extractSelectedButton.attributedTitle = NSAttributedString(string: "")
        extractSelectedButton.isEnabled = false
        extractSelectedButton.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: selected.count > 1)
        DispatchQueue.global(qos: .userInitiated).async {
            var extractedAny = false
            do {
                for node in selected {
                    let extracted = try self.runWithPassphraseRetry { pwd in
                        try ArchiveEngine.extractNodeSmart(
                            archiveURL: self.archiveURL,
                            node: node,
                            into: sameDir,
                            passphrase: pwd,
                            onConflict: prompter.resolveConflict
                        )
                    }
                    if extracted != nil {
                        extractedAny = true
                    }
                }
                DispatchQueue.main.async {
                    if extractedAny {
                        self.showExtractedSuccess(on: self.extractSelectedButton, originalTitle: originalTitle) {
                            self.updateExtractButtonsForSelection()
                            return !self.outlineView.selectedRowIndexes.isEmpty
                        }
                    } else {
                        self.updateExtractButtonsForSelection()
                    }
                }
            } catch is ExtractionCancelledError {
                DispatchQueue.main.async {
                    self.updateExtractButtonsForSelection()
                }
            } catch {
                DispatchQueue.main.async {
                    self.updateExtractButtonsForSelection()
                    self.showErrorAlert(error)
                }
            }
        }
    }

    @objc private func extractAllDirectly(_ sender: Any?) {
        guard !allRootNodes.isEmpty else { return }
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "全部提取" : "Extract All"

        cancelButtonReset(for: extractAllButton)
        extractAllButton.attributedTitle = NSAttributedString(string: "")
        extractAllButton.isEnabled = false
        extractAllButton.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: false)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extracted = try self.runWithPassphraseRetry { pwd in
                    try ArchiveEngine.extractAllSmart(
                        archiveURL: self.archiveURL,
                        into: sameDir,
                        passphrase: pwd,
                        onConflict: prompter.resolveConflict
                    )
                }
                DispatchQueue.main.async {
                    if extracted != nil {
                        self.showExtractedSuccess(on: self.extractAllButton, originalTitle: originalTitle) {
                            self.updateExtractButtonsForSelection()
                            return true
                        }
                    } else {
                        self.updateExtractButtonsForSelection()
                    }
                }
            } catch is ExtractionCancelledError {
                DispatchQueue.main.async {
                    self.updateExtractButtonsForSelection()
                }
            } catch {
                DispatchQueue.main.async {
                    self.updateExtractButtonsForSelection()
                    self.showErrorAlert(error)
                }
            }
        }
    }

    @objc private func extractSelectedWithPanel(_ sender: Any?) {
        let nodes = targetNodesForAction()
        guard !nodes.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = archiveURL.deletingLastPathComponent()
        panel.prompt = ArchiveLocalization.isChinese ? "提取到此处" : "Extract Here"

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destDir = panel.url else { return }
            let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: nodes.count > 1)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    for node in nodes {
                        _ = try self.runWithPassphraseRetry { pwd in
                            try ArchiveEngine.extractNodeSmart(
                                archiveURL: self.archiveURL,
                                node: node,
                                into: destDir,
                                passphrase: pwd,
                                onConflict: prompter.resolveConflict
                            )
                        }
                    }
                } catch is ExtractionCancelledError {
                    // User cancelled
                } catch {
                    DispatchQueue.main.async { self.showErrorAlert(error) }
                }
            }
        }
        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }

    private func quickExtractNode(_ node: ArchiveNode, button: NSButton) {
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "提取" : "Extract"
        cancelButtonReset(for: button)
        button.bezelColor = nil
        button.attributedTitle = NSAttributedString(string: "")
        button.isEnabled = false
        button.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: false)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extracted = try self.runWithPassphraseRetry { pwd in
                    try ArchiveEngine.extractNodeSmart(
                        archiveURL: self.archiveURL,
                        node: node,
                        into: sameDir,
                        passphrase: pwd,
                        onConflict: prompter.resolveConflict
                    )
                }
                DispatchQueue.main.async {
                    if extracted != nil {
                        self.showExtractedSuccess(on: button, originalTitle: originalTitle) { true }
                    } else {
                        button.title = originalTitle
                        button.isEnabled = true
                    }
                }
            } catch is ExtractionCancelledError {
                DispatchQueue.main.async {
                    button.title = originalTitle
                    button.isEnabled = true
                }
            } catch {
                DispatchQueue.main.async {
                    button.title = originalTitle
                    button.isEnabled = true
                    self.showErrorAlert(error)
                }
            }
        }
    }

    // MARK: - Open & Inline Preview

    @objc private func handleDoubleClick() {
        let row = outlineView.clickedRow
        guard row >= 0, let item = outlineView.item(atRow: row) as? ArchiveNode else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if item.isDirectory && !item.isAppBundle {
            if outlineView.isItemExpanded(item) {
                outlineView.collapseItem(item)
            } else {
                outlineView.expandItem(item)
            }
            return
        }
        openNodeWithDefaultApp(item)
    }

    @objc private func openSelectedWithDefaultApp(_ sender: Any?) {
        guard let first = targetNodesForAction().first else { return }
        openNodeWithDefaultApp(first)
    }

    private func openNodeWithDefaultApp(_ node: ArchiveNode) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let url = try self.extractToTemp(node)
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(url)
                }
            } catch is ExtractionCancelledError {
                // User cancelled password prompt; do not show an error alert
            } catch {
                DispatchQueue.main.async {
                    self.showErrorAlert(error)
                }
            }
        }
    }

    // MARK: - Native System Quick Look (QLPreviewPanel)

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookItems.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        quickLookItems[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown {
            outlineView.keyDown(with: event)
            return true
        }
        return false
    }

    private func toggleSpacebarPreview() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return
        }
        openNativeQuickLookForSelection()
    }

    @objc private func previewSelectedInline(_ sender: Any?) {
        openNativeQuickLookForSelection()
    }

    private func openNativeQuickLookForSelection() {
        let nodes = targetNodesForAction().filter { !$0.isDirectory || $0.isAppBundle }
        guard !nodes.isEmpty else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for node in nodes {
                if let cached = self.quickLookCache[node.fullPath],
                   FileManager.default.fileExists(atPath: cached.path) {
                    urls.append(cached)
                } else {
                    do {
                        let extracted = try self.extractToTemp(node)
                        self.quickLookCache[node.fullPath] = extracted
                        urls.append(extracted)
                    } catch is ExtractionCancelledError {
                        return
                    } catch {
                        continue
                    }
                }
            }
            guard !urls.isEmpty else { return }
            DispatchQueue.main.async {
                self.quickLookItems = urls
                if let panel = QLPreviewPanel.shared() {
                    panel.makeKeyAndOrderFront(nil)
                    panel.reloadData()
                }
            }
        }
    }

    private func refreshQuickLookIfVisible() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return }
        openNativeQuickLookForSelection()
    }

    private func showInlinePreview(for node: ArchiveNode) {
        previewedNode = node
        previewTitleLabel.stringValue = node.name
        previewContentHost.subviews.forEach { $0.removeFromSuperview() }
        topBar.isHidden = true
        topDivider.isHidden = true
        scrollView.isHidden = true
        statusBar.isHidden = true
        previewOverlay.isHidden = false

        DispatchQueue.global(qos: .userInitiated).async {
            let extracted = try? self.extractToTemp(node)
            DispatchQueue.main.async {
                guard self.previewedNode === node, !self.previewOverlay.isHidden else { return }
                guard let url = extracted else {
                    self.closeFilePreview()
                    return
                }
                self.renderInlinePreview(url: url, node: node)
            }
        }
    }

    private func renderInlinePreview(url: URL, node: ArchiveNode) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let doc = PDFDocument(url: url) {
            let pdfView = PDFView()
            pdfView.translatesAutoresizingMaskIntoConstraints = false
            pdfView.autoScales = true
            pdfView.document = doc
            embedInPreviewHost(pdfView)
            return
        }
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "ico", "icns"]
        if imageExts.contains(ext), let image = NSImage(contentsOf: url) {
            let imageView = NSImageView(image: image)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            embedInPreviewHost(imageView)
            return
        }
        if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            let slice = data.count > 2_000_000 ? data.prefix(2_000_000) : data
            if !slice.prefix(8192).contains(0), let text = String(data: Data(slice), encoding: .utf8) ?? String(data: Data(slice), encoding: .isoLatin1) {
                let textScroll = NSScrollView()
                textScroll.translatesAutoresizingMaskIntoConstraints = false
                textScroll.hasVerticalScroller = true
                textScroll.borderType = .noBorder
                let tv = NSTextView()
                tv.isEditable = false
                tv.isSelectable = true
                tv.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                tv.textColor = NeoColors.primaryText
                tv.backgroundColor = .textBackgroundColor
                tv.textContainerInset = NSSize(width: 14, height: 12)
                tv.autoresizingMask = [.width]
                tv.string = text
                textScroll.documentView = tv
                embedInPreviewHost(textScroll)
                return
            }
        }
        let label = NSTextField(wrappingLabelWithString: ArchiveLocalization.isChinese
            ? "不支持内置预览此格式，请点击右上角「用默认应用打开」。"
            : "Inline preview unavailable. Click Open to launch default app.")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 14)
        label.textColor = NeoColors.secondaryText
        let box = NSView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        embedInPreviewHost(box)
    }

    private func embedInPreviewHost(_ subview: NSView) {
        previewContentHost.addSubview(subview)
        NSLayoutConstraint.activate([
            subview.topAnchor.constraint(equalTo: previewContentHost.topAnchor),
            subview.leadingAnchor.constraint(equalTo: previewContentHost.leadingAnchor),
            subview.trailingAnchor.constraint(equalTo: previewContentHost.trailingAnchor),
            subview.bottomAnchor.constraint(equalTo: previewContentHost.bottomAnchor)
        ])
    }

    @objc private func closeFilePreview() {
        previewedNode = nil
        previewOverlay.isHidden = true
        previewContentHost.subviews.forEach { $0.removeFromSuperview() }
        topBar.isHidden = false
        topDivider.isHidden = false
        if !allRootNodes.isEmpty {
            scrollView.isHidden = false
            statusBar.isHidden = false
        }
        window?.makeFirstResponder(outlineView)
    }

    @objc private func openPreviewedNodeExternally() {
        guard let node = previewedNode else { return }
        openNodeWithDefaultApp(node)
    }

    private func showErrorAlert(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = ArchiveLocalization.isChinese ? "操作失败" : "Operation Failed"
        alert.informativeText = error.localizedDescription
        if let win = window {
            alert.beginSheetModal(for: win)
        } else {
            alert.runModal()
        }
    }

    // MARK: - Native Drag-Out (NSFilePromiseProvider) & Drag-In (Add to ZIP)

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? ArchiveNode else { return nil }
        let fileType: String
        if node.isDirectory {
            fileType = UTType.folder.identifier
        } else {
            let ext = (node.name as NSString).pathExtension.lowercased()
            fileType = (!ext.isEmpty ? UTType(filenameExtension: ext)?.identifier : nil) ?? UTType.data.identifier
        }
        let provider = NSFilePromiseProvider(fileType: fileType, delegate: self)
        provider.userInfo = node
        return provider
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (filePromiseProvider.userInfo as? ArchiveNode)?.name ?? "extracted"
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        dragConflictPrompter = ExtractionConflictPrompter(window: window, allowMultiple: draggedItems.count > 1)
    }

    private func isTemporaryDropDirectory(_ dir: URL) -> Bool {
        let path = dir.standardizedFileURL.path
        let resolved = dir.resolvingSymlinksInPath().standardizedFileURL.path
        let tempPrefixes = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"]
        for p in [path, resolved] {
            if tempPrefixes.contains(where: { p.hasPrefix($0) }) ||
               p == "/tmp" || p == "/private/tmp" ||
               p.contains("/Library/Caches/") {
                return true
            }
        }
        return false
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let node = filePromiseProvider.userInfo as? ArchiveNode else {
            completionHandler(NSError(domain: "NeoZip", code: 1))
            return
        }
        let dropDir = url.deletingLastPathComponent()
        let desiredURL = dropDir.appendingPathComponent(node.name)
        let fm = FileManager.default

        // When dragging onto an app/browser icon (Dock or app window), macOS uses a temporary drop directory.
        // Extract directly to the exact promised URL without showing any replace prompt.
        if !isTemporaryDropDirectory(dropDir) && fm.fileExists(atPath: desiredURL.path) {
            let prompter = dragConflictPrompter ?? ExtractionConflictPrompter(window: nil, allowMultiple: false)
            let resolution = prompter.resolveConflict(for: desiredURL)
            switch resolution {
            case .cancel:
                completionHandler(CocoaError(.userCancelled))
                return
            case .skip:
                completionHandler(CocoaError(.userCancelled))
                return
            case .keepBoth:
                let targetURL = (url.standardizedFileURL != desiredURL.standardizedFileURL && !fm.fileExists(atPath: url.path))
                    ? url
                    : ArchiveEngine.uniqueDestinationURL(in: dropDir, filename: node.name)
                do {
                    try runWithPassphraseRetry { pwd in
                        try ArchiveEngine.extract(archiveURL: self.archiveURL, node: node, to: targetURL, passphrase: pwd)
                    }
                    completionHandler(nil)
                } catch is ExtractionCancelledError {
                    try? fm.removeItem(at: targetURL)
                    completionHandler(CocoaError(.userCancelled))
                } catch {
                    try? fm.removeItem(at: targetURL)
                    completionHandler(error)
                }
                return
            case .replace:
                let tempURL = dropDir.appendingPathComponent(".NeoZip-tmp-\(UUID().uuidString)")
                do {
                    try runWithPassphraseRetry { pwd in
                        try ArchiveEngine.extract(archiveURL: self.archiveURL, node: node, to: tempURL, passphrase: pwd)
                    }
                    if fm.fileExists(atPath: desiredURL.path) {
                        try fm.removeItem(at: desiredURL)
                    }
                    try fm.moveItem(at: tempURL, to: desiredURL)
                    // If Finder asked for a renamed URL (e.g. "foo 2.html"), report userCancelled so Finder
                    // does not look for the non-existent renamed file and pop up "找不到该文件".
                    if url.standardizedFileURL != desiredURL.standardizedFileURL {
                        completionHandler(CocoaError(.userCancelled))
                    } else {
                        completionHandler(nil)
                    }
                } catch is ExtractionCancelledError {
                    try? fm.removeItem(at: tempURL)
                    completionHandler(CocoaError(.userCancelled))
                } catch {
                    try? fm.removeItem(at: tempURL)
                    completionHandler(error)
                }
                return
            }
        }

        do {
            try runWithPassphraseRetry { pwd in
                try ArchiveEngine.extract(archiveURL: self.archiveURL, node: node, to: url, passphrase: pwd)
            }
            completionHandler(nil)
        } catch is ExtractionCancelledError {
            try? fm.removeItem(at: url)
            completionHandler(CocoaError(.userCancelled))
        } catch {
            try? fm.removeItem(at: url)
            completionHandler(error)
        }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        dragQueue
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard ArchiveEngine.isZipArchive(url: archiveURL),
              info.draggingSource as? NSOutlineView !== outlineView else {
            return []
        }
        if let node = item as? ArchiveNode {
            if node.isDirectory && !node.isAppBundle {
                outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            } else {
                // Dropping onto a file targets its parent folder (or root)
                let parent = outlineView.parent(forItem: node)
                outlineView.setDropItem(parent, dropChildIndex: NSOutlineViewDropOnItemIndex)
            }
        } else {
            outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard ArchiveEngine.isZipArchive(url: archiveURL),
              let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        let targetParentPath: String
        if let folderNode = item as? ArchiveNode, folderNode.isDirectory && !folderNode.isAppBundle {
            targetParentPath = folderNode.fullPath
        } else {
            targetParentPath = ""
        }
        stageAdditions(urls, intoParentPath: targetParentPath)
        return true
    }

    // MARK: - NSOutlineViewDataSource & Delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ArchiveNode else { return displayedRootNodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? ArchiveNode else { return displayedRootNodes[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? ArchiveNode else { return false }
        return node.isDirectory && !node.isAppBundle && !node.children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = outlineView.sortDescriptors.first,
              let keyStr = descriptor.key,
              let key = SortKey(rawValue: keyStr) else { return }
        sortKey = key
        sortAscending = descriptor.ascending
        sortNodes(&displayedRootNodes)
        outlineView.reloadData()
    }

    private var isAdjustingColumns = false

    func outlineViewColumnDidResize(_ notification: Notification) {
        guard !isAdjustingColumns else { return }
        let cols = outlineView.tableColumns
        guard cols.count == 5 else { return }
        isAdjustingColumns = true
        defer { isAdjustingColumns = false }

        let actionCol = cols[4]
        actionCol.width = 72
        let spacing = outlineView.intercellSpacing.width * CGFloat(cols.count)
        let otherWidth = cols[1].width + cols[2].width + cols[3].width + actionCol.width + spacing
        let available = scrollView.contentSize.width
        if available > 0 {
            cols[0].width = max(cols[0].minWidth, available - otherWidth)
        }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateSelectionButtons()
        refreshQuickLookIfVisible()
        let visibleRange = outlineView.rows(in: outlineView.visibleRect)
        guard visibleRange.length > 0 else { return }
        for row in visibleRange.location..<(visibleRange.location + visibleRange.length) {
            updateActionButtonVisibility(forRow: row)
        }
    }

    private func updateActionButtonVisibility(forRow row: Int) {
        guard row >= 0, row < outlineView.numberOfRows else { return }
        let colIdx = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.action.rawValue))
        guard colIdx >= 0,
              let cell = outlineView.view(atColumn: colIdx, row: row, makeIfNecessary: false) as? NeoActionCellView else { return }
        cell.setActionVisible(row == outlineView.hoveredRow)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let column = tableColumn, let node = item as? ArchiveNode else { return nil }
        let id = column.identifier

        if id.rawValue == SortKey.action.rawValue {
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NeoActionCellView ?? {
                let c = NeoActionCellView()
                c.identifier = id
                return c
            }()
            cell.node = node
            cell.resetButtonTitle()
            cell.onExtract = { [weak self] targetNode, btn in
                self?.quickExtractNode(targetNode, button: btn)
            }
            let row = outlineView.row(forItem: item)
            cell.setActionVisible(row >= 0 && row == self.outlineView.hoveredRow)
            return cell
        }

        if id.rawValue == SortKey.name.rawValue {
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NeoTableCellView ?? makeNameCell(identifier: id)
            cell.imageView?.image = iconForNode(node)
            cell.textField?.stringValue = node.isEncrypted ? "🔒 \(node.name)" : node.name
            cell.textField?.toolTip = node.fullPath
            cell.updateTextColor()
            return cell
        }

        let isSize = (id.rawValue == SortKey.size.rawValue)
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NeoTableCellView ?? makeTextCell(identifier: id, alignment: isSize ? .right : .left)
        switch id.rawValue {
        case SortKey.date.rawValue:
            cell.textField?.stringValue = node.modifiedDate.map { dateFormatter.string(from: $0) } ?? "--"
        case SortKey.size.rawValue:
            cell.textField?.stringValue = (node.isDirectory && !node.isAppBundle && node.size == 0 && node.children.isEmpty)
                ? "--" : byteFormatter.string(fromByteCount: node.size)
        case SortKey.kind.rawValue:
            cell.textField?.stringValue = node.kindDescription
        default:
            break
        }
        cell.updateTextColor()
        return cell
    }

    private func iconForNode(_ node: ArchiveNode) -> NSImage {
        if node.isAppBundle { return NSWorkspace.shared.icon(for: .applicationBundle) }
        if node.isDirectory { return NSWorkspace.shared.icon(for: .folder) }
        let ext = (node.name as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let ut = UTType(filenameExtension: ext) { return NSWorkspace.shared.icon(for: ut) }
        return NSWorkspace.shared.icon(for: .data)
    }

    private func makeNameCell(identifier: NSUserInterfaceItemIdentifier) -> NeoTableCellView {
        let cell = NeoTableCellView()
        cell.identifier = identifier
        cell.isPrimary = true

        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.imageScaling = .scaleProportionallyDown

        let tf = NSTextField(labelWithString: "")
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        tf.textColor = NeoColors.primaryText
        tf.lineBreakMode = .byTruncatingMiddle

        cell.addSubview(iv)
        cell.addSubview(tf)
        cell.imageView = iv
        cell.textField = tf

        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 18),
            iv.heightAnchor.constraint(equalToConstant: 18),
            tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func makeTextCell(identifier: NSUserInterfaceItemIdentifier, alignment: NSTextAlignment) -> NeoTableCellView {
        let cell = NeoTableCellView()
        cell.identifier = identifier
        cell.isPrimary = false

        let tf = NSTextField(labelWithString: "")
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        tf.textColor = NeoColors.secondaryText
        tf.alignment = alignment
        tf.lineBreakMode = .byTruncatingTail

        cell.addSubview(tf)
        cell.textField = tf

        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
