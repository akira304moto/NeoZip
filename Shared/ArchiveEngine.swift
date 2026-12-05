import AppKit
import Foundation
import QuartzCore
import UniformTypeIdentifiers

final class ArchiveNode: NSObject {
    let name: String
    let fullPath: String
    let isDirectory: Bool
    var size: Int64
    var modifiedDate: Date?
    var isEncrypted: Bool
    var children: [ArchiveNode] = []

    var isAppBundle: Bool {
        isDirectory && name.lowercased().hasSuffix(".app")
    }

    var kindDescription: String {
        if isAppBundle {
            return ArchiveLocalization.isChinese ? "应用程序" : "Application"
        }
        if isDirectory {
            return ArchiveLocalization.isChinese ? "文件夹" : "Folder"
        }
        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext),
           let desc = utType.localizedDescription, !desc.isEmpty {
            return desc
        }
        return ArchiveLocalization.isChinese ? "文件" : "File"
    }

    init(
        name: String,
        fullPath: String,
        isDirectory: Bool,
        size: Int64 = 0,
        modifiedDate: Date? = nil,
        isEncrypted: Bool = false
    ) {
        self.name = name
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedDate = modifiedDate
        self.isEncrypted = isEncrypted
    }
}

struct ArchiveParseResult {
    let rootNodes: [ArchiveNode]
    let fileCount: Int
    let folderCount: Int
    let totalUncompressedSize: Int64
    let archiveFileSize: Int64
    let isMetadataEncrypted: Bool
    let hasEncryptedEntries: Bool
    let errorMessage: String?
}

enum ArchiveFormat: String, CaseIterable {
    case zip = "zip"
    case sevenZip = "7z"
    case tarGz = "tar.gz"
    case tarXz = "tar.xz"
    case tarBz2 = "tar.bz2"

    var displayName: String {
        switch self {
        case .zip: return "ZIP"
        case .sevenZip: return "7Z"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tarBz2: return "TAR.BZ2"
        }
    }

    var fileExtension: String { rawValue }
}

enum CompressionLevel: Int, CaseIterable {
    case fast = 0
    case normal = 1
    case best = 2

    var displayName: String {
        if ArchiveLocalization.isChinese {
            switch self {
            case .fast: return "最快"
            case .normal: return "标准"
            case .best: return "极限压缩"
            }
        } else {
            switch self {
            case .fast: return "Fast"
            case .normal: return "Normal"
            case .best: return "Maximum"
            }
        }
    }
}

enum ArchiveLocalization {
    static var isChinese: Bool {
        guard let lang = Locale.preferredLanguages.first?.lowercased() else { return false }
        return lang.hasPrefix("zh")
    }

    static var nameColumn: String { isChinese ? "名称" : "Name" }
    static var dateColumn: String { isChinese ? "修改日期" : "Date Modified" }
    static var sizeColumn: String { isChinese ? "大小" : "Size" }
    static var kindColumn: String { isChinese ? "种类" : "Kind" }
    static var emptyArchive: String { isChinese ? "压缩包 (空文档)" : "Archive (Empty)" }
    static var encryptedArchive: String { isChinese ? "文档已加密，需要密码才能查看！" : "Archive is encrypted and requires a password!" }

    static func copiedToastMessage(urls: [URL]) -> String {
        if urls.count == 1 {
            let name = urls[0].lastPathComponent
            return isChinese ? "已复制「\(name)」" : "Copied \"\(name)\""
        }
        return isChinese ? "已复制 \(urls.count) 个项目" : "Copied \(urls.count) items"
    }

    static func summaryAttributedText(
        archiveSize: Int64,
        originalSize: Int64,
        fileCount: Int,
        folderCount: Int
    ) -> NSAttributedString {
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.labelColor
        ]
        let secondaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]

        if fileCount == 0 && folderCount == 0 {
            return NSAttributedString(string: emptyArchive, attributes: secondaryAttrs)
        }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let archiveStr = formatter.string(fromByteCount: archiveSize)
        let originalStr = formatter.string(fromByteCount: originalSize)

        let countText: String
        if isChinese {
            var parts: [String] = []
            if fileCount > 0 { parts.append("\(fileCount) 个文件") }
            if folderCount > 0 { parts.append("\(folderCount) 个文件夹") }
            countText = parts.joined(separator: "、")
        } else {
            var parts: [String] = []
            if fileCount > 0 { parts.append(fileCount == 1 ? "1 file" : "\(fileCount) files") }
            if folderCount > 0 { parts.append(folderCount == 1 ? "1 folder" : "\(folderCount) folders") }
            countText = parts.joined(separator: ", ")
        }

        let sizeText: String = {
            guard originalSize > 0 else { return archiveStr }
            return isChinese ? "\(archiveStr)（原文件 \(originalStr)）" : "\(archiveStr) (Original \(originalStr))"
        }()
        let out = NSMutableAttributedString(string: countText, attributes: primaryAttrs)
        out.append(NSAttributedString(string: "   |   ", attributes: sepAttrs))
        out.append(NSAttributedString(string: sizeText, attributes: secondaryAttrs))
        return out
    }

    static func selectionAttributedText(
        selectedCount: Int,
        selectedSize: Int64,
        totalItems: Int,
        archiveSize: Int64
    ) -> NSAttributedString {
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.labelColor
        ]
        let secondaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let selSizeStr = formatter.string(fromByteCount: selectedSize)
        let archiveStr = formatter.string(fromByteCount: archiveSize)

        let left: String
        let right: String
        if isChinese {
            left = selectedSize > 0 ? "已选 \(selectedCount) 项 · \(selSizeStr)" : "已选 \(selectedCount) 项"
            right = "共 \(totalItems) 项 · \(archiveStr)"
        } else {
            left = selectedSize > 0 ? "\(selectedCount) selected · \(selSizeStr)" : "\(selectedCount) selected"
            right = "\(totalItems) total · \(archiveStr)"
        }

        let out = NSMutableAttributedString(string: left, attributes: primaryAttrs)
        out.append(NSAttributedString(string: "   |   ", attributes: sepAttrs))
        out.append(NSAttributedString(string: right, attributes: secondaryAttrs))
        return out
    }
}

