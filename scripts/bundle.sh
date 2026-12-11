#!/usr/bin/env bash
# Builds build/GitViewer.app from the Swift package.
# Signs with SIGN_IDENTITY, else the first "Apple Development" identity (stable identity = macOS asks for
# folder access once, not after every rebuild), else ad-hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

# Test builds: APP_NAME=GitViewerTest BUNDLE_ID=dev.local.gitviewer.test scripts/bundle.sh gives a separate app
# with its own settings and process name, so testing never touches the real app's folders, aliases or process.
NAME="${APP_NAME:-GitViewer}"
BUNDLE_ID="${BUNDLE_ID:-dev.local.gitviewer}"

swift build -c release --product GitViewer
BIN="$(swift build -c release --show-bin-path)/GitViewer"
APP="build/$NAME.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
strip -x "$APP/Contents/MacOS/$NAME"   # drop local symbols: 8.1 MB → 4.5 MB with SwiftTerm (before signing)
# App icon. Source artwork lives in logo/ (git-ignored); rebuild with logo/scripts/export-icns.sh and copy here.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ { print $2 }' | sort | head -1)}"  # sorted: keychain order varies
codesign --force --deep --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with ${IDENTITY:-ad-hoc})"
