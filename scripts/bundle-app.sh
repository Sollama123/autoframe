#!/usr/bin/env bash
# Build AutoFrame.app (menu bar capture app) into dist/.
set -euo pipefail
cd "$(dirname "$0")/.."

(cd capture && swift build -c release)

APP="dist/AutoFrame.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp capture/.build/release/AutoFrame "$APP/Contents/MacOS/AutoFrame"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>AutoFrame</string>
	<key>CFBundleIdentifier</key>
	<string>com.sollama.autoframe</string>
	<key>CFBundleName</key>
	<string>AutoFrame</string>
	<key>CFBundleDisplayName</key>
	<string>AutoFrame</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.2.0</string>
	<key>CFBundleVersion</key>
	<string>0.2.0</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST

# Validate the bundle and fail visibly if ad-hoc signing fails.
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "AutoFrame 0.2.0 — local development build"
echo "Ad-hoc signed; not notarized."


echo "Built $APP"
echo "Open it with: open \"$(pwd)/$APP\""