enum ExtractionConflictResolution {
    case replace
    case keepBoth
    case skip
    case cancel
}

struct ExtractionCancelledError: Error {}

final class ExtractionConflictPrompter {
    private weak var window: NSWindow?
    private let allowMultiple: Bool
    private var rememberedResolution: ExtractionConflictResolution?

    init(window: NSWindow? = nil, allowMultiple: Bool = false) {
        self.window = window
        self.allowMultiple = allowMultiple
    }

    func resolveConflict(for existingURL: URL) -> ExtractionConflictResolution {
        if let remembered = rememberedResolution {
            return remembered
        }

        let semaphore = DispatchSemaphore(value: 0)
        var chosen: ExtractionConflictResolution = .cancel

        DispatchQueue.main.async {
            let isCN = ArchiveLocalization.isChinese
            let name = existingURL.lastPathComponent
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = isCN
                ? "“\(name)”已存在，是否替换？"
                : "\"\(name)\" already exists. Replace it?"
            alert.informativeText = isCN
                ? "目标位置已存在同名项目，替换将覆盖原有内容。"
                : "An item with the same name already exists in this location. Replacing it will overwrite its current contents."

            let replaceBtn = alert.addButton(withTitle: isCN ? "替换" : "Replace")
            replaceBtn.hasDestructiveAction = true
            _ = alert.addButton(withTitle: isCN ? "保留两者" : "Keep Both")
            if self.allowMultiple {
                _ = alert.addButton(withTitle: isCN ? "跳过" : "Skip")
                let cancelBtn = alert.addButton(withTitle: isCN ? "取消" : "Cancel")
                cancelBtn.keyEquivalent = "\u{1b}"
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = isCN ? "应用于全部同名项" : "Apply to all"
            } else {
                let cancelBtn = alert.addButton(withTitle: isCN ? "取消" : "Cancel")
                cancelBtn.keyEquivalent = "\u{1b}"
            }

            let mapResponse: (NSApplication.ModalResponse) -> ExtractionConflictResolution = { response in
                let resolution: ExtractionConflictResolution
                switch response {
                case .alertFirstButtonReturn:
                    resolution = .replace
                case .alertSecondButtonReturn:
                    resolution = .keepBoth
                case .alertThirdButtonReturn:
                    resolution = self.allowMultiple ? .skip : .cancel
                default:
                    resolution = .cancel
                }
                if self.allowMultiple,
                   alert.suppressionButton?.state == .on,
                   resolution != .cancel {
                    self.rememberedResolution = resolution
                }
                return resolution
            }

            let presentAlert = {
                if let win = self.window {
                    win.makeKeyAndOrderFront(nil)
                    alert.beginSheetModal(for: win) { response in
                        chosen = mapResponse(response)
                        semaphore.signal()
                    }
                } else {
                    chosen = mapResponse(alert.runModal())
                    semaphore.signal()
                }
            }

            if NSApp.isActive {
                presentAlert()
            } else {
                var presented = false
                var token: NSObjectProtocol?
                let triggerOnce = {
                    guard !presented else { return }
                    presented = true
                    if let t = token {
                        NotificationCenter.default.removeObserver(t)
                        token = nil
                    }
                    presentAlert()
                }
                token = NotificationCenter.default.addObserver(
                    forName: NSApplication.didBecomeActiveNotification,
                    object: NSApp,
                    queue: .main
                ) { _ in
                    triggerOnce()
                }
                NSApp.activate(ignoringOtherApps: true)
                self.window?.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    triggerOnce()
                }
            }
        }

        semaphore.wait()
        return chosen
    }
}

final class ArchivePasswordPrompter {
    static func prompt(
        archiveName: String,
        window: NSWindow? = nil,
        reason: String? = nil,
        initialValue: String? = nil
    ) -> String? {
        let showOnMain: () -> String? = {
            let isCN = ArchiveLocalization.isChinese
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = isCN ? "输入压缩包密码" : "Enter Archive Password"
            if window != nil {
                alert.informativeText = reason ?? ""
            } else if let reason, !reason.isEmpty {
                alert.informativeText = "\(archiveName)\n\(reason)"
            } else {
                alert.informativeText = archiveName
            }
            alert.addButton(withTitle: isCN ? "确定" : "OK")
            let cancelBtn = alert.addButton(withTitle: isCN ? "取消" : "Cancel")
            cancelBtn.keyEquivalent = "\u{1b}"

            let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            input.placeholderString = isCN ? "密码" : "Password"
            input.stringValue = initialValue ?? ""
            alert.accessoryView = input
            alert.layout()

            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            alert.window.initialFirstResponder = input
            alert.window.makeFirstResponder(input)

            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else { return nil }
            return input.stringValue
        }

        if Thread.isMainThread {
            return showOnMain()
        }
        var result: String?
        DispatchQueue.main.sync {
            result = showOnMain()
        }
        return result
    }

    static func promptAndVerify(
        archiveURL: URL,
        window: NSWindow? = nil,
        customReason: String? = nil,
        initialValue: String? = nil
    ) -> String? {
        let isCN = ArchiveLocalization.isChinese
        var reason = customReason
        var currentInitial = initialValue
        while true {
            guard let entered = prompt(
                archiveName: archiveURL.lastPathComponent,
                window: window,
                reason: reason,
                initialValue: currentInitial
            ) else {
                return nil
            }
            if entered.isEmpty {
                reason = isCN ? "密码不能为空，请重新输入。" : "Password cannot be empty. Please try again."
                currentInitial = ""
                continue
            }
            if ArchiveEngine.verifyPassphrase(archiveURL: archiveURL, passphrase: entered) {
                return entered
            }
            reason = isCN ? "密码错误，请重新输入。" : "Incorrect password. Please try again."
            currentInitial = ""
        }
    }
}

