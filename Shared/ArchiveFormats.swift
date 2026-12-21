import Foundation

public enum ArchiveLocalizationBase {
    public static var isChinese: Bool {
        guard let lang = Locale.preferredLanguages.first?.lowercased() else { return false }
        return lang.hasPrefix("zh")
    }
}

public struct NumericSplitVolumeInfo: Equatable {
    public let prefix: String
    public let index: Int
    public let digitCount: Int
}

public enum SplitVolumeResolution {
    case singleFile(URL)
    case splitSet(firstVolume: URL, volumes: [URL])
    case missingVolumes(expectedFirst: String, missingNames: [String])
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

    /// Parses numeric split volume names such as `archive.7z.001`, `backup.zip.002`, `data.001`, `part.0001`.
    public static func parseNumericSplitVolume(fileName: String) -> NumericSplitVolumeInfo? {
        guard let dotIdx = fileName.lastIndex(of: ".") else { return nil }
        let prefix = String(fileName[..<dotIdx])
        let ext = String(fileName[fileName.index(after: dotIdx)...])
        guard !prefix.isEmpty, ext.count >= 3 else { return nil }
        for scalar in ext.unicodeScalars {
            if scalar.value < 48 || scalar.value > 57 { return nil }
        }
        guard let index = Int(ext), index >= 1 else { return nil }
        return NumericSplitVolumeInfo(prefix: prefix, index: index, digitCount: ext.count)
    }

    public static func isNumericSplitVolume(fileName: String) -> Bool {
        parseNumericSplitVolume(fileName: fileName) != nil
    }

    public static func isNumericSplitVolume(url: URL) -> Bool {
        parseNumericSplitVolume(fileName: url.lastPathComponent) != nil
    }

    public static func isSupportedArchive(fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return supportedExtensions.contains(ext) || isNumericSplitVolume(fileName: fileName)
    }

    public static func isSupportedArchive(url: URL) -> Bool {
        isSupportedArchive(fileName: url.lastPathComponent)
    }

    public static func isZipArchive(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "zip" || zipContainerExtensions.contains(ext)
    }

    public static func formatVolumeName(prefix: String, index: Int, digitCount: Int) -> String {
        let numStr = String(index)
        let padCount = max(0, digitCount - numStr.count)
        let padded = padCount > 0 ? String(repeating: "0", count: padCount) + numStr : numStr
        return "\(prefix).\(padded)"
    }

    /// Discovers all sibling volumes belonging to a `.001` / `.002` ... numeric split set in the same directory.
    public static func resolveSplitVolumes(for url: URL) -> SplitVolumeResolution {
        guard let targetInfo = parseNumericSplitVolume(fileName: url.lastPathComponent) else {
            return .singleFile(url)
        }

        let dir = url.deletingLastPathComponent()
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: []
        )) ?? []

        let baseWidth = min(targetInfo.digitCount, 3)
        let targetPrefixLower = targetInfo.prefix.lowercased()

        func matchesVolume(_ candidate: URL, caseInsensitive: Bool) -> NumericSplitVolumeInfo? {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
                return nil
            }
            guard let info = parseNumericSplitVolume(fileName: candidate.lastPathComponent) else {
                return nil
            }
            let prefixMatch = caseInsensitive
                ? (info.prefix.lowercased() == targetPrefixLower)
                : (info.prefix == targetInfo.prefix)
            guard prefixMatch else { return nil }
            // Match standard width (e.g. 001..999) or natural overflow (e.g. 1000 for 3-digit sets)
            let expectedWidth = max(targetInfo.digitCount, String(info.index).count)
            let compatibleWidth = (info.digitCount == targetInfo.digitCount)
                || (info.digitCount == expectedWidth && info.digitCount >= baseWidth)
            guard compatibleWidth else { return nil }
            return info
        }

        var matched: [(index: Int, digitCount: Int, url: URL)] = []
        for item in items {
            if let info = matchesVolume(item, caseInsensitive: false) {
                matched.append((info.index, info.digitCount, item))
            }
        }
        if matched.isEmpty {
            for item in items {
                if let info = matchesVolume(item, caseInsensitive: true) {
                    matched.append((info.index, info.digitCount, item))
                }
            }
        }

        // Deduplicate by index (prefer exact URL if duplicate)
        var byIndex: [Int: (digitCount: Int, url: URL)] = [:]
        let standardizedTarget = url.standardizedFileURL
        for entry in matched {
            if let existing = byIndex[entry.index] {
                if entry.url.standardizedFileURL == standardizedTarget {
                    byIndex[entry.index] = (entry.digitCount, entry.url)
                } else if existing.digitCount > entry.digitCount {
                    byIndex[entry.index] = (entry.digitCount, entry.url)
                }
            } else {
                byIndex[entry.index] = (entry.digitCount, entry.url)
            }
        }

        let canonicalWidth = byIndex[1]?.digitCount ?? targetInfo.digitCount
        let expectedFirst = formatVolumeName(prefix: targetInfo.prefix, index: 1, digitCount: canonicalWidth)

        guard let firstEntry = byIndex[1] else {
            return .missingVolumes(expectedFirst: expectedFirst, missingNames: [expectedFirst])
        }

        let maxIndex = max(targetInfo.index, byIndex.keys.max() ?? 1)
        var missingNames: [String] = []
        var orderedURLs: [URL] = []
        for idx in 1...maxIndex {
            if let entry = byIndex[idx] {
                orderedURLs.append(entry.url)
            } else {
                missingNames.append(formatVolumeName(prefix: targetInfo.prefix, index: idx, digitCount: canonicalWidth))
            }
        }

        if !missingNames.isEmpty {
            return .missingVolumes(expectedFirst: expectedFirst, missingNames: missingNames)
        }

        return .splitSet(firstVolume: firstEntry.url, volumes: orderedURLs)
    }

    public static func canonicalFirstVolumeURL(for url: URL) -> URL {
        switch resolveSplitVolumes(for: url) {
        case .splitSet(let first, _):
            return first
        case .singleFile, .missingVolumes:
            return url
        }
    }

    public static func baseFolderName(for url: URL) -> String {
        let name = url.lastPathComponent
        if let split = parseNumericSplitVolume(fileName: name) {
            return stripKnownArchiveExtension(from: split.prefix)
        }
        let lower = name.lowercased()
        for ext in compoundTarSuffixes where lower.hasSuffix(ext) {
            let trimmed = String(name.dropLast(ext.count))
            if !trimmed.isEmpty { return trimmed }
        }
        let single = (name as NSString).deletingPathExtension
        return single.isEmpty ? name : single
    }

    private static func stripKnownArchiveExtension(from name: String) -> String {
        let lower = name.lowercased()
        for ext in compoundTarSuffixes where lower.hasSuffix(ext) {
            let trimmed = String(name.dropLast(ext.count))
            if !trimmed.isEmpty { return trimmed }
        }
        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty && supportedExtensions.contains(ext) {
            let single = (name as NSString).deletingPathExtension
            return single.isEmpty ? name : single
        }
        return name
    }
}
