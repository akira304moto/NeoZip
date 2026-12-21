import AppKit
import QuickLookUI
import UniformTypeIdentifiers

final class ArchiveWindowController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, NSFilePromiseProviderDelegate, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSMenuItemValidation {

    let archiveURL: URL
    var onClose: ((ArchiveWindowController) -> Void)?

    private let isEphemeralArchive: Bool
    private var retainedArchiveDir: URL?
    private var retainedArchiveURL: URL?
    private var archiveBookmarkData: Data?

    private let tempLock = NSLock()
    private var quickLookItems: [URL] = []
    private var quickLookCache: [String: URL] = [:]
    private var quickLookGeneration: UInt64 = 0
    private var tempExtractionDir: URL?

    private var passphrase: String?
    private var archiveHasEncryptedEntries = false
    private var archiveIsMetadataEncrypted = false
    private var didPromptMetadataPassword = false
    private var allRootNodes: [ArchiveNode] = []
    private var displayedRootNodes: [ArchiveNode] = []
    private var sortKey: ArchiveSortKey = .name
    private var sortAscending: Bool = true
    private let buttonResetTracker = ButtonResetTracker()
    private var filterWorkItem: DispatchWorkItem?
    private var isSaving = false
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
    private let addButton = NSButton(title: ArchiveLocalization.isChinese ? " 添加…" : " Add…", target: nil, action: nil)
    private let deleteButton = NSButton(title: ArchiveLocalization.isChinese ? " 删除" : " Delete", target: nil, action: nil)
    private let saveButton = NSButton(title: ArchiveLocalization.isChinese ? " 保存" : " Save", target: nil, action: nil)
    private let encryptionButton = NSButton(title: ArchiveLocalization.isChinese ? " 加密设置" : " Encryption", target: nil, action: nil)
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

    private var dragConflictPrompter: ExtractionConflictPrompter?
    private let toastPresenter = NeoToastPresenter()

