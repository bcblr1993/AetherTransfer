#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.5.0}"
BUILD_NUMBER="${BUILD_NUMBER:-2026120202}"
FEED_URL="${FEED_URL:-https://github.com/bcblr1993/AetherTransfer/releases/latest/download/appcast.json}"
ENTITLEMENTS="scripts/Entitlements.plist"

# Auto-detect Developer ID Application identity unless CODESIGN_IDENTITY is explicitly set
if [ -z "${CODESIGN_IDENTITY:-}" ]; then
    DETECTED_ID=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ {print $2; exit}')
    CODESIGN_IDENTITY="${DETECTED_ID:--}"
fi

APP="outputs/AetherTransfer.app"
if pgrep -f "^$PWD/$APP/Contents/MacOS/AetherTransfer( |$)" >/dev/null; then
    echo "Quit the running output app before replacing its bundle." >&2
    exit 1
fi
python3 scripts/clean_generated.py swift
echo "==> Building AetherTransfer v${VERSION} (${BUILD_NUMBER}) in release mode..."
swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp .build/release/AetherTransfer "$APP/Contents/MacOS/AetherTransfer"
cp /opt/homebrew/etc/ca-certificates/cert.pem "$APP/Contents/Resources/cacert.pem"

# Generate AppIcon.icns
ICONSET_DIR="outputs/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
MASTER_PNG="outputs/icon_master.png"
swift scripts/create_icon.swift "$MASTER_PNG"
for sz in 16 32 128 256 512; do
    sips -z $sz $sz "$MASTER_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z $sz2 $sz2 "$MASTER_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR" "$MASTER_PNG"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AetherTransfer</string>
<key>CFBundleIdentifier</key><string>com.aethernative.AetherTransfer</string>
<key>CFBundleName</key><string>AetherTransfer</string>
<key>CFBundleDisplayName</key><string>AetherTransfer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 AetherNative. All rights reserved.</string>
<key>NSAppleEventsUsageDescription</key><string>AetherTransfer 需要控制「终端」以在当前本地目录或远程 SSH 会话中快速打开命令行窗口。</string>
<key>ATUpdateFeedURL</key><string>${FEED_URL}</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>CFBundleURLName</key><string>com.aethernative.AetherTransfer.url</string>
<key>CFBundleURLSchemes</key><array><string>aethertransfer</string><string>sftp</string><string>ftp</string><string>ftps</string></array>
</dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>com.aethernative.aethertransfer.item</string>
<key>UTTypeDescription</key><string>AetherTransfer Item</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
</dict></plist>
PLIST

echo "==> Embedding dylib closure..."
python3 scripts/bundle_dependencies.py "$APP"

