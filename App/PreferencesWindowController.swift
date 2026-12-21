import AppKit
import UniformTypeIdentifiers

private struct FileAssociationItem {
    let title: String
    let utType: String
}

final class PreferencesWindowController: NSWindowController {
    private let items: [FileAssociationItem] = [
        FileAssociationItem(title: "ZIP (.zip)", utType: "public.zip-archive"),
        FileAssociationItem(title: "RAR (.rar)", utType: "com.rarlab.rar-archive"),
        FileAssociationItem(title: "7Z (.7z)", utType: "org.7-zip.7-zip-archive"),
        FileAssociationItem(title: "TAR (.tar)", utType: "public.tar-archive"),
        FileAssociationItem(title: "TAR.GZ (.tgz / .tar.gz)", utType: "org.gnu.gnu-zip-tar-archive"),
        FileAssociationItem(title: "GZ (.gz)", utType: "org.gnu.gnu-zip-archive"),
        FileAssociationItem(title: "XZ (.xz)", utType: "org.tukaani.xz-archive"),
        FileAssociationItem(
            title: ArchiveLocalization.isChinese ? "分卷压缩 (.001 / .002…)" : "Split Archives (.001 / .002…)",
            utType: "com.local.neozip.split-archive"
        )
    ]

    private var checkboxes: [NSButton] = []
    private let toastPresenter = NeoToastPresenter()
    private let statusLabel = NSTextField(labelWithString: "")
    private let extStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let registerExtButton = NSButton(
        title: ArchiveLocalization.isChinese ? "重新注册扩展" : "Register Extensions",
        target: nil,
        action: nil
    )
    private let setAllButton = NSButton(
        title: ArchiveLocalization.isChinese ? "全部设为默认" : "Set All Default",
        target: nil,
        action: nil
    )

    init() {
        let isCN = ArchiveLocalization.isChinese
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 476, height: 472),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = isCN ? "NeoZip 偏好设置" : "NeoZip Preferences"
        win.center()
        super.init(window: win)
        setupUI(in: win.contentView!)
        refreshCheckboxStates()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI(in root: NSView) {
        let isCN = ArchiveLocalization.isChinese

        let heading = NSTextField(labelWithString: isCN ? "默认文件关联" : "Default File Associations")
        heading.translatesAutoresizingMaskIntoConstraints = false
        heading.font = NSFont.systemFont(ofSize: 14, weight: .semibold)

        let desc = NSTextField(wrappingLabelWithString: isCN
            ? "勾选要默认用 NeoZip 打开的格式（已关联项会自动跳过，未关联项按顺序逐一请求系统确认）："
            : "Select archive formats to open with NeoZip by default (already-assigned types are skipped):")
        desc.translatesAutoresizingMaskIntoConstraints = false
        desc.font = NSFont.systemFont(ofSize: 12)
        desc.textColor = .secondaryLabelColor

        let listStack = NSStackView()
        listStack.translatesAutoresizingMaskIntoConstraints = false
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8

        for (idx, item) in items.enumerated() {
            let cb = NSButton(checkboxWithTitle: item.title, target: self, action: #selector(toggleItem(_:)))
            cb.font = NSFont.systemFont(ofSize: 13)
            cb.tag = idx
            checkboxes.append(cb)
            listStack.addArrangedSubview(cb)
        }

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        setAllButton.translatesAutoresizingMaskIntoConstraints = false
        setAllButton.bezelStyle = .rounded
        setAllButton.controlSize = .large
        setAllButton.bezelColor = .controlAccentColor
        setAllButton.target = self
        setAllButton.action = #selector(setAllDefault)

        let divider = NSBox()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.boxType = .separator

        let extHeading = NSTextField(labelWithString: isCN ? "系统扩展状态" : "System Extensions")
        extHeading.translatesAutoresizingMaskIntoConstraints = false
        extHeading.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)

        extStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        extStatusLabel.font = NSFont.systemFont(ofSize: 12)
        extStatusLabel.textColor = .secondaryLabelColor

        registerExtButton.translatesAutoresizingMaskIntoConstraints = false
        registerExtButton.bezelStyle = .rounded
        registerExtButton.controlSize = .large
        registerExtButton.target = self
        registerExtButton.action = #selector(registerExtensionsAction)

        let extBtn = NSButton(
            title: isCN ? "系统扩展设置" : "Extensions Settings",
            target: self,
            action: #selector(openExtensions)
        )
        extBtn.translatesAutoresizingMaskIntoConstraints = false
        extBtn.bezelStyle = .rounded
        extBtn.controlSize = .large

        root.addSubview(heading)
        root.addSubview(desc)
        root.addSubview(listStack)
        root.addSubview(statusLabel)
        root.addSubview(divider)
        root.addSubview(extHeading)
        root.addSubview(extStatusLabel)
        root.addSubview(registerExtButton)
        root.addSubview(extBtn)
        root.addSubview(setAllButton)

        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),