enum ArchiveEngine {
    static let supportedExtensions: Set<String> = [
        // Standard archive formats
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2",
        "xz", "txz", "lzma", "zst", "zstd", "iso", "lha", "lzh",
        "cab", "cpio", "xar", "z", "arc", "pax",
        // ZIP-based container formats (supported on demand, not default handler)
        "jar", "war", "ear", "apk", "ipa", "xpi", "crx", "epub", "cbz",
        "docx", "xlsx", "pptx", "odt", "ods", "odp", "nupkg", "whl", "vsix"
    ]

    static func isSupportedArchive(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    static func isZipArchive(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let zipLike: Set<String> = [
            "zip", "jar", "war", "ear", "apk", "ipa", "xpi", "crx", "epub", "cbz",
            "docx", "xlsx", "pptx", "odt", "ods", "odp", "nupkg", "whl", "vsix"
        ]
        return zipLike.contains(ext)
    }

    static func baseFolderName(for url: URL) -> String {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        let doubleExts = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.lzma", ".tar.zst", ".tar.z"]
        for ext in doubleExts where lower.hasSuffix(ext) {
            let trimmed = String(name.dropLast(ext.count))
            if !trimmed.isEmpty { return trimmed }
        }
        let single = (name as NSString).deletingPathExtension
        return single.isEmpty ? name : single
    }

    static func uniqueDestinationURL(in dir: URL, filename: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        for idx in 2...999 {
            let newName = ext.isEmpty ? "\(base) \(idx)" : "\(base) \(idx).\(ext)"
            candidate = dir.appendingPathComponent(newName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return dir.appendingPathComponent("\(UUID().uuidString)-\(filename)")
    }

    static func isPasswordError(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        return msg.contains("passphrase")
            || msg.contains("password")
            || msg.contains("encrypt")
            || msg.contains("密码")
    }

    static func verifyPassphrase(archiveURL: URL, passphrase: String) -> Bool {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        guard let archive = archive_read_new() else { return false }
        defer { archive_read_free(archive) }

        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }

        let openResult = archiveURL.path.withCString { archive_read_open_filename(archive, $0, 65_536) }
        guard openResult == ARCHIVE_OK else { return false }

        var entryPtr: OpaquePointer?
        var sawAnyEntry = false
        var buffer = [UInt8](repeating: 0, count: 4096)

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN {
                return false
            }
            guard let entry = entryPtr else { continue }
            sawAnyEntry = true

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isReg = (fileType == UInt32(AE_IFREG))
            let isEnc = archive_entry_is_encrypted(entry) != 0
            if isReg && isEnc {
                let bytesRead = buffer.withUnsafeMutableBytes { rawBuf in
                    archive_read_data(archive, rawBuf.baseAddress, rawBuf.count)
                }
                if bytesRead < 0 {
                    return false
                }
                return true
            }
            archive_read_data_skip(archive)
        }
        return sawAnyEntry
    }

    // MARK: - Read

    static func read(url: URL, passphrase: String? = nil, maxEntries: Int = 60_000) -> ArchiveParseResult {
        let archiveFileSize: Int64 = {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber {
                return size.int64Value
            }
            return 0
        }()

        guard let archive = archive_read_new() else {
            return ArchiveParseResult(
                rootNodes: [], fileCount: 0, folderCount: 0,
                totalUncompressedSize: 0, archiveFileSize: archiveFileSize,
                isMetadataEncrypted: false, hasEncryptedEntries: false,
                errorMessage: ArchiveLocalization.isChinese ? "无法初始化解压引擎" : "Failed to initialize archive reader"
            )
        }
        defer { archive_read_free(archive) }

        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        if let passphrase, !passphrase.isEmpty {
            passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
        }

        let openResult = url.path.withCString { cPath in
            archive_read_open_filename(archive, cPath, 65_536)
        }
        if openResult != ARCHIVE_OK {
            let errStr = archive_error_string(archive).map { String(cString: $0) }
            return ArchiveParseResult(
                rootNodes: [], fileCount: 0, folderCount: 0,
                totalUncompressedSize: 0, archiveFileSize: archiveFileSize,
                isMetadataEncrypted: false, hasEncryptedEntries: false,
                errorMessage: errStr ?? (ArchiveLocalization.isChinese ? "无法读取该压缩包" : "Unable to read archive")
            )
        }

        let virtualRoot = ArchiveNode(name: "", fullPath: "", isDirectory: true)
        var nodeMap: [String: ArchiveNode] = ["": virtualRoot]
        var hasEncryptedEntries = false
        var isMetadataEncrypted = false
        var entryCount = 0
        var lastError: String?

        var entryPtr: OpaquePointer?
        while entryCount < maxEntries {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN {
                if let cErr = archive_error_string(archive) {
                    let msg = String(cString: cErr)
                    lastError = msg
                    if msg.localizedCaseInsensitiveContains("encrypt") ||
                       msg.localizedCaseInsensitiveContains("passphrase") ||
                       msg.localizedCaseInsensitiveContains("password") {
                        isMetadataEncrypted = true
                    }
                }
                break
            }
            guard let entry = entryPtr else { continue }
            entryCount += 1

            if archive_entry_is_metadata_encrypted(entry) != 0 {
                isMetadataEncrypted = true
            }
            let entryEncrypted = archive_entry_is_encrypted(entry) != 0
            if entryEncrypted {
                hasEncryptedEntries = true
            }

            guard let rawPath = decodePathname(entry: entry) else {
                archive_read_data_skip(archive)
                continue
            }

            let normalized = normalizePath(rawPath)
            if normalized.isEmpty || shouldIgnorePath(normalized) {
                archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isDir = (fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/")
            let size = archive_entry_size_is_set(entry) != 0 ? max(0, archive_entry_size(entry)) : 0
            let mtime: Date? = archive_entry_mtime_is_set(entry) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
                : nil

            insertPath(
                normalized,
                isDirectory: isDir,
                size: isDir ? 0 : size,
                modifiedDate: mtime,
                isEncrypted: entryEncrypted,
                into: &nodeMap
            )

            archive_read_data_skip(archive)
        }

        if archive_read_has_encrypted_entries(archive) > 0 {
            hasEncryptedEntries = true
        }

        if virtualRoot.children.isEmpty && isMetadataEncrypted {
            return ArchiveParseResult(
                rootNodes: [], fileCount: 0, folderCount: 0,
                totalUncompressedSize: 0, archiveFileSize: archiveFileSize,
                isMetadataEncrypted: true, hasEncryptedEntries: true,
                errorMessage: ArchiveLocalization.encryptedArchive
            )
        }

        var fileCount = 0
        var folderCount = 0
        let totalSize = computeStatsAndSort(node: virtualRoot, fileCount: &fileCount, folderCount: &folderCount)

        return ArchiveParseResult(
            rootNodes: virtualRoot.children,
            fileCount: fileCount,
            folderCount: folderCount,
            totalUncompressedSize: totalSize,
            archiveFileSize: archiveFileSize,
            isMetadataEncrypted: isMetadataEncrypted,
            hasEncryptedEntries: hasEncryptedEntries,
            errorMessage: virtualRoot.children.isEmpty ? lastError : nil
        )
    }

    // MARK: - Extract

    static func extract(
        archiveURL: URL,
        node: ArchiveNode,
        to destinationURL: URL,
        passphrase: String? = nil
    ) throws {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        guard let archive = archive_read_new() else {
            throw makeError("Failed to create archive reader", code: 1)
        }
        defer { archive_read_free(archive) }

        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        if let passphrase, !passphrase.isEmpty {
            passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
        }

        let openResult = archiveURL.path.withCString { archive_read_open_filename(archive, $0, 65_536) }
        guard openResult == ARCHIVE_OK else {
            throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Unable to open archive", code: 2)
        }

        let fm = FileManager.default
        if node.isDirectory {
            try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        }

        let targetPath = node.fullPath
        let targetPrefix = targetPath + "/"
        var extractedAny = false
        var entryPtr: OpaquePointer?

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                archive_read_data_skip(archive)
                continue
            }

            let normalized = normalizePath(rawPath)
            if normalized.isEmpty || shouldIgnorePath(normalized) {
                archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))

            if !node.isDirectory {
                if normalized == targetPath && !isDir {
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        to: destinationURL,
                        isSymlink: isSymlink,
                        hardlinkRoot: nil,
                        stripPrefix: nil
                    )
                    extractedAny = true
                    break
                } else {
                    archive_read_data_skip(archive)
                }
            } else if normalized.hasPrefix(targetPrefix) {
                let relative = String(normalized.dropFirst(targetPrefix.count))
                let safeComponents = relative.split(separator: "/").filter { $0 != ".." && $0 != "." }
                guard !safeComponents.isEmpty else {
                    archive_read_data_skip(archive)
                    continue
                }
                var itemURL = destinationURL
                for comp in safeComponents {
                    itemURL.appendPathComponent(String(comp))
                }
                if isDir {
                    try fm.createDirectory(at: itemURL, withIntermediateDirectories: true)
                    archive_read_data_skip(archive)
                } else {
                    try fm.createDirectory(at: itemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        to: itemURL,
                        isSymlink: isSymlink,
                        hardlinkRoot: destinationURL,
                        stripPrefix: targetPrefix
                    )
                }
                extractedAny = true
            } else {
                archive_read_data_skip(archive)
            }
        }

