#!/bin/bash
# Builds "build/Session Viewer.app". Run it, then quit and reopen the app.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Session Viewer.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.session-viewer</string>
<key>CFBundleName</key><string>Session Viewer</string>
<key>CFBundleExecutable</key><string>SessionViewer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Brings the Terminal window you pick to the front.</string>
</dict></plist>
PLIST
xcrun swiftc -O -swift-version 5 app/main.swift -o "$APP/Contents/MacOS/SessionViewer"
codesign --force -s - "$APP"
echo "Built $PWD/$APP"
