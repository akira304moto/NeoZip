import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Shared Theme Colors

public enum NeoColors {
    public static let primaryText = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
    }

    public static let secondaryText = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.85, green: 0.85, blue: 0.85, alpha: 1.0)
            : NSColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1.0)
    }

    public static let accentTeal = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.22, green: 0.80, blue: 0.72, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.56, blue: 0.50, alpha: 1.0)
    }

    public static let folderTint = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.38, green: 0.76, blue: 0.96, alpha: 1.0)
            : NSColor(srgbRed: 0.16, green: 0.54, blue: 0.88, alpha: 1.0)
    }

    public static let lockOrange = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.68, blue: 0.26, alpha: 1.0)
            : NSColor(srgbRed: 0.88, green: 0.48, blue: 0.05, alpha: 1.0)
    }
}

// MARK: - Sorting, Formatting & Helpers

public enum ArchiveSortKey: String {
    case name = "NameColumn"
    case date = "DateColumn"
    case size = "SizeColumn"
    case kind = "KindColumn"
    case action = "ActionColumn"
}

public enum ArchiveFormatters {
    private static let lock = NSLock()

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    public static func formatBytes(_ size: Int64) -> String {
        lock.lock()
        defer { lock.unlock() }
        return byteFormatter.string(fromByteCount: max(0, size))
    }

    public static func formatDate(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dateFormatter.string(from: date)
    }
}

public enum ArchiveBrowserHelpers {
    public static func sortedNodes(_ nodes: [ArchiveNode], by key: ArchiveSortKey, ascending: Bool) -> [ArchiveNode] {
        nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let cmp: ComparisonResult
            switch key {
            case .name, .action:
                cmp = lhs.name.localizedStandardCompare(rhs.name)
            case .date:
                let ld = lhs.modifiedDate ?? .distantPast
                let rd = rhs.modifiedDate ?? .distantPast
                cmp = ld < rd ? .orderedAscending : (ld > rd ? .orderedDescending : .orderedSame)
            case .size:
                cmp = lhs.size < rhs.size ? .orderedAscending : (lhs.size > rhs.size ? .orderedDescending : .orderedSame)
            case .kind:
                cmp = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
            }

            if cmp == .orderedSame {
                let nameTie = lhs.name.localizedStandardCompare(rhs.name)
                if nameTie != .orderedSame {
                    return nameTie == .orderedAscending
                }
                return lhs.fullPath < rhs.fullPath
            }
            return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
    }

    public static func deduplicatedSelection(_ nodes: [ArchiveNode]) -> [ArchiveNode] {
        let sorted = nodes.sorted { $0.fullPath.count < $1.fullPath.count }
        var kept: [ArchiveNode] = []
        var dirPrefixes: [String] = []
        for node in sorted {
            let p = node.fullPath
            if dirPrefixes.contains(where: { p.hasPrefix($0) }) { continue }
            kept.append(node)
            if node.isDirectory {
                dirPrefixes.append(p + "/")
            }
        }
        return kept
    }

    public static func countTotalItems(in nodes: [ArchiveNode]) -> Int {
        var total = 0
        for node in nodes {
            total += 1
            if node.isDirectory && !node.children.isEmpty {
                total += countTotalItems(in: node.children)
            }
        }
        return total
    }

    public static func downsampledImage(at url: URL, maxPixelSize: CGFloat = 2048) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        return NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
    }
}

// MARK: - Cached Icon & Kind Lookup

public enum ArchiveIconCache {
    private static let lock = NSLock()
    private static var iconsByKey: [String: NSImage] = [:]
    private static var kindsByKey: [String: String] = [:]

    public static func icon(for node: ArchiveNode) -> NSImage {
        icon(forFileName: node.name, isDirectory: node.isDirectory, isAppBundle: node.isAppBundle)
    }

