import Cocoa
import FinderSync

final class NeoZipFinderSync: FIFinderSync {
    override init() {
        super.init()
        let controller = FIFinderSyncController.default()
        var urls: Set<URL> = [URL(fileURLWithPath: "/")]
        if let home = FileManager.default.homeDirectoryForCurrentUser as URL? {
            urls.insert(home)
            urls.insert(home.appendingPathComponent("Desktop"))
            urls.insert(home.appendingPathComponent("Downloads"))
            urls.insert(home.appendingPathComponent("Documents"))
        }
        controller.directoryURLs = urls
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems || menuKind == .toolbarItemMenu else {
            return nil
        }

        let selectedURLs = FIFinderSyncController.default().selectedItemURLs() ?? []
        guard !selectedURLs.isEmpty else { return nil }

        let allAreArchives = selectedURLs.allSatisfy { url in
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if exists && isDir.boolValue { return false }
            return ArchiveFormats.isSupportedArchive(url: url)
        }

        let isCN = ArchiveLocalizationBase.isChinese
        let menu = NSMenu(title: "NeoZip")

        if allAreArchives {
            let openItem = NSMenuItem(
                title: isCN ? "使用 NeoZip 浏览内容" : "Browse with NeoZip",
                action: #selector(openWithNeoZip(_:)),
                keyEquivalent: ""
            )
            openItem.target = self
            menu.addItem(openItem)

            let extractHereItem = NSMenuItem(
                title: isCN ? "解压到当前文件夹" : "Extract Here with NeoZip",
                action: #selector(extractHereAction(_:)),
                keyEquivalent: ""
            )
            extractHereItem.target = self
            menu.addItem(extractHereItem)
        } else {
            let compressItem = NSMenuItem(
                title: isCN ? "使用 NeoZip 压缩…" : "Compress with NeoZip…",
                action: #selector(compressAction(_:)),
                keyEquivalent: ""
            )
            compressItem.target = self
            menu.addItem(compressItem)
        }

        return menu
    }

    @objc private func openWithNeoZip(_ sender: AnyObject?) {
        launchNeoZip(action: "open", urls: FIFinderSyncController.default().selectedItemURLs() ?? [])
    }

    @objc private func extractHereAction(_ sender: AnyObject?) {
        launchNeoZip(action: "extract", urls: FIFinderSyncController.default().selectedItemURLs() ?? [])
    }

    @objc private func compressAction(_ sender: AnyObject?) {
        launchNeoZip(action: "compress", urls: FIFinderSyncController.default().selectedItemURLs() ?? [])
    }

    private func launchNeoZip(action: String, urls: [URL]) {
        guard !urls.isEmpty else { return }
        var comps = URLComponents()
        comps.scheme = "neozip"
        comps.host = action
        comps.queryItems = urls.map { URLQueryItem(name: "path", value: $0.path) }
        guard let deepLink = comps.url else { return }
        NSWorkspace.shared.open(deepLink)
    }
}