    private let dragQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.local.NeoZip.drag"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 1
        return q
    }()

    init(archiveURL: URL) {
        self.archiveURL = archiveURL
        let parentDir = archiveURL.deletingLastPathComponent()
        self.isEphemeralArchive = Self.isEphemeralDirectory(parentDir)
        self.archiveBookmarkData = try? archiveURL.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if self.isEphemeralArchive {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("NeoZip-Retained-\(UUID().uuidString)", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                switch ArchiveFormats.resolveSplitVolumes(for: archiveURL) {
                case .splitSet(let firstVol, let volumes):
                    var allCopied = true
                    for vol in volumes {
                        let dest = dir.appendingPathComponent(vol.lastPathComponent)
                        if (try? FileManager.default.copyItem(at: vol, to: dest)) == nil {
                            allCopied = false
                            break
                        }
                    }
                    if allCopied {
                        self.retainedArchiveDir = dir
                        self.retainedArchiveURL = dir.appendingPathComponent(firstVol.lastPathComponent)
                    } else {
                        try? FileManager.default.removeItem(at: dir)
                    }
                case .singleFile, .missingVolumes:
                    let copyURL = dir.appendingPathComponent(archiveURL.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: archiveURL, to: copyURL)) != nil {
                        self.retainedArchiveDir = dir
                        self.retainedArchiveURL = copyURL
                    } else {
                        try? FileManager.default.removeItem(at: dir)
                    }
                }
            }
        }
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

    private static func isEphemeralDirectory(_ dir: URL) -> Bool {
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

    private func readableArchiveURL() -> URL {
        tempLock.lock()
        let retained = retainedArchiveURL
        tempLock.unlock()
        if let retained, FileManager.default.fileExists(atPath: retained.path) {
            return retained
        }
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            return archiveURL
        }
        if let data = archiveBookmarkData {
            var isStale = false
            if let resolved = try? URL(
                resolvingBookmarkData: data,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: resolved.path) {
                return resolved
            }
        }
        return archiveURL
    }

    private func refreshRetainedArchiveIfNeeded() {
        tempLock.lock()
        let retained = retainedArchiveURL
        tempLock.unlock()
        guard let retained, FileManager.default.fileExists(atPath: archiveURL.path) else { return }
        try? FileManager.default.removeItem(at: retained)
        try? FileManager.default.copyItem(at: archiveURL, to: retained)
    }

    private func shouldPromptForDestinationDirectory() -> Bool {
        if isEphemeralArchive { return true }
        let parentDir = archiveURL.deletingLastPathComponent()
        return !FileManager.default.fileExists(atPath: parentDir.path)
    }

    private func defaultPanelDirectory() -> URL {
        if shouldPromptForDestinationDirectory() {
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
        }
        return archiveURL.deletingLastPathComponent()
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

    deinit {
        filterWorkItem?.cancel()
        buttonResetTracker.cancelAll()
        cleanupTempExtractionDir()
    }

    private func cleanupTempExtractionDir() {
        tempLock.lock()
        let dir = tempExtractionDir
        tempExtractionDir = nil
        let retainedDir = retainedArchiveDir
        retainedArchiveDir = nil
        retainedArchiveURL = nil
        quickLookCache.removeAll()
        tempLock.unlock()
        if let dir {
            try? FileManager.default.removeItem(at: dir)
        }
        if let retainedDir {
            try? FileManager.default.removeItem(at: retainedDir)
        }
    }

    func windowWillClose(_ notification: Notification) {
        filterWorkItem?.cancel()
        buttonResetTracker.cancelAll()
        cleanupTempExtractionDir()
        onClose?(self)
    }

    private func setupUI(in root: NSView) {
        setupTopBar(in: root)
        setupOutlineView(in: root)
        setupContextMenu()
        setupStatusBar(in: root)
        setupEmptyView(in: root)
        layoutUI(in: root)
    }

    private func applyTopBarIcon(_ button: NSButton, symbolName: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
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
        applyTopBarIcon(addButton, symbolName: "plus")
        addButton.isHidden = !isZip
        addButton.target = self
        addButton.action = #selector(addFilesAction)

        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.bezelStyle = .rounded
        deleteButton.controlSize = .large
        deleteButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        applyTopBarIcon(deleteButton, symbolName: "trash")
        deleteButton.isHidden = !isZip
        deleteButton.isEnabled = false
        deleteButton.target = self
        deleteButton.action = #selector(deleteSelectedAction)

        saveButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.bezelStyle = .rounded
        saveButton.controlSize = .large
        saveButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        saveButton.bezelColor = .controlAccentColor
        applyTopBarIcon(saveButton, symbolName: "checkmark")
        saveButton.isHidden = true
        saveButton.target = self
        saveButton.action = #selector(saveChangesAction)

        encryptionButton.translatesAutoresizingMaskIntoConstraints = false
        encryptionButton.bezelStyle = .rounded
        encryptionButton.controlSize = .large
        encryptionButton.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        applyTopBarIcon(encryptionButton, symbolName: "lock")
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

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.name.rawValue))
        nameCol.title = ArchiveLocalization.nameColumn
        nameCol.width = 534
        nameCol.minWidth = 240
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: ArchiveSortKey.name.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.date.rawValue))
        dateCol.title = ArchiveLocalization.dateColumn
        dateCol.width = 118
        dateCol.minWidth = 114
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: ArchiveSortKey.date.rawValue, ascending: false)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.size.rawValue))
        sizeCol.title = ArchiveLocalization.sizeColumn
        sizeCol.width = 66
        sizeCol.minWidth = 60
        sizeCol.headerCell.alignment = .left
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: ArchiveSortKey.size.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.kind.rawValue))
        kindCol.title = ArchiveLocalization.kindColumn
        kindCol.width = 86
        kindCol.minWidth = 72
        kindCol.resizingMask = []
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: ArchiveSortKey.kind.rawValue, ascending: true)

        let actionCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.action.rawValue))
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

    private func layoutUI(in root: NSView) {
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 48),

            addButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 10),
            addButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            addButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 108),

            deleteButton.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 8),
            deleteButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            deleteButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 108),

            saveButton.leadingAnchor.constraint(equalTo: deleteButton.trailingAnchor, constant: 8),
            saveButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 108),

            encryptionButton.trailingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -8),
            encryptionButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            encryptionButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 108),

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
            emptyContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    // MARK: - Loading

    func reloadArchive() {
        let url = readableArchiveURL()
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
        applyTopBarIcon(encryptionButton, symbolName: result.hasEncryptedEntries ? "lock.fill" : "lock")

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
            folderCount: result.folderCount,
            volumeCount: result.volumeCount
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

        if !buttonResetTracker.contains(key: buttonKey(for: extractSelectedButton)) {
            extractSelectedButton.attributedTitle = NSAttributedString(string: "")
            extractSelectedButton.title = hasSelection
                ? (isCN ? "提取选中 ↵" : "Extract ↵")
                : (isCN ? "提取选中" : "Extract Selected")
            extractSelectedButton.bezelColor = hasSelection ? .controlAccentColor : nil
        }

        if !buttonResetTracker.contains(key: buttonKey(for: extractAllButton)) {
            extractAllButton.attributedTitle = NSAttributedString(string: "")
            extractAllButton.title = hasSelection
                ? (isCN ? "全部提取" : "Extract All")
                : (isCN ? "全部提取 ↵" : "Extract All ↵")
            extractAllButton.bezelColor = hasSelection ? nil : .controlAccentColor
        }
    }

    private func handleReturnKeyAction() {
        guard !allRootNodes.isEmpty else { return }
        if !outlineView.selectedRowIndexes.isEmpty {
            extractSelectedDirectly(nil)
        } else {
            extractAllDirectly(nil)
        }
    }

    // MARK: - Search & Sort

    func controlTextDidChange(_ obj: Notification) {
        filterWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.applyFilterAndSort()
            if !self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.outlineView.expandItem(nil, expandChildren: true)
            }
        }
        filterWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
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
                        size: node.size, modifiedDate: node.modifiedDate, isEncrypted: node.isEncrypted,
                        isSymlink: node.isSymlink, isHardlink: node.isHardlink,
                        symlinkTarget: node.symlinkTarget, hardlinkTarget: node.hardlinkTarget,
                        posixPermissions: node.posixPermissions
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
        nodes = ArchiveBrowserHelpers.sortedNodes(nodes, by: sortKey, ascending: sortAscending)
        for idx in nodes.indices where nodes[idx].isDirectory {
            sortNodes(&nodes[idx].children)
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
            archiveURL: readableArchiveURL(),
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
        let url = readableArchiveURL()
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
                self.refreshRetainedArchiveIfNeeded()
                DispatchQueue.main.async {
                    self.passphrase = newPwd
                    self.tempLock.lock()
                    self.quickLookCache.removeAll()
                    self.tempLock.unlock()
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
                self.refreshRetainedArchiveIfNeeded()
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
        nodes.map { $0.deepCopy() }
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
        guard hasUnsavedChanges, !isSaving else {
            completion?(true)
            return
        }
        isSaving = true
        let zipURL = archiveURL
        let additions = pendingAdditions
        let deletions = pendingDeletions
        let needsEncryptionPassword = !additions.isEmpty && (archiveHasEncryptedEntries || archiveIsMetadataEncrypted)
        saveButton.isEnabled = false
        saveButton.title = ArchiveLocalization.isChinese ? " 保存中…" : " Saving…"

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
                            self.isSaving = false
                            self.saveButton.title = ArchiveLocalization.isChinese ? " 保存" : " Save"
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
                self.refreshRetainedArchiveIfNeeded()
                DispatchQueue.main.async {
                    self.isSaving = false
                    self.pendingAdditions.removeAll()
                    self.pendingDeletions.removeAll()
                    self.archiveUndoManager.removeAllActions()
                    self.saveButton.title = ArchiveLocalization.isChinese ? " 保存" : " Save"
                    self.saveButton.isEnabled = true
                    self.updateDirtyState()
                    self.reloadArchive()
                    completion?(true)
                }
            } catch {
                DispatchQueue.main.async {
                    self.isSaving = false
                    self.saveButton.title = ArchiveLocalization.isChinese ? " 保存" : " Save"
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
        DispatchQueue.global(qos: .userInitiated).async {
            let built: [(url: URL, node: ArchiveNode)] = urls.map { url in
                (url, self.buildLocalArchiveNode(from: url, parentPath: parentPath))
            }
            DispatchQueue.main.async {
                let before = self.captureSnapshot()
                for item in built {
                    self.pendingAdditions.removeAll { existing in
                        let exPath = existing.targetParentPath.isEmpty
                            ? existing.sourceURL.lastPathComponent
                            : "\(existing.targetParentPath)/\(existing.sourceURL.lastPathComponent)"
                        return exPath == item.node.fullPath
                    }
                    self.pendingAdditions.append((sourceURL: item.url, targetParentPath: parentPath))
                    self.insertStagedNode(item.node, intoParentPath: parentPath)
                }
                self.recomputeDirectorySizes(&self.allRootNodes)
                let after = self.captureSnapshot()
                self.registerUndo(from: before, to: after, actionName: ArchiveLocalization.isChinese ? "添加" : "Add")
                self.applyFilterAndSort()
                if !parentPath.isEmpty, let parentNode = self.findNode(fullPath: parentPath, in: self.displayedRootNodes) {
                    self.outlineView.expandItem(parentNode)
                }
                self.updateDirtyState()
            }
        }
    }

    private func buildLocalArchiveNode(from url: URL, parentPath: String) -> ArchiveNode {
        let fm = FileManager.default
        let name = url.lastPathComponent
        let fullPath = parentPath.isEmpty ? name : "\(parentPath)/\(name)"

        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            return ArchiveNode(name: name, fullPath: fullPath, isDirectory: false)
        }
        let ftype = st.st_mode & S_IFMT
        let isSymlink = (ftype == S_IFLNK)
        let isDir = !isSymlink && (ftype == S_IFDIR)
        let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
        let size = (isDir || isSymlink) ? 0 : Int64(st.st_size)

        let node = ArchiveNode(
            name: name,
            fullPath: fullPath,
            isDirectory: isDir,
            size: size,
            modifiedDate: mtime,
            isSymlink: isSymlink
        )
        if isDir, let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            var total: Int64 = 0
            for childURL in items where childURL.lastPathComponent != ".DS_Store" {
                let child = buildLocalArchiveNode(from: childURL, parentPath: fullPath)
                node.children.append(child)
                total += child.size
            }
            node.size = total
        }
        return node
    }

    private func recomputeDirectorySizes(_ nodes: inout [ArchiveNode]) {
        for idx in nodes.indices where nodes[idx].isDirectory {
            recomputeDirectorySizes(&nodes[idx].children)
            nodes[idx].size = nodes[idx].children.reduce(Int64(0)) { $0 + $1.size }
        }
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
        let nodes = ArchiveBrowserHelpers.deduplicatedSelection(targetNodesForAction())
        guard !nodes.isEmpty else { return }

        let before = captureSnapshot()
        let targetPaths = Set(nodes.map { $0.fullPath })
        for node in nodes {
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
        recomputeDirectorySizes(&allRootNodes)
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

    private func currentTempExtractionDir() -> URL {
        tempLock.lock()
        defer { tempLock.unlock() }
        if let existing = tempExtractionDir {
            return existing
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NeoZip-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempExtractionDir = dir
        return dir
    }

    private func extractToTemp(_ node: ArchiveNode) throws -> URL {
        let baseDir = currentTempExtractionDir()
        let itemDir = baseDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
        let dest = itemDir.appendingPathComponent(node.name)
        let sourceURL = readableArchiveURL()
        do {
            try runWithPassphraseRetry { pwd in
                try ArchiveEngine.extract(archiveURL: sourceURL, node: node, to: dest, passphrase: pwd)
            }
            return dest
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    private func buttonKey(for button: NSButton, nodePath: String? = nil) -> String {
        if let nodePath { return "row:\(nodePath)" }
        return "btn:\(ObjectIdentifier(button).hashValue)"
    }

    private func cancelButtonReset(for button: NSButton, nodePath: String? = nil) {
        buttonResetTracker.cancel(key: buttonKey(for: button, nodePath: nodePath))
    }

    private func showExtractedSuccess(on button: NSButton, nodePath: String? = nil, originalTitle: String, restoreBezelColor: NSColor? = nil, restoreEnabled: @escaping () -> Bool) {
        let key = buttonKey(for: button, nodePath: nodePath)
        buttonResetTracker.cancel(key: key)
        let doneText = ArchiveLocalization.isChinese ? "✓ 已提取" : "✓ Done"
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white,
            .font: button.font ?? NSFont.systemFont(ofSize: 13, weight: .medium)
        ]
        button.isEnabled = true
        button.bezelColor = .systemGreen
        button.attributedTitle = NSAttributedString(string: doneText, attributes: attrs)
        buttonResetTracker.schedule(key: key, delay: 1.5) { [weak button] in
            guard let button else { return }
            button.attributedTitle = NSAttributedString(string: "")
            button.title = originalTitle
            button.bezelColor = restoreBezelColor
            button.isEnabled = restoreEnabled()
        }
    }

    @objc func copy(_ sender: Any?) {
        copySelectedItems(sender)
    }

    @objc func menuExtractAll(_ sender: Any?) {
        extractAllDirectly(sender)
    }

    @objc func menuExtractSelected(_ sender: Any?) {
        extractSelectedWithPanel(sender)
    }

    @objc private func copySelectedItems(_ sender: Any?) {
        let nodes = ArchiveBrowserHelpers.deduplicatedSelection(targetNodesForAction())
        guard !nodes.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let batchDir = self.currentTempExtractionDir().appendingPathComponent(UUID().uuidString, isDirectory: true)
            let urls: [URL]
            let sourceURL = self.readableArchiveURL()
            do {
                urls = try self.runWithPassphraseRetry { pwd in
                    try ArchiveEngine.extractNodes(archiveURL: sourceURL, nodes: nodes, destinationDir: batchDir, passphrase: pwd)
                }
            } catch is ExtractionCancelledError {
                try? FileManager.default.removeItem(at: batchDir)
                return
            } catch {
                try? FileManager.default.removeItem(at: batchDir)
                return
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
        if shouldPromptForDestinationDirectory() {
            extractNodesWithPanel(selected, feedbackButton: extractSelectedButton, originalTitle: ArchiveLocalization.isChinese ? "提取选中" : "Extract Selected")
            return
        }
        let sameDir = archiveURL.deletingLastPathComponent()
        extractNodes(selected, into: sameDir, feedbackButton: extractSelectedButton, originalTitle: ArchiveLocalization.isChinese ? "提取选中" : "Extract Selected")
    }

    private func extractNodes(_ selected: [ArchiveNode], into destinationDir: URL, feedbackButton: NSButton?, nodePath: String? = nil, originalTitle: String) {
        if let btn = feedbackButton {
            cancelButtonReset(for: btn, nodePath: nodePath)
            if nodePath != nil { btn.bezelColor = nil }
            btn.attributedTitle = NSAttributedString(string: "")
            btn.isEnabled = false
            btn.title = ArchiveLocalization.isChinese ? "提取中…" : "…"
        }

        let sourceURL = readableArchiveURL()
        let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: selected.count > 1)
        DispatchQueue.global(qos: .userInitiated).async {
            var extractedAny = false
            do {
                for node in selected {
                    let extracted = try self.runWithPassphraseRetry { pwd in
                        try ArchiveEngine.extractNodeSmart(
                            archiveURL: sourceURL,
                            node: node,
                            into: destinationDir,
                            passphrase: pwd,
                            onConflict: prompter.resolveConflict
                        )
                    }
                    if extracted != nil {
                        extractedAny = true
                    }
                }
                DispatchQueue.main.async {
                    guard let btn = feedbackButton else { return }
                    if extractedAny {
                        self.showExtractedSuccess(on: btn, nodePath: nodePath, originalTitle: originalTitle) {
                            if nodePath == nil {
                                self.updateExtractButtonsForSelection()
                                return !self.outlineView.selectedRowIndexes.isEmpty
                            }
                            return true
                        }
                    } else if nodePath == nil {
                        self.updateExtractButtonsForSelection()
                    } else {
                        btn.title = originalTitle
                        btn.isEnabled = true
                    }
                }
            } catch is ExtractionCancelledError {
                DispatchQueue.main.async {
                    if nodePath == nil {
                        self.updateExtractButtonsForSelection()
                    } else if let btn = feedbackButton {
                        btn.title = originalTitle
                        btn.isEnabled = true
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    if nodePath == nil {
                        self.updateExtractButtonsForSelection()
                    } else if let btn = feedbackButton {
                        btn.title = originalTitle
                        btn.isEnabled = true
                    }
                    self.showErrorAlert(error)
                }
            }
        }
    }

    private func extractNodesWithPanel(_ nodes: [ArchiveNode], feedbackButton: NSButton? = nil, nodePath: String? = nil, originalTitle: String = "") {
        guard !nodes.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = defaultPanelDirectory()
        panel.prompt = ArchiveLocalization.isChinese ? "提取到此处" : "Extract Here"

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destDir = panel.url else { return }
            self.extractNodes(nodes, into: destDir, feedbackButton: feedbackButton, nodePath: nodePath, originalTitle: originalTitle)
        }
        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }

    @objc private func extractAllDirectly(_ sender: Any?) {
        guard !allRootNodes.isEmpty else { return }
        if shouldPromptForDestinationDirectory() {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.directoryURL = defaultPanelDirectory()
            panel.prompt = ArchiveLocalization.isChinese ? "提取到此处" : "Extract Here"
            let handler: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let destDir = panel.url else { return }
                self.extractAll(into: destDir)
            }
            if let win = window {
                panel.beginSheetModal(for: win, completionHandler: handler)
            } else {
                panel.begin(completionHandler: handler)
            }
            return
        }
        extractAll(into: archiveURL.deletingLastPathComponent())
    }

    private func extractAll(into destinationDir: URL) {
        let originalTitle = ArchiveLocalization.isChinese ? "全部提取" : "Extract All"
        cancelButtonReset(for: extractAllButton)
        extractAllButton.attributedTitle = NSAttributedString(string: "")
        extractAllButton.isEnabled = false
        extractAllButton.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let sourceURL = readableArchiveURL()
        let prompter = ExtractionConflictPrompter(window: self.window, allowMultiple: false)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extracted = try self.runWithPassphraseRetry { pwd in
                    try ArchiveEngine.extractAllSmart(
                        archiveURL: sourceURL,
                        into: destinationDir,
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
        extractNodesWithPanel(nodes)
    }

    private func quickExtractNode(_ node: ArchiveNode, button: NSButton) {
        let originalTitle = ArchiveLocalization.isChinese ? "提取" : "Extract"
        if shouldPromptForDestinationDirectory() {
            extractNodesWithPanel([node], feedbackButton: button, nodePath: node.fullPath, originalTitle: originalTitle)
            return
        }
        extractNodes([node], into: archiveURL.deletingLastPathComponent(), feedbackButton: button, nodePath: node.fullPath, originalTitle: originalTitle)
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

        quickLookGeneration &+= 1
        let gen = quickLookGeneration

        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for node in nodes {
                self.tempLock.lock()
                let cached = self.quickLookCache[node.fullPath]
                self.tempLock.unlock()
                if let cached, FileManager.default.fileExists(atPath: cached.path) {
                    urls.append(cached)
                } else {
                    do {
                        let extracted = try self.extractToTemp(node)
                        self.tempLock.lock()
                        self.quickLookCache[node.fullPath] = extracted
                        self.tempLock.unlock()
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
                guard self.quickLookGeneration == gen else { return }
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

    private func showErrorAlert(_ error: Error) {
        let isCN = ArchiveLocalization.isChinese
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = isCN ? "操作失败" : "Operation Failed"
        let rawMsg = error.localizedDescription
        if rawMsg.hasPrefix("Failed to open") && !FileManager.default.fileExists(atPath: readableArchiveURL().path) {
            alert.informativeText = isCN
                ? "无法读取原压缩包「\(archiveURL.lastPathComponent)」，该文件可能已被移动、删除，或所在临时目录已被清理。"
                : "Unable to open \"\(archiveURL.lastPathComponent)\". The archive may have been moved, deleted, or its temporary folder was cleaned up."
        } else {
            alert.informativeText = rawMsg
        }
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
        Self.isEphemeralDirectory(dir)
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let node = filePromiseProvider.userInfo as? ArchiveNode else {
            completionHandler(NSError(domain: "NeoZip", code: 1))
            return
        }
        let sourceURL = readableArchiveURL()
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
                        try ArchiveEngine.extract(archiveURL: sourceURL, node: node, to: targetURL, passphrase: pwd)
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
                do {
                    let stageRoot = try ArchiveEngine.makeStagingDirectory(appropriateFor: desiredURL)
                    defer { try? fm.removeItem(at: stageRoot) }
                    let tempURL = stageRoot.appendingPathComponent(node.name)
                    try runWithPassphraseRetry { pwd in
                        try ArchiveEngine.extract(archiveURL: sourceURL, node: node, to: tempURL, passphrase: pwd)
                    }
                    try ArchiveEngine.replaceItemSafely(at: desiredURL, with: tempURL)
                    // If Finder asked for a renamed URL (e.g. "foo 2.html"), report userCancelled so Finder
                    // does not look for the non-existent renamed file and pop up "找不到该文件".
                    if url.standardizedFileURL != desiredURL.standardizedFileURL {
                        completionHandler(CocoaError(.userCancelled))
                    } else {
                        completionHandler(nil)
                    }
                } catch is ExtractionCancelledError {
                    completionHandler(CocoaError(.userCancelled))
                } catch {
                    completionHandler(error)
                }
                return
            }
        }

        let existedBefore = fm.fileExists(atPath: url.path)
        do {
            try runWithPassphraseRetry { pwd in
                try ArchiveEngine.extract(archiveURL: sourceURL, node: node, to: url, passphrase: pwd)
            }
            completionHandler(nil)
        } catch is ExtractionCancelledError {
            if !existedBefore { try? fm.removeItem(at: url) }
            completionHandler(CocoaError(.userCancelled))
        } catch {
            if !existedBefore { try? fm.removeItem(at: url) }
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
              let key = ArchiveSortKey(rawValue: keyStr) else { return }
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
        let colIdx = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(ArchiveSortKey.action.rawValue))
        guard colIdx >= 0,
              let cell = outlineView.view(atColumn: colIdx, row: row, makeIfNecessary: false) as? NeoActionCellView else { return }
        cell.setActionVisible(row == outlineView.hoveredRow)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let column = tableColumn, let node = item as? ArchiveNode else { return nil }
        let id = column.identifier

        if id.rawValue == ArchiveSortKey.action.rawValue {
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

        if id.rawValue == ArchiveSortKey.name.rawValue {
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NeoTableCellView ?? makeNameCell(identifier: id)
            cell.imageView?.image = ArchiveIconCache.icon(for: node)
            cell.textField?.stringValue = node.isEncrypted ? "🔒 \(node.name)" : node.name
            cell.textField?.toolTip = node.fullPath
            cell.updateTextColor()
            return cell
        }

        let isSize = (id.rawValue == ArchiveSortKey.size.rawValue)
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NeoTableCellView ?? makeTextCell(identifier: id, alignment: isSize ? .right : .left)
        switch id.rawValue {
        case ArchiveSortKey.date.rawValue:
            cell.textField?.stringValue = node.modifiedDate.map { ArchiveFormatters.formatDate($0) } ?? "--"
        case ArchiveSortKey.size.rawValue:
            cell.textField?.stringValue = (node.isDirectory && !node.isAppBundle && node.size == 0 && node.children.isEmpty)
                ? "--" : ArchiveFormatters.formatBytes(node.size)
        case ArchiveSortKey.kind.rawValue:
            cell.textField?.stringValue = node.kindDescription
        default:
            break
        }
        cell.updateTextColor()
        return cell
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
        tf.isEditable = false
        tf.isSelectable = false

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
        tf.isEditable = false
        tf.isSelectable = false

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
