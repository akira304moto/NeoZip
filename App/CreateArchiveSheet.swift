import AppKit

final class CreateArchiveWindowController: NSWindowController, NSWindowDelegate {
    private let sourceURLs: [URL]
    private let onCreated: ((URL) -> Void)?
    private var onClose: ((CreateArchiveWindowController) -> Void)?

    private let nameField = NSTextField()
    private let modeControl = NSSegmentedControl()
    private let presetHintLabel = NSTextField(labelWithString: "")

    private let customContainer = NSView()
    private let formatPopup = NSPopUpButton()
    private let levelPopup = NSPopUpButton()
    private let pwdField = NSSecureTextField()
    private let excludeCheckbox = NSButton(
        checkboxWithTitle: ArchiveLocalization.isChinese
            ? "过滤 macOS 隐藏文件 (.DS_Store / __MACOSX)"
            : "Exclude macOS metadata (.DS_Store / __MACOSX)",
        target: nil,
        action: nil
    )
    private let compressButton = NSButton(title: ArchiveLocalization.isChinese ? "开始压缩" : "Compress", target: nil, action: nil)
    private let cancelButton = NSButton(title: ArchiveLocalization.isChinese ? "取消" : "Cancel", target: nil, action: nil)

    private var customHeightConstraint: NSLayoutConstraint?

    init(sourceURLs: [URL], onCreated: ((URL) -> Void)? = nil, onClose: ((CreateArchiveWindowController) -> Void)? = nil) {
        self.sourceURLs = sourceURLs
        self.onCreated = onCreated
        self.onClose = onClose

        let isCN = ArchiveLocalization.isChinese
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 242),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = isCN ? "新建压缩包" : "Create Archive"
        super.init(window: win)
        win.delegate = self
        setupUI(in: win.contentView!)
        applyPreset(index: 0, animate: false)
        centerOnActiveScreen()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        centerOnActiveScreen()
        super.showWindow(sender)
        DispatchQueue.main.async { [weak self] in
            self?.centerOnActiveScreen()
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }

    private func centerOnActiveScreen() {
        guard let win = window else { return }
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = targetScreen?.visibleFrame else {
            win.center()
            return
        }
        let size = win.frame.size
        let x = round(visibleFrame.midX - size.width / 2)
        let y = round(visibleFrame.midY - size.height / 2)
        win.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func setupUI(in root: NSView) {
        let isCN = ArchiveLocalization.isChinese

        let headerLabel = NSTextField(labelWithString: isCN
            ? "已选择 \(sourceURLs.count) 个项目"
            : "\(sourceURLs.count) item(s) selected")
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = NSFont.systemFont(ofSize: 12.5)
        headerLabel.textColor = .secondaryLabelColor

        let nameLabel = NSTextField(labelWithString: isCN ? "文件名" : "Name")
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = NSFont.systemFont(ofSize: 13)

        nameField.translatesAutoresizingMaskIntoConstraints = false
        let defaultBase: String = {
            if sourceURLs.count == 1 {
                let u = sourceURLs[0]
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                    return u.lastPathComponent
                }
                return (u.lastPathComponent as NSString).deletingPathExtension
            }
            return isCN ? "归档" : "Archive"
        }()
        nameField.stringValue = defaultBase.isEmpty ? "Archive" : defaultBase

        let presetLabel = NSTextField(labelWithString: isCN ? "模式" : "Mode")
        presetLabel.translatesAutoresizingMaskIntoConstraints = false
        presetLabel.font = NSFont.systemFont(ofSize: 13)

        modeControl.translatesAutoresizingMaskIntoConstraints = false
        modeControl.segmentCount = 3
        modeControl.segmentStyle = .automatic
        modeControl.controlSize = .regular
        modeControl.trackingMode = .selectOne
        modeControl.segmentDistribution = .fillEqually
        modeControl.setLabel(isCN ? "速度快" : "Fast", forSegment: 0)
        modeControl.setLabel(isCN ? "体积小" : "Compact", forSegment: 1)
        modeControl.setLabel(isCN ? "自定义" : "Custom", forSegment: 2)
        modeControl.selectedSegment = 0
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        presetHintLabel.translatesAutoresizingMaskIntoConstraints = false
        presetHintLabel.font = NSFont.systemFont(ofSize: 11.5)
        presetHintLabel.textColor = .secondaryLabelColor

        customContainer.translatesAutoresizingMaskIntoConstraints = false
        customContainer.isHidden = true

        let formatLabel = NSTextField(labelWithString: isCN ? "格式" : "Format")
        formatLabel.translatesAutoresizingMaskIntoConstraints = false
        formatLabel.font = NSFont.systemFont(ofSize: 13)

        formatPopup.translatesAutoresizingMaskIntoConstraints = false
        for fmt in ArchiveFormat.allCases { formatPopup.addItem(withTitle: fmt.displayName) }
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)

