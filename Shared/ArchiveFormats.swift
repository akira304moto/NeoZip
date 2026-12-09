import Foundation

public enum ArchiveLocalizationBase {
    public static var isChinese: Bool {
        guard let lang = Locale.preferredLanguages.first?.lowercased() else { return false }
        return lang.hasPrefix("zh")
    }
}

public enum ArchiveFormats {
    /// Standard archive extensions (including single-stream compressed files and multi-part containers).
    public static let standardExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2",
        "xz", "txz", "lzma", "tlz", "zst", "zstd", "tzst", "iso", "lha", "lzh",
        "cab", "cpio", "xar", "z", "arc", "pax"
    ]

    /// ZIP-backed container formats (supported on demand).
    public static let zipContainerExtensions: Set<String> = [
        "zipx", "jar", "war", "ear", "apk", "ipa", "xpi", "crx", "epub", "cbz",
        "docx", "xlsx", "pptx", "odt", "ods", "odp", "nupkg", "whl", "vsix"
    ]

    /// All supported archive extensions across App, QuickLook, and FinderSync.
    public static let supportedExtensions: Set<String> = standardExtensions.union(zipContainerExtensions)

    public static let compoundTarSuffixes: [String] = [
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.lzma", ".tar.zst", ".tar.zstd", ".tar.z"
    ]

    public static func isSupportedArchive(url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isZipArchive(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "zip" || zipContainerExtensions.contains(ext)
    }

    public static func baseFolderName(for url: URL) -> String {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        for ext in compoundTarSuffixes where lower.hasSuffix(ext) {
            let trimmed = String(name.dropLast(ext.count))
            if !trimmed.isEmpty { return trimmed }
        }
        let single = (name as NSString).deletingPathExtension
        return single.isEmpty ? name : single
    }
}
