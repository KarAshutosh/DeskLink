#!/bin/zsh
# Builds DeskLink.app into ./build (ad-hoc signed, local use only).
set -euo pipefail
cd "$(dirname "$0")/.."
# The macOS 27 SDK in Command Line Tools makes @State a macro whose plugin only ships with Xcode;
# build against the newest SDK that still has the property-wrapper form unless SDKROOT is set.
if [[ -z "${SDKROOT:-}" ]]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    [[ -d $sdk ]] && { export SDKROOT=$sdk; break; }
  done
fi
swift build -c release
APP=build/DeskLink.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/DeskLink "$APP/Contents/MacOS/DeskLink"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>DeskLink</string>
  <key>CFBundleDisplayName</key><string>DeskLink</string>
  <key>CFBundleIdentifier</key><string>local.desklink</string>
  <key>CFBundleExecutable</key><string>DeskLink</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSAppleEventsUsageDescription</key><string>DeskLink opens your remote desktop sessions in Terminal with its own profile, so closing a window just detaches the session instead of asking.</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>local.desklink.fileref</string>
      <key>UTTypeDescription</key><string>DeskLink file reference</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
# App icon (drawn by scripts/make-icon.swift; regenerate it by deleting Resources/AppIcon.icns).
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift
install -m 644 Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Command-line tools plugins can use through $DESKLINK_SCRIPTS (same layout as ./scripts).
mkdir -p "$APP/Contents/Resources/scripts"
install -m 755 scripts/dlcp "$APP/Contents/Resources/scripts/"
# The screen helper DeskLink installs on each desktop (~/.desklink/bin/dl-screen).
mkdir -p "$APP/Contents/Resources/scripts/desktop"
install -m 644 scripts/desktop/dl-screen "$APP/Contents/Resources/scripts/desktop/"
# The plugin catalog (Plugins → Browse Plugins): every script in ./plugins.
rm -rf "$APP/Contents/Resources/plugins"
mkdir -p "$APP/Contents/Resources/plugins"
for f in plugins/*; do case "$f" in *.sh|*.zsh|*.bash) install -m 644 "$f" "$APP/Contents/Resources/plugins/" ;; esac; done
codesign --force --sign - "$APP"
echo "Built $APP"