        let levelLabel = NSTextField(labelWithString: isCN ? "压缩级别" : "Level")
        levelLabel.translatesAutoresizingMaskIntoConstraints = false
        levelLabel.font = NSFont.systemFont(ofSize: 13)

        levelPopup.translatesAutoresizingMaskIntoConstraints = false
        for lvl in CompressionLevel.allCases { levelPopup.addItem(withTitle: lvl.displayName) }
        levelPopup.selectItem(at: 1)

        let pwdLabel = NSTextField(labelWithString: isCN ? "密码" : "Password")
        pwdLabel.translatesAutoresizingMaskIntoConstraints = false
        pwdLabel.font = NSFont.systemFont(ofSize: 13)

        pwdField.translatesAutoresizingMaskIntoConstraints = false
        pwdField.placeholderString = isCN ? "可选（仅 ZIP 支持）" : "Optional (ZIP only)"

        customContainer.addSubview(formatLabel)
        customContainer.addSubview(formatPopup)
        customContainer.addSubview(levelLabel)
        customContainer.addSubview(levelPopup)
        customContainer.addSubview(pwdLabel)
        customContainer.addSubview(pwdField)

        excludeCheckbox.translatesAutoresizingMaskIntoConstraints = false
        excludeCheckbox.state = .on
        excludeCheckbox.font = NSFont.systemFont(ofSize: 12.5)

