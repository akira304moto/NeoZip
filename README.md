# <img src="Resources/readme_icon.png" width="36" align="absmiddle" alt="NeoZip"> NeoZip

English | [中文](README_ZH.md)

**NeoZip** is a lightweight, native archive browser and manager built for modern macOS (macOS 13+). With zero third-party dependencies, it is built with **Swift + AppKit + QuickLookUI + FinderSync** on top of system `libarchive` (in-process extraction, ZIP AES-256 encryption/editing, and TAR creation) and `/usr/bin/bsdtar` (7Z creation), with native **Quick Look** and **Finder context menu** extensions.

## Features

### 1. Native Archive Browser
- **Tree-based browsing**: Expand/collapse folders, sort by Name, Date Modified, Size, or Kind, and filter in real time.
- **Fast single-item actions**:
  - **Double-click to open**: Extracts only the selected file to a temporary folder and opens it with its default app—no full extraction needed.
  - **Spacebar Quick Look**: Native `QLPreviewPanel` preview with real-time up/down arrow navigation.
  - **Drag-and-drop extraction**: Drag files or folders directly out to Finder or the Desktop via `NSFilePromiseProvider`.
  - **Copy & paste**: Press `⌘C` inside an archive and `⌘V` in Finder to paste real extracted files.
  - **Hover quick-extract**: Hover over any row and click **Extract** to extract straight into the archive's directory.
- **Staged ZIP editing**:
  - Drag files or folders from Finder directly into a ZIP (including into specific subdirectories), or use **Add…** and **Delete**.
  - Multi-step **Undo (`⌘Z`) / Redo (`⇧⌘Z`)**—all changes stay staged until you press **Save (`⌘S`)** or confirm on close.
- **Encrypted archives**: Automatically detects encrypted entries and headers, prompting for a password to browse and extract.

### 2. Modern Quick Look Extension (`NeoZipQuickLook.appex`)
- Select any archive in Finder and press **Space** to inspect its full file tree without opening the main app.
- Built-in preview for PDFs, images, and text files, `⌘C` copy to clipboard, hover single-item extract, **Extract Selected**, and **Extract All**.

### 3. Minimal Finder Context Menu Extension (`NeoZipFinderSync.appex`)
- **Extract Here with NeoZip**: Silently extracts archives in the background without stealing focus from Finder.
- **Compress…**: Opens a centered **New Archive** sheet with three presets:
  - **Fast**: ZIP compression for maximum speed and compatibility
  - **Small**: 7Z (LZMA2) for high compression ratio
  - **Custom**: Choose format (ZIP / 7Z / TAR.GZ / TAR.XZ / TAR.BZ2), compression level, split volume size (10 MB – 4 GB or custom MB), and optional ZIP password

### 4. Preferences & Native System Integration
- Built-in Preferences window (`⌘,`) to set NeoZip as the default handler per format (including `.001` / `.002`… split volumes) or all at once, with a direct shortcut to System Extension Settings.
- Uses native macOS system archive document icons, atomic overwrite staging (safe on iCloud Drive), and automatic retention for archives opened from temporary folders.

## License

This project is licensed under the [GNU General Public License v3.0](LICENSE).

## Supported Formats