    public static func icon(forFileName name: String, isDirectory: Bool, isAppBundle: Bool) -> NSImage {
        let key: String
        if isAppBundle {
            key = "__app__"
        } else if isDirectory {
            key = "__folder__"
        } else {
            let ext = (name as NSString).pathExtension.lowercased()
            key = ext.isEmpty ? "__data__" : "ext:\(ext)"
        }

        lock.lock()
        if let hit = iconsByKey[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let image: NSImage
        if key == "__app__" {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        } else if key == "__folder__" {
            image = NSWorkspace.shared.icon(for: .folder)
        } else if key == "__data__" {
            image = NSWorkspace.shared.icon(for: .data)
        } else {
            let ext = String(key.dropFirst("ext:".count))
            if let utType = UTType(filenameExtension: ext) {
                image = NSWorkspace.shared.icon(for: utType)
            } else {
                image = NSWorkspace.shared.icon(for: .data)
            }
        }
        image.size = NSSize(width: 18, height: 18)

        lock.lock()
        if iconsByKey.count > 512 { iconsByKey.removeAll() }
        iconsByKey[key] = image
        lock.unlock()
        return image
    }

    public static func kindDescription(forFileName name: String, isDirectory: Bool, isAppBundle: Bool, isSymlink: Bool) -> String {
        let isCN = ArchiveLocalizationBase.isChinese
        if isSymlink { return isCN ? "替身" : "Alias" }
        if isAppBundle { return isCN ? "应用程序" : "Application" }
        if isDirectory { return isCN ? "文件夹" : "Folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return isCN ? "文稿" : "Document" }

        let cacheKey = "\(isCN ? "zh" : "en"):\(ext)"
        lock.lock()
        if let hit = kindsByKey[cacheKey] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let resolved: String
        if let utType = UTType(filenameExtension: ext),
           let desc = utType.localizedDescription,
           !desc.isEmpty {
            resolved = desc
        } else {
            resolved = "\(ext.uppercased()) \(isCN ? "文件" : "File")"
        }

        lock.lock()
        if kindsByKey.count > 512 { kindsByKey.removeAll() }
        kindsByKey[cacheKey] = resolved
        lock.unlock()
        return resolved
    }
}

// MARK: - Shared Table Cells & Outline View

public final class NeoTableCellView: NSTableCellView {
    public var isPrimary: Bool = true

    public override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }

    public func updateTextColor() {
        if backgroundStyle == .emphasized {
            textField?.textColor = .white
        } else {
            textField?.textColor = isPrimary ? NeoColors.primaryText : NeoColors.secondaryText
        }
    }
}

public final class NeoActionCellView: NSTableCellView {
    public let extractButton = NSButton(title: ArchiveLocalizationBase.isChinese ? "提取" : "Extract", target: nil, action: nil)
    public var node: ArchiveNode?
    public var onExtract: ((ArchiveNode, NSButton) -> Void)?

    public override init(frame frameRect: NSRect) {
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

    public func setActionVisible(_ visible: Bool) {
        extractButton.isHidden = !visible
    }

    public func resetButtonTitle() {
        extractButton.attributedTitle = NSAttributedString(string: "")
        extractButton.title = ArchiveLocalizationBase.isChinese ? "提取" : "Extract"
        extractButton.bezelColor = nil
        extractButton.isEnabled = true
    }
}

public final class NeoOutlineView: NSOutlineView {
    public var onCopy: (() -> Void)?
    public var onSpacebar: (() -> Void)?
    public var onDeleteKey: (() -> Void)?
    public var onReturnKey: (() -> Void)?
    public var onHoverRowChanged: ((Int, Int) -> Void)?
    public private(set) var hoveredRow: Int = -1
    private var hoverTrackingArea: NSTrackingArea?

    public override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        if !frame.isEmpty {
            frame.origin.x += 5
        }
        return frame
    }

    public override func updateTrackingAreas() {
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

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateHoveredRow(row(at: point))
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHoveredRow(-1)
    }

    private func updateHoveredRow(_ newRow: Int) {
        guard newRow != hoveredRow else { return }
        let oldRow = hoveredRow
        hoveredRow = newRow
        onHoverRowChanged?(oldRow, newRow)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { // Spacebar
            onSpacebar?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Forward Delete
            if let onDeleteKey {
                onDeleteKey()
                return
            }
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Numpad Enter
            if let onReturnKey {
                onReturnKey()
                return
            }
        }
        super.keyDown(with: event)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let r = self.row(at: point)
        if r >= 0 && !selectedRowIndexes.contains(r) {
            selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        }
        return super.menu(for: event)
    }

    @objc public func copy(_ sender: Any?) {
        onCopy?()
    }
}

public final class ButtonResetTracker {
    private var itemsByKey: [String: DispatchWorkItem] = [:]

    public init() {}

    public func contains(key: String) -> Bool {
        itemsByKey[key] != nil
    }

    public func cancel(key: String) {
        itemsByKey[key]?.cancel()
        itemsByKey.removeValue(forKey: key)
    }

    public func schedule(key: String, delay: TimeInterval = 1.5, block: @escaping () -> Void) {
        itemsByKey[key]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.itemsByKey.removeValue(forKey: key)
            block()
        }
        itemsByKey[key] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    public func cancelAll() {
        for item in itemsByKey.values {
            item.cancel()
        }
        itemsByKey.removeAll()
    }
}
