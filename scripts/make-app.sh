#!/bin/zsh
# Assembles Chalky.app from a built binary.
# Usage: scripts/make-app.sh <binary> <output .app> [build-number]
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="$1"
APP="$2"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="${3:-1}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Chalky"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift scripts/make-icon.swift

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Chalky</string>
    <key>CFBundleDisplayName</key><string>Chalky</string>
    <key>CFBundleIdentifier</key><string>local.chalky</string>
    <key>CFBundleExecutable</key><string>Chalky</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Chalky contributors. MIT License.</string>
</dict>
</plist>
PLIST