        if !node.isDirectory && !extractedAny {
            throw makeError("Entry not found in archive", code: 4)
        }
    }

    static func singleTopLevelFolderName(
        archiveURL: URL,
        passphrase: String? = nil
    ) throws -> String? {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        guard let archive = archive_read_new() else {
            throw makeError("Failed to create archive reader", code: 1)
        }
        defer { archive_read_free(archive) }

        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        if let passphrase, !passphrase.isEmpty {
            passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
        }

        let openResult = archiveURL.path.withCString { archive_read_open_filename(archive, $0, 65_536) }
        guard openResult == ARCHIVE_OK else {
            throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Unable to open archive", code: 2)
        }

        var singleFolderName: String?
        var entryPtr: OpaquePointer?

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                archive_read_data_skip(archive)
                continue
            }

            let normalized = normalizePath(rawPath)
            if normalized.isEmpty || shouldIgnorePath(normalized) {
                archive_read_data_skip(archive)
                continue
            }

            let safeComponents = normalized.split(separator: "/").filter { $0 != ".." && $0 != "." }
            guard let firstComponent = safeComponents.first else {
                archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isDir = (fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/")
            if safeComponents.count == 1 && !isDir {
                return nil
            }

            let topName = String(firstComponent)
            if let existing = singleFolderName {
                if existing != topName {
                    return nil
                }
            } else {
                singleFolderName = topName
            }

            archive_read_data_skip(archive)
        }

        return singleFolderName
    }

    @discardableResult
    static func extractAllSmart(
        archiveURL: URL,
        into parentDir: URL,
        passphrase: String? = nil,
        onConflict: ((URL) -> ExtractionConflictResolution)? = nil
    ) throws -> URL? {
        let singleFolder = try singleTopLevelFolderName(archiveURL: archiveURL, passphrase: passphrase)
        let folderName = singleFolder ?? baseFolderName(for: archiveURL)
        let desiredURL = parentDir.appendingPathComponent(folderName)
        return try extractWithConflictHandling(
            desiredURL: desiredURL,
            in: parentDir,
            onConflict: onConflict
        ) { targetURL in
            try extractAll(
                archiveURL: archiveURL,
                to: targetURL,
                passphrase: passphrase,
                stripTopLevelComponent: singleFolder
            )
        }
    }

    @discardableResult
    static func extractNodeSmart(
        archiveURL: URL,
        node: ArchiveNode,
        into parentDir: URL,
        passphrase: String? = nil,
        onConflict: ((URL) -> ExtractionConflictResolution)? = nil
    ) throws -> URL? {
        let desiredURL = parentDir.appendingPathComponent(node.name)
        return try extractWithConflictHandling(
            desiredURL: desiredURL,
            in: parentDir,
            onConflict: onConflict
        ) { targetURL in
            try extract(
                archiveURL: archiveURL,
                node: node,
                to: targetURL,
                passphrase: passphrase
            )
        }
    }

    private static func extractWithConflictHandling(
        desiredURL: URL,
        in parentDir: URL,
        onConflict: ((URL) -> ExtractionConflictResolution)?,
        performExtract: (URL) throws -> Void
    ) throws -> URL? {
        let fm = FileManager.default
        if !fm.fileExists(atPath: desiredURL.path) {
            do {
                try performExtract(desiredURL)
                return desiredURL
            } catch {
                try? fm.removeItem(at: desiredURL)
                throw error
            }
        }

        let resolution = onConflict?(desiredURL) ?? .keepBoth
        switch resolution {
        case .cancel:
            throw ExtractionCancelledError()
        case .skip:
            return nil
        case .keepBoth:
            let uniqueURL = uniqueDestinationURL(in: parentDir, filename: desiredURL.lastPathComponent)
            do {
                try performExtract(uniqueURL)
                return uniqueURL
            } catch {
                try? fm.removeItem(at: uniqueURL)
                throw error
            }
        case .replace:
            let tempURL = parentDir.appendingPathComponent(".NeoZip-tmp-\(UUID().uuidString)")
            do {
                try performExtract(tempURL)
                if fm.fileExists(atPath: desiredURL.path) {
                    try fm.removeItem(at: desiredURL)
                }
                try fm.moveItem(at: tempURL, to: desiredURL)
                return desiredURL
            } catch {
                try? fm.removeItem(at: tempURL)
                throw error
            }
        }
    }

    static func extractAll(
        archiveURL: URL,
        to destinationDir: URL,
        passphrase: String? = nil,
        stripTopLevelComponent: String? = nil
    ) throws {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        guard let archive = archive_read_new() else {
            throw makeError("Failed to create archive reader", code: 1)
        }
        defer { archive_read_free(archive) }

        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        if let passphrase, !passphrase.isEmpty {
            passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
        }

        let openResult = archiveURL.path.withCString { archive_read_open_filename(archive, $0, 65_536) }
        guard openResult == ARCHIVE_OK else {
            throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Unable to open archive", code: 2)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        var entryPtr: OpaquePointer?
        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                archive_read_data_skip(archive)
                continue
            }

            let normalized = normalizePath(rawPath)
            if normalized.isEmpty || shouldIgnorePath(normalized) {
                archive_read_data_skip(archive)
                continue
            }

            var safeComponents = normalized.split(separator: "/").filter { $0 != ".." && $0 != "." }
            if let stripPrefix = stripTopLevelComponent,
               let first = safeComponents.first,
               String(first) == stripPrefix {
                safeComponents.removeFirst()
            }
            guard !safeComponents.isEmpty else {
                archive_read_data_skip(archive)
                continue
            }

            var itemURL = destinationDir
            for comp in safeComponents {
                itemURL.appendPathComponent(String(comp))
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))
            if isDir {
                try fm.createDirectory(at: itemURL, withIntermediateDirectories: true)
                archive_read_data_skip(archive)
            } else {
                try fm.createDirectory(at: itemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let hardlinkStrip = stripTopLevelComponent.map { $0 + "/" }
                try extractEntry(
                    archive: archive,
                    entry: entry,
                    to: itemURL,
                    isSymlink: isSymlink,
                    hardlinkRoot: destinationDir,
                    stripPrefix: hardlinkStrip
                )
            }
        }
    }

    // MARK: - Create & Edit (Main App)

    static func createArchive(
        from sourceURLs: [URL],
        to destinationURL: URL,
        format: ArchiveFormat,
        level: CompressionLevel = .normal,
        password: String? = nil,
        excludeMacMetadata: Bool = true
    ) throws {
        guard !sourceURLs.isEmpty else {
            throw makeError("No files selected", code: 10)
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }

        let commonParent = sourceURLs[0].deletingLastPathComponent()
        let allSameParent = sourceURLs.allSatisfy { $0.deletingLastPathComponent() == commonParent }

        var workDir = commonParent
        var tempStageDir: URL?
        let relativeNames: [String]

        if allSameParent {
            relativeNames = sourceURLs.map { $0.lastPathComponent }
        } else {
            let stage = fm.temporaryDirectory.appendingPathComponent("NeoZip-Stage-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)
            tempStageDir = stage
            workDir = stage
            var names: [String] = []
            for src in sourceURLs {
                let linkURL = uniqueDestinationURL(in: stage, filename: src.lastPathComponent)
                try fm.createSymbolicLink(at: linkURL, withDestinationURL: src)
                names.append(linkURL.lastPathComponent)
            }
            relativeNames = names
        }
        defer {
            if let stage = tempStageDir {
                try? fm.removeItem(at: stage)
            }
        }

        switch format {
        case .zip:
            let levelFlag: String = {
                switch level {
                case .fast: return "-1"
                case .normal: return "-6"
                case .best: return "-9"
                }
            }()
            var args = ["-r", "-q", levelFlag]
            if allSameParent { args.append("-y") }
            if let password, !password.isEmpty {
                args += ["-P", password]
            }
            args.append(destinationURL.path)
            args.append(contentsOf: relativeNames)
            if excludeMacMetadata {
                args += ["-x", "*.DS_Store", "*__MACOSX*", "*/._*"]
            }
            try runTool("/usr/bin/zip", arguments: args, currentDirectory: workDir)

        case .sevenZip:
            let opts: String = {
                switch level {
                case .fast: return "7zip:compression=deflate,7zip:compression-level=1"
                case .normal: return "7zip:compression=lzma2,7zip:compression-level=5"
                case .best: return "7zip:compression=lzma2,7zip:compression-level=9"
                }
            }()
            var args = ["--format", "7zip", "--options", opts]
            if !allSameParent { args.append("-L") }
            if excludeMacMetadata {
                args += ["--exclude", ".DS_Store", "--exclude", "__MACOSX", "--exclude", "._*"]
            }
            args += ["-cf", destinationURL.path]
            args.append(contentsOf: relativeNames)
            try runTool("/usr/bin/bsdtar", arguments: args, currentDirectory: workDir, env: ["COPYFILE_DISABLE": "1"])

        case .tarGz, .tarXz, .tarBz2:
            let flag: String
            switch format {
            case .tarGz: flag = "-czf"
            case .tarXz: flag = "-cJf"
            case .tarBz2: flag = "-cjf"
            default: flag = "-czf"
            }
            var args: [String] = []
            if !allSameParent { args.append("-L") }
            if excludeMacMetadata {
                args += ["--exclude", ".DS_Store", "--exclude", "__MACOSX", "--exclude", "._*"]
            }
            args += [flag, destinationURL.path]
            args.append(contentsOf: relativeNames)
            try runTool("/usr/bin/bsdtar", arguments: args, currentDirectory: workDir, env: ["COPYFILE_DISABLE": "1"])
        }
    }

    static func applyZipChanges(
        zipURL: URL,
        additions: [(sourceURL: URL, targetParentPath: String)],
        deletions: [(fullPath: String, isDirectory: Bool)],
        passphrase: String? = nil
    ) throws {
        let fm = FileManager.default
        let originalCreationDate = (try? fm.attributesOfItem(atPath: zipURL.path))?[.creationDate] as? Date
        defer {
            if let originalCreationDate {
                try? fm.setAttributes([.creationDate: originalCreationDate], ofItemAtPath: zipURL.path)
            }
        }

        // 1. Apply deletions first
        if !deletions.isEmpty {
            var targets: [String] = []
            for item in deletions {
                if item.isDirectory {
                    targets.append("\(item.fullPath)/*")
                    targets.append("\(item.fullPath)/")
                } else {
                    targets.append(item.fullPath)
                }
            }
            var args = ["-d", "-q", zipURL.path]
            args.append(contentsOf: targets)
            // zip -d returns 12 if nothing matched (e.g. already deleted); tolerate 12
            do {
                try runTool("/usr/bin/zip", arguments: args, currentDirectory: zipURL.deletingLastPathComponent())
            } catch let err as NSError where err.code == 12 {
                // Ignore "nothing to do"
            }
        }

        // 2. Apply additions preserving targetParentPath (root or subfolder)
        if !additions.isEmpty {
            let stageRoot = fm.temporaryDirectory.appendingPathComponent("NeoZip-Edit-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stageRoot, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stageRoot) }

            var relativeTargets: [String] = []
            for add in additions {
                let parentSubdir = add.targetParentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let destDir = parentSubdir.isEmpty ? stageRoot : stageRoot.appendingPathComponent(parentSubdir, isDirectory: true)
                try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                let linkURL = destDir.appendingPathComponent(add.sourceURL.lastPathComponent)
                try? fm.removeItem(at: linkURL)
                try fm.createSymbolicLink(at: linkURL, withDestinationURL: add.sourceURL)

                let rel = parentSubdir.isEmpty
                    ? add.sourceURL.lastPathComponent
                    : "\(parentSubdir)/\(add.sourceURL.lastPathComponent)"
                relativeTargets.append(rel)
            }

            var args = ["-r", "-q"]
            if let passphrase, !passphrase.isEmpty {
                args += ["-P", passphrase]
            }
            args.append(zipURL.path)
            args.append(contentsOf: relativeTargets)
            args += ["-x", "*.DS_Store", "*__MACOSX*", "*/._*"]
            try runTool("/usr/bin/zip", arguments: args, currentDirectory: stageRoot)
        }
    }

    static func updateZipPassword(
        zipURL: URL,
        currentPassphrase: String?,
        newPassphrase: String?
    ) throws {
        let accessed = zipURL.startAccessingSecurityScopedResource()
        defer { if accessed { zipURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let originalCreationDate = (try? fm.attributesOfItem(atPath: zipURL.path))?[.creationDate] as? Date
        let stageDir = fm.temporaryDirectory.appendingPathComponent("NeoZip-Rekey-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stageDir) }

        try extractAll(archiveURL: zipURL, to: stageDir, passphrase: currentPassphrase)

        let topItems = try fm.contentsOfDirectory(atPath: stageDir.path)
            .filter { $0 != ".DS_Store" && $0 != "__MACOSX" }
        guard !topItems.isEmpty else {
            throw makeError(
                ArchiveLocalization.isChinese ? "压缩包为空，无法修改密码" : "Archive is empty",
                code: 11
            )
        }

        let parentDir = zipURL.deletingLastPathComponent()
        let tempZipURL = parentDir.appendingPathComponent(".NeoZip-rekey-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZipURL) }

        var args = ["-r", "-q", "-y", "-6"]
        if let newPassphrase, !newPassphrase.isEmpty {
            args += ["-P", newPassphrase]
        }
        args.append(tempZipURL.path)
        args.append(contentsOf: topItems)
        args += ["-x", "*.DS_Store", "*__MACOSX*", "*/._*"]

        try runTool("/usr/bin/zip", arguments: args, currentDirectory: stageDir)
        _ = try fm.replaceItemAt(zipURL, withItemAt: tempZipURL)
        if let originalCreationDate {
            try? fm.setAttributes([.creationDate: originalCreationDate], ofItemAtPath: zipURL.path)
        }
    }

    private static func runTool(
        _ launchPath: String,
        arguments: [String],
        currentDirectory: URL,
        env: [String: String] = [:]
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments
        proc.currentDirectoryURL = currentDirectory
        if !env.isEmpty {
            var merged = ProcessInfo.processInfo.environment
            for (k, v) in env { merged[k] = v }
            proc.environment = merged
        }
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw makeError(errText?.isEmpty == false ? errText! : "Command failed (\(proc.terminationStatus))", code: Int(proc.terminationStatus))
        }
    }

    // MARK: - Private Helpers

    private static func extractEntry(
        archive: OpaquePointer,
        entry: OpaquePointer,
        to itemURL: URL,
        isSymlink: Bool,
        hardlinkRoot: URL?,
        stripPrefix: String?
    ) throws {
        let fm = FileManager.default
        if isSymlink, let target = decodeSymlink(entry: entry), !target.isEmpty {
            _ = unlink(itemURL.path)
            try fm.createSymbolicLink(atPath: itemURL.path, withDestinationPath: target)
            archive_read_data_skip(archive)
            return
        }

        if let root = hardlinkRoot, let rawHardlink = decodeHardlink(entry: entry), !rawHardlink.isEmpty {
            var normLink = normalizePath(rawHardlink)
            if let prefix = stripPrefix, normLink.hasPrefix(prefix) {
                normLink = String(normLink.dropFirst(prefix.count))
            }
            let comps = normLink.split(separator: "/").filter { $0 != ".." && $0 != "." }
            if !comps.isEmpty {
                var targetURL = root
                for c in comps { targetURL.appendPathComponent(String(c)) }
                if fm.fileExists(atPath: targetURL.path) {
                    _ = unlink(itemURL.path)
                    try fm.linkItem(at: targetURL, to: itemURL)
                    archive_read_data_skip(archive)
                    return
                }
            }
        }

        _ = unlink(itemURL.path)
        try writeEntryData(archive: archive, to: itemURL)

        let perm: mode_t = archive_entry_perm(entry) & 0o777
        if perm != 0 {
            _ = chmod(itemURL.path, perm | 0o200)
        }
        if archive_entry_mtime_is_set(entry) != 0 {
            let mtime = Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry)))
            try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: itemURL.path)
        }
    }

    private static func decodeSymlink(entry: OpaquePointer) -> String? {
        if let utf8Ptr = archive_entry_symlink_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        guard let rawPtr = archive_entry_symlink(entry) else { return nil }
        return decodeRawCString(rawPtr)
    }

    private static func decodeHardlink(entry: OpaquePointer) -> String? {
        if let utf8Ptr = archive_entry_hardlink_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        guard let rawPtr = archive_entry_hardlink(entry) else { return nil }
        return decodeRawCString(rawPtr)
    }

    private static func decodeRawCString(_ rawPtr: UnsafePointer<CChar>) -> String? {
        let rawData = Data(bytes: rawPtr, count: strlen(rawPtr))
        if let utf8 = String(data: rawData, encoding: .utf8) { return utf8 }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gbk = String(data: rawData, encoding: gb18030) { return gbk }
        if let sjis = String(data: rawData, encoding: .shiftJIS) { return sjis }
        return String(data: rawData, encoding: .isoLatin1)
    }

    private static func writeEntryData(archive: OpaquePointer, to fileURL: URL) throws {
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }

        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuf in
                archive_read_data(archive, rawBuf.baseAddress, rawBuf.count)
            }
            if bytesRead == 0 { break }
            if bytesRead < 0 {
                let msg = archive_error_string(archive).map { String(cString: $0) }
                    ?? (ArchiveLocalization.isChinese ? "解压失败（可能需要密码或密码错误）" : "Extraction failed (archive may be encrypted)")
                throw makeError(msg, code: 5)
            }
            handle.write(Data(bytes: buffer, count: Int(bytesRead)))
        }
    }

    private static func makeError(_ message: String, code: Int) -> NSError {
        NSError(domain: "com.local.NeoZip", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func decodePathname(entry: OpaquePointer) -> String? {
        if let utf8Ptr = archive_entry_pathname_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        guard let rawPtr = archive_entry_pathname(entry) else { return nil }
        let rawData = Data(bytes: rawPtr, count: strlen(rawPtr))
        if let utf8 = String(data: rawData, encoding: .utf8) { return utf8 }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gbk = String(data: rawData, encoding: gb18030) { return gbk }
        if let sjis = String(data: rawData, encoding: .shiftJIS) { return sjis }
        return String(data: rawData, encoding: .isoLatin1)
    }

    private static func normalizePath(_ raw: String) -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func shouldIgnorePath(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        guard let first = components.first else { return true }
        if first == "__MACOSX" { return true }
        if let last = components.last, last == ".DS_Store" || last.hasPrefix("._") { return true }
        return false
    }

    private static func insertPath(
        _ path: String,
        isDirectory: Bool,
        size: Int64,
        modifiedDate: Date?,
        isEncrypted: Bool,
        into nodeMap: inout [String: ArchiveNode]
    ) {
        let components = path.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return }

        var parentPath = ""
        for index in 0..<components.count {
            let component = components[index]
            let isLast = (index == components.count - 1)
            let currentPath = parentPath.isEmpty ? component : "\(parentPath)/\(component)"
            let nodeIsDir = isLast ? isDirectory : true

            if let existing = nodeMap[currentPath] {
                if isLast {
                    if !isDirectory { existing.size = size }
                    if let modifiedDate { existing.modifiedDate = modifiedDate }
                    if isEncrypted { existing.isEncrypted = true }
                }
            } else {
                let node = ArchiveNode(
                    name: component,
                    fullPath: currentPath,
                    isDirectory: nodeIsDir,
                    size: (isLast && !nodeIsDir) ? size : 0,
                    modifiedDate: isLast ? modifiedDate : nil,
                    isEncrypted: isLast ? isEncrypted : false
                )
                nodeMap[currentPath] = node
                nodeMap[parentPath]?.children.append(node)
            }
            parentPath = currentPath
        }
    }

    @discardableResult
    private static func computeStatsAndSort(
        node: ArchiveNode,
        fileCount: inout Int,
        folderCount: inout Int
    ) -> Int64 {
        var totalSize: Int64 = 0
        for child in node.children {
            if child.isDirectory {
                folderCount += 1
                let dirSize = computeStatsAndSort(node: child, fileCount: &fileCount, folderCount: &folderCount)
                child.size = dirSize
                totalSize += dirSize
            } else {
                fileCount += 1
                totalSize += child.size
            }
        }
        node.children.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return totalSize
    }
}

