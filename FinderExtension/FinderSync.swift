import Cocoa
import FinderSync

@objc(NeoZipFinderSync)
final class NeoZipFinderSync: FIFinderSync {
    private let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2",
        "xz", "txz", "lzma", "zst", "zstd", "iso", "lha", "lzh",
        "cab", "cpio", "xar", "z", "arc", "pax", "jar", "apk", "ipa", "war"
    ]

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    private var isChinese: Bool {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        guard let items = FIFinderSyncController.default().selectedItemURLs(), !items.isEmpty else {
            return nil
        }

        let menu = NSMenu(title: "NeoZip")
        let allArchives = items.allSatisfy { archiveExtensions.contains($0.pathExtension.lowercased()) }

        if allArchives {
            let extractItem = NSMenuItem(
                title: isChinese ? "使用 NeoZip 解压到当前文件夹" : "Extract Here with NeoZip",
                action: #selector(extractSelected),
                keyEquivalent: ""
            )
            extractItem.image = NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil)
            menu.addItem(extractItem)
        }

        let compressTitle: String
        if items.count == 1 {
            let name = items[0].lastPathComponent
            compressTitle = isChinese ? "使用 NeoZip 压缩「\(name)」…" : "Compress \"\(name)\"…"
        } else {
            compressTitle = isChinese ? "使用 NeoZip 压缩 \(items.count) 个项目…" : "Compress \(items.count) Items…"
        }
        let compressItem = NSMenuItem(title: compressTitle, action: #selector(compressSelected), keyEquivalent: "")
        compressItem.image = NSImage(systemSymbolName: "doc.zipper", accessibilityDescription: nil)
        menu.addItem(compressItem)

        return menu
    }

    @objc private func extractSelected() {
        sendAction("extract", activates: false)
    }

    @objc private func compressSelected() {
        sendAction("compress", activates: true)
    }

    private func sendAction(_ action: String, activates: Bool) {
        guard let items = FIFinderSyncController.default().selectedItemURLs(), !items.isEmpty else { return }
        var comps = URLComponents()
        comps.scheme = "neozip"
        comps.host = action
        comps.queryItems = items.map { URLQueryItem(name: "path", value: $0.path) }
        guard let url = comps.url else { return }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = activates
        NSWorkspace.shared.open(url, configuration: config, completionHandler: nil)
    }
}
