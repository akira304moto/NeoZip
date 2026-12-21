import AppKit

enum ExtensionState: Equatable {
    case enabled
    case disabled
    case otherPath(String)
    case notRegistered

    var displayText: String {
        let isCN = ArchiveLocalization.isChinese
        switch self {
        case .enabled: return isCN ? "✓ 已启用" : "✓ Enabled"
        case .disabled: return isCN ? "已注册（未启用）" : "Registered (Disabled)"
        case .otherPath: return isCN ? "指向旧路径" : "Registered Elsewhere"
        case .notRegistered: return isCN ? "未注册" : "Not Registered"
        }
    }
}

struct ExtensionStatusReport {
    let quickLook: ExtensionState
    let finderSync: ExtensionState
    let isTranslocated: Bool
    let inNoIndexDir: Bool
    let signatureInvalid: Bool
    let appPath: String
    let errorDetail: String?
    let diagnosticLog: String

    var allEnabled: Bool {
        quickLook == .enabled && finderSync == .enabled
    }
}

enum ExtensionRegistrar {
    static let qlBundleID = "com.local.NeoZip.QuickLookExtension"
    static let fsBundleID = "com.local.NeoZip.FinderSync"

    static func currentStatus() -> ExtensionStatusReport {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let appPath = bundleURL.path
        let isTranslocated = appPath.contains("/AppTranslocation/")
        let parentDir = bundleURL.deletingLastPathComponent()
        let inNoIndexDir = FileManager.default.fileExists(
            atPath: parentDir.appendingPathComponent(".metadata_never_index").path
        )
        let pluginsDir = bundleURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        let qlPath = pluginsDir.appendingPathComponent("NeoZipQuickLook.appex").path
        let fsPath = pluginsDir.appendingPathComponent("NeoZipFinderSync.appex").path

        let qlQuery = queryState(bundleID: qlBundleID, expectedPath: qlPath)
        let fsQuery = queryState(bundleID: fsBundleID, expectedPath: fsPath)

        let diag = [
            "App: \(appPath)",
            "QuickLook (\(qlBundleID)): \(qlQuery.state.displayText)",
            qlQuery.rawOutput.isEmpty ? "  (no pluginkit output)" : "  \(qlQuery.rawOutput)",
            "FinderSync (\(fsBundleID)): \(fsQuery.state.displayText)",
            fsQuery.rawOutput.isEmpty ? "  (no pluginkit output)" : "  \(fsQuery.rawOutput)"
        ].joined(separator: "\n")

        let sigCheck = runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", appPath])
        let sigInvalid = (sigCheck.status != 0)
        return ExtensionStatusReport(
            quickLook: qlQuery.state,
            finderSync: fsQuery.state,
            isTranslocated: isTranslocated,
            inNoIndexDir: inNoIndexDir,
            signatureInvalid: sigInvalid,
            appPath: appPath,
            errorDetail: sigInvalid && !sigCheck.stderr.isEmpty ? sigCheck.stderr : nil,
            diagnosticLog: sigInvalid ? diag + "\ncodesign --verify: " + sigCheck.stderr : diag
        )
    }