- **Browse & Extract**: `ZIP`, `RAR` (including RAR5), `7Z`, `TAR`, `TAR.GZ / TGZ`, `TAR.BZ2 / TBZ2`, `TAR.XZ / TXZ`, `GZ`, `BZ2`, `XZ`, `LZMA`, `ZST` (including single-stream raw compressed files), `ISO`, `CAB`, `LHA`, `CPIO`, `XAR`, numeric split-volume archives (`.001`, `.002`… with automatic sibling discovery, seamless virtual streaming & missing-volume checks), plus common ZIP-based containers (`JAR`, `APK`, `IPA`, `EPUB`, `DOCX`, `XLSX`, `PPTX`, `WHL`, `VSIX`, etc., registered as Alternate handlers so they never hijack existing defaults).
- **Create**: `ZIP` (with optional AES-256 encryption via `libarchive`), `7Z` (LZMA2), `TAR.GZ`, `TAR.XZ`, `TAR.BZ2`, with optional multi-volume splitting (`.001` / `.002`…).
- **Edit**: `ZIP` (staged add, subdirectory drop, delete, undo/redo, AES-256 password update, and atomic save via `libarchive`).
- **Filename encodings**: Automatically scores UTF-8, GB18030, Big5, Shift-JIS, and EUC-KR filenames, filters `__MACOSX` and `.DS_Store`, and enforces canonical path traversal & symlink/hardlink containment checks on extraction.

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Space` | Quick Look selected item |
| `⌘C` | Copy selected item(s) to paste in Finder (`⌘V`) |
| `⌘E` | Extract all items to archive's directory |
| `⇧⌘E` | Extract selected item(s) to chosen folder… |
| `⌫` | Delete selected item(s) (staged ZIP edit) |
| `⌘Z` / `⇧⌘Z` | Undo / Redo staged edit |
| `⌘S` | Save ZIP changes |
| `⌘O` / `⌘N` | Open archive / New archive |
| `⌘,` | Open Preferences |

## Build & Install

### Requirements
- macOS 13.0 or later
- Xcode Command Line Tools (`xcode-select --install`)

### Build
```bash
./build.sh
```
Builds `build/NeoZip.app`, staging in `/tmp` to strip extended attributes, generate the icon, compile the main app and both `.appex` extensions, and verify deep ad-hoc code signing.

### Install & Auto-Register Extensions
Use `--install` to build, cleanly sign in `/tmp`, and install to `/Applications/NeoZip.app`, then launch it once:

```bash
./build.sh --install
open /Applications/NeoZip.app
```

On first launch (or after moving/updating the app), NeoZip automatically registers with LaunchServices, enables `NeoZipQuickLook` and `NeoZipFinderSync`, and refreshes Quick Look caches in the background.

> If the Finder menu or Quick Look preview doesn't appear immediately on some macOS versions, verify that `NeoZipQuickLook` and `NeoZipFinderSync` are enabled in **System Settings → General → Login Items & Extensions** (or via **Preferences → System Extension Settings**).

To re-register manually from Terminal:

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/NeoZip.app
pluginkit -a /Applications/NeoZip.app/Contents/PlugIns/NeoZipQuickLook.appex
pluginkit -a /Applications/NeoZip.app/Contents/PlugIns/NeoZipFinderSync.appex
pluginkit -e use -i com.local.NeoZip.QuickLookExtension
pluginkit -e use -i com.local.NeoZip.FinderSync
qlmanage -r
```

## Project Structure

```text
NeoZip/
├── build.sh                                  # Builds icon, main app & both extensions with deep codesign
├── Shared/
│   ├── archive_bridge.h                      # System libarchive read/write C bridging header
│   ├── ArchiveFormats.swift                  # Unified extension, container & localization registry
│   ├── ArchiveBrowserUI.swift                # Shared outline view, cells, formatters & icon cache
│   └── ArchiveEngine.swift                   # Core archive engine, security checks & ZIP editor
├── App/
│   ├── main.swift                            # App entry point, menus, URL scheme & macOS Services
│   ├── ArchiveWindowController.swift         # Main archive browser & editor window
│   ├── WelcomeWindowController.swift         # Drag-and-drop welcome window
│   ├── CreateArchiveSheet.swift              # New archive creation sheet
│   ├── PreferencesWindowController.swift     # Default associations & extension settings window
│   └── Info.plist                            # Document types & neozip:// URL scheme
├── QuickLookExtension/
│   ├── PreviewViewController.swift           # Quick Look preview extension (QLPreviewingController)
│   ├── Info.plist
│   └── NeoZipQuickLook.entitlements
├── FinderExtension/
│   ├── FinderSync.swift                      # Finder context menu extension (FIFinderSync)
│   ├── Info.plist
│   └── NeoZipFinderSync.entitlements
├── Resources/
│   └── make_icon.swift                       # Programmatic CoreGraphics icon generator (AppIcon.icns)
├── README.md                                 # English README
└── README_ZH.md                              # Chinese README
```

## Support

If you find this project helpful, feel free to support development on [Buy Me a Coffee](https://buymeacoffee.com/akira304moto).
