# <img src="Resources/readme_icon.png" width="36" align="absmiddle" alt="NeoZip"> NeoZip

[English](README.md) | 中文

**NeoZip** 是一款专为现代 macOS（macOS 13+）打造的轻量、原生压缩包浏览与管理工具。零第三方依赖，完全基于原生 **Swift + AppKit + QuickLookUI + FinderSync**，结合系统 `libarchive`（进程内解压、AES-256 ZIP 加密与编辑、TAR 创建）与 `/usr/bin/bsdtar`（7Z 创建）构建，原生提供 **Quick Look 空格预览扩展**与**访达右键菜单扩展**。

## 核心特性

### 1. 原生压缩包浏览窗口
- **树状目录浏览**：支持展开/折叠文件夹、按名称/修改日期/大小/种类排序、实时搜索过滤。
- **高效单文件操作**：
  - **双击打开**：仅提取当前文件到临时目录并用默认应用打开，无需解压整个压缩包。
  - **空格快速查看**：调用系统原生 `QLPreviewPanel` 预览，支持上下方向键实时切换预览内容。
  - **原生拖拽提取**：通过 `NSFilePromiseProvider` 直接将压缩包内文件或文件夹拖到访达或桌面。
  - **拷贝粘贴**：支持 `⌘C` 拷贝压缩包内条目，并在访达中 `⌘V` 直接粘贴为实体文件。
  - **悬浮快速提取**：鼠标悬浮在任意行上点击右侧「提取」按钮，一键提取到压缩包所在目录。
- **ZIP 暂存编辑**：
  - 支持直接从访达拖入文件/文件夹添加到 ZIP（可精确拖放到指定子目录），或点击「添加…」「删除」编辑内容。
  - 支持多步 **撤销（`⌘Z`）/ 重做（`⇧⌘Z`）**，所有更改在点击「保存（`⌘S`）」或关闭窗口确认后统一写入，避免误操作。
- **加密压缩包支持**：自动识别加密条目与加密文件头，弹窗输入密码解锁浏览与提取。

### 2. 现代 Quick Look 空格预览扩展（`NeoZipQuickLook.appex`）
- 在访达中选中压缩包按 **空格键** 即可即时浏览内部文件树，无需打开主应用。
- 支持内置预览 PDF、图片与文本文件，支持 `⌘C` 拷贝文件到剪贴板，以及悬浮单行提取、「提取选中」与「全部提取」。

### 3. 极简访达右键扩展（`NeoZipFinderSync.appex`）
- **使用 NeoZip 解压到当前文件夹**：后台静默解压，不抢占访达焦点。
- **使用 NeoZip 压缩…**：弹出屏幕居中的「新建压缩包」窗口，提供：
  - **速度快**：ZIP 快速压缩，通用性最好
  - **体积小**：7Z (LZMA2) 高压缩率
  - **自定义**：自选格式（ZIP / 7Z / TAR.GZ / TAR.XZ / TAR.BZ2）、压缩级别、分卷大小（10 MB – 4 GB 或自定义 MB）与可选 ZIP 密码

### 4. 偏好设置与系统原生集成
- 内置偏好设置窗口（`⌘,`），可逐项或一键将常见压缩包格式（含 `.001` / `.002`… 分卷压缩）设为默认使用 NeoZip 打开，并直达系统扩展设置。
- 遵循 macOS 原生系统文档图标，支持基于系统暂存目录的原子覆盖替换（兼容 iCloud Drive）以及临时目录压缩包自动保活。

## 支持格式

- **浏览与解压**：`ZIP`、`RAR`（含 RAR5）、`7Z`、`TAR`、`TAR.GZ / TGZ`、`TAR.BZ2 / TBZ2`、`TAR.XZ / TXZ`、`GZ`、`BZ2`、`XZ`、`LZMA`、`ZST`（支持单流压缩文件直读解压）、`ISO`、`CAB`、`LHA`、`CPIO`、`XAR`、数字分卷压缩包（`.001`、`.002`…，自动发现同组分卷、进程内拼接流读取与缺卷校验），以及常见 ZIP 容器格式（`JAR`、`APK`、`IPA`、`EPUB`、`DOCX`、`XLSX`、`PPTX`、`WHL`、`VSIX` 等，默认以备选打开方式注册，不抢占原默认关联）。
- **创建压缩包**：`ZIP`（支持进程内 AES-256 加密）、`7Z`（LZMA2）、`TAR.GZ`、`TAR.XZ`、`TAR.BZ2`，均支持按预设或自定义大小拆分为多卷（`.001` / `.002`…）。
- **修改编辑**：`ZIP`（暂存添加、子目录插入、删除、撤销/重做、密码修改与 `libarchive` 原子保存）。
- **文件名编码与安全**：自动评分识别 UTF-8、GB18030、Big5、Shift-JIS、EUC-KR 文件名，过滤 `__MACOSX` 与 `.DS_Store`，并在解压时强制校验路径穿越与软/硬链接越界。

