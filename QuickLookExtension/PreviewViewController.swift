import AppKit
import PDFKit
import QuickLookUI
import UniformTypeIdentifiers

private enum QLPreviewColors {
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

private final class QLTableCellView: NSTableCellView {
    var isPrimary: Bool = true

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }

    func updateTextColor() {
        if backgroundStyle == .emphasized {
            textField?.textColor = .white
        } else {
            textField?.textColor = isPrimary ? QLPreviewColors.primaryText : QLPreviewColors.secondaryText
        }
    }
}

private final class QLActionCellView: NSTableCellView {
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

private final class QLOutlineView: NSOutlineView {
    var onCopy: (() -> Void)?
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

    @objc func copy(_ sender: Any?) {
        onCopy?()
    }
}

@objc(NeoZipQLPreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    private var archiveURL: URL?
    private var rootNodes: [ArchiveNode] = []
    private var sortKey: SortKey = .name
    private var sortAscending: Bool = true
    private var tempExtractionDir: URL?
    private var previewedNode: ArchiveNode?
    private var buttonResetWorkItems: [ObjectIdentifier: DispatchWorkItem] = [:]
    private var baseSummaryAttributed: NSAttributedString = NSAttributedString()
    private var archiveTotalItems: Int = 0
    private var archiveFileSize: Int64 = 0
    private var iconCache: [String: NSImage] = [:]
    private let toastPresenter = NeoToastPresenter()

    private let scrollView = NSScrollView()
    private let outlineView = QLOutlineView()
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
    private let previewExtractButton = NSButton(title: ArchiveLocalization.isChinese ? "提取…" : "Extract…", target: nil, action: nil)
    private let previewDivider = NSBox()
    private let previewContentHost = NSView()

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

    private func cleanupStaleTempDirs() {
        let tmp = FileManager.default.temporaryDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        ) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for item in items where item.lastPathComponent.hasPrefix("NeoZipQL-") {
            if let values = try? item.resourceValues(forKeys: [.contentModificationDateKey]),
               let mtime = values.contentModificationDate, mtime < cutoff {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    override func loadView() {
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        self.view = rootView
        self.preferredContentSize = NSSize(width: 900, height: 640)

        setupOutlineView()
        setupContextMenu()
        setupStatusBar()
        setupEmptyView()
        setupPreviewOverlay()
        layoutUI()
    }

    private func setupOutlineView() {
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
        outlineView.onCopy = { [weak self] in self?.copySelectedItems(nil) }
        outlineView.onHoverRowChanged = { [weak self] oldRow, newRow in
            self?.updateActionButtonVisibility(forRow: oldRow)
            self?.updateActionButtonVisibility(forRow: newRow)
        }

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
        nameCol.title = ArchiveLocalization.nameColumn
        nameCol.width = 520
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
        actionCol.resizingMask = []

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(dateCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(kindCol)
        outlineView.addTableColumn(actionCol)
        outlineView.outlineTableColumn = nameCol

        scrollView.documentView = outlineView
        view.addSubview(scrollView)
    }

    private func setupContextMenu() {
        let menu = NSMenu()
        let openItem = NSMenuItem(
            title: ArchiveLocalization.isChinese ? "预览文件" : "Preview File",
            action: #selector(openSelectedItems(_:)),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let copyItem = NSMenuItem(
            title: ArchiveLocalization.isChinese ? "拷贝文件" : "Copy File",
            action: #selector(copySelectedItems(_:)),
            keyEquivalent: "c"
        )
        copyItem.target = self
        menu.addItem(copyItem)

        let extractItem = NSMenuItem(
            title: ArchiveLocalization.isChinese ? "提取到…" : "Extract To…",
            action: #selector(extractSelectedItems(_:)),
            keyEquivalent: ""
        )
        extractItem.target = self
        menu.addItem(extractItem)

        outlineView.menu = menu
    }

    private func setupStatusBar() {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.material = .headerView
        statusBar.blendingMode = .withinWindow
        statusBar.state = .followsWindowActiveState

        statusDivider.translatesAutoresizingMaskIntoConstraints = false
        statusDivider.boxType = .separator

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        statusLabel.textColor = QLPreviewColors.secondaryText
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
        view.addSubview(statusBar)
    }

    private func setupEmptyView() {
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.isHidden = true

        emptyIconView.translatesAutoresizingMaskIntoConstraints = false
        emptyIconView.imageScaling = .scaleProportionallyUpOrDown
        emptyIconView.contentTintColor = .secondaryLabelColor

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        emptyLabel.textColor = QLPreviewColors.primaryText
        emptyLabel.alignment = .center

        emptyContainer.addSubview(emptyIconView)
        emptyContainer.addSubview(emptyLabel)
        view.addSubview(emptyContainer)

        NSLayoutConstraint.activate([
            emptyIconView.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyIconView.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor, constant: -24),
            emptyIconView.widthAnchor.constraint(equalToConstant: 40),
            emptyIconView.heightAnchor.constraint(equalToConstant: 40),

            emptyLabel.topAnchor.constraint(equalTo: emptyIconView.bottomAnchor, constant: 10),
            emptyLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: emptyContainer.widthAnchor, constant: -60)
        ])
    }

    private func setupPreviewOverlay() {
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
        previewTitleLabel.textColor = QLPreviewColors.primaryText
        previewTitleLabel.alignment = .center
        previewTitleLabel.lineBreakMode = .byTruncatingMiddle

        previewExtractButton.translatesAutoresizingMaskIntoConstraints = false
        previewExtractButton.bezelStyle = .rounded
        previewExtractButton.controlSize = .regular
        previewExtractButton.font = NSFont.systemFont(ofSize: 13)
        previewExtractButton.target = self
        previewExtractButton.action = #selector(extractPreviewedNode)

        previewDivider.translatesAutoresizingMaskIntoConstraints = false
        previewDivider.boxType = .separator

        previewContentHost.translatesAutoresizingMaskIntoConstraints = false

        previewTopBar.addSubview(previewBackButton)
        previewTopBar.addSubview(previewTitleLabel)
        previewTopBar.addSubview(previewExtractButton)

        previewOverlay.addSubview(previewTopBar)
        previewOverlay.addSubview(previewDivider)
        previewOverlay.addSubview(previewContentHost)
        view.addSubview(previewOverlay)
    }

    private func containsEncryptedNode(_ nodes: [ArchiveNode]) -> Bool {
        for node in nodes {
            if node.isEncrypted || containsEncryptedNode(node.children) {
                return true
            }
        }
        return false
    }

    private func showEncryptedToast() {
        let msg = ArchiveLocalization.isChinese
            ? "已加密，请用 NeoZip 打开解密"
            : "Encrypted — open with NeoZip to decrypt"
        let offset: CGFloat = statusBar.isHidden ? 24 : 62
        toastPresenter.show(
            message: msg,
            in: view,
            bottomOffset: offset,
            symbolName: "lock.fill",
            tintColor: .systemOrange
        )
    }

    private func layoutUI() {
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 48),

            statusDivider.topAnchor.constraint(equalTo: statusBar.topAnchor),
            statusDivider.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            statusDivider.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            statusDivider.heightAnchor.constraint(equalToConstant: 1),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusLabel.centerYAnchor.constraint(equalTo: extractAllButton.centerYAnchor, constant: -0.5),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: extractSelectedButton.leadingAnchor, constant: -12),

            extractAllButton.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            extractAllButton.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor, constant: 0.5),
            extractAllButton.widthAnchor.constraint(equalToConstant: 96),