        compressButton.translatesAutoresizingMaskIntoConstraints = false
        compressButton.bezelStyle = .rounded
        compressButton.controlSize = .large
        compressButton.keyEquivalent = "\r"
        compressButton.target = self
        compressButton.action = #selector(startCompress)

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .large
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelAction)

        root.addSubview(headerLabel)
        root.addSubview(nameLabel)
        root.addSubview(nameField)
        root.addSubview(presetLabel)
        root.addSubview(modeControl)
        root.addSubview(presetHintLabel)
        root.addSubview(customContainer)
        root.addSubview(excludeCheckbox)
        root.addSubview(cancelButton)
        root.addSubview(compressButton)

        let hConstraint = customContainer.heightAnchor.constraint(equalToConstant: 0)
        customHeightConstraint = hConstraint

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            headerLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            nameLabel.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 14),
            nameLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            nameLabel.widthAnchor.constraint(equalToConstant: 64),

            nameField.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            nameField.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 8),
            nameField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            presetLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 16),
            presetLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            presetLabel.widthAnchor.constraint(equalToConstant: 64),

            modeControl.centerYAnchor.constraint(equalTo: presetLabel.centerYAnchor),
            modeControl.leadingAnchor.constraint(equalTo: presetLabel.trailingAnchor, constant: 8),
            modeControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            presetHintLabel.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: 6),
            presetHintLabel.leadingAnchor.constraint(equalTo: modeControl.leadingAnchor),
            presetHintLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            customContainer.topAnchor.constraint(equalTo: presetHintLabel.bottomAnchor, constant: 8),
            customContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            customContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            hConstraint,

            formatLabel.topAnchor.constraint(equalTo: customContainer.topAnchor, constant: 6),
            formatLabel.leadingAnchor.constraint(equalTo: customContainer.leadingAnchor),
            formatLabel.widthAnchor.constraint(equalToConstant: 64),

            formatPopup.centerYAnchor.constraint(equalTo: formatLabel.centerYAnchor),
            formatPopup.leadingAnchor.constraint(equalTo: formatLabel.trailingAnchor, constant: 8),
            formatPopup.trailingAnchor.constraint(equalTo: customContainer.trailingAnchor),

            levelLabel.topAnchor.constraint(equalTo: formatLabel.bottomAnchor, constant: 14),
            levelLabel.leadingAnchor.constraint(equalTo: customContainer.leadingAnchor),
            levelLabel.widthAnchor.constraint(equalToConstant: 64),

            levelPopup.centerYAnchor.constraint(equalTo: levelLabel.centerYAnchor),
            levelPopup.leadingAnchor.constraint(equalTo: levelLabel.trailingAnchor, constant: 8),
            levelPopup.trailingAnchor.constraint(equalTo: customContainer.trailingAnchor),

            pwdLabel.topAnchor.constraint(equalTo: levelLabel.bottomAnchor, constant: 14),
            pwdLabel.leadingAnchor.constraint(equalTo: customContainer.leadingAnchor),
            pwdLabel.widthAnchor.constraint(equalToConstant: 64),

            pwdField.centerYAnchor.constraint(equalTo: pwdLabel.centerYAnchor),
            pwdField.leadingAnchor.constraint(equalTo: pwdLabel.trailingAnchor, constant: 8),
            pwdField.trailingAnchor.constraint(equalTo: customContainer.trailingAnchor),

            excludeCheckbox.topAnchor.constraint(equalTo: customContainer.bottomAnchor, constant: 10),
            excludeCheckbox.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            compressButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            compressButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            compressButton.widthAnchor.constraint(equalToConstant: 96),

            cancelButton.centerYAnchor.constraint(equalTo: compressButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: compressButton.leadingAnchor, constant: -10),
            cancelButton.widthAnchor.constraint(equalToConstant: 80)
        ])
    }

    func windowWillClose(_ notification: Notification) {
        let handler = onClose
        onClose = nil
        handler?(self)
    }

    @objc private func formatChanged() {
        updatePasswordFieldAvailability()
    }

    private func updatePasswordFieldAvailability() {
        let idx = max(0, formatPopup.indexOfSelectedItem)
        let isZip = (ArchiveFormat.allCases.indices.contains(idx) && ArchiveFormat.allCases[idx] == .zip)
        pwdField.isEnabled = isZip
        if !isZip {
            pwdField.stringValue = ""
        }
    }

    @objc private func modeChanged() {
        applyPreset(index: modeControl.selectedSegment, animate: true)
    }

    private func applyPreset(index: Int, animate: Bool) {
        let isCN = ArchiveLocalization.isChinese
        let isCustom = (index == 2)
        customContainer.isHidden = !isCustom
        customHeightConstraint?.constant = isCustom ? 104 : 0
        if isCustom { updatePasswordFieldAvailability() }

        switch index {
        case 0:
            presetHintLabel.stringValue = isCN ? "ZIP 格式 · 快速压缩，通用性最好" : "ZIP format · Fast compression, universal compatibility"
        case 1:
            presetHintLabel.stringValue = isCN ? "7Z 格式 · LZMA2 高压缩率，体积最小" : "7Z format · LZMA2 high compression, smallest size"
        default:
            presetHintLabel.stringValue = isCN ? "自由选择格式、压缩级别和 ZIP 密码" : "Choose format, compression level, and optional ZIP password"
        }

        if let win = window {
            let contentHeight: CGFloat = isCustom ? 348 : 242
            let targetHeight = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 420, height: contentHeight)).height
            var frame = win.frame
            let delta = targetHeight - frame.height
            if abs(delta) > 0.5 {
                frame.origin.y -= delta
                frame.size.height = targetHeight
                win.setFrame(frame, display: true, animate: animate)
            }
        }
    }

    @objc private func cancelAction() {
        close()
        onClose?(self)
    }

    @objc private func startCompress() {
        let format: ArchiveFormat
        let level: CompressionLevel
        let password: String?

        switch modeControl.selectedSegment {
        case 0:
            format = .zip
            level = .fast
            password = nil
        case 1:
            format = .sevenZip
            level = .best
            password = nil
        default:
            format = ArchiveFormat.allCases[max(0, formatPopup.indexOfSelectedItem)]
            level = CompressionLevel.allCases[max(0, levelPopup.indexOfSelectedItem)]
            password = (format == .zip && !pwdField.stringValue.isEmpty) ? pwdField.stringValue : nil
        }

        let rawBase = nameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let finalBase = rawBase.isEmpty ? "Archive" : rawBase
        let dir = sourceURLs[0].deletingLastPathComponent()
        let destURL = ArchiveEngine.uniqueDestinationURL(in: dir, filename: "\(finalBase).\(format.fileExtension)")
        let excludeMac = (excludeCheckbox.state == .on)

        compressButton.isEnabled = false
        compressButton.title = ArchiveLocalization.isChinese ? "压缩中…" : "…"

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try ArchiveEngine.createArchive(
                    from: self.sourceURLs,
                    to: destURL,
                    format: format,
                    level: level,
                    password: password,
                    excludeMacMetadata: excludeMac
                )
                DispatchQueue.main.async {
                    self.close()
                    self.onCreated?(destURL)
                    self.onClose?(self)
                }
            } catch {
                DispatchQueue.main.async {
                    self.compressButton.isEnabled = true
                    self.compressButton.title = ArchiveLocalization.isChinese ? "开始压缩" : "Compress"
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = ArchiveLocalization.isChinese ? "压缩失败" : "Compression Failed"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }
}