## 常用快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `Space` | 快速查看选中文件（系统原生 Quick Look） |
| `⌘C` | 拷贝选中文件（可在访达直接 `⌘V` 粘贴） |
| `⌘E` | 全部提取到压缩包当前目录 |
| `⇧⌘E` | 提取选中项到指定目录… |
| `⌫` | 删除选中项（ZIP 暂存编辑） |
| `⌘Z` / `⇧⌘Z` | 撤销 / 重做暂存修改 |
| `⌘S` | 保存对 ZIP 的更改 |
| `⌘O` / `⌘N` | 打开压缩包 / 新建压缩包 |
| `⌘,` | 打开偏好设置 |

## 构建与安装

### 环境要求
- macOS 13.0 或更高版本
- Xcode Command Line Tools（`xcode-select --install`）

### 编译
```bash
./build.sh
```
构建产物位于 `build/NeoZip.app`，脚本会在 `/tmp` 中清理扩展属性、生成图标、编译主程序与两个 `.appex` 扩展并完成 Ad-hoc 深度签名校验。

### 安装与自动注册扩展
推荐使用 `--install` 一键编译并安装到 `/Applications/NeoZip.app`，随后打开一次 `NeoZip.app` 即可：

```bash
./build.sh --install
open /Applications/NeoZip.app
```

首次启动（或更新版本、更换安装路径后首次启动）时，应用会在后台自动完成 LaunchServices 注册、`NeoZipQuickLook` 与 `NeoZipFinderSync` 扩展启用以及 Quick Look 缓存刷新。

> 如在部分 macOS 版本中访达右键菜单或空格预览未立即生效，可在 **系统设置 → 通用 → 登录项与扩展**（或应用内 **偏好设置 → 系统扩展设置**）中确认已勾选 `NeoZipQuickLook` 与 `NeoZipFinderSync`。

如需手动强制重新注册，也可在终端执行：

```bash
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/NeoZip.app
pluginkit -a /Applications/NeoZip.app/Contents/PlugIns/NeoZipQuickLook.appex
pluginkit -a /Applications/NeoZip.app/Contents/PlugIns/NeoZipFinderSync.appex
pluginkit -e use -i com.local.NeoZip.QuickLookExtension
pluginkit -e use -i com.local.NeoZip.FinderSync
qlmanage -r
```

## 项目结构

```text
NeoZip/
├── build.sh                                  # 一键编译图标、主程序与两个扩展并签名校验
├── Shared/
│   ├── archive_bridge.h                      # 系统 libarchive 读写 C 桥接头文件
│   ├── ArchiveFormats.swift                  # 统一支持格式、容器扩展名与本地化定义
│   ├── ArchiveBrowserUI.swift                # 共享目录树视图、单元格、格式化与图标缓存
│   └── ArchiveEngine.swift                   # 核心压缩/解压/安全校验/ZIP 暂存编辑引擎
├── App/
│   ├── main.swift                            # 应用入口、菜单栏、URL Scheme 与系统服务
│   ├── ArchiveWindowController.swift         # 压缩包浏览与编辑主窗口
│   ├── WelcomeWindowController.swift         # 拖放欢迎窗口
│   ├── CreateArchiveSheet.swift              # 新建压缩包窗口
│   ├── PreferencesWindowController.swift     # 默认关联与扩展偏好设置窗口
│   └── Info.plist                            # 文档类型与 neozip:// 协议声明
├── QuickLookExtension/
│   ├── PreviewViewController.swift           # Quick Look 预览扩展 (QLPreviewingController)
│   ├── Info.plist
│   └── NeoZipQuickLook.entitlements
├── FinderExtension/
│   ├── FinderSync.swift                      # 访达右键菜单扩展 (FIFinderSync)
│   ├── Info.plist
│   └── NeoZipFinderSync.entitlements
├── Resources/
│   └── make_icon.swift                       # CoreGraphics 绘制生成 AppIcon.icns
├── README.md                                 # English README
└── README_ZH.md                              # 中文说明文档
```

## 开源协议

本项目采用 [GNU General Public License v3.0](LICENSE) 开源协议。

## 支持与赞助

如果这个项目对你有帮助，欢迎通过 [Buy Me a Coffee](https://buymeacoffee.com/akira304moto) 请作者喝杯咖啡。