    static func registerIfNeeded(force: Bool = false, completion: ((ExtensionStatusReport) -> Void)?) {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        guard bundleURL.pathExtension.lowercased() == "app" else {
            DispatchQueue.main.async { completion?(currentStatus()) }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let initial = currentStatus()
            if !force && initial.allEnabled {
                DispatchQueue.main.async { completion?(initial) }
                return
            }

            let appPath = bundleURL.path
            let pluginsDir = bundleURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
            let qlPath = pluginsDir.appendingPathComponent("NeoZipQuickLook.appex").path
            let fsPath = pluginsDir.appendingPathComponent("NeoZipFinderSync.appex").path
            let fm = FileManager.default

            var errors: [String] = []
            var logLines: [String] = ["App: \(appPath)"]

            func record(_ label: String, _ path: String, _ args: [String], recordError: Bool = true) {
                let res = runTool(path, arguments: args)
                let combined = [res.stdout, res.stderr]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " | ")
                logLines.append("[\(res.status)] \(label)\(combined.isEmpty ? "" : " -> \(combined)")")
                if recordError && res.status != 0 {
                    errors.append("\(label) (exit \(res.status))\(combined.isEmpty ? "" : ": \(combined)")")
                }
            }

            // Remove stale registrations pointing to other copies of NeoZip.app
            for (bid, expected) in [(qlBundleID, qlPath), (fsBundleID, fsPath)] {
                for stale in findStalePaths(bundleID: bid, expectedPath: expected) {
                    record("pluginkit -r \(stale)", "/usr/bin/pluginkit", ["-r", stale], recordError: false)
                }
            }

            // Best-effort cleanup of Finder/iCloud xattr detritus on the installed bundle
            _ = runTool("/usr/bin/xattr", arguments: ["-cr", appPath])
            record("codesign --verify --deep --strict", "/usr/bin/codesign", ["--verify", "--deep", "--strict", appPath], recordError: false)
            for (name, path) in [("NeoZipQuickLook.appex", qlPath), ("NeoZipFinderSync.appex", fsPath)] where fm.fileExists(atPath: path) {
                let xattrRes = runTool("/usr/bin/xattr", arguments: ["-l", path])
                let xOut = xattrRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !xOut.isEmpty {
                    logLines.append("[WARN] xattr \(name) -> \(xOut.replacingOccurrences(of: "\n", with: "; "))")
                }
                let entRes = runTool("/usr/bin/codesign", arguments: ["-d", "--entitlements", ":-", path])
                let hasSandbox = entRes.stdout.contains("com.apple.security.app-sandbox")
                logLines.append("[\(hasSandbox ? "OK" : "ERR")] \(name) app-sandbox=\(hasSandbox)")
                if !hasSandbox {
                    errors.append("\(name) 缺少 com.apple.security.app-sandbox 签名权限")
                }
            }
            record(
                "lsregister -f -R",
                "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                ["-f", "-R", appPath]
            )

            if fm.fileExists(atPath: qlPath) {
                record("pluginkit -a NeoZipQuickLook.appex", "/usr/bin/pluginkit", ["-a", qlPath])
            } else {
                let msg = "Missing: \(qlPath)"
                errors.append(msg)
                logLines.append("[ERR] \(msg)")
            }

            if fm.fileExists(atPath: fsPath) {
                record("pluginkit -a NeoZipFinderSync.appex", "/usr/bin/pluginkit", ["-a", fsPath])
            } else {
                let msg = "Missing: \(fsPath)"
                errors.append(msg)
                logLines.append("[ERR] \(msg)")
            }

            record("pluginkit -e use QuickLook", "/usr/bin/pluginkit", ["-e", "use", "-i", qlBundleID])
            record("pluginkit -e use FinderSync", "/usr/bin/pluginkit", ["-e", "use", "-i", fsBundleID])
            record("qlmanage -r", "/usr/bin/qlmanage", ["-r"], recordError: false)
            record("qlmanage -r cache", "/usr/bin/qlmanage", ["-r", "cache"], recordError: false)

            let after = currentStatus()
            logLines.append("")
            logLines.append("--- Post-check ---")
            logLines.append(after.diagnosticLog)

            let report = ExtensionStatusReport(
                quickLook: after.quickLook,
                finderSync: after.finderSync,
                isTranslocated: after.isTranslocated,
                inNoIndexDir: after.inNoIndexDir,
                signatureInvalid: after.signatureInvalid,
                appPath: appPath,
                errorDetail: errors.isEmpty ? nil : errors.joined(separator: "\n"),
                diagnosticLog: logLines.joined(separator: "\n")
            )
            DispatchQueue.main.async {
                completion?(report)
            }
        }
    }

    private static func normalizePath(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        if p.hasPrefix("/System/Volumes/Data/") {
            p = String(p.dropFirst("/System/Volumes/Data".count))
        }
        return p
    }

    private static func extractPathFromPluginkitLine(_ line: String) -> String? {
        if let range = line.range(of: "/"), line.contains(".appex") {
            let candidate = String(line[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.hasSuffix(".appex") {
                return candidate
            }
            if let endRange = candidate.range(of: ".appex") {
                return String(candidate[..<endRange.upperBound])
            }
        }
        return nil
    }

    private static func findStalePaths(bundleID: String, expectedPath: String) -> [String] {
        let expectedNorm = normalizePath(expectedPath)
        let res = runTool("/usr/bin/pluginkit", arguments: ["-m", "-D", "-v", "-i", bundleID])
        var stale: [String] = []
        for line in res.stdout.components(separatedBy: .newlines) where line.contains(bundleID) {
            if let foundPath = extractPathFromPluginkitLine(line) {
                if normalizePath(foundPath) != expectedNorm {
                    stale.append(foundPath)
                }
            }
        }
        return stale
    }

    private static func queryState(bundleID: String, expectedPath: String) -> (state: ExtensionState, rawOutput: String) {
        let expectedNorm = normalizePath(expectedPath)
        let res = runTool("/usr/bin/pluginkit", arguments: ["-m", "-D", "-v", "-i", bundleID])
        let raw = [res.stdout, res.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let lines = res.stdout.components(separatedBy: .newlines)
        var otherFoundPath: String?

        for (idx, line) in lines.enumerated() where line.contains(bundleID) {
            var linePath = extractPathFromPluginkitLine(line)
            // Fallback for multi-line pluginkit output ("Path = ...")
            if linePath == nil {
                for lookAhead in (idx + 1)..<min(idx + 6, lines.count) {
                    let next = lines[lookAhead].trimmingCharacters(in: .whitespaces)
                    if next.hasPrefix("Path = ") {
                        linePath = String(next.dropFirst("Path = ".count)).trimmingCharacters(in: .whitespaces)
                        break
                    }
                    if next.contains("(") && !next.contains("=") { break }
                }
            }

            let isEnabled = line.hasPrefix("+")
            if let found = linePath {
                if normalizePath(found) == expectedNorm {
                    return (isEnabled ? .enabled : .disabled, raw)
                } else {
                    otherFoundPath = found
                }
            } else {
                // Path not present in output, rely on bundleID match + flag
                return (isEnabled ? .enabled : .disabled, raw)
            }
        }

        if let other = otherFoundPath {
            return (.otherPath(other), raw)
        }
        return (.notRegistered, raw)
    }

    private static func runTool(_ executablePath: String, arguments: [String]) -> (status: Int32, stdout: String, stderr: String) {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            return (-1, "", "Missing tool: \(executablePath)")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            let group = DispatchGroup()
            var outData = Data()
            var errData = Data()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            proc.waitUntilExit()
            group.wait()
            let outStr = String(data: outData, encoding: .utf8) ?? ""
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (proc.terminationStatus, outStr, errStr)
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var welcomeController: WelcomeWindowController?
    private var preferencesController: PreferencesWindowController?
    private var archiveControllers: [URL: ArchiveWindowController] = [:]
    private var createControllers: [CreateArchiveWindowController] = []
    private var launchedForBackgroundAction = false
    private var activeBackgroundTasks = 0

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        activeBackgroundTasks == 0
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        registerAppAndExtensionsIfNeeded()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if self.archiveControllers.isEmpty && self.createControllers.isEmpty && !self.launchedForBackgroundAction {
                self.showWelcomeWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showWelcomeWindow()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var toCompress: [URL] = []
        for url in urls {
            if url.scheme?.lowercased() == "neozip" {
                handleNeoZipURL(url)
            } else if ArchiveEngine.isSupportedArchive(url: url) {
                openArchiveWindow(for: url)
            } else {
                toCompress.append(url)
            }
        }
        if !toCompress.isEmpty {
            createArchiveFromURLs(toCompress)
        }
    }

    // MARK: - Auto Registration

    private func registerAppAndExtensionsIfNeeded() {
        ExtensionRegistrar.registerIfNeeded(completion: nil)
    }

    // MARK: - URL Scheme (from NeoZipFinderSync)

    private func handleNeoZipURL(_ url: URL) {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let action = comps.host?.lowercased() ?? ""
        let fileURLs: [URL] = (comps.queryItems ?? [])
            .filter { $0.name == "path" }
            .compactMap { $0.value }
            .map { URL(fileURLWithPath: $0) }
        guard !fileURLs.isEmpty else { return }

        switch action {
        case "open":
            for file in fileURLs { openArchiveWindow(for: file) }
        case "extract":
            launchedForBackgroundAction = true
            extractArchivesToSameDir(fileURLs)
        case "compress":
            createArchiveFromURLs(fileURLs)
        default:
            break
        }
    }

    // MARK: - macOS Services (NSServices)

    @objc func decompressFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }
        launchedForBackgroundAction = true
        extractArchivesToSameDir(urls)
    }

    @objc func compressFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }
        createArchiveFromURLs(urls)
    }

    // MARK: - Core Actions

    private func extractArchivesToSameDir(_ archives: [URL]) {
        var seenKeys = Set<URL>()
        var deduplicated: [URL] = []
        for url in archives {
            let canonical = ArchiveFormats.canonicalFirstVolumeURL(for: url)
            let key = canonical.resolvingSymlinksInPath().standardizedFileURL
            if seenKeys.insert(key).inserted {
                deduplicated.append(canonical)
            }
        }
        guard !deduplicated.isEmpty else { return }

        activeBackgroundTasks += 1
        let prompter = ExtractionConflictPrompter(window: nil, allowMultiple: deduplicated.count > 1)
        DispatchQueue.global(qos: .userInitiated).async {
            var failedArchives: [URL] = []
            for archiveURL in deduplicated {
                let sameDir = archiveURL.deletingLastPathComponent()
                do {
                    try ArchiveEngine.extractAllSmart(
                        archiveURL: archiveURL,
                        into: sameDir,
                        onConflict: prompter.resolveConflict
                    )
                } catch is ExtractionCancelledError {
                    break
                } catch {
                    if ArchiveEngine.isPasswordError(error) {
                        if let pwd = ArchivePasswordPrompter.promptAndVerify(archiveURL: archiveURL, window: nil) {
                            do {
                                try ArchiveEngine.extractAllSmart(
                                    archiveURL: archiveURL,
                                    into: sameDir,
                                    passphrase: pwd,
                                    onConflict: prompter.resolveConflict
                                )
                            } catch is ExtractionCancelledError {
                                break
                            } catch {
                                failedArchives.append(archiveURL)
                            }
                        }
                    } else {
                        failedArchives.append(archiveURL)
                    }
                }
            }
            DispatchQueue.main.async {
                self.activeBackgroundTasks -= 1
                for failed in failedArchives {
                    self.openArchiveWindow(for: failed)
                }
                if self.activeBackgroundTasks == 0 && self.archiveControllers.isEmpty && self.createControllers.isEmpty && self.welcomeController == nil {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func showWelcomeWindow() {
        if let wc = welcomeController {
            wc.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let wc = WelcomeWindowController()
        wc.onOpenArchive = { [weak self] url in self?.openArchiveWindow(for: url) }
        wc.onCreateArchive = { [weak self] urls in self?.createArchiveFromURLs(urls) }
        wc.onOpenPreferences = { [weak self] in self?.showPreferencesWindow() }
        welcomeController = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showPreferencesWindow() {
        if let pc = preferencesController {
            pc.refreshCheckboxStates()
            pc.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let pc = PreferencesWindowController()
        preferencesController = pc
        pc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func canonicalArchiveKey(for url: URL) -> URL {
        ArchiveFormats.canonicalFirstVolumeURL(for: url).resolvingSymlinksInPath().standardizedFileURL
    }

    func openArchiveWindow(for url: URL) {
        let canonicalURL = ArchiveFormats.canonicalFirstVolumeURL(for: url)
        let key = canonicalURL.resolvingSymlinksInPath().standardizedFileURL
        if let existing = archiveControllers[key] {
            existing.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let wc = ArchiveWindowController(archiveURL: canonicalURL)
        wc.onClose = { [weak self] closed in
            self?.archiveControllers.removeValue(forKey: key)
        }
        archiveControllers[key] = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func createArchiveFromURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let ctrl = CreateArchiveWindowController(
            sourceURLs: urls,
            onCreated: { createdURLs in
                if !createdURLs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(createdURLs)
                }
            },
            onClose: { [weak self] closed in
                self?.createControllers.removeAll { $0 === closed }
            }
        )
        createControllers.append(ctrl)
        NSApp.activate(ignoringOtherApps: true)
        ctrl.showWindow(nil)
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        let isCN = ArchiveLocalization.isChinese
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: isCN ? "关于 NeoZip" : "About NeoZip", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: isCN ? "偏好设置…" : "Settings…", action: #selector(showPreferencesWindow), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: isCN ? "隐藏 NeoZip" : "Hide NeoZip", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: isCN ? "退出 NeoZip" : "Quit NeoZip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: isCN ? "文件" : "File")
        let openItem = NSMenuItem(title: isCN ? "打开压缩包…" : "Open Archive…", action: #selector(menuOpenArchive), keyEquivalent: "o")
        openItem.target = self
        fileMenu.addItem(openItem)

        let newItem = NSMenuItem(title: isCN ? "新建压缩包…" : "New Archive…", action: #selector(menuNewArchive), keyEquivalent: "n")
        newItem.target = self
        fileMenu.addItem(newItem)

        fileMenu.addItem(.separator())
        let saveItem = NSMenuItem(title: isCN ? "保存更改" : "Save Changes", action: #selector(menuSaveCurrent), keyEquivalent: "s")
        saveItem.target = self
        fileMenu.addItem(saveItem)

        fileMenu.addItem(.separator())
        let extractAllItem = NSMenuItem(title: isCN ? "全部提取" : "Extract All", action: #selector(ArchiveWindowController.menuExtractAll(_:)), keyEquivalent: "e")
        extractAllItem.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(extractAllItem)

        let extractSelItem = NSMenuItem(title: isCN ? "提取选中项…" : "Extract Selected…", action: #selector(ArchiveWindowController.menuExtractSelected(_:)), keyEquivalent: "e")
        extractSelItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(extractSelItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: isCN ? "关闭窗口" : "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: isCN ? "编辑" : "Edit")
        let undoItem = NSMenuItem(title: isCN ? "撤销" : "Undo", action: #selector(ArchiveWindowController.undo(_:)), keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = [.command]
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: isCN ? "重做" : "Redo", action: #selector(ArchiveWindowController.redo(_:)), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: isCN ? "拷贝" : "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: isCN ? "粘贴" : "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: isCN ? "全选" : "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: isCN ? "窗口" : "Window")
        winMenu.addItem(withTitle: isCN ? "最小化" : "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let welcomeItem = NSMenuItem(title: isCN ? "欢迎窗口" : "Welcome Window", action: #selector(menuShowWelcome), keyEquivalent: "0")
        welcomeItem.target = self
        winMenu.addItem(welcomeItem)
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            openArchiveWindow(for: url)
        }
    }

    @objc private func menuNewArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            createArchiveFromURLs(panel.urls)
        }
    }

    @objc private func menuSaveCurrent() {
        if let wc = NSApp.keyWindow?.windowController as? ArchiveWindowController {
            wc.saveChangesAction()
        }
    }

    @objc private func menuShowWelcome() {
        showWelcomeWindow()
    }
}

setlocale(LC_CTYPE, "UTF-8")
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
