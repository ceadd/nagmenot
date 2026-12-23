#!/usr/bin/env bash
# Assembles build/NagMeNot.app (and a shareable zip) from the Swift code.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="${VERSION:-1.0.3}"
APP="build/NagMeNot.app"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/nagmenot"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/nagmenot"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>NagMeNot</string>
  <key>CFBundleDisplayName</key><string>NagMeNot</string>
  <key>CFBundleIdentifier</key><string>io.github.nagmenot</string>
  <key>CFBundleExecutable</key><string>nagmenot</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Application</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>com.apple.application-bundle</string></array>
    </dict>
  </array>
  <key>NSHumanReadableCopyright</key><string>Free software under the MIT License.</string>
</dict>
</plist>
PLIST

# Ad-hoc signature (no paid Apple developer account).
codesign --force --options runtime -s - "$APP"
codesign --verify --deep --strict "$APP"

rm -f build/NagMeNot.zip
# No resource forks or attributes: plain `unzip` would turn them into ._ files that break the signature.
ditto -c -k --norsrc --noextattr --keepParent "$APP" build/NagMeNot.zip
CHECK="$(mktemp -d)"
trap 'rm -rf "$CHECK"' EXIT
unzip -q build/NagMeNot.zip -d "$CHECK"
codesign --verify --deep --strict "$CHECK/NagMeNot.app"
echo "==> $APP"
echo "==> build/NagMeNot.zip (share this)"
