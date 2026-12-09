#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/NeoZip.app"

INSTALL_TO_APPS=0
for arg in "$@"; do
  if [[ "$arg" == "--install" ]]; then
    INSTALL_TO_APPS=1
  fi
done

# Stage & sign in /tmp so iCloud Drive / File Provider extended attributes
# (e.g. com.apple.fileprovider.fpfs#P, com.apple.FinderInfo in ~/Documents or ~/Desktop)
# never break codesign on the .appex extensions.
STAGE_DIR="$(mktemp -d /tmp/NeoZip-build.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

STAGE_APP="$STAGE_DIR/NeoZip.app"
QL_APPEX="$STAGE_APP/Contents/PlugIns/NeoZipQuickLook.appex"
FS_APPEX="$STAGE_APP/Contents/PlugIns/NeoZipFinderSync.appex"

mkdir -p "$STAGE_APP/Contents/MacOS"
mkdir -p "$STAGE_APP/Contents/Resources"
mkdir -p "$QL_APPEX/Contents/MacOS"
mkdir -p "$FS_APPEX/Contents/MacOS"

echo "==> Generating AppIcon.icns..."
swift "$ROOT_DIR/Resources/make_icon.swift" "$STAGE_APP/Contents/Resources"

TARGET_TRIPLE="$(uname -m)-apple-macos13.0"

echo "==> Building NeoZipQuickLook.appex..."
swiftc \
  -O \
  -target "$TARGET_TRIPLE" \
  -parse-as-library \
  -application-extension \
  -module-name NeoZipQuickLook \
  -import-objc-header "$ROOT_DIR/Shared/archive_bridge.h" \
  "$ROOT_DIR/Shared/ArchiveFormats.swift" \
  "$ROOT_DIR/Shared/ArchiveBrowserUI.swift" \
  "$ROOT_DIR/Shared/ArchiveEngine.swift" \
  "$ROOT_DIR/QuickLookExtension/PreviewViewController.swift" \
  -o "$QL_APPEX/Contents/MacOS/NeoZipQuickLook" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -larchive \
  -framework AppKit \
  -framework ImageIO \
  -framework PDFKit \
  -framework QuickLookUI \
  -framework UniformTypeIdentifiers \
  -framework Foundation

cp "$ROOT_DIR/QuickLookExtension/Info.plist" "$QL_APPEX/Contents/Info.plist"

echo "==> Building NeoZipFinderSync.appex..."
swiftc \
  -O \
  -target "$TARGET_TRIPLE" \
  -parse-as-library \
  -application-extension \
  -module-name NeoZipFinderSync \
  "$ROOT_DIR/Shared/ArchiveFormats.swift" \
  "$ROOT_DIR/FinderExtension/FinderSync.swift" \
  -o "$FS_APPEX/Contents/MacOS/NeoZipFinderSync" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -framework Cocoa \
  -framework FinderSync \
  -framework Foundation

cp "$ROOT_DIR/FinderExtension/Info.plist" "$FS_APPEX/Contents/Info.plist"

echo "==> Building NeoZip.app..."
swiftc \
  -O \
  -target "$TARGET_TRIPLE" \
  -module-name NeoZip \
  -import-objc-header "$ROOT_DIR/Shared/archive_bridge.h" \
  "$ROOT_DIR/Shared/ArchiveFormats.swift" \
  "$ROOT_DIR/Shared/ArchiveBrowserUI.swift" \
  "$ROOT_DIR/Shared/ArchiveEngine.swift" \
  "$ROOT_DIR/App/PreferencesWindowController.swift" \
  "$ROOT_DIR/App/CreateArchiveSheet.swift" \
  "$ROOT_DIR/App/WelcomeWindowController.swift" \
  "$ROOT_DIR/App/ArchiveWindowController.swift" \
  "$ROOT_DIR/App/main.swift" \
  -o "$STAGE_APP/Contents/MacOS/NeoZip" \
  -larchive \
  -framework AppKit \
  -framework ImageIO \
  -framework QuickLookUI \
  -framework UniformTypeIdentifiers \
  -framework Foundation

cp "$ROOT_DIR/App/Info.plist" "$STAGE_APP/Contents/Info.plist"

echo "==> Stripping extended attributes before signing..."
xattr -cr "$STAGE_APP"

echo "==> Signing extensions and NeoZip.app..."
codesign --force --sign - --entitlements "$ROOT_DIR/QuickLookExtension/NeoZipQuickLook.entitlements" "$QL_APPEX"
codesign --force --sign - --entitlements "$ROOT_DIR/FinderExtension/NeoZipFinderSync.entitlements" "$FS_APPEX"
codesign --force --sign - "$STAGE_APP"

echo "==> Verifying deep code signature..."
codesign --verify --deep --strict --verbose=2 "$STAGE_APP"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
ditto --norsrc --noextattr "$STAGE_APP" "$APP_BUNDLE"
touch "$BUILD_DIR/.metadata_never_index"

echo "==> Build succeeded: $APP_BUNDLE"

if [[ "$INSTALL_TO_APPS" -eq 1 ]]; then
  echo "==> Installing clean signed bundle to /Applications/NeoZip.app..."
  rm -rf /Applications/NeoZip.app
  ditto --norsrc --noextattr "$STAGE_APP" /Applications/NeoZip.app
  xattr -cr /Applications/NeoZip.app || true
  codesign --verify --deep --strict /Applications/NeoZip.app
  echo "==> Installed: /Applications/NeoZip.app"
fi
