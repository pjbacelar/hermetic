#!/bin/sh
# Builds Hermetic.app from Hermetic.swift with the Command Line Tools (no Xcode needed).
#   ./build.sh            build into ./build/Hermetic.app
#   ./build.sh install    build and install to /Applications/Hermetic.app
#   ./build.sh zip        build and zip for a GitHub release (build/Hermetic-<version>.zip)
set -e
cd "$(dirname "$0")"
APP=build/Hermetic.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Universal: Apple silicon and Intel (the bundled Hammerspoon is universal too).
TMPB=$(mktemp -d)
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -swift-version 5 -target $arch-apple-macos14.0 \
    -o "$TMPB/Hermetic-$arch" Hermetic.swift Onboarding.swift
done
lipo -create "$TMPB/Hermetic-arm64" "$TMPB/Hermetic-x86_64" -output "$APP/Contents/MacOS/Hermetic"

cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Engine: a copy of Hammerspoon (kept byte for byte, so its own signature and the macOS permissions
# granted to it stay valid), plus the Hermetic config and the licence notices.
HS_APP="${HS_APP:-/Applications/Hammerspoon.app}"
if [ ! -d "$HS_APP" ]; then
  echo "Downloading Hammerspoon…"
  TMP=$(mktemp -d)
  URL=$(curl -s https://api.github.com/repos/Hammerspoon/hammerspoon/releases/latest | grep -o '"browser_download_url": *"[^"]*\.zip"' | head -1 | sed 's/.*"\(http[^"]*\)"/\1/')
  curl -sL "$URL" -o "$TMP/hs.zip" && ditto -x -k "$TMP/hs.zip" "$TMP"
  HS_APP="$TMP/Hammerspoon.app"
fi
mkdir -p "$APP/Contents/Library"
ditto "$HS_APP" "$APP/Contents/Library/Hammerspoon.app"
mkdir -p "$APP/Contents/Resources/engine"
cp ../hammerspoon/init.lua "$APP/Contents/Resources/engine/init.lua"
cp -R ../hammerspoon/hermetic "$APP/Contents/Resources/engine/hermetic"
cp -R Licenses "$APP/Contents/Resources/Licenses"

# Notifier helper: posts Hermetic's notifications with Hermetic's name and icon.
NOTE="$APP/Contents/Helpers/Hermetic Notifier.app"
mkdir -p "$NOTE/Contents/MacOS" "$NOTE/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos14.0 -o "$TMPB/Notifier-$arch" Notifier.swift
done
lipo -create "$TMPB/Notifier-arm64" "$TMPB/Notifier-x86_64" -output "$NOTE/Contents/MacOS/Hermetic Notifier"
rm -rf "$TMPB"
cp AppIcon.icns "$NOTE/Contents/Resources/AppIcon.icns"
cat > "$NOTE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Hermetic</string>
  <key>CFBundleDisplayName</key><string>Hermetic</string>
  <key>CFBundleIdentifier</key><string>io.github.pjbacelar.hermetic.notifier</string>
  <key>CFBundleExecutable</key><string>Hermetic Notifier</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force -s - "$NOTE"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Hermetic</string>
  <key>CFBundleDisplayName</key><string>Hermetic</string>
  <key>CFBundleIdentifier</key><string>io.github.pjbacelar.hermetic</string>
  <key>CFBundleExecutable</key><string>Hermetic</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Powered by Hammerspoon</string>
</dict>
</plist>
PLIST

# Sign only Hermetic itself; the bundled Hammerspoon keeps its original signature.
codesign --force -s - "$APP"

if [ "$1" = "install" ]; then
  osascript -e 'tell application id "io.github.pjbacelar.hermetic" to quit' 2>/dev/null || true
  rm -rf /Applications/Hermetic.app
  cp -R "$APP" /Applications/Hermetic.app
  touch /Applications/Hermetic.app
  echo "installed /Applications/Hermetic.app"
fi

if [ "$1" = "zip" ]; then
  VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
  rm -f "build/Hermetic-$VER.zip"
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "build/Hermetic-$VER.zip"
  echo "zipped build/Hermetic-$VER.zip"
fi