echo "==> Signing with identity: ${CODESIGN_IDENTITY}"
if [ "$CODESIGN_IDENTITY" = "-" ]; then
    for dylib in "$APP/Contents/Frameworks"/*.dylib; do
        [ -f "$dylib" ] && codesign --force --sign - "$dylib"
    done
    codesign --force --entitlements "$ENTITLEMENTS" --sign - "$APP"
else
    for dylib in "$APP/Contents/Frameworks"/*.dylib; do
        [ -f "$dylib" ] && codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$dylib"
    done
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$CODESIGN_IDENTITY" "$APP"
fi

codesign --verify --deep --strict "$APP"
file "$APP/Contents/MacOS/AetherTransfer"

# Package ZIP for in-app online update
ZIP_OUT="outputs/AetherTransfer-${VERSION}-arm64.zip"
rm -f "$ZIP_OUT"
ditto -c -k --keepParent "$APP" "$ZIP_OUT"

# Optional Apple Notarization for .app (if NOTARY_PROFILE is configured)
if [ -n "${NOTARY_PROFILE:-}" ] && [ "$CODESIGN_IDENTITY" != "-" ]; then
    echo "==> Submitting $ZIP_OUT for Apple Notarization (profile: $NOTARY_PROFILE)..."
    xcrun notarytool submit "$ZIP_OUT" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP_OUT"
    ditto -c -k --keepParent "$APP" "$ZIP_OUT"
fi

# Package DMG for standalone distribution
DMG_STAGING="outputs/dmg_staging"
DMG_OUT="outputs/AetherTransfer-${VERSION}-arm64.dmg"
rm -rf "$DMG_STAGING" "$DMG_OUT"
mkdir -p "$DMG_STAGING"
cp -R "$APP" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "AetherTransfer" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_OUT" >/dev/null 2>&1
rm -rf "$DMG_STAGING"
if [ "$CODESIGN_IDENTITY" != "-" ]; then
    codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG_OUT"
fi

if [ -n "${NOTARY_PROFILE:-}" ] && [ "$CODESIGN_IDENTITY" != "-" ]; then
    echo "==> Submitting $DMG_OUT for Apple Notarization (profile: $NOTARY_PROFILE)..."
    xcrun notarytool submit "$DMG_OUT" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_OUT"
fi

# Generate SHA256SUMS.txt and appcast.json
ZIP_SHA256=$(shasum -a 256 "$ZIP_OUT" | awk '{print $1}')
DMG_SHA256=$(shasum -a 256 "$DMG_OUT" | awk '{print $1}')
ZIP_SIZE=$(stat -f%z "$ZIP_OUT")

cat > "outputs/SHA256SUMS.txt" <<SUMS
${DMG_SHA256}  AetherTransfer-${VERSION}-arm64.dmg
${ZIP_SHA256}  AetherTransfer-${VERSION}-arm64.zip
SUMS

cat > "outputs/appcast.json" <<JSON
{
  "appName": "AetherTransfer",
  "bundleIdentifier": "com.aethernative.AetherTransfer",
  "latest": {
    "version": "${VERSION}",
    "buildNumber": "${BUILD_NUMBER}",
    "publishedAt": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
    "downloadURL": "https://github.com/bcblr1993/AetherTransfer/releases/download/v${VERSION}/AetherTransfer-${VERSION}-arm64.zip",
    "sha256": "${ZIP_SHA256}",
    "sizeBytes": ${ZIP_SIZE},
    "minimumSystemVersion": "26.0",
    "releaseNotesZh": "AetherTransfer v${VERSION}（Transmit 5 界面重塑与原生架构对齐）：采用零侧边栏双栏工作区与 38pt 统一紧凑标题栏标签页及右上角四枚单色工具按钮（传输 ⇅、操作 ⚙️、检查器 ⓘ、搜索 🔍）；新增原生 NSOutlineView 树形文件浏览器（Name / Size / Date Modified 三列、懒加载目录展开与键盘快捷键）、28pt 紧凑窗格头栏与 Places 快捷栏、Transmit 5 高密度 Server Outline 启动台（集成 Bonjour 局域网发现、非秘密 Connection History 历史与 28pt 底部栏）、titlebar 传输进度环与 Transfers 弹出面板，以及 0 字节断点续传暂存文件自动清理。",
    "releaseNotesEn": "AetherTransfer v${VERSION} (Transmit 5 UI Parity & Native Outline Overhaul): delivers a zero-sidebar dual-pane workspace with a 38pt unified compact titlebar tab strip and four monochrome trailing glyphs (Transfers ⇅, Actions ⚙️, Inspector ⓘ, Search 🔍); adds a native NSOutlineView 3-column tree file browser (Name / Size / Date Modified with lazy folder expansion and keyboard navigation), a 28pt compact pane header and Places bar, a high-density Server Outline launchpad (with Bonjour LAN discovery, non-secret Connection History, and a 28pt bottom bar), a titlebar transfer progress ring with Transfers popover, and orphaned 0-byte resume staging file cleanup."
  }
}
JSON

echo "==> Build & packaging complete:"
echo "    App:     $APP"
echo "    DMG:     $DMG_OUT (SHA-256: $DMG_SHA256)"
echo "    ZIP:     $ZIP_OUT (SHA-256: $ZIP_SHA256)"
echo "    Appcast: outputs/appcast.json"
