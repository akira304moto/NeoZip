import AppKit
import Foundation
import QuartzCore
import UniformTypeIdentifiers

// MARK: - Models

public final class ArchiveNode: NSObject {
    public let name: String
    public let fullPath: String
    public let isDirectory: Bool
    public var size: Int64
    public var modifiedDate: Date?
    public var isEncrypted: Bool
    public var isSymlink: Bool
    public var isHardlink: Bool
    public var symlinkTarget: String?
    public var hardlinkTarget: String?
    public var posixPermissions: mode_t
    public var children: [ArchiveNode] = []

    public var fileCount: Int = 0
    public var folderCount: Int = 0
    public var compressedFileCount: Int = 0
    private var cachedKindDescription: String?

    public var isAppBundle: Bool {
        isDirectory && name.lowercased().hasSuffix(".app")
    }

    public var kindDescription: String {
        if let cached = cachedKindDescription {
            return cached
        }
        let resolved: String
        if isSymlink {
            resolved = ArchiveLocalization.isChinese ? "替身" : "Alias"
        } else if isAppBundle {
            resolved = ArchiveLocalization.isChinese ? "应用程序" : "Application"
        } else if isDirectory {
            resolved = ArchiveLocalization.isChinese ? "文件夹" : "Folder"
        } else {
            let ext = (name as NSString).pathExtension.lowercased()
            if ext.isEmpty {
                resolved = ArchiveLocalization.isChinese ? "文稿" : "Document"
            } else {
                resolved = ArchiveIconCache.kindDescription(
                    forFileName: name,
                    isDirectory: false,
                    isAppBundle: false,
                    isSymlink: false
                )
            }
        }
        cachedKindDescription = resolved
        return resolved
    }

    public init(
        name: String,
        fullPath: String,
        isDirectory: Bool,
        size: Int64 = 0,
        modifiedDate: Date? = nil,
        isEncrypted: Bool = false,
        isSymlink: Bool = false,
        isHardlink: Bool = false,
        symlinkTarget: String? = nil,
        hardlinkTarget: String? = nil,
        posixPermissions: mode_t = 0
    ) {
        self.name = name
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedDate = modifiedDate
        self.isEncrypted = isEncrypted
        self.isSymlink = isSymlink
        self.isHardlink = isHardlink
        self.symlinkTarget = symlinkTarget
        self.hardlinkTarget = hardlinkTarget
        self.posixPermissions = posixPermissions
    }

    public func deepCopy() -> ArchiveNode {
        let copy = ArchiveNode(
            name: name,
            fullPath: fullPath,
            isDirectory: isDirectory,
            size: size,
            modifiedDate: modifiedDate,
            isEncrypted: isEncrypted,
            isSymlink: isSymlink,
            isHardlink: isHardlink,
            symlinkTarget: symlinkTarget,
            hardlinkTarget: hardlinkTarget,
            posixPermissions: posixPermissions
        )
        copy.fileCount = fileCount
        copy.folderCount = folderCount
        copy.compressedFileCount = compressedFileCount
        copy.cachedKindDescription = cachedKindDescription
        copy.children = children.map { $0.deepCopy() }
        return copy
    }
}

public struct ArchiveParseResult {
    public let rootNodes: [ArchiveNode]
    public let fileCount: Int
    public let folderCount: Int
    public let totalUncompressedSize: Int64
    public let archiveFileSize: Int64
    public let volumeCount: Int
    public let isMetadataEncrypted: Bool
    public let hasEncryptedEntries: Bool
    public let errorMessage: String?

    public init(
        rootNodes: [ArchiveNode],
        fileCount: Int,
        folderCount: Int,
        totalUncompressedSize: Int64,
        archiveFileSize: Int64,
        volumeCount: Int = 1,
        isMetadataEncrypted: Bool,
        hasEncryptedEntries: Bool,
        errorMessage: String?
    ) {
        self.rootNodes = rootNodes
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.totalUncompressedSize = totalUncompressedSize
        self.archiveFileSize = archiveFileSize
        self.volumeCount = volumeCount
        self.isMetadataEncrypted = isMetadataEncrypted
        self.hasEncryptedEntries = hasEncryptedEntries
        self.errorMessage = errorMessage
    }
}

public enum ArchiveFormat: String, CaseIterable {
    case zip = "zip"
    case sevenZip = "7z"
    case tarGz = "tar.gz"
    case tarXz = "tar.xz"
    case tarBz2 = "tar.bz2"

    public var displayName: String {
        switch self {
        case .zip: return "ZIP"
        case .sevenZip: return "7Z"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tarBz2: return "TAR.BZ2"
        }
    }

    public var fileExtension: String { rawValue }
}

public enum CompressionLevel: Int, CaseIterable {
    case fast = 0
    case normal = 1
    case best = 2