// MARK: - Bottom Toast Presenter

final class NeoToastPresenter {
    private final class ToastPillView: NSView {
        let effectView = NSVisualEffectView()
        let iconView = NSImageView()
        let messageLabel = NSTextField(labelWithString: "")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true
            layer?.shadowOpacity = 0.22
            layer?.shadowRadius = 12
            layer?.shadowOffset = CGSize(width: 0, height: -4)

            effectView.translatesAutoresizingMaskIntoConstraints = false
            effectView.material = .hudWindow
            effectView.blendingMode = .withinWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 18
            effectView.layer?.masksToBounds = true
            effectView.layer?.borderWidth = 0.5

            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.setContentHuggingPriority(.required, for: .horizontal)
            iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
            setIcon(symbolName: "checkmark.circle.fill", tintColor: .systemGreen)

            messageLabel.translatesAutoresizingMaskIntoConstraints = false
            messageLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            messageLabel.textColor = .labelColor
            messageLabel.lineBreakMode = .byTruncatingMiddle
            messageLabel.maximumNumberOfLines = 1
            messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            effectView.addSubview(iconView)
            effectView.addSubview(messageLabel)
            addSubview(effectView)

            NSLayoutConstraint.activate([
                effectView.topAnchor.constraint(equalTo: topAnchor),
                effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
                effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
                effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
                effectView.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),

                iconView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 13),
                iconView.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16),

                messageLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 7),
                messageLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -15),
                messageLabel.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
                messageLabel.topAnchor.constraint(greaterThanOrEqualTo: effectView.topAnchor, constant: 8),
                messageLabel.bottomAnchor.constraint(lessThanOrEqualTo: effectView.bottomAnchor, constant: -8)
            ])

            updateAppearanceColors()
        }

        required init?(coder: NSCoder) { fatalError() }

        func setIcon(symbolName: String, tintColor: NSColor) {
            if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                iconView.image = img.withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
                )
            }
            iconView.contentTintColor = tintColor
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateAppearanceColors()
        }

        private func updateAppearanceColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                self.effectView.layer?.borderColor = NSColor.separatorColor.cgColor
                self.layer?.shadowColor = NSColor.black.cgColor
            }
        }
    }

    private weak var hostView: NSView?
    private var toastView: ToastPillView?
    private var bottomConstraint: NSLayoutConstraint?
    private var hideWorkItem: DispatchWorkItem?

    func show(
        message: String,
        in container: NSView,
        bottomOffset: CGFloat = 62,
        duration: TimeInterval = 1.8,
        symbolName: String = "checkmark.circle.fill",
        tintColor: NSColor = .systemGreen
    ) {
        hideWorkItem?.cancel()
        hideWorkItem = nil

        if hostView !== container {
            toastView?.removeFromSuperview()
            toastView = nil
            bottomConstraint = nil
            hostView = container
        }

        let pill: ToastPillView
        let isNew: Bool
        if let existing = toastView, existing.superview === container {
            pill = existing
            isNew = false
        } else {
            pill = ToastPillView(frame: .zero)
            container.addSubview(pill)
            let bottom = pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -(bottomOffset - 10))
            NSLayoutConstraint.activate([
                pill.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                bottom,
                pill.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -48),
                pill.widthAnchor.constraint(lessThanOrEqualToConstant: 420)
            ])
            toastView = pill
            bottomConstraint = bottom
            pill.alphaValue = 0
            container.layoutSubtreeIfNeeded()
            isNew = true
        }

        container.addSubview(pill, positioned: .above, relativeTo: nil)
        pill.setIcon(symbolName: symbolName, tintColor: tintColor)
        pill.messageLabel.stringValue = message

        if isNew || pill.alphaValue < 0.99 {
            bottomConstraint?.constant = -(bottomOffset - 10)
            container.layoutSubtreeIfNeeded()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.bottomConstraint?.animator().constant = -bottomOffset
                pill.animator().alphaValue = 1.0
            }
        } else {
            bottomConstraint?.constant = -bottomOffset
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, let currentPill = self.toastView else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.bottomConstraint?.animator().constant = -(bottomOffset - 8)
                currentPill.animator().alphaValue = 0.0
            }, completionHandler: { [weak self, weak currentPill] in
                guard let self, let currentPill else { return }
                if currentPill.alphaValue <= 0.01 {
                    currentPill.removeFromSuperview()
                    if self.toastView === currentPill {
                        self.toastView = nil
                        self.bottomConstraint = nil
                    }
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
