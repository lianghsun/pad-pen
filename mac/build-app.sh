#!/bin/zsh
# Builds SlidePen.app (menu-bar app) from the Swift package.
set -euo pipefail
cd "${0:A:h}"
swift build -c release
APP=build/SlidePen.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/SlidePenMac "$APP/Contents/MacOS/SlidePen"
mkdir -p "$APP/Contents/Resources" && cp -R Resources/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.lianghsun.slidepen</string>
  <key>CFBundleName</key><string>SlidePen</string>
  <key>CFBundleExecutable</key><string>SlidePen</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hant</string></array>
  <key>NSLocalNetworkUsageDescription</key><string>SlidePen connects to your tablet over the local network (Wi‑Fi mode).</string>
  <key>NSBonjourServices</key><array><string>_slidepen._tcp</string></array>
</dict></plist>
EOF
ID="SlidePen Local Signing"
# (no `| grep -q` here: with pipefail, grep exiting early makes the pipeline "fail")
if [[ "$(security find-identity -p codesigning)" == *"$ID"* ]]; then codesign --force --deep -s "$ID" "$APP"; else codesign --force --deep -s - "$APP"; fi
echo "Built $PWD/$APP"
# Install to /Applications so Spotlight / Dock point at the latest build (skipped in CI or with --no-install).
if [[ -z "${CI:-}" && "${1:-}" != "--no-install" ]]; then
  pkill -x SlidePen || true
  rm -rf /Applications/SlidePen.app && cp -R "$APP" /Applications/
  echo "Installed /Applications/SlidePen.app"
fi