    public var displayName: String {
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

public enum PassphraseCheckResult: Equatable {
    case valid
    case invalid
    case indeterminate
}

public enum ArchiveError: LocalizedError {
    case unsafePath(String)
    case unsafeLink(String)
    case entryNotFound(String)

    public var errorDescription: String? {
        let isCN = ArchiveLocalization.isChinese
        switch self {
        case .unsafePath(let path):
            return isCN ? "检测到不安全的路径（阻止路径穿越）：\(path)" : "Blocked unsafe archive path: \(path)"
        case .unsafeLink(let path):
            return isCN ? "检测到越界或危险链接：\(path)" : "Blocked unsafe archive link: \(path)"
        case .entryNotFound(let name):
            return isCN ? "压缩包中未找到文件：\(name)" : "Entry not found in archive: \(name)"
        }
    }
}

// MARK: - Localization Helpers

public enum ArchiveLocalization {
    public static var isChinese: Bool { ArchiveLocalizationBase.isChinese }

    public static var nameColumn: String { isChinese ? "名称" : "Name" }
    public static var dateColumn: String { isChinese ? "修改日期" : "Date Modified" }
    public static var sizeColumn: String { isChinese ? "大小" : "Size" }
    public static var kindColumn: String { isChinese ? "种类" : "Kind" }
    public static var emptyArchive: String { isChinese ? "压缩包 (空文档)" : "Archive (Empty)" }
    public static var encryptedArchive: String { isChinese ? "文档已加密，需要密码才能查看！" : "Archive is encrypted and requires a password!" }

    public static func copiedToastMessage(urls: [URL]) -> String {
        if urls.count == 1 {
            let name = urls[0].lastPathComponent
            return isChinese ? "已复制「\(name)」" : "Copied \"\(name)\""
        }
        return isChinese ? "已复制 \(urls.count) 个项目" : "Copied \(urls.count) items"
    }

    public static func summaryAttributedText(
        archiveSize: Int64,
        originalSize: Int64,
        fileCount: Int,
        folderCount: Int,
        volumeCount: Int = 1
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

        let archiveStr = ArchiveFormatters.formatBytes(archiveSize)
        let originalStr = ArchiveFormatters.formatBytes(originalSize)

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
            var details: [String] = []
            if volumeCount > 1 {
                details.append(isChinese ? "\(volumeCount) 个分卷" : "\(volumeCount) volumes")
            }
            if originalSize > 0 {
                details.append(isChinese ? "原文件 \(originalStr)" : "Original \(originalStr)")
            }
            guard !details.isEmpty else { return archiveStr }
            let joined = details.joined(separator: isChinese ? "，" : ", ")
            return isChinese ? "\(archiveStr)（\(joined)）" : "\(archiveStr) (\(joined))"
        }()
        let out = NSMutableAttributedString(string: countText, attributes: primaryAttrs)
        out.append(NSAttributedString(string: "   |   ", attributes: sepAttrs))
        out.append(NSAttributedString(string: sizeText, attributes: secondaryAttrs))
        return out
    }

    public static func selectionAttributedText(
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

        let selSizeStr = ArchiveFormatters.formatBytes(selectedSize)
        let archiveStr = ArchiveFormatters.formatBytes(archiveSize)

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

// MARK: - Conflict & Password Prompts

public enum ExtractionConflictResolution {
    case replace
    case keepBoth
    case skip
    case cancel
}

public struct ExtractionCancelledError: Error {}

public final class ExtractionConflictPrompter {
    private weak var window: NSWindow?
    private let allowMultiple: Bool
    private var rememberedResolution: ExtractionConflictResolution?

    public init(window: NSWindow? = nil, allowMultiple: Bool = false) {
        self.window = window
        self.allowMultiple = allowMultiple
    }

    public func resolveConflict(for existingURL: URL) -> ExtractionConflictResolution {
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

public enum ArchivePasswordPrompter {
    public static func prompt(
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

    public static func promptAndVerify(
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

// MARK: - Archive Engine

public enum ArchiveEngine {
    private static let ioBufferSize = 256 * 1024

    public static var supportedExtensions: Set<String> { ArchiveFormats.supportedExtensions }

    public static func isSupportedArchive(url: URL) -> Bool {
        ArchiveFormats.isSupportedArchive(url: url)
    }

    public static func isZipArchive(url: URL) -> Bool {
        ArchiveFormats.isZipArchive(url: url)
    }

    public static func baseFolderName(for url: URL) -> String {
        ArchiveFormats.baseFolderName(for: url)
    }

    public static func uniqueDestinationURL(in dir: URL, filename: String) -> URL {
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

    public static func isPasswordError(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        return msg.contains("passphrase")
            || msg.contains("password")
            || msg.contains("encrypt")
            || msg.contains("wrong key")
            || msg.contains("mac failed")
            || msg.contains("密码")
    }

    // MARK: - Split Volume Virtual Reader

    private final class SplitVolumeReader {
        struct VolumeEntry {
            let url: URL
            let startOffset: Int64
            let size: Int64
        }

        static let chunkSize = 65_536
        let volumes: [VolumeEntry]
        let totalSize: Int64
        var volumeCount: Int { volumes.count }

        private var position: Int64 = 0
        private var currentFD: Int32 = -1
        private var currentVolumeIndex: Int = -1
        private let buffer: UnsafeMutableRawPointer

        init(volumeURLs: [URL]) throws {
            var entries: [VolumeEntry] = []
            var offset: Int64 = 0
            let fm = FileManager.default
            for volURL in volumeURLs {
                let attrs = try fm.attributesOfItem(atPath: volURL.path)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                entries.append(VolumeEntry(url: volURL, startOffset: offset, size: max(0, size)))
                offset += max(0, size)
            }
            self.volumes = entries
            self.totalSize = offset
            self.buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.chunkSize, alignment: 16)
        }

        deinit {
            close()
            buffer.deallocate()
        }

        func close() {
            if currentFD >= 0 {
                Darwin.close(currentFD)
                currentFD = -1
                currentVolumeIndex = -1
            }
        }

        private func openVolume(at index: Int) -> Int32 {
            if currentVolumeIndex == index && currentFD >= 0 {
                return currentFD
            }
            close()
            let fd = Darwin.open(volumes[index].url.path, O_RDONLY)
            if fd >= 0 {
                currentFD = fd
                currentVolumeIndex = index
            }
            return fd
        }

        private func volumeIndex(forOffset offset: Int64) -> Int? {
            guard offset >= 0 && offset < totalSize && !volumes.isEmpty else { return nil }
            var low = 0
            var high = volumes.count - 1
            while low <= high {
                let mid = low + (high - low) / 2
                let v = volumes[mid]
                if offset < v.startOffset {
                    high = mid - 1
                } else if offset >= v.startOffset + v.size {
                    low = mid + 1
                } else {
                    return mid
                }
            }
            return nil
        }

        func readChunk(outBuffer: UnsafeMutablePointer<UnsafeRawPointer?>?) -> Int {
            guard position >= 0 && position < totalSize else { return 0 }
            guard let idx = volumeIndex(forOffset: position) else { return 0 }
            let fd = openVolume(at: idx)
            guard fd >= 0 else { return -1 }
            let vol = volumes[idx]
            let localOffset = position - vol.startOffset
            let remaining = vol.size - localOffset
            let toRead = Int(min(Int64(Self.chunkSize), remaining))
            guard toRead > 0 else { return 0 }

            while true {
                let n = Darwin.pread(fd, buffer, toRead, off_t(localOffset))
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return n }
                position += Int64(n)
                outBuffer?.pointee = UnsafeRawPointer(buffer)
                return n
            }
        }

        func skip(request: Int64) -> Int64 {
            guard request > 0 else { return 0 }
            let actual = min(request, max(0, totalSize - position))
            position += actual
            return actual
        }

        func seek(offset: Int64, whence: Int32) -> Int64 {
            let target: Int64
            switch whence {
            case SEEK_SET: target = offset
            case SEEK_CUR: target = position + offset
            case SEEK_END: target = totalSize + offset
            default: return Int64(ARCHIVE_FATAL)
            }
            guard target >= 0 else { return Int64(ARCHIVE_FATAL) }
            position = target
            return position
        }
    }

    private final class ArchiveReadSession {
        let archive: OpaquePointer
        private let splitReader: SplitVolumeReader?
        let totalArchiveSize: Int64
        let volumeCount: Int
        let canonicalURL: URL

        init(
            archive: OpaquePointer,
            splitReader: SplitVolumeReader?,
            totalArchiveSize: Int64,
            volumeCount: Int,
            canonicalURL: URL
        ) {
            self.archive = archive
            self.splitReader = splitReader
            self.totalArchiveSize = totalArchiveSize
            self.volumeCount = volumeCount
            self.canonicalURL = canonicalURL
        }

        deinit {
            archive_read_free(archive)
        }
    }

    private static let splitReadCallback: archive_read_callback_t = { _, clientData, bufferPtr in
        guard let clientData else { return -1 }
        let reader = Unmanaged<SplitVolumeReader>.fromOpaque(clientData).takeUnretainedValue()
        return reader.readChunk(outBuffer: bufferPtr)
    }

    private static let splitSkipCallback: archive_skip_callback_t = { _, clientData, request in
        guard let clientData else { return 0 }
        let reader = Unmanaged<SplitVolumeReader>.fromOpaque(clientData).takeUnretainedValue()
        return reader.skip(request: request)
    }

    private static let splitSeekCallback: archive_seek_callback_t = { _, clientData, offset, whence in
        guard let clientData else { return Int64(ARCHIVE_FATAL) }
        let reader = Unmanaged<SplitVolumeReader>.fromOpaque(clientData).takeUnretainedValue()
        return reader.seek(offset: offset, whence: whence)
    }

    private static let splitCloseCallback: archive_close_callback_t = { _, clientData in
        if let clientData {
            let reader = Unmanaged<SplitVolumeReader>.fromOpaque(clientData).takeUnretainedValue()
            reader.close()
        }
        return ARCHIVE_OK
    }

    private static func openArchiveForReading(
        url: URL,
        passphrase: String?,
        allowRaw: Bool = true
    ) throws -> ArchiveReadSession {
        let resolution = ArchiveFormats.resolveSplitVolumes(for: url)
        switch resolution {
        case .missingVolumes(_, let missingNames):
            let isCN = ArchiveLocalization.isChinese
            let preview = missingNames.prefix(3).joined(separator: isCN ? "、" : ", ")
            let suffix: String
            if missingNames.count > 3 {
                suffix = isCN ? " 等 \(missingNames.count) 个分卷" : " and \(missingNames.count - 3) more"
            } else {
                suffix = ""
            }
            let msg = isCN ? "缺少分卷文件：\(preview)\(suffix)" : "Missing split volume(s): \(preview)\(suffix)"
            throw makeError(msg, code: 2)

        case .singleFile(let fileURL):
            guard let archive = archive_read_new() else {
                throw makeError(ArchiveLocalization.isChinese ? "无法初始化解压引擎" : "Failed to create archive reader", code: 1)
            }
            archive_read_support_filter_all(archive)
            archive_read_support_format_all(archive)
            if allowRaw { archive_read_support_format_raw(archive) }
            if let passphrase, !passphrase.isEmpty {
                passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
            }
            let openResult = fileURL.path.withCString { archive_read_open_filename(archive, $0, 65_536) }
            guard openResult == ARCHIVE_OK else {
                let errStr = archive_error_string(archive).map { String(cString: $0) }
                archive_read_free(archive)
                throw makeError(errStr ?? (ArchiveLocalization.isChinese ? "无法读取该压缩包" : "Unable to open archive"), code: 2)
            }
            let fileSize: Int64 = {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                   let size = attrs[.size] as? NSNumber {
                    return size.int64Value
                }
                return 0
            }()
            return ArchiveReadSession(
                archive: archive,
                splitReader: nil,
                totalArchiveSize: fileSize,
                volumeCount: 1,
                canonicalURL: fileURL
            )

        case .splitSet(let firstVolume, let volumes):
            let reader = try SplitVolumeReader(volumeURLs: volumes)
            guard let archive = archive_read_new() else {
                throw makeError(ArchiveLocalization.isChinese ? "无法初始化解压引擎" : "Failed to create archive reader", code: 1)
            }
            archive_read_support_filter_all(archive)
            archive_read_support_format_all(archive)
            if allowRaw { archive_read_support_format_raw(archive) }
            if let passphrase, !passphrase.isEmpty {
                passphrase.withCString { _ = archive_read_add_passphrase(archive, $0) }
            }
            _ = archive_read_set_read_callback(archive, splitReadCallback)
            _ = archive_read_set_skip_callback(archive, splitSkipCallback)
            _ = archive_read_set_seek_callback(archive, splitSeekCallback)
            _ = archive_read_set_close_callback(archive, splitCloseCallback)
            _ = archive_read_set_callback_data(archive, Unmanaged.passUnretained(reader).toOpaque())

            let openResult = archive_read_open1(archive)
            guard openResult == ARCHIVE_OK else {
                let errStr = archive_error_string(archive).map { String(cString: $0) }
                archive_read_free(archive)
                throw makeError(errStr ?? (ArchiveLocalization.isChinese ? "无法读取该分卷压缩包" : "Unable to open split archive"), code: 2)
            }
            return ArchiveReadSession(
                archive: archive,
                splitReader: reader,
                totalArchiveSize: reader.totalSize,
                volumeCount: reader.volumeCount,
                canonicalURL: firstVolume
            )
        }
    }

    /// Probes whether `passphrase` decrypts encrypted entries without falsely accepting 0-byte files or partial truncated reads.
    public static func verifyPassphraseResult(archiveURL: URL, passphrase: String) -> PassphraseCheckResult {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        guard let session = try? openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true) else {
            return .invalid
        }
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        var entryPtr: OpaquePointer?
        var sawEncryptedEntry = false
        var sawZeroByteOnly = false
        var buffer = [UInt8](repeating: 0, count: 65_536)

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF {
                if !sawEncryptedEntry {
                    return .indeterminate
                }
                return sawZeroByteOnly ? .indeterminate : .invalid
            }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                return .invalid
            }
            guard let entry = entryPtr else { continue }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isReg = (fileType == UInt32(AE_IFREG))
            let isEnc = (archive_entry_is_encrypted(entry) != 0) || (archive_entry_is_metadata_encrypted(entry) != 0)
            if isEnc { sawEncryptedEntry = true }

            if isReg && isEnc {
                var totalRead = 0
                var failed = false
                while true {
                    let bytesRead = buffer.withUnsafeMutableBytes { rawBuf in
                        archive_read_data(archive, rawBuf.baseAddress, rawBuf.count)
                    }
                    if bytesRead < 0 {
                        failed = true
                        break
                    }
                    if bytesRead == 0 {
                        break
                    }
                    totalRead += bytesRead
                }
                if failed {
                    return .invalid
                }
                if totalRead > 0 {
                    return .valid
                }
                sawZeroByteOnly = true
            } else {
                _ = archive_read_data_skip(archive)
            }
        }
    }

    public static func verifyPassphrase(archiveURL: URL, passphrase: String) -> Bool {
        let status = verifyPassphraseResult(archiveURL: archiveURL, passphrase: passphrase)
        return status == .valid || status == .indeterminate
    }

    // MARK: - Read

    public static func read(url: URL, passphrase: String? = nil, maxEntries: Int = 60_000) -> ArchiveParseResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let fallbackSize: Int64 = {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber {
                return size.int64Value
            }
            return 0
        }()

        let session: ArchiveReadSession
        do {
            session = try openArchiveForReading(url: url, passphrase: passphrase, allowRaw: true)
        } catch {
            return ArchiveParseResult(
                rootNodes: [], fileCount: 0, folderCount: 0,
                totalUncompressedSize: 0, archiveFileSize: fallbackSize,
                volumeCount: 1,
                isMetadataEncrypted: false, hasEncryptedEntries: false,
                errorMessage: error.localizedDescription
            )
        }
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive
        let archiveFileSize = session.totalArchiveSize
        let volumeCount = session.volumeCount

        let virtualRoot = ArchiveNode(name: "", fullPath: "", isDirectory: true)
        var nodeMap: [String: ArchiveNode] = ["": virtualRoot]
        var fileKeys = Set<String>()
        var hasEncryptedEntries = false
        var isMetadataEncrypted = false
        var entryCount = 0
        var lastError: String?
        var handledRawName = false

        var entryPtr: OpaquePointer?
        while entryCount < maxEntries {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                if let cErr = archive_error_string(archive) {
                    let msg = String(cString: cErr)
                    lastError = msg
                    if isPassphraseErrorMessage(msg) {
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
                _ = archive_read_data_skip(archive)
                continue
            }

            guard let classified = classifyRawPath(rawPath) else {
                // Traversal paths are skipped from browsing tree and blocked on extraction.
                _ = archive_read_data_skip(archive)
                continue
            }
            if classified.isDotRoot {
                _ = archive_read_data_skip(archive)
                continue
            }

            var normalized = classified.path
            if archive_format(archive) == ARCHIVE_FORMAT_RAW && !handledRawName && (normalized == "data" || normalized.isEmpty) {
                let derived = baseFolderName(for: url)
                normalized = derived.isEmpty ? "data" : derived
                handledRawName = true
            }

            if shouldIgnorePath(normalized) {
                _ = archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))
            let symlinkTarget = isSymlink ? decodeSymlink(entry: entry) : nil
            let hardlinkRaw = decodeHardlink(entry: entry)
            let hardlinkNormalized = hardlinkRaw.flatMap { classifyRawPath($0)?.path }
            let isHardlink = !isSymlink && !isDir && (hardlinkNormalized != nil && !hardlinkNormalized!.isEmpty)
            let perm = archive_entry_perm(entry)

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
                isSymlink: isSymlink,
                isHardlink: isHardlink,
                symlinkTarget: symlinkTarget,
                hardlinkTarget: hardlinkNormalized,
                posixPermissions: perm,
                into: &nodeMap,
                fileKeys: &fileKeys
            )

            _ = archive_read_data_skip(archive)
        }

        if archive_read_has_encrypted_entries(archive) > 0 {
            hasEncryptedEntries = true
        }

        if virtualRoot.children.isEmpty && isMetadataEncrypted {
            return ArchiveParseResult(
                rootNodes: [], fileCount: 0, folderCount: 0,
                totalUncompressedSize: 0, archiveFileSize: archiveFileSize,
                volumeCount: volumeCount,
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
            volumeCount: volumeCount,
            isMetadataEncrypted: isMetadataEncrypted,
            hasEncryptedEntries: hasEncryptedEntries,
            errorMessage: virtualRoot.children.isEmpty ? lastError : nil
        )
    }

    // MARK: - Extraction

    public static func extract(
        archiveURL: URL,
        node: ArchiveNode,
        to destinationURL: URL,
        passphrase: String? = nil
    ) throws {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        if node.isDirectory {
            try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        } else {
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let sandboxRoot = node.isDirectory ? destinationURL : destinationURL.deletingLastPathComponent()
        let canonicalRoot = resolveCanonicalPath(sandboxRoot.path)

        guard let cleanNodeClass = classifyRawPath(node.fullPath), !cleanNodeClass.isDotRoot else {
            throw ArchiveError.unsafePath(node.fullPath)
        }
        let targetPath = cleanNodeClass.path
        let targetPrefix = targetPath + "/"

        let session = try openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true)
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        var entryPtr: OpaquePointer?
        var extractedAny = false
        var deferredHardlinkTarget: String?
        var handledRawName = false

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                _ = archive_read_data_skip(archive)
                continue
            }

            guard let classified = classifyRawPath(rawPath) else {
                throw ArchiveError.unsafePath(rawPath)
            }
            if classified.isDotRoot {
                _ = archive_read_data_skip(archive)
                continue
            }

            var normalized = classified.path
            if archive_format(archive) == ARCHIVE_FORMAT_RAW && !handledRawName && (normalized == "data" || normalized.isEmpty) {
                let derived = baseFolderName(for: archiveURL)
                normalized = derived.isEmpty ? "data" : derived
                handledRawName = true
            }
            if shouldIgnorePath(normalized) {
                _ = archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))

            if !node.isDirectory {
                if normalized == targetPath && !isDir {
                    if let hardRaw = decodeHardlink(entry: entry), !hardRaw.isEmpty {
                        // Hardlink target sits at hardRaw in the archive; extract its payload directly to destinationURL!
                        guard let hardClass = classifyRawPath(hardRaw), !hardClass.isDotRoot else {
                            throw ArchiveError.unsafeLink("\(normalized) -> \(hardRaw)")
                        }
                        deferredHardlinkTarget = hardClass.path
                        _ = archive_read_data_skip(archive)
                        break
                    }
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        normArchivePath: normalized,
                        to: destinationURL,
                        canonicalRoot: canonicalRoot,
                        isSymlink: isSymlink,
                        hardlinkRoot: nil,
                        stripPrefix: nil,
                        buffer: &buffer
                    )
                    extractedAny = true
                    break
                } else {
                    _ = archive_read_data_skip(archive)
                }
            } else if normalized.hasPrefix(targetPrefix) {
                let relative = String(normalized.dropFirst(targetPrefix.count))
                guard let relClass = classifyRawPath(relative) else {
                    throw ArchiveError.unsafePath(relative)
                }
                if relClass.isDotRoot {
                    _ = archive_read_data_skip(archive)
                    continue
                }
                let itemURL = try resolveSafeDestinationURL(
                    relativePath: relClass.path,
                    destinationRoot: destinationURL,
                    canonicalRoot: canonicalRoot,
                    isDirectory: isDir
                )
                if isDir {
                    try ensureSafeDirectoryChain(relativePath: relClass.path, destinationRoot: destinationURL, canonicalRoot: canonicalRoot)
                    _ = archive_read_data_skip(archive)
                } else {
                    try ensureSafeDirectoryChain(
                        relativePath: (relClass.path as NSString).deletingLastPathComponent,
                        destinationRoot: destinationURL,
                        canonicalRoot: canonicalRoot
                    )
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        normArchivePath: normalized,
                        to: itemURL,
                        canonicalRoot: canonicalRoot,
                        isSymlink: isSymlink,
                        hardlinkRoot: destinationURL,
                        stripPrefix: targetPrefix,
                        buffer: &buffer
                    )
                }
                extractedAny = true
            } else {
                _ = archive_read_data_skip(archive)
            }
        }

        // Fallback pass for single-file TAR hardlink extraction: pull the target file's bytes into destinationURL
        if !extractedAny, let hardTarget = deferredHardlinkTarget {
            try extractRawTargetBytes(
                archiveURL: archiveURL,
                archiveTargetPath: hardTarget,
                to: destinationURL,
                canonicalRoot: canonicalRoot,
                passphrase: passphrase,
                buffer: &buffer
            )
            extractedAny = true
        }

        if !node.isDirectory && !extractedAny {
            throw makeError("Entry not found in archive", code: 4)
        }
    }

    private static func extractRawTargetBytes(
        archiveURL: URL,
        archiveTargetPath: String,
        to destinationURL: URL,
        canonicalRoot: String,
        passphrase: String?,
        buffer: inout [UInt8]
    ) throws {
        let session = try openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true)
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        var entryPtr: OpaquePointer?
        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry),
                  let cls = classifyRawPath(rawPath), !cls.isDotRoot else {
                _ = archive_read_data_skip(archive)
                continue
            }
            if cls.path == archiveTargetPath {
                let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
                if fileType != UInt32(AE_IFREG) {
                    throw ArchiveError.unsafeLink("Hardlink target is not regular: \(archiveTargetPath)")
                }
                try extractEntry(
                    archive: archive,
                    entry: entry,
                    normArchivePath: cls.path,
                    to: destinationURL,
                    canonicalRoot: canonicalRoot,
                    isSymlink: false,
                    hardlinkRoot: nil,
                    stripPrefix: nil,
                    buffer: &buffer
                )
                return
            }
            _ = archive_read_data_skip(archive)
        }
        throw ArchiveError.entryNotFound(archiveTargetPath)
    }

    /// Single-pass extraction of multiple selected nodes into `destinationDir`, preserving relative names under `destinationDir`.
    public static func extractNodes(
        archiveURL: URL,
        nodes: [ArchiveNode],
        destinationDir: URL,
        passphrase: String? = nil,
        shouldIgnoreResourceForks: Bool = false
    ) throws -> [URL] {
        guard !nodes.isEmpty else { return [] }
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let canonicalRoot = resolveCanonicalPath(destinationDir.path)

        var nodeSpecs: [(node: ArchiveNode, normPath: String, prefix: String, destBase: URL)] = []
        var exactFileMap: [String: URL] = [:]
        var hardlinkLookups: [(targetArchivePath: String, destURL: URL)] = []

        for n in nodes {
            guard let cls = classifyRawPath(n.fullPath), !cls.isDotRoot else {
                throw ArchiveError.unsafePath(n.fullPath)
            }
            let destBase = destinationDir.appendingPathComponent(n.name)
            if n.isDirectory {
                try fm.createDirectory(at: destBase, withIntermediateDirectories: true)
                nodeSpecs.append((n, cls.path, cls.path + "/", destBase))
            } else {
                exactFileMap[cls.path] = destBase
                nodeSpecs.append((n, cls.path, "", destBase))
            }
        }

        let session = try openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true)
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        var entryPtr: OpaquePointer?
        var handledRawName = false
        var producedURLs: [URL] = []

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                _ = archive_read_data_skip(archive)
                continue
            }
            guard let cls = classifyRawPath(rawPath) else {
                throw ArchiveError.unsafePath(rawPath)
            }
            if cls.isDotRoot {
                _ = archive_read_data_skip(archive)
                continue
            }

            var normalized = cls.path
            if archive_format(archive) == ARCHIVE_FORMAT_RAW && !handledRawName && (normalized == "data" || normalized.isEmpty) {
                let derived = baseFolderName(for: archiveURL)
                normalized = derived.isEmpty ? "data" : derived
                handledRawName = true
            }
            if shouldIgnoreResourceForks && shouldIgnorePath(normalized) {
                _ = archive_read_data_skip(archive)
                continue
            }

            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))

            if !isDir, let destURL = exactFileMap[normalized] {
                if let hardRaw = decodeHardlink(entry: entry), !hardRaw.isEmpty,
                   let hCls = classifyRawPath(hardRaw), !hCls.isDotRoot {
                    hardlinkLookups.append((hCls.path, destURL))
                    _ = archive_read_data_skip(archive)
                } else {
                    try ensureSafeDirectoryChain(
                        relativePath: "",
                        destinationRoot: destinationDir,
                        canonicalRoot: canonicalRoot
                    )
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        normArchivePath: normalized,
                        to: destURL,
                        canonicalRoot: canonicalRoot,
                        isSymlink: isSymlink,
                        hardlinkRoot: nil,
                        stripPrefix: nil,
                        buffer: &buffer
                    )
                    producedURLs.append(destURL)
                }
                continue
            }

            var matchedDir = false
            for spec in nodeSpecs where !spec.prefix.isEmpty && normalized.hasPrefix(spec.prefix) {
                let relative = String(normalized.dropFirst(spec.prefix.count))
                guard let relCls = classifyRawPath(relative) else {
                    throw ArchiveError.unsafePath(relative)
                }
                if relCls.isDotRoot { continue }

                let itemURL = try resolveSafeDestinationURL(
                    relativePath: relCls.path,
                    destinationRoot: spec.destBase,
                    canonicalRoot: resolveCanonicalPath(spec.destBase.path),
                    isDirectory: isDir
                )
                let baseCanonical = resolveCanonicalPath(spec.destBase.path)
                if isDir {
                    try ensureSafeDirectoryChain(relativePath: relCls.path, destinationRoot: spec.destBase, canonicalRoot: baseCanonical)
                } else {
                    try ensureSafeDirectoryChain(
                        relativePath: (relCls.path as NSString).deletingLastPathComponent,
                        destinationRoot: spec.destBase,
                        canonicalRoot: baseCanonical
                    )
                    try extractEntry(
                        archive: archive,
                        entry: entry,
                        normArchivePath: normalized,
                        to: itemURL,
                        canonicalRoot: baseCanonical,
                        isSymlink: isSymlink,
                        hardlinkRoot: spec.destBase,
                        stripPrefix: spec.prefix,
                        buffer: &buffer
                    )
                }
                matchedDir = true
                break
            }
            if !matchedDir {
                _ = archive_read_data_skip(archive)
            }
        }

        for item in hardlinkLookups {
            try extractRawTargetBytes(
                archiveURL: archiveURL,
                archiveTargetPath: item.targetArchivePath,
                to: item.destURL,
                canonicalRoot: canonicalRoot,
                passphrase: passphrase,
                buffer: &buffer
            )
            producedURLs.append(item.destURL)
        }

        return producedURLs
    }

    public static func singleTopLevelFolderName(
        archiveURL: URL,
        passphrase: String? = nil
    ) throws -> String? {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let session = try openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true)
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        var singleFolderName: String?
        var entryPtr: OpaquePointer?

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                _ = archive_read_data_skip(archive)
                continue
            }

            if archive_format(archive) == ARCHIVE_FORMAT_RAW {
                return nil
            }

            guard let cls = classifyRawPath(rawPath) else {
                throw ArchiveError.unsafePath(rawPath)
            }
            if cls.isDotRoot || shouldIgnorePath(cls.path) {
                _ = archive_read_data_skip(archive)
                continue
            }

            let safeComponents = cls.path.split(separator: "/")
            guard let firstComponent = safeComponents.first else {
                _ = archive_read_data_skip(archive)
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

            _ = archive_read_data_skip(archive)
        }

        return singleFolderName
    }

    public static func makeStagingDirectory(appropriateFor destinationURL: URL) throws -> URL {
        let fm = FileManager.default
        if let replacementDir = try? fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destinationURL,
            create: true
        ) {
            return replacementDir
        }
        var isDir: ObjCBool = false
        let baseDir: URL
        if fm.fileExists(atPath: destinationURL.path, isDirectory: &isDir), isDir.boolValue {
            baseDir = destinationURL
        } else {
            baseDir = destinationURL.deletingLastPathComponent()
        }
        let fallback = baseDir.appendingPathComponent(".NeoZip-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    /// Atomically replaces `desiredURL` with `sourceURL` so the original item is never lost on failure (including on iCloud Drive).
    public static func replaceItemSafely(at desiredURL: URL, with sourceURL: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: desiredURL.path) {
            try fm.moveItem(at: sourceURL, to: desiredURL)
            return
        }
        do {
            _ = try fm.replaceItemAt(
                desiredURL,
                withItemAt: sourceURL,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
            return
        } catch {
            // Fallback for cross-type replacement (e.g. file <-> directory) or non-standard volumes:
            // move existing item aside first and restore it if moving the new item fails.
            let parentDir = desiredURL.deletingLastPathComponent()
            let backupURL = parentDir.appendingPathComponent(".NeoZip-bak-\(UUID().uuidString)")
            try fm.moveItem(at: desiredURL, to: backupURL)
            do {
                try fm.moveItem(at: sourceURL, to: desiredURL)
                try? fm.removeItem(at: backupURL)
            } catch let moveError {
                try? fm.moveItem(at: backupURL, to: desiredURL)
                throw moveError
            }
        }
    }

    @discardableResult
    public static func extractAllSmart(
        archiveURL: URL,
        into parentDir: URL,
        passphrase: String? = nil,
        onConflict: ((URL) -> ExtractionConflictResolution)? = nil
    ) throws -> URL? {
        let fm = FileManager.default
        let stageRoot = try makeStagingDirectory(appropriateFor: parentDir)
        defer { try? fm.removeItem(at: stageRoot) }

        let stageDir = stageRoot.appendingPathComponent(baseFolderName(for: archiveURL), isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        try extractAll(
            archiveURL: archiveURL,
            to: stageDir,
            passphrase: passphrase,
            stripTopLevelComponent: nil
        )

        let topItems = try fm.contentsOfDirectory(at: stageDir, includingPropertiesForKeys: nil, options: [])
            .filter { !shouldIgnorePath($0.lastPathComponent) }

        let payloadURL: URL
        let desiredName: String
        if topItems.count == 1 {
            var st = stat()
            if lstat(topItems[0].path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                payloadURL = topItems[0]
                desiredName = topItems[0].lastPathComponent
            } else {
                payloadURL = stageDir
                desiredName = baseFolderName(for: archiveURL)
            }
        } else {
            payloadURL = stageDir
            desiredName = baseFolderName(for: archiveURL)
        }

        let desiredURL = parentDir.appendingPathComponent(desiredName)
        if !fm.fileExists(atPath: desiredURL.path) {
            try fm.moveItem(at: payloadURL, to: desiredURL)
            return desiredURL
        }

        let resolution = onConflict?(desiredURL) ?? .keepBoth
        switch resolution {
        case .cancel:
            throw ExtractionCancelledError()
        case .skip:
            return nil
        case .keepBoth:
            let uniqueURL = uniqueDestinationURL(in: parentDir, filename: desiredName)
            try fm.moveItem(at: payloadURL, to: uniqueURL)
            return uniqueURL
        case .replace:
            try replaceItemSafely(at: desiredURL, with: payloadURL)
            return desiredURL
        }
    }

    @discardableResult
    public static func extractNodeSmart(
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
            let stageRoot = try makeStagingDirectory(appropriateFor: desiredURL)
            defer { try? fm.removeItem(at: stageRoot) }
            let tempURL = stageRoot.appendingPathComponent(desiredURL.lastPathComponent)
            try performExtract(tempURL)
            try replaceItemSafely(at: desiredURL, with: tempURL)
            return desiredURL
        }
    }

    public static func extractAll(
        archiveURL: URL,
        to destinationDir: URL,
        passphrase: String? = nil,
        stripTopLevelComponent: String? = nil
    ) throws {
        let accessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if accessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let session = try openArchiveForReading(url: archiveURL, passphrase: passphrase, allowRaw: true)
        defer { withExtendedLifetime(session) {} }
        let archive = session.archive

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let canonicalRoot = resolveCanonicalPath(destinationDir.path)

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        var entryPtr: OpaquePointer?
        var handledRawName = false
        var deferredHardlinks: [(itemURL: URL, targetRelPath: String)] = []

        while true {
            let r = archive_read_next_header(archive, &entryPtr)
            if r == ARCHIVE_EOF { break }
            if r == ARCHIVE_RETRY { continue }
            if r < ARCHIVE_WARN {
                throw makeError(archive_error_string(archive).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let entry = entryPtr, let rawPath = decodePathname(entry: entry) else {
                _ = archive_read_data_skip(archive)
                continue
            }

            guard let cls = classifyRawPath(rawPath) else {
                throw ArchiveError.unsafePath(rawPath)
            }
            if cls.isDotRoot {
                _ = archive_read_data_skip(archive)
                continue
            }

            var normalized = cls.path
            if archive_format(archive) == ARCHIVE_FORMAT_RAW && !handledRawName && (normalized == "data" || normalized.isEmpty) {
                let derived = baseFolderName(for: archiveURL)
                normalized = derived.isEmpty ? "data" : derived
                handledRawName = true
            }
            if shouldIgnorePath(normalized) {
                _ = archive_read_data_skip(archive)
                continue
            }

            var safeComponents = normalized.split(separator: "/").map(String.init)
            if let stripPrefix = stripTopLevelComponent,
               let first = safeComponents.first,
               first == stripPrefix {
                safeComponents.removeFirst()
            }
            guard !safeComponents.isEmpty else {
                _ = archive_read_data_skip(archive)
                continue
            }

            let relPath = safeComponents.joined(separator: "/")
            let fileType = archive_entry_filetype(entry) & UInt32(AE_IFMT)
            let isSymlink = (fileType == UInt32(AE_IFLNK))
            let isDir = !isSymlink && ((fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/"))

            let itemURL = try resolveSafeDestinationURL(
                relativePath: relPath,
                destinationRoot: destinationDir,
                canonicalRoot: canonicalRoot,
                isDirectory: isDir
            )
            if isDir {
                try ensureSafeDirectoryChain(relativePath: relPath, destinationRoot: destinationDir, canonicalRoot: canonicalRoot)
                _ = archive_read_data_skip(archive)
            } else {
                try ensureSafeDirectoryChain(
                    relativePath: (relPath as NSString).deletingLastPathComponent,
                    destinationRoot: destinationDir,
                    canonicalRoot: canonicalRoot
                )
                try extractEntry(
                    archive: archive,
                    entry: entry,
                    normArchivePath: normalized,
                    to: itemURL,
                    canonicalRoot: canonicalRoot,
                    isSymlink: isSymlink,
                    hardlinkRoot: destinationDir,
                    stripPrefix: stripTopLevelComponent.map { $0 + "/" },
                    buffer: &buffer,
                    onDeferredHardlink: { item, relTarget in
                        deferredHardlinks.append((item, relTarget))
                    }
                )
            }
        }

        for pending in deferredHardlinks {
            let targetURL = try resolveSafeDestinationURL(
                relativePath: pending.targetRelPath,
                destinationRoot: destinationDir,
                canonicalRoot: canonicalRoot,
                isDirectory: false
            )
            var st = stat()
            guard lstat(targetURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                throw ArchiveError.unsafeLink("Hardlink target missing or not regular file: \(pending.targetRelPath)")
            }
            let targetCanonical = resolveCanonicalPath(targetURL.path)
            guard isPathInsideRoot(targetCanonical, canonicalRoot: canonicalRoot) else {
                throw ArchiveError.unsafeLink("Hardlink target escapes root: \(pending.targetRelPath)")
            }
            _ = unlink(pending.itemURL.path)
            if link(targetCanonical, pending.itemURL.path) != 0 {
                throw makeError("hardlink failed: \(String(cString: strerror(errno)))", code: 6)
            }
        }
    }

    // MARK: - Create & Edit (In-Process libarchive + Safe bsdtar 7z)

    @discardableResult
    public static func createArchive(
        from sourceURLs: [URL],
        to destinationURL: URL,
        format: ArchiveFormat,
        level: CompressionLevel = .normal,
        password: String? = nil,
        excludeMacMetadata: Bool = true,
        splitSizeBytes: Int64? = nil
    ) throws -> [URL] {
        guard !sourceURLs.isEmpty else {
            throw makeError("No files selected", code: 10)
        }

        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let shouldSplit = (splitSizeBytes ?? 0) > 0

        if format == .sevenZip {
            if shouldSplit, let volumeSize = splitSizeBytes {
                let tempURL = parentDir.appendingPathComponent(".NeoZip-create-\(UUID().uuidString).7z")
                defer { try? fm.removeItem(at: tempURL) }
                try createSevenZipViaBsdtar(
                    from: sourceURLs,
                    to: tempURL,
                    level: level,
                    excludeMacMetadata: excludeMacMetadata
                )
                return try splitArchiveFile(from: tempURL, destinationBaseURL: destinationURL, volumeSize: volumeSize)
            } else {
                try createSevenZipViaBsdtar(
                    from: sourceURLs,
                    to: destinationURL,
                    level: level,
                    excludeMacMetadata: excludeMacMetadata
                )
                return [destinationURL]
            }
        }

        let tempURL = parentDir.appendingPathComponent(".NeoZip-create-\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        let a = try openWritableArchive(
            tempPath: tempURL.path,
            format: format,
            level: level,
            password: password
        )
        var closed = false
        defer {
            if !closed { _ = archive_write_close(a) }
            _ = archive_write_free(a)
        }

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        var usedRootNames = Set<String>()
        for src in sourceURLs {
            var rootName = src.lastPathComponent
            if rootName.isEmpty { rootName = "item" }
            if usedRootNames.contains(rootName) {
                var idx = 2
                while usedRootNames.contains("\(rootName) \(idx)") { idx += 1 }
                rootName = "\(rootName) \(idx)"
            }
            usedRootNames.insert(rootName)

            try writeFilesystemTree(
                at: src,
                archivePath: rootName,
                to: a,
                excludeMacMetadata: excludeMacMetadata,
                excludedPaths: nil,
                buffer: &buffer
            )
        }

        if archive_write_close(a) != ARCHIVE_OK {
            let msg = archive_error_string(a).map { String(cString: $0) } ?? "Failed closing archive"
            throw makeError(msg, code: 12)
        }
        closed = true

        if shouldSplit, let volumeSize = splitSizeBytes {
            return try splitArchiveFile(from: tempURL, destinationBaseURL: destinationURL, volumeSize: volumeSize)
        }

        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
        return [destinationURL]
    }

    private static func splitArchiveFile(
        from sourceFileURL: URL,
        destinationBaseURL: URL,
        volumeSize: Int64
    ) throws -> [URL] {
        guard volumeSize > 0 else { return [destinationBaseURL] }
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: sourceFileURL.path)
        let totalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let volumeCount = max(1, Int((totalSize + volumeSize - 1) / volumeSize))
        let digitCount = max(3, String(volumeCount).count)
        let parentDir = destinationBaseURL.deletingLastPathComponent()
        let basePrefix = destinationBaseURL.lastPathComponent

        let inFD = Darwin.open(sourceFileURL.path, O_RDONLY)
        guard inFD >= 0 else {
            throw makeError("Cannot open temporary archive for splitting: \(String(cString: strerror(errno)))", code: 28)
        }
        defer { Darwin.close(inFD) }

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        var createdURLs: [URL] = []

        do {
            for volIdx in 1...volumeCount {
                let volName = ArchiveFormats.formatVolumeName(prefix: basePrefix, index: volIdx, digitCount: digitCount)
                let volURL = parentDir.appendingPathComponent(volName)
                _ = unlink(volURL.path)
                let outFD = Darwin.open(volURL.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o644)
                guard outFD >= 0 else {
                    throw makeError("Cannot create split volume \(volName): \(String(cString: strerror(errno)))", code: 29)
                }
                defer { Darwin.close(outFD) }
                createdURLs.append(volURL)

                var remaining = volumeSize
                while remaining > 0 {
                    let toRead = Int(min(Int64(buffer.count), remaining))
                    let n = buffer.withUnsafeMutableBytes { ptr in
                        Darwin.read(inFD, ptr.baseAddress, toRead)
                    }
                    if n == 0 { break }
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw makeError("Read error while splitting: \(String(cString: strerror(errno)))", code: 30)
                    }
                    var writtenTotal = 0
                    while writtenTotal < n {
                        let w = buffer.withUnsafeBytes { rawPtr -> Int in
                            guard let base = rawPtr.baseAddress else { return -1 }
                            return Darwin.write(outFD, base.advanced(by: writtenTotal), n - writtenTotal)
                        }
                        if w < 0 {
                            if errno == EINTR { continue }
                            throw makeError("Write error on \(volName): \(String(cString: strerror(errno)))", code: 31)
                        }
                        writtenTotal += w
                    }
                    remaining -= Int64(n)
                }
            }
        } catch {
            for url in createdURLs { try? fm.removeItem(at: url) }
            throw error
        }

        return createdURLs
    }

    public static func applyZipChanges(
        zipURL: URL,
        additions: [(sourceURL: URL, targetParentPath: String)],
        deletions: [(fullPath: String, isDirectory: Bool)],
        passphrase: String? = nil
    ) throws {
        guard !additions.isEmpty || !deletions.isEmpty else { return }
        let accessed = zipURL.startAccessingSecurityScopedResource()
        defer { if accessed { zipURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let originalCreationDate = (try? fm.attributesOfItem(atPath: zipURL.path))?[.creationDate] as? Date
        let parentDir = zipURL.deletingLastPathComponent()
        let tempZipURL = parentDir.appendingPathComponent(".NeoZip-edit-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZipURL) }

        let writer = try openWritableArchive(
            tempPath: tempZipURL.path,
            format: .zip,
            level: .normal,
            password: passphrase
        )
        var closed = false
        defer {
            if !closed { _ = archive_write_close(writer) }
            _ = archive_write_free(writer)
        }

        var deletedExact = Set<String>()
        var deletedPrefixes: [String] = []
        for del in deletions {
            if let cls = classifyRawPath(del.fullPath), !cls.isDotRoot {
                deletedExact.insert(cls.path)
                if del.isDirectory {
                    deletedPrefixes.append(cls.path + "/")
                }
            }
        }

        var replacedExact = Set<String>()
        var replacedPrefixes: [String] = []
        for add in additions {
            let parent = classifyRawPath(add.targetParentPath)?.path ?? ""
            let base = add.sourceURL.lastPathComponent
            let destPath = parent.isEmpty ? base : "\(parent)/\(base)"
            replacedExact.insert(destPath)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: add.sourceURL.path, isDirectory: &isDir), isDir.boolValue {
                replacedPrefixes.append(destPath + "/")
            }
        }

        let shouldDropExisting: (String) -> Bool = { path in
            if deletedExact.contains(path) || replacedExact.contains(path) { return true }
            if deletedPrefixes.contains(where: { path.hasPrefix($0) }) { return true }
            if replacedPrefixes.contains(where: { path.hasPrefix($0) }) { return true }
            return false
        }

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        _ = try copyEntries(
            fromArchiveURL: zipURL,
            toWriter: writer,
            readPassphrase: passphrase,
            buffer: &buffer,
            shouldSkipPath: shouldDropExisting
        )

        for add in additions {
            let parent = classifyRawPath(add.targetParentPath)?.path ?? ""
            let base = add.sourceURL.lastPathComponent
            let destPath = parent.isEmpty ? base : "\(parent)/\(base)"
            if deletedExact.contains(destPath) || deletedPrefixes.contains(where: { destPath.hasPrefix($0) }) {
                continue
            }
            try writeFilesystemTree(
                at: add.sourceURL,
                archivePath: destPath,
                to: writer,
                excludeMacMetadata: true,
                excludedPaths: (exact: deletedExact, prefixes: deletedPrefixes),
                buffer: &buffer
            )
        }

        if archive_write_close(writer) != ARCHIVE_OK {
            let msg = archive_error_string(writer).map { String(cString: $0) } ?? "Failed closing modified ZIP"
            throw makeError(msg, code: 13)
        }
        closed = true

        _ = try fm.replaceItemAt(zipURL, withItemAt: tempZipURL)
        if let originalCreationDate {
            try? fm.setAttributes([.creationDate: originalCreationDate], ofItemAtPath: zipURL.path)
        }
    }

    public static func updateZipPassword(
        zipURL: URL,
        currentPassphrase: String?,
        newPassphrase: String?
    ) throws {
        let accessed = zipURL.startAccessingSecurityScopedResource()
        defer { if accessed { zipURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let originalCreationDate = (try? fm.attributesOfItem(atPath: zipURL.path))?[.creationDate] as? Date
        let parentDir = zipURL.deletingLastPathComponent()
        let tempZipURL = parentDir.appendingPathComponent(".NeoZip-rekey-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZipURL) }

        let writer = try openWritableArchive(
            tempPath: tempZipURL.path,
            format: .zip,
            level: .normal,
            password: newPassphrase
        )
        var closed = false
        defer {
            if !closed { _ = archive_write_close(writer) }
            _ = archive_write_free(writer)
        }

        var buffer = [UInt8](repeating: 0, count: ioBufferSize)
        let copiedCount = try copyEntries(
            fromArchiveURL: zipURL,
            toWriter: writer,
            readPassphrase: currentPassphrase,
            buffer: &buffer,
            shouldSkipPath: { _ in false }
        )
        guard copiedCount > 0 else {
            throw makeError(
                ArchiveLocalization.isChinese ? "压缩包为空，无法修改密码" : "Archive is empty",
                code: 11
            )
        }

        if archive_write_close(writer) != ARCHIVE_OK {
            let msg = archive_error_string(writer).map { String(cString: $0) } ?? "Failed rekeying ZIP"
            throw makeError(msg, code: 14)
        }
        closed = true

        _ = try fm.replaceItemAt(zipURL, withItemAt: tempZipURL)
        if let originalCreationDate {
            try? fm.setAttributes([.creationDate: originalCreationDate], ofItemAtPath: zipURL.path)
        }
    }

    private static func createSevenZipViaBsdtar(
        from sourceURLs: [URL],
        to destinationURL: URL,
        level: CompressionLevel,
        excludeMacMetadata: Bool
    ) throws {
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
            if let stage = tempStageDir { try? fm.removeItem(at: stage) }
        }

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
        args += ["-cf", destinationURL.path, "--"]
        args.append(contentsOf: relativeNames)
        try runTool("/usr/bin/bsdtar", arguments: args, currentDirectory: workDir, env: ["COPYFILE_DISABLE": "1"])
    }

    private static func openWritableArchive(
        tempPath: String,
        format: ArchiveFormat,
        level: CompressionLevel,
        password: String?
    ) throws -> OpaquePointer {
        guard let a = archive_write_new() else {
            throw makeError("archive_write_new failed", code: 15)
        }
        var fmtRC: Int32 = ARCHIVE_OK
        switch format {
        case .zip:
            fmtRC = archive_write_set_format_zip(a)
        case .tarGz:
            fmtRC = archive_write_set_format_pax_restricted(a)
            if fmtRC == ARCHIVE_OK { fmtRC = archive_write_add_filter_gzip(a) }
        case .tarBz2:
            fmtRC = archive_write_set_format_pax_restricted(a)
            if fmtRC == ARCHIVE_OK { fmtRC = archive_write_add_filter_bzip2(a) }
        case .tarXz:
            fmtRC = archive_write_set_format_pax_restricted(a)
            if fmtRC == ARCHIVE_OK { fmtRC = archive_write_add_filter_xz(a) }
        case .sevenZip:
            archive_write_free(a)
            throw makeError("7z handled by bsdtar", code: 16)
        }

        if fmtRC != ARCHIVE_OK {
            let msg = archive_error_string(a).map { String(cString: $0) } ?? "Format init failed"
            archive_write_free(a)
            throw makeError(msg, code: 17)
        }

        let numericLevel: Int = {
            switch level {
            case .fast: return 1
            case .normal: return 6
            case .best: return 9
            }
        }()

        var options: [String] = []
        if format == .zip {
            options.append("zip:compression=deflate")
            options.append("compression-level=\(numericLevel)")
            if let pw = password, !pw.isEmpty {
                options.append("zip:encryption=aes256")
            }
        } else {
            options.append("compression-level=\(numericLevel)")
        }

        if archive_write_set_options(a, options.joined(separator: ",")) != ARCHIVE_OK {
            let msg = archive_error_string(a).map { String(cString: $0) } ?? "Options failed"
            archive_write_free(a)
            throw makeError(msg, code: 18)
        }

        if format == .zip, let pw = password, !pw.isEmpty {
            if archive_write_set_passphrase(a, pw) != ARCHIVE_OK {
                let msg = archive_error_string(a).map { String(cString: $0) } ?? "Passphrase setup failed"
                archive_write_free(a)
                throw makeError(msg, code: 19)
            }
        }

        if archive_write_open_filename(a, tempPath) != ARCHIVE_OK {
            let msg = archive_error_string(a).map { String(cString: $0) } ?? "Failed opening output archive"
            archive_write_free(a)
            throw makeError(msg, code: 20)
        }
        return a
    }

    private static func writeFilesystemTree(
        at sourceURL: URL,
        archivePath: String,
        to writer: OpaquePointer,
        excludeMacMetadata: Bool,
        excludedPaths: (exact: Set<String>, prefixes: [String])?,
        buffer: inout [UInt8]
    ) throws {
        if excludeMacMetadata && shouldIgnorePath(archivePath) {
            return
        }
        if let excl = excludedPaths {
            if excl.exact.contains(archivePath) || excl.prefixes.contains(where: { archivePath.hasPrefix($0) }) {
                return
            }
        }

        var st = stat()
        guard lstat(sourceURL.path, &st) == 0 else {
            throw makeError("lstat failed for \(sourceURL.path): \(String(cString: strerror(errno)))", code: 21)
        }

        let fileType = st.st_mode & S_IFMT
        let perm = mode_t(st.st_mode & 0o777)
        let mtime = st.st_mtimespec

        if fileType == S_IFLNK {
            var linkBuf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let len = readlink(sourceURL.path, &linkBuf, linkBuf.count - 1)
            guard len >= 0 else {
                throw makeError("readlink failed for \(sourceURL.path)", code: 22)
            }
            linkBuf[len] = 0
            let target = String(cString: linkBuf)
            guard let entry = archive_entry_new() else { throw makeError("archive_entry_new failed", code: 23) }
            defer { archive_entry_free(entry) }
            archive_entry_set_pathname(entry, archivePath)
            archive_entry_set_size(entry, 0)
            archive_entry_set_filetype(entry, UInt32(AE_IFLNK))
            archive_entry_set_perm(entry, perm)
            archive_entry_set_mtime(entry, mtime.tv_sec, mtime.tv_nsec)
            archive_entry_set_symlink(entry, target)
            if archive_write_header(writer, entry) != ARCHIVE_OK {
                throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "symlink header error", code: 24)
            }
            _ = archive_write_finish_entry(writer)
            return
        }

        if fileType == S_IFDIR {
            guard let entry = archive_entry_new() else { throw makeError("archive_entry_new failed", code: 23) }
            archive_entry_set_pathname(entry, archivePath.hasSuffix("/") ? archivePath : archivePath + "/")
            archive_entry_set_size(entry, 0)
            archive_entry_set_filetype(entry, UInt32(AE_IFDIR))
            archive_entry_set_perm(entry, perm)
            archive_entry_set_mtime(entry, mtime.tv_sec, mtime.tv_nsec)
            let hRC = archive_write_header(writer, entry)
            _ = archive_write_finish_entry(writer)
            archive_entry_free(entry)
            if hRC != ARCHIVE_OK {
                throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "dir header error", code: 24)
            }

            let children = try FileManager.default.contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: nil, options: [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                let name = child.lastPathComponent
                try writeFilesystemTree(
                    at: child,
                    archivePath: "\(archivePath)/\(name)",
                    to: writer,
                    excludeMacMetadata: excludeMacMetadata,
                    excludedPaths: excludedPaths,
                    buffer: &buffer
                )
            }
            return
        }

        guard fileType == S_IFREG else { return }

        guard let entry = archive_entry_new() else { throw makeError("archive_entry_new failed", code: 23) }
        defer { archive_entry_free(entry) }

        archive_entry_set_pathname(entry, archivePath)
        archive_entry_set_size(entry, Int64(st.st_size))
        archive_entry_set_filetype(entry, UInt32(AE_IFREG))
        archive_entry_set_perm(entry, perm)
        archive_entry_set_mtime(entry, mtime.tv_sec, mtime.tv_nsec)

        if archive_write_header(writer, entry) != ARCHIVE_OK {
            throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "file header error", code: 24)
        }

        let fd = open(sourceURL.path, O_RDONLY)
        guard fd >= 0 else {
            throw makeError("Cannot open \(sourceURL.path): \(String(cString: strerror(errno)))", code: 25)
        }
        defer { close(fd) }

        while true {
            let n = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, ptr.count)
            }
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                throw makeError("Read error on \(sourceURL.path): \(String(cString: strerror(errno)))", code: 26)
            }
            var offset = 0
            while offset < n {
                let written = buffer.withUnsafeBytes { rawPtr in
                    archive_write_data(writer, rawPtr.baseAddress?.advanced(by: offset), n - offset)
                }
                if written < 0 {
                    throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "archive_write_data failed", code: 27)
                }
                if written == 0 { break }
                offset += written
            }
        }
        _ = archive_write_finish_entry(writer)
    }

    @discardableResult
    private static func copyEntries(
        fromArchiveURL sourceURL: URL,
        toWriter writer: OpaquePointer,
        readPassphrase: String?,
        buffer: inout [UInt8],
        shouldSkipPath: (String) -> Bool
    ) throws -> Int {
        let session = try openArchiveForReading(url: sourceURL, passphrase: readPassphrase, allowRaw: false)
        defer { withExtendedLifetime(session) {} }
        let reader = session.archive

        var copiedCount = 0
        var entryPtr: OpaquePointer?
        while true {
            let rc = archive_read_next_header(reader, &entryPtr)
            if rc == ARCHIVE_EOF { break }
            if rc == ARCHIVE_RETRY { continue }
            if rc < ARCHIVE_WARN {
                throw makeError(archive_error_string(reader).map { String(cString: $0) } ?? "Archive read error", code: 3)
            }
            guard let ent = entryPtr, let rawPath = decodePathname(entry: ent) else {
                _ = archive_read_data_skip(reader)
                continue
            }
            guard let cls = classifyRawPath(rawPath) else {
                throw ArchiveError.unsafePath(rawPath)
            }
            if cls.isDotRoot || shouldSkipPath(cls.path) {
                _ = archive_read_data_skip(reader)
                continue
            }

            copiedCount += 1

            let fileType = archive_entry_filetype(ent) & UInt32(AE_IFMT)
            let isDir = (fileType == UInt32(AE_IFDIR)) || rawPath.hasSuffix("/")

            guard let newEntry = archive_entry_new() else {
                throw makeError("archive_entry_new failed", code: 23)
            }
            defer { archive_entry_free(newEntry) }

            let outName = isDir ? "\(cls.path)/" : cls.path
            archive_entry_set_pathname(newEntry, outName)
            let size = archive_entry_size_is_set(ent) != 0 ? max(0, archive_entry_size(ent)) : 0
            archive_entry_set_size(newEntry, isDir ? 0 : size)
            archive_entry_set_filetype(newEntry, isDir ? UInt32(AE_IFDIR) : fileType)
            archive_entry_set_perm(newEntry, archive_entry_perm(ent))
            if archive_entry_mtime_is_set(ent) != 0 {
                archive_entry_set_mtime(newEntry, archive_entry_mtime(ent), 0)
            }
            if fileType == UInt32(AE_IFLNK), let sym = decodeSymlink(entry: ent) {
                archive_entry_set_symlink(newEntry, sym)
            }
            if let hard = decodeHardlink(entry: ent), !hard.isEmpty, let normHard = classifyRawPath(hard)?.path {
                archive_entry_set_hardlink(newEntry, normHard)
            }

            if archive_write_header(writer, newEntry) != ARCHIVE_OK {
                throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "copy header failed", code: 24)
            }

            if !isDir && fileType == UInt32(AE_IFREG) {
                while true {
                    let bytesRead = buffer.withUnsafeMutableBytes { ptr in
                        archive_read_data(reader, ptr.baseAddress, ptr.count)
                    }
                    if bytesRead == 0 { break }
                    if bytesRead < 0 {
                        let msg = archive_error_string(reader).map { String(cString: $0) }
                            ?? (ArchiveLocalization.isChinese ? "读取失败（密码可能错误）" : "Read failed (wrong passphrase?)")
                        throw makeError(msg, code: 5)
                    }
                    var offset = 0
                    while offset < bytesRead {
                        let written = buffer.withUnsafeBytes { rawPtr in
                            archive_write_data(writer, rawPtr.baseAddress?.advanced(by: offset), bytesRead - offset)
                        }
                        if written < 0 {
                            throw makeError(archive_error_string(writer).map { String(cString: $0) } ?? "archive_write_data failed", code: 27)
                        }
                        if written == 0 { break }
                        offset += written
                    }
                }
            } else {
                _ = archive_read_data_skip(reader)
            }
            _ = archive_write_finish_entry(writer)
        }
        return copiedCount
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
        let outPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = outPipe
        try proc.run()

        // Drain stdout and stderr concurrently to prevent 64KB pipe deadlock.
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

        if proc.terminationStatus != 0 {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = !errText.isEmpty ? errText : (!outText.isEmpty ? outText : "Command failed (\(proc.terminationStatus))")
            throw makeError(detail, code: Int(proc.terminationStatus))
        }
    }

    // MARK: - Private Security, POSIX I/O, Decoding & Tree Helpers

    private static func extractEntry(
        archive: OpaquePointer,
        entry: OpaquePointer,
        normArchivePath: String,
        to itemURL: URL,
        canonicalRoot: String,
        isSymlink: Bool,
        hardlinkRoot: URL?,
        stripPrefix: String?,
        buffer: inout [UInt8],
        onDeferredHardlink: ((URL, String) -> Void)? = nil
    ) throws {
        if isSymlink, let rawTarget = decodeSymlink(entry: entry), !rawTarget.isEmpty {
            guard let safeTarget = validateRelativeSymlinkTarget(entryArchivePath: normArchivePath, rawTarget: rawTarget) else {
                _ = archive_read_data_skip(archive)
                throw ArchiveError.unsafeLink("\(normArchivePath) -> \(rawTarget)")
            }
            _ = unlink(itemURL.path)
            if symlink(safeTarget, itemURL.path) != 0 {
                throw makeError("symlink failed: \(String(cString: strerror(errno)))", code: 6)
            }
            _ = archive_read_data_skip(archive)
            return
        }

        if let root = hardlinkRoot, let rawHardlink = decodeHardlink(entry: entry), !rawHardlink.isEmpty {
            guard let linkCls = classifyRawPath(rawHardlink), !linkCls.isDotRoot else {
                _ = archive_read_data_skip(archive)
                throw ArchiveError.unsafeLink("\(normArchivePath) -> \(rawHardlink)")
            }
            var normLink = linkCls.path
            if let prefix = stripPrefix, normLink.hasPrefix(prefix) {
                normLink = String(normLink.dropFirst(prefix.count))
            }
            if !normLink.isEmpty {
                let targetURL = try resolveSafeDestinationURL(
                    relativePath: normLink,
                    destinationRoot: root,
                    canonicalRoot: canonicalRoot,
                    isDirectory: false
                )
                var st = stat()
                if lstat(targetURL.path, &st) == 0 {
                    guard (st.st_mode & S_IFMT) == S_IFREG else {
                        _ = archive_read_data_skip(archive)
                        throw ArchiveError.unsafeLink("Hardlink target is not regular file: \(normLink)")
                    }
                    let targetCanonical = resolveCanonicalPath(targetURL.path)
                    guard isPathInsideRoot(targetCanonical, canonicalRoot: canonicalRoot) else {
                        _ = archive_read_data_skip(archive)
                        throw ArchiveError.unsafeLink("Hardlink target escapes root: \(normLink)")
                    }
                    _ = unlink(itemURL.path)
                    if link(targetCanonical, itemURL.path) != 0 {
                        throw makeError("hardlink failed: \(String(cString: strerror(errno)))", code: 6)
                    }
                    _ = archive_read_data_skip(archive)
                    return
                } else if let deferHandler = onDeferredHardlink {
                    _ = archive_read_data_skip(archive)
                    deferHandler(itemURL, normLink)
                    return
                }
            }
        }

        _ = unlink(itemURL.path)
        let rawPerm: mode_t = archive_entry_perm(entry) & 0o777
        let createPerm: mode_t = rawPerm == 0 ? 0o644 : (rawPerm | 0o600)
        try writeEntryDataPOSIX(archive: archive, to: itemURL, createPerm: createPerm, finalPerm: rawPerm, entry: entry, buffer: &buffer)
    }

    private static func writeEntryDataPOSIX(
        archive: OpaquePointer,
        to fileURL: URL,
        createPerm: mode_t,
        finalPerm: mode_t,
        entry: OpaquePointer,
        buffer: inout [UInt8]
    ) throws {
        let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, createPerm)
        guard fd >= 0 else {
            throw makeError("Cannot open output file \(fileURL.lastPathComponent): \(String(cString: strerror(errno)))", code: 5)
        }
        defer { close(fd) }

        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuf in
                archive_read_data(archive, rawBuf.baseAddress, rawBuf.count)
            }
            if bytesRead == 0 { break }
            if bytesRead < 0 {
                unlink(fileURL.path)
                let msg = archive_error_string(archive).map { String(cString: $0) }
                    ?? (ArchiveLocalization.isChinese ? "解压失败（可能需要密码或密码错误）" : "Extraction failed (archive may be encrypted)")
                throw makeError(msg, code: 5)
            }
            var writtenTotal = 0
            while writtenTotal < bytesRead {
                let w = buffer.withUnsafeBytes { rawBuf -> Int in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return Darwin.write(fd, base.advanced(by: writtenTotal), bytesRead - writtenTotal)
                }
                if w < 0 {
                    if errno == EINTR { continue }
                    unlink(fileURL.path)
                    throw makeError("write failed: \(String(cString: strerror(errno)))", code: 5)
                }
                writtenTotal += w
            }
        }

        if finalPerm != 0 {
            _ = fchmod(fd, finalPerm)
        }
        if archive_entry_mtime_is_set(entry) != 0 {
            let sec = archive_entry_mtime(entry)
            var ts = [timespec(tv_sec: sec, tv_nsec: 0), timespec(tv_sec: sec, tv_nsec: 0)]
            _ = futimens(fd, &ts)
        }
    }

    private struct ClassifiedPath {
        let path: String
        let isDotRoot: Bool
    }

    private static func classifyRawPath(_ raw: String) -> ClassifiedPath? {
        if raw.utf8.contains(0) {
            return nil
        }
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        let trimmed = unified.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty || trimmed == "." {
            return ClassifiedPath(path: "", isDotRoot: true)
        }

        let comps = unified.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var cleaned: [String] = []
        for comp in comps {
            if comp.isEmpty || comp == "." { continue }
            if comp == ".." {
                return nil
            }
            if cleaned.isEmpty && comp.count >= 2 {
                let chars = Array(comp)
                if chars[1] == ":" && chars[0].isASCII && chars[0].isLetter {
                    return nil
                }
            }
            cleaned.append(comp)
        }
        if cleaned.isEmpty {
            return ClassifiedPath(path: "", isDotRoot: true)
        }
        return ClassifiedPath(path: cleaned.joined(separator: "/"), isDotRoot: false)
    }

    public static func normalizePath(_ path: String) -> String? {
        guard let cls = classifyRawPath(path), !cls.isDotRoot else { return nil }
        return cls.path
    }

    private static func resolveCanonicalPath(_ path: String) -> String {
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isPathInsideRoot(_ candidateCanonical: String, canonicalRoot: String) -> Bool {
        if candidateCanonical == canonicalRoot { return true }
        let prefix = canonicalRoot == "/" ? "/" : canonicalRoot + "/"
        return candidateCanonical.hasPrefix(prefix)
    }

    private static func ensureSafeDirectoryChain(relativePath: String, destinationRoot: URL, canonicalRoot: String) throws {
        guard !relativePath.isEmpty && relativePath != "." else { return }
        let parts = relativePath.split(separator: "/").map(String.init)
        var current = destinationRoot
        let fm = FileManager.default
        for part in parts {
            current = current.appendingPathComponent(part)
            var st = stat()
            if lstat(current.path, &st) == 0 {
                let ft = st.st_mode & S_IFMT
                if ft == S_IFLNK {
                    throw ArchiveError.unsafePath("Symlink component blocked: \(current.path)")
                }
                if ft != S_IFDIR {
                    throw ArchiveError.unsafePath("Non-directory parent blocked: \(current.path)")
                }
            } else {
                try fm.createDirectory(at: current, withIntermediateDirectories: false)
            }
        }
        let resolved = resolveCanonicalPath(current.path)
        guard isPathInsideRoot(resolved, canonicalRoot: canonicalRoot) else {
            throw ArchiveError.unsafePath("Directory escaped root: \(relativePath)")
        }
    }

    private static func resolveSafeDestinationURL(
        relativePath: String,
        destinationRoot: URL,
        canonicalRoot: String,
        isDirectory: Bool
    ) throws -> URL {
        let components = relativePath.split(separator: "/").map(String.init)
        guard !components.isEmpty else { throw ArchiveError.unsafePath(relativePath) }

        var current = destinationRoot
        let checkLimit = isDirectory ? components.count : max(0, components.count - 1)
        for i in 0..<checkLimit {
            current = current.appendingPathComponent(components[i])
            var st = stat()
            if lstat(current.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK {
                throw ArchiveError.unsafePath("Pre-existing symlink blocked: \(relativePath)")
            }
        }

        let targetURL = destinationRoot.appendingPathComponent(relativePath)
        var probe = targetURL.deletingLastPathComponent()
        var st = stat()
        while lstat(probe.path, &st) != 0 && probe.path != "/" && probe.path != destinationRoot.path {
            probe = probe.deletingLastPathComponent()
        }
        let probeCanonical = resolveCanonicalPath(probe.path)
        guard isPathInsideRoot(probeCanonical, canonicalRoot: canonicalRoot) else {
            throw ArchiveError.unsafePath("Path escaped destination directory: \(relativePath)")
        }
        return targetURL
    }

    private static func validateRelativeSymlinkTarget(entryArchivePath: String, rawTarget: String) -> String? {
        if rawTarget.isEmpty || rawTarget.utf8.contains(0) { return nil }
        let unified = rawTarget.replacingOccurrences(of: "\\", with: "/")
        if unified.hasPrefix("/") { return nil }
        let chars = Array(unified)
        if chars.count >= 2 && chars[1] == ":" && chars[0].isASCII && chars[0].isLetter { return nil }

        var stack = entryArchivePath.split(separator: "/").map(String.init)
        if !stack.isEmpty { stack.removeLast() }

        for comp in unified.split(separator: "/", omittingEmptySubsequences: false) {
            if comp.isEmpty || comp == "." { continue }
            if comp == ".." {
                if stack.isEmpty { return nil }
                stack.removeLast()
            } else {
                stack.append(String(comp))
            }
        }
        return unified
    }

    private static func isPassphraseErrorMessage(_ errStr: String) -> Bool {
        let lower = errStr.lowercased()
        return lower.contains("passphrase") || lower.contains("password") ||
               lower.contains("encrypt") || lower.contains("wrong key") ||
               lower.contains("mac failed") || lower.contains("incorrect")
    }

    private static func decodeSymlink(entry: OpaquePointer) -> String? {
        if let rawPtr = archive_entry_symlink(entry), let decoded = decodeRawCString(rawPtr), !decoded.isEmpty {
            return decoded
        }
        if let utf8Ptr = archive_entry_symlink_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        return nil
    }

    private static func decodeHardlink(entry: OpaquePointer) -> String? {
        if let rawPtr = archive_entry_hardlink(entry), let decoded = decodeRawCString(rawPtr), !decoded.isEmpty {
            return decoded
        }
        if let utf8Ptr = archive_entry_hardlink_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        return nil
    }

    private static func decodePathname(entry: OpaquePointer) -> String? {
        if let rawPtr = archive_entry_pathname(entry), let decoded = decodeRawCString(rawPtr), !decoded.isEmpty {
            return decoded
        }
        if let utf8Ptr = archive_entry_pathname_utf8(entry) {
            return String(cString: utf8Ptr)
        }
        return nil
    }

    private static let candidateEncodings: [String.Encoding] = [
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))),
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS.rawValue))),
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue))),
        .windowsCP1252,
        .isoLatin1
    ]

    public static func decodeRawCString(_ rawPtr: UnsafePointer<CChar>) -> String? {
        let len = strlen(rawPtr)
        if len == 0 { return "" }
        var isASCII = true
        for i in 0..<len {
            if UInt8(bitPattern: rawPtr[i]) >= 0x80 {
                isASCII = false
                break
            }
        }
        if isASCII {
            return String(cString: rawPtr)
        }

        let rawData = Data(bytes: rawPtr, count: len)
        if let utf8 = String(data: rawData, encoding: .utf8), !utf8.contains("\u{FFFD}") {
            return utf8
        }

        var best: String?
        var bestScore = Int.min
        for (idx, enc) in candidateEncodings.enumerated() {
            guard let decoded = String(data: rawData, encoding: enc), !decoded.contains("\u{FFFD}") else {
                continue
            }
            var score = (idx == 0 ? 1 : 0)
            var cjkCount = 0
            var hangulCount = 0
            for scalar in decoded.unicodeScalars {
                let v = scalar.value
                if v < 0x20 || (v >= 0x7F && v <= 0x9F) {
                    score -= 20
                } else if (0x3040...0x30FF).contains(v) {
                    score += 10
                } else if (0xAC00...0xD7AF).contains(v) {
                    score += 6
                    hangulCount += 1
                } else if (0x4E00...0x9FFF).contains(v) {
                    score += 6
                    cjkCount += 1
                } else if (0x3400...0x4DBF).contains(v) || (0xE000...0xF8FF).contains(v) {
                    score -= 10
                } else if (0x20...0x7E).contains(v) {
                    score += 1
                } else if (0x00A0...0x00FF).contains(v) {
                    score -= 1
                }
            }
            if hangulCount > 0 && cjkCount > hangulCount {
                score -= 6
            }
            if score > bestScore {
                bestScore = score
                best = decoded
            }
        }
        return best ?? String(decoding: rawData, as: UTF8.self)
    }

    private static func makeError(_ message: String, code: Int) -> NSError {
        NSError(domain: "com.local.NeoZip", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    public static func shouldIgnorePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        for part in parts {
            if part == "__MACOSX" { return true }
            if part.hasPrefix("._") || part == ".DS_Store" { return true }
        }
        return false
    }

    private static func insertPath(
        _ fullPath: String,
        isDirectory: Bool,
        size: Int64,
        modifiedDate: Date?,
        isEncrypted: Bool,
        isSymlink: Bool,
        isHardlink: Bool,
        symlinkTarget: String?,
        hardlinkTarget: String?,
        posixPermissions: mode_t,
        into nodeMap: inout [String: ArchiveNode],
        fileKeys: inout Set<String>
    ) {
        let parts = fullPath.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return }

        var currentPath = ""
        for (idx, part) in parts.enumerated() {
            let isLast = (idx == parts.count - 1)
            let parentPath = currentPath
            currentPath = currentPath.isEmpty ? part : "\(currentPath)/\(part)"
            let nodeIsDir = isLast ? isDirectory : true

            if nodeIsDir {
                if let existing = nodeMap[currentPath] {
                    if isLast {
                        if modifiedDate != nil && existing.modifiedDate == nil {
                            existing.modifiedDate = modifiedDate
                        }
                        if isEncrypted { existing.isEncrypted = true }
                        if existing.posixPermissions == 0 { existing.posixPermissions = posixPermissions }
                    }
                    continue
                }
                let node = ArchiveNode(
                    name: part,
                    fullPath: currentPath,
                    isDirectory: true,
                    size: 0,
                    modifiedDate: isLast ? modifiedDate : nil,
                    isEncrypted: isLast ? isEncrypted : false,
                    posixPermissions: isLast ? posixPermissions : 0
                )
                nodeMap[currentPath] = node
                nodeMap[parentPath]?.children.append(node)
            } else {
                guard !fileKeys.contains(currentPath) else { continue }
                fileKeys.insert(currentPath)
                let node = ArchiveNode(
                    name: part,
                    fullPath: currentPath,
                    isDirectory: false,
                    size: size,
                    modifiedDate: modifiedDate,
                    isEncrypted: isEncrypted,
                    isSymlink: isSymlink,
                    isHardlink: isHardlink,
                    symlinkTarget: symlinkTarget,
                    hardlinkTarget: hardlinkTarget,
                    posixPermissions: posixPermissions
                )
                nodeMap[parentPath]?.children.append(node)
            }
        }
    }

    @discardableResult
    private static func computeStatsAndSort(
        node: ArchiveNode,
        fileCount: inout Int,
        folderCount: inout Int
    ) -> Int64 {
        var totalSize: Int64 = 0
        var subFiles = 0
        var subFolders = 0
        var subCompressed = 0
        for child in node.children {
            if child.isDirectory {
                folderCount += 1
                subFolders += 1
                let dirSize = computeStatsAndSort(node: child, fileCount: &fileCount, folderCount: &folderCount)
                child.size = dirSize
                totalSize += dirSize
                subFiles += child.fileCount
                subFolders += child.folderCount
                subCompressed += child.compressedFileCount
            } else {
                fileCount += 1
                subFiles += 1
                totalSize += child.size
                let isComp = ArchiveFormats.isSupportedArchive(fileName: child.name) ? 1 : 0
                child.compressedFileCount = isComp
                subCompressed += isComp
            }
        }
        node.fileCount = subFiles
        node.folderCount = subFolders
        node.compressedFileCount = subCompressed
        node.children.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            let cmp = lhs.name.localizedStandardCompare(rhs.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.fullPath < rhs.fullPath
        }
        return totalSize
    }
}

// MARK: - Bottom Toast Presenter

public final class NeoToastPresenter {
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

    public init() {}

    public func show(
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