            desc.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
            desc.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            desc.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),

            listStack.topAnchor.constraint(equalTo: desc.bottomAnchor, constant: 12),
            listStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            listStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            statusLabel.topAnchor.constraint(equalTo: listStack.bottomAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            divider.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),

            extHeading.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            extHeading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),

            extStatusLabel.topAnchor.constraint(equalTo: extHeading.bottomAnchor, constant: 6),
            extStatusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            extStatusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),

            registerExtButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            registerExtButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),

            extBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            extBtn.leadingAnchor.constraint(equalTo: registerExtButton.trailingAnchor, constant: 8),

            setAllButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            setAllButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22)
        ])
    }

    private func isCurrentlyDefault(_ utIdentifier: String) -> Bool {
        let myURL = Bundle.main.bundleURL.standardizedFileURL
        return UTType(utIdentifier).flatMap {
            NSWorkspace.shared.urlForApplication(toOpen: $0)?.standardizedFileURL == myURL
        } ?? false
    }

    func refreshCheckboxStates() {
        for (idx, item) in items.enumerated() {
            checkboxes[idx].state = isCurrentlyDefault(item.utType) ? .on : .off
        }
        refreshExtensionStatus()
    }

    private func refreshExtensionStatus() {
        DispatchQueue.global(qos: .userInitiated).async {
            let report = ExtensionRegistrar.currentStatus()
            DispatchQueue.main.async {
                self.applyExtensionReport(report)
            }
        }
    }

    private func applyExtensionReport(_ report: ExtensionStatusReport) {
        let isCN = ArchiveLocalization.isChinese
        var text = isCN
            ? "Quick Look 预览：\(report.quickLook.displayText)　·　访达右键：\(report.finderSync.displayText)"
            : "Quick Look: \(report.quickLook.displayText) · Finder Sync: \(report.finderSync.displayText)"
        if report.isTranslocated {
            text += isCN
                ? "\n当前处于系统临时隔离路径，请将 NeoZip.app 移到「应用程序」后重新打开。"
                : "\nRunning from App Translocation. Move NeoZip.app to /Applications first."
        } else if report.inNoIndexDir {
            text += isCN
                ? "\n当前位于含 .metadata_never_index 的构建目录，请复制到 /Applications/NeoZip.app 后打开。"
                : "\nRunning inside build directory (.metadata_never_index). Copy to /Applications/NeoZip.app first."
        } else if !report.allEnabled {
            text += isCN
                ? "\n点击「重新注册扩展」查看详细原因，或在「系统扩展设置」中手动勾选。"
                : "\nClick Register Extensions for details, or enable in Extensions Settings."
        }
        extStatusLabel.textColor = report.allEnabled ? .systemGreen : .systemOrange
        extStatusLabel.stringValue = text
    }

    @objc private func registerExtensionsAction() {
        let isCN = ArchiveLocalization.isChinese
        registerExtButton.isEnabled = false
        extStatusLabel.textColor = .secondaryLabelColor
        extStatusLabel.stringValue = isCN ? "正在注册并启用扩展…" : "Registering extensions…"
        ExtensionRegistrar.registerIfNeeded(force: true) { report in
            self.registerExtButton.isEnabled = true
            self.applyExtensionReport(report)
            if !report.allEnabled {
                self.showRegistrationDiagnosticAlert(report)
            }
        }
    }

    private func showRegistrationDiagnosticAlert(_ report: ExtensionStatusReport) {
        let isCN = ArchiveLocalization.isChinese
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = isCN ? "扩展未能全部自动启用" : "Extensions Could Not Be Fully Enabled"

        var reasons: [String] = []
        if report.signatureInvalid {
            reasons.append(isCN
                ? "• 应用或扩展代码签名无效（扩展缺少 app-sandbox 权限会被系统拒载），请使用 ./build.sh --install 重新编译安装。"
                : "• Invalid code signature on app or extensions. Rebuild and install via ./build.sh --install.")
        }
        if report.isTranslocated {
            reasons.append(isCN
                ? "• 应用处于系统临时隔离路径，无法持久化注册扩展，请先移入 /Applications。"
                : "• App is translocated; move NeoZip.app to /Applications first.")
        }
        if report.inNoIndexDir {
            reasons.append(isCN
                ? "• 当前正在 build 目录中运行（包含 .metadata_never_index），请先复制到 /Applications/NeoZip.app 后再打开。"
                : "• Running inside build/ (.metadata_never_index). Copy NeoZip.app to /Applications first.")
        }
        if case .otherPath(let p) = report.quickLook {
            reasons.append(isCN ? "• Quick Look 当前指向其他路径：\(p)" : "• Quick Look points to another path: \(p)")
        }
        if case .otherPath(let p) = report.finderSync {
            reasons.append(isCN ? "• 访达扩展当前指向其他路径：\(p)" : "• Finder Sync points to another path: \(p)")
        }
        if report.quickLook == .disabled || report.finderSync == .disabled {
            reasons.append(isCN
                ? "• 扩展已成功注册，但 macOS 需要你在「系统设置 → 通用 → 登录项与扩展」中手动勾选启用。"
                : "• Extensions are registered, but macOS requires enabling them manually in System Settings.")
        }

        if reasons.isEmpty {
            reasons.append(isCN
                ? "请查看下方诊断日志，或点击「打开系统扩展设置」手动勾选。"
                : "See diagnostic log below, or open System Extensions Settings.")
        }
        alert.informativeText = reasons.joined(separator: "\n")

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 430, height: 150))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: scroll.bounds)
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.string = report.diagnosticLog
        tv.autoresizingMask = [.width]
        scroll.documentView = tv
        alert.accessoryView = scroll

        alert.addButton(withTitle: isCN ? "打开系统扩展设置" : "Extensions Settings")
        alert.addButton(withTitle: isCN ? "拷贝诊断日志" : "Copy Log")
        alert.addButton(withTitle: isCN ? "关闭" : "Close")

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn:
                self.openExtensions()
            case .alertSecondButtonReturn:
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(report.diagnosticLog, forType: .string)
                if let container = self.window?.contentView {
                    self.toastPresenter.show(
                        message: isCN ? "已复制诊断日志" : "Diagnostic log copied",
                        in: container,
                        bottomOffset: 20
                    )
                }
            default:
                break
            }
        }

        if let win = window {
            alert.beginSheetModal(for: win, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    @objc private func toggleItem(_ sender: NSButton) {
        let item = items[sender.tag]
        guard let ut = UTType(item.utType) else { return }
        let targetApp: URL = (sender.state == .on)
            ? Bundle.main.bundleURL
            : URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Archive Utility.app")

        NSWorkspace.shared.setDefaultApplication(at: targetApp, toOpen: ut) { error in
            DispatchQueue.main.async {
                self.refreshCheckboxStates()
                if let error {
                    self.statusLabel.textColor = .systemOrange
                    self.statusLabel.stringValue = error.localizedDescription
                } else {
                    self.statusLabel.textColor = .systemGreen
                    self.statusLabel.stringValue = ArchiveLocalization.isChinese ? "✓ 已更新 \(item.title)" : "✓ Updated \(item.title)"
                }
            }
        }
    }

    @objc private func setAllDefault() {
        let pending = items.filter { !isCurrentlyDefault($0.utType) }
        if pending.isEmpty {
            statusLabel.textColor = .systemGreen
            statusLabel.stringValue = ArchiveLocalization.isChinese ? "✓ 全部格式已是默认" : "✓ All formats already set"
            return
        }
        setAllButton.isEnabled = false
        assignSequentially(pending, index: 0)
    }

    private func assignSequentially(_ list: [FileAssociationItem], index: Int) {
        if index >= list.count {
            setAllButton.isEnabled = true
            refreshCheckboxStates()
            statusLabel.textColor = .systemGreen
            statusLabel.stringValue = ArchiveLocalization.isChinese ? "✓ 全部设置完成" : "✓ All associations updated"
            return
        }
        let item = list[index]
        guard let ut = UTType(item.utType) else {
            assignSequentially(list, index: index + 1)
            return
        }
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = ArchiveLocalization.isChinese
            ? "正在设置 \(item.title) (\(index + 1)/\(list.count))…"
            : "Setting \(item.title) (\(index + 1)/\(list.count))…"

        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: ut) { _ in
            DispatchQueue.main.async {
                self.refreshCheckboxStates()
                self.assignSequentially(list, index: index + 1)
            }
        }
    }

    @objc private func openExtensions() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
            NSWorkspace.shared.open(url)
        }
    }
}