            extractSelectedButton.trailingAnchor.constraint(equalTo: extractAllButton.leadingAnchor, constant: -8),
            extractSelectedButton.centerYAnchor.constraint(equalTo: extractAllButton.centerYAnchor),
            extractSelectedButton.widthAnchor.constraint(equalToConstant: 96),

            emptyContainer.topAnchor.constraint(equalTo: view.topAnchor),
            emptyContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            previewOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            previewOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            previewTopBar.topAnchor.constraint(equalTo: previewOverlay.topAnchor),
            previewTopBar.leadingAnchor.constraint(equalTo: previewOverlay.leadingAnchor),
            previewTopBar.trailingAnchor.constraint(equalTo: previewOverlay.trailingAnchor),
            previewTopBar.heightAnchor.constraint(equalToConstant: 44),

            previewBackButton.leadingAnchor.constraint(equalTo: previewTopBar.leadingAnchor, constant: 10),
            previewBackButton.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),

            previewExtractButton.trailingAnchor.constraint(equalTo: previewTopBar.trailingAnchor, constant: -10),
            previewExtractButton.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),

            previewTitleLabel.centerXAnchor.constraint(equalTo: previewTopBar.centerXAnchor),
            previewTitleLabel.centerYAnchor.constraint(equalTo: previewTopBar.centerYAnchor),
            previewTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: previewBackButton.trailingAnchor, constant: 10),
            previewTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: previewExtractButton.leadingAnchor, constant: -10),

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

    // MARK: - QLPreviewingController

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        self.archiveURL = url
        DispatchQueue.global(qos: .userInteractive).async {
            let result = ArchiveEngine.read(url: url)
            DispatchQueue.main.async {
                self.closeFilePreview()
                self.applyResult(result)
                handler(nil)
            }
            DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 2.0) {
                self.cleanupStaleTempDirs()
            }
        }
    }

    private func applyResult(_ result: ArchiveParseResult) {
        if result.rootNodes.isEmpty {
            scrollView.isHidden = true
            statusBar.isHidden = true
            emptyContainer.isHidden = false

            if result.isMetadataEncrypted {
                emptyIconView.image = NSImage(systemSymbolName: "lock.doc", accessibilityDescription: nil)
                emptyLabel.stringValue = ArchiveLocalization.isChinese
                    ? "文档已加密，快速查看扩展不支持输入密码。\n请点击右上角「使用 NeoZip 打开」或在访达中双击打开解密。"
                    : "Archive is encrypted and cannot be unlocked in Quick Look.\nClick \"Open with NeoZip\" at top right or double-click in Finder to decrypt."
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

        rootNodes = result.rootNodes
        archiveTotalItems = result.fileCount + result.folderCount
        archiveFileSize = result.archiveFileSize
        baseSummaryAttributed = ArchiveLocalization.summaryAttributedText(
            archiveSize: result.archiveFileSize,
            originalSize: result.totalUncompressedSize,
            fileCount: result.fileCount,
            folderCount: result.folderCount
        )
        statusLabel.attributedStringValue = baseSummaryAttributed
        updateExtractButtonsForSelection()

        outlineView.reloadData()
        extractSelectedButton.isEnabled = !outlineView.selectedRowIndexes.isEmpty
        if rootNodes.count == 1, rootNodes[0].isDirectory, !rootNodes[0].isAppBundle {
            outlineView.expandItem(rootNodes[0])
        }
    }

    // MARK: - Inline File Preview

    private func showInlinePreview(for node: ArchiveNode) {
        if node.isEncrypted {
            showEncryptedToast()
            return
        }

        previewedNode = node
        previewTitleLabel.stringValue = node.name
        previewExtractButton.isHidden = false
        previewContentHost.subviews.forEach { $0.removeFromSuperview() }
        scrollView.isHidden = true
        statusBar.isHidden = true
        previewOverlay.isHidden = false

        let loading = NSTextField(labelWithString: ArchiveLocalization.isChinese ? "正在读取…" : "Loading…")
        loading.translatesAutoresizingMaskIntoConstraints = false
        loading.font = NSFont.systemFont(ofSize: 14)
        loading.textColor = QLPreviewColors.secondaryText
        previewContentHost.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.centerXAnchor.constraint(equalTo: previewContentHost.centerXAnchor),
            loading.centerYAnchor.constraint(equalTo: previewContentHost.centerYAnchor)
        ])

        DispatchQueue.global(qos: .userInitiated).async {
            let (extractedURL, isPasswordErr) = self.extractToTempResult(node)
            DispatchQueue.main.async {
                guard self.previewedNode === node, !self.previewOverlay.isHidden else { return }
                if isPasswordErr {
                    self.closeFilePreview()
                    self.showEncryptedToast()
                    return
                }
                self.previewContentHost.subviews.forEach { $0.removeFromSuperview() }
                guard let fileURL = extractedURL else {
                    self.showUnsupportedPreview(
                        message: ArchiveLocalization.isChinese ? "无法读取该文件" : "Unable to read file"
                    )
                    return
                }
                self.renderPreviewContent(url: fileURL, node: node)
            }
        }
    }

    private func renderPreviewContent(url: URL, node: ArchiveNode) {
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
            let container = NSView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.wantsLayer = true
            container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

            let imageView = NSImageView(image: image)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            container.addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16)
            ])
            embedInPreviewHost(container)
            return
        }

        if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            let slice = data.count > 2_000_000 ? data.prefix(2_000_000) : data
            if !slice.prefix(8192).contains(0), let text = decodeText(Data(slice)) {
                let textScroll = NSScrollView()
                textScroll.translatesAutoresizingMaskIntoConstraints = false
                textScroll.hasVerticalScroller = true
                textScroll.hasHorizontalScroller = false
                textScroll.borderType = .noBorder

                let textView = NSTextView()
                textView.isEditable = false
                textView.isSelectable = true
                textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                textView.textColor = QLPreviewColors.primaryText
                textView.backgroundColor = .textBackgroundColor
                textView.textContainerInset = NSSize(width: 14, height: 12)
                textView.autoresizingMask = [.width]
                textView.string = text

                textScroll.documentView = textView
                embedInPreviewHost(textScroll)
                return
            }
        }

        let sizeStr = byteFormatter.string(fromByteCount: node.size)
        let msg = ArchiveLocalization.isChinese
            ? "\(node.name)\n\(node.kindDescription) · \(sizeStr)\n\n系统沙盒限制无法直接拉起外部应用，请点击右上角「提取…」或按 ⌘C 拷贝到访达后打开。"
            : "\(node.name)\n\(node.kindDescription) · \(sizeStr)\n\nQuick Look sandbox prevents launching external apps. Click Extract… or press ⌘C."
        showUnsupportedPreview(message: msg)
    }

    private func decodeText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gbk = String(data: data, encoding: gb18030) { return gbk }
        return String(data: data, encoding: .isoLatin1)
    }

    private func showUnsupportedPreview(message: String) {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let label = NSTextField(wrappingLabelWithString: message)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 14)
        label.textColor = QLPreviewColors.primaryText
        label.alignment = .center

        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -80)
        ])
        embedInPreviewHost(container)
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
        if !rootNodes.isEmpty {
            scrollView.isHidden = false
            statusBar.isHidden = false
        }
        view.window?.makeFirstResponder(outlineView)
    }

    @objc private func extractPreviewedNode() {
        guard let node = previewedNode else { return }
        if containsEncryptedNode([node]) {
            showEncryptedToast()
            return
        }
        extractNodes([node])
    }

    // MARK: - Extraction & Copy

    private func targetNodesForAction() -> [ArchiveNode] {
        let clickedRow = outlineView.clickedRow
        if clickedRow >= 0 && !outlineView.selectedRowIndexes.contains(clickedRow),
           let node = outlineView.item(atRow: clickedRow) as? ArchiveNode {
            return [node]
        }
        let selected = outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? ArchiveNode }
        return selected.isEmpty ? rootNodes : selected
    }

    private func extractToTempResult(_ node: ArchiveNode) -> (url: URL?, isPasswordError: Bool) {
        guard let archiveURL = self.archiveURL else { return (nil, false) }
        let baseDir: URL
        if let existing = tempExtractionDir {
            baseDir = existing
        } else {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("NeoZipQL-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            tempExtractionDir = dir
            baseDir = dir
        }

        let itemDir = baseDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
        let destURL = itemDir.appendingPathComponent(node.name)

        do {
            try ArchiveEngine.extract(archiveURL: archiveURL, node: node, to: destURL)
            return (destURL, false)
        } catch {
            try? FileManager.default.removeItem(at: destURL)
            return (nil, ArchiveEngine.isPasswordError(error) || node.isEncrypted)
        }
    }

    @objc func copy(_ sender: Any?) {
        copySelectedItems(sender)
    }

    @objc private func copySelectedItems(_ sender: Any?) {
        let nodes = previewedNode.map { [$0] } ?? targetNodesForAction()
        guard !nodes.isEmpty else { return }
        if containsEncryptedNode(nodes) {
            showEncryptedToast()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            var hitPasswordError = false
            for node in nodes {
                let res = self.extractToTempResult(node)
                if let url = res.url {
                    urls.append(url)
                } else if res.isPasswordError {
                    hitPasswordError = true
                }
            }
            DispatchQueue.main.async {
                guard !urls.isEmpty else {
                    if hitPasswordError { self.showEncryptedToast() }
                    return
                }
                let pb = NSPasteboard.general
                pb.clearContents()
                let items: [NSPasteboardItem] = urls.map { url in
                    let item = NSPasteboardItem()
                    item.setString(url.absoluteString, forType: .fileURL)
                    return item
                }
                pb.writeObjects(items)
                pb.setPropertyList(urls.map { $0.path }, forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
                let offset: CGFloat = self.statusBar.isHidden ? 24 : 62
                self.toastPresenter.show(
                    message: ArchiveLocalization.copiedToastMessage(urls: urls),
                    in: self.view,
                    bottomOffset: offset
                )
            }
        }
    }

    @objc private func extractSelectedItems(_ sender: Any?) {
        extractNodes(targetNodesForAction())
    }

    private func extractNodes(_ nodes: [ArchiveNode], preferredDirectory: URL? = nil) {
        guard let archiveURL = self.archiveURL, !nodes.isEmpty else { return }
        if containsEncryptedNode(nodes) {
            showEncryptedToast()
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = preferredDirectory ?? archiveURL.deletingLastPathComponent()
        panel.prompt = ArchiveLocalization.isChinese ? "提取到此处" : "Extract Here"

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destDir = panel.url else { return }
            let prompter = ExtractionConflictPrompter(window: self.view.window, allowMultiple: nodes.count > 1)
            DispatchQueue.global(qos: .userInitiated).async {
                let accessed = destDir.startAccessingSecurityScopedResource()
                defer { if accessed { destDir.stopAccessingSecurityScopedResource() } }
                do {
                    for node in nodes {
                        _ = try ArchiveEngine.extractNodeSmart(
                            archiveURL: archiveURL,
                            node: node,
                            into: destDir,
                            onConflict: prompter.resolveConflict
                        )
                    }
                } catch is ExtractionCancelledError {
                    // Cancelled
                } catch {
                    if ArchiveEngine.isPasswordError(error) {
                        DispatchQueue.main.async { self.showEncryptedToast() }
                    }
                }
            }
        }
        if let window = view.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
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
            .font: button.font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium)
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

    private func updateExtractButtonsForSelection() {
        let hasSelection = !outlineView.selectedRowIndexes.isEmpty
        let isCN = ArchiveLocalization.isChinese

        extractSelectedButton.isEnabled = hasSelection
        extractSelectedButton.keyEquivalent = ""
        extractAllButton.keyEquivalent = ""

        if buttonResetWorkItems[ObjectIdentifier(extractSelectedButton)] == nil {
            extractSelectedButton.attributedTitle = NSAttributedString(string: "")
            extractSelectedButton.title = isCN ? "提取选中" : "Extract Selected"
            extractSelectedButton.bezelColor = nil
        }

        if buttonResetWorkItems[ObjectIdentifier(extractAllButton)] == nil {
            extractAllButton.attributedTitle = NSAttributedString(string: "")
            extractAllButton.title = isCN ? "全部提取" : "Extract All"
            extractAllButton.bezelColor = .controlAccentColor
        }
    }

    @objc private func extractSelectedDirectly(_ sender: Any?) {
        guard let archiveURL = self.archiveURL else { return }
        let selected = outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? ArchiveNode }
        guard !selected.isEmpty else { return }
        if containsEncryptedNode(selected) {
            showEncryptedToast()
            return
        }
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "提取选中" : "Extract Selected"

        cancelButtonReset(for: extractSelectedButton)
        extractSelectedButton.attributedTitle = NSAttributedString(string: "")
        extractSelectedButton.isEnabled = false
        extractSelectedButton.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.view.window, allowMultiple: selected.count > 1)
        DispatchQueue.global(qos: .userInitiated).async {
            var extractedAny = false
            do {
                for node in selected {
                    let extracted = try ArchiveEngine.extractNodeSmart(
                        archiveURL: archiveURL,
                        node: node,
                        into: sameDir,
                        onConflict: prompter.resolveConflict
                    )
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
                    if ArchiveEngine.isPasswordError(error) {
                        self.showEncryptedToast()
                    } else {
                        self.extractNodes(selected, preferredDirectory: sameDir)
                    }
                }
            }
        }
    }

    @objc private func extractAllDirectly(_ sender: Any?) {
        guard let archiveURL = self.archiveURL, !rootNodes.isEmpty else { return }
        if containsEncryptedNode(rootNodes) {
            showEncryptedToast()
            return
        }
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "全部提取" : "Extract All"

        cancelButtonReset(for: extractAllButton)
        extractAllButton.attributedTitle = NSAttributedString(string: "")
        extractAllButton.isEnabled = false
        extractAllButton.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.view.window, allowMultiple: false)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extracted = try ArchiveEngine.extractAllSmart(
                    archiveURL: archiveURL,
                    into: sameDir,
                    onConflict: prompter.resolveConflict
                )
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
                    if ArchiveEngine.isPasswordError(error) {
                        self.showEncryptedToast()
                    } else {
                        self.extractNodes(self.rootNodes, preferredDirectory: sameDir)
                    }
                }
            }
        }
    }

    private func quickExtractNodeToSameDirectory(_ node: ArchiveNode, button: NSButton) {
        guard let archiveURL = self.archiveURL else { return }
        if containsEncryptedNode([node]) {
            showEncryptedToast()
            return
        }
        let sameDir = archiveURL.deletingLastPathComponent()
        let originalTitle = ArchiveLocalization.isChinese ? "提取" : "Extract"
        cancelButtonReset(for: button)
        button.bezelColor = nil
        button.attributedTitle = NSAttributedString(string: "")
        button.isEnabled = false
        button.title = ArchiveLocalization.isChinese ? "提取中…" : "…"

        let prompter = ExtractionConflictPrompter(window: self.view.window, allowMultiple: false)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let extracted = try ArchiveEngine.extractNodeSmart(
                    archiveURL: archiveURL,
                    node: node,
                    into: sameDir,
                    onConflict: prompter.resolveConflict
                )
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
                    if ArchiveEngine.isPasswordError(error) {
                        self.showEncryptedToast()
                    } else {
                        self.extractNodes([node], preferredDirectory: sameDir)
                    }
                }
            }
        }
    }

    @objc private func openSelectedItems(_ sender: Any?) {
        guard let first = targetNodesForAction().first else { return }
        if first.isDirectory && !first.isAppBundle {
            outlineView.expandItem(first)
        } else {
            showInlinePreview(for: first)
        }
    }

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
        showInlinePreview(for: item)
    }

    // MARK: - Sorting & OutlineView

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

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ArchiveNode else { return rootNodes.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? ArchiveNode else { return rootNodes[index] }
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
        sortNodes(&rootNodes)
        outlineView.reloadData()
    }

    private func updateActionButtonVisibility(forRow row: Int) {
        guard row >= 0, row < outlineView.numberOfRows else { return }
        let actionColIndex = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.action.rawValue))
        guard actionColIndex >= 0,
              let cell = outlineView.view(atColumn: actionColIndex, row: row, makeIfNecessary: false) as? QLActionCellView else { return }
        cell.setActionVisible(row == outlineView.hoveredRow)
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
        let selectedIndexes = outlineView.selectedRowIndexes
        updateExtractButtonsForSelection()
        if !selectedIndexes.isEmpty {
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
        let visibleRange = outlineView.rows(in: outlineView.visibleRect)
        guard visibleRange.length > 0 else { return }
        for row in visibleRange.location..<(visibleRange.location + visibleRange.length) {
            updateActionButtonVisibility(forRow: row)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let column = tableColumn, let node = item as? ArchiveNode else { return nil }
        let id = column.identifier

        if id.rawValue == SortKey.action.rawValue {
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? QLActionCellView ?? {
                let c = QLActionCellView()
                c.identifier = id
                return c
            }()
            cell.node = node
            cell.resetButtonTitle()
            cell.onExtract = { [weak self] targetNode, btn in
                self?.quickExtractNodeToSameDirectory(targetNode, button: btn)
            }
            let row = outlineView.row(forItem: item)
            cell.setActionVisible(row >= 0 && row == self.outlineView.hoveredRow)
            return cell
        }

        if id.rawValue == SortKey.name.rawValue {
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? QLTableCellView ?? makeNameCell(identifier: id)
            cell.imageView?.image = iconForNode(node)
            cell.textField?.stringValue = node.isEncrypted ? "🔒 \(node.name)" : node.name
            cell.textField?.toolTip = node.fullPath
            cell.updateTextColor()
            return cell
        }

        let isSize = (id.rawValue == SortKey.size.rawValue)
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? QLTableCellView ?? makeTextCell(identifier: id, alignment: isSize ? .right : .left)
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
        let key: String
        if node.isAppBundle {
            key = "__app__"
        } else if node.isDirectory {
            key = "__folder__"
        } else {
            let ext = (node.name as NSString).pathExtension.lowercased()
            key = ext.isEmpty ? "__data__" : ext
        }
        if let cached = iconCache[key] { return cached }
        let image: NSImage
        if key == "__app__" {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        } else if key == "__folder__" {
            image = NSWorkspace.shared.icon(for: .folder)
        } else if key == "__data__" {
            image = NSWorkspace.shared.icon(for: .data)
        } else if let utType = UTType(filenameExtension: key) {
            image = NSWorkspace.shared.icon(for: utType)
        } else {
            image = NSWorkspace.shared.icon(for: .data)
        }
        iconCache[key] = image
        return image
    }

    private func makeNameCell(identifier: NSUserInterfaceItemIdentifier) -> QLTableCellView {
        let cell = QLTableCellView()
        cell.identifier = identifier
        cell.isPrimary = true

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown

        let textField = NSTextField(labelWithString: "")
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        textField.textColor = QLPreviewColors.primaryText
        textField.lineBreakMode = .byTruncatingMiddle

        cell.addSubview(imageView)
        cell.addSubview(textField)
        cell.imageView = imageView
        cell.textField = textField

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func makeTextCell(identifier: NSUserInterfaceItemIdentifier, alignment: NSTextAlignment) -> QLTableCellView {
        let cell = QLTableCellView()
        cell.identifier = identifier
        cell.isPrimary = false

        let textField = NSTextField(labelWithString: "")
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        textField.textColor = QLPreviewColors.secondaryText
        textField.alignment = alignment
        textField.lineBreakMode = .byTruncatingTail

        cell.addSubview(textField)
        cell.textField = textField

        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
