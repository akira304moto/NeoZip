import Cocoa
import FinderSync

@objc(NeoZipFinderSync)
final class NeoZipFinderSync: FIFinderSync {
    private let archiveExtensions: Set<String> = ArchiveFormats.standardExtensions.union(["jar", "apk", "ipa", "war"])

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        guard let items = FIFinderSyncController.default().selectedItemURLs(), !items.isEmpty else {
            return nil
        }

        let isChinese = ArchiveLocalizationBase.isChinese
        let menu = NSMenu(title: "NeoZip")
        let allArchives = items.allSatisfy { url in
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return false
            }
            return archiveExtensions.contains(url.pathExtension.lowercased())
                || ArchiveFormats.isNumericSplitVolume(url: url)
        }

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
            compressTitle = isChinese ? "使用 NeoZip 压缩…" : "Compress with NeoZip…"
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
