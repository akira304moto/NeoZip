import AppKit

private final class DropZoneView: NSView {
    var onFilesDropped: (([URL]) -> Void)?
    private var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset = bounds.insetBy(dx: 16, dy: 16)
        let path = NSBezierPath(roundedRect: inset, xRadius: 14, yRadius: 14)
        let strokeColor: NSColor = isHighlighted ? .controlAccentColor : .separatorColor
        strokeColor.setStroke()
        path.lineWidth = isHighlighted ? 2.5 : 1.5
        let dash: [CGFloat] = [6, 4]
        path.setLineDash(dash, count: 2, phase: 0)
        path.stroke()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isHighlighted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isHighlighted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isHighlighted = false
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        onFilesDropped?(urls)
        return true
    }
}

final class WelcomeWindowController: NSWindowController {
    var onOpenArchive: ((URL) -> Void)?
    var onCreateArchive: (([URL]) -> Void)?
    var onOpenPreferences: (() -> Void)?

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 340),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "NeoZip"
        if !win.setFrameUsingName("NeoZipWelcomeWindow") {
            win.center()
        }
        win.setFrameAutosaveName("NeoZipWelcomeWindow")
        super.init(window: win)

        let dropZone = DropZoneView(frame: win.contentView!.bounds)
        dropZone.autoresizingMask = [.width, .height]
        dropZone.onFilesDropped = { [weak self] urls in
            if urls.count == 1 && ArchiveEngine.isSupportedArchive(url: urls[0]) {
                self?.onOpenArchive?(urls[0])
            } else if urls.count > 1 && urls.allSatisfy({ ArchiveFormats.isNumericSplitVolume(url: $0) }) {
                let firsts = Set(urls.map { ArchiveFormats.canonicalFirstVolumeURL(for: $0).standardizedFileURL })
                if firsts.count == 1, let first = firsts.first {
                    self?.onOpenArchive?(first)
                } else {
                    self?.onCreateArchive?(urls)
                }
            } else {
                self?.onCreateArchive?(urls)
            }
        }

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let title = NSTextField(labelWithString: "NeoZip")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: 20, weight: .bold)

        let subtitle = NSTextField(wrappingLabelWithString: ArchiveLocalization.isChinese
            ? "拖入压缩包浏览，或拖入文件开始压缩"
            : "Drop an archive to browse, or files to compress")
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        subtitle.font = NSFont.systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center

        let openBtn = NSButton(title: ArchiveLocalization.isChinese ? "打开压缩包…" : "Open Archive…", target: self, action: #selector(openAction))
        openBtn.translatesAutoresizingMaskIntoConstraints = false
        openBtn.bezelStyle = .rounded
        openBtn.controlSize = .large

        let createBtn = NSButton(title: ArchiveLocalization.isChinese ? "新建压缩包…" : "New Archive…", target: self, action: #selector(createAction))
        createBtn.translatesAutoresizingMaskIntoConstraints = false
        createBtn.bezelStyle = .rounded
        createBtn.controlSize = .large

        let prefsBtn = NSButton()
        prefsBtn.translatesAutoresizingMaskIntoConstraints = false
        prefsBtn.bezelStyle = .circular
        prefsBtn.title = ""
        prefsBtn.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: ArchiveLocalization.isChinese ? "偏好设置" : "Preferences")
        prefsBtn.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        prefsBtn.toolTip = ArchiveLocalization.isChinese ? "偏好设置 (⌘,)" : "Preferences (⌘,)"
        prefsBtn.target = self
        prefsBtn.action = #selector(openPreferencesAction)

        let buttonRow = NSStackView(views: [openBtn, createBtn])
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 12

        let centerStack = NSStackView(views: [iconView, title, subtitle, buttonRow])
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        centerStack.orientation = .vertical
        centerStack.alignment = .centerX
        centerStack.spacing = 10
        centerStack.setCustomSpacing(20, after: subtitle)

        dropZone.addSubview(centerStack)
        dropZone.addSubview(prefsBtn)
        win.contentView = dropZone

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),

            subtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 400),

            openBtn.widthAnchor.constraint(equalToConstant: 124),
            createBtn.widthAnchor.constraint(equalToConstant: 124),

            centerStack.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: dropZone.centerYAnchor),

            prefsBtn.bottomAnchor.constraint(equalTo: dropZone.bottomAnchor, constant: -24),
            prefsBtn.trailingAnchor.constraint(equalTo: dropZone.trailingAnchor, constant: -24),
            prefsBtn.widthAnchor.constraint(equalToConstant: 30),
            prefsBtn.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func openAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onOpenArchive?(url)
        }
    }

    @objc private func createAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            onCreateArchive?(panel.urls)
        }
    }

    @objc private func openPreferencesAction() {
        onOpenPreferences?()
    }
}
