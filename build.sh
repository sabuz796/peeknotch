#!/bin/bash
# Builds PeekNotch.app (and optionally a .dmg with: ./build.sh --dmg).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/PeekNotch.app"
BIN="$APP/Contents/MacOS/PiStatusBar"
# Version comes from the latest git tag (GitHub releases), override with PISTATUS_VERSION=1.2.3.
# The || true matters: set -euo pipefail would otherwise abort on a tagless checkout.
VERSION="${PISTATUS_VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.0.0}"
# Monotonic integer for update checks; a rebuild of the same commit keeps its number.
BUILD="${PISTATUS_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 0)}"

# The public half of the key that signs updates. The private half stays in the
# maintainer's Keychain and in the repository's secrets, never in a file here.
# Without it the app cannot check an update, and does not look for one.
UPDATE_KEY="CrCSu7uzg5jJxnqCMzoVe6CKYYV2kszridR0Ew4A2Qo="
UPDATE_PLIST=""
if [[ -n "$UPDATE_KEY" ]]; then
  UPDATE_PLIST="
  <key>SUPublicEDKey</key><string>$UPDATE_KEY</string>
  <key>SUFeedURL</key><string>https://github.com/sabuz796/peeknotch/releases/latest/download/appcast.xml</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>"
fi

# Cleanup intermediate files on exit
ICON_TOOL=""
cleanup() { rm -f ${ICON_TOOL:+"$ICON_TOOL"}; }
trap cleanup EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

echo "Building universal binary (arm64 + x86_64)…"
# Swift Package Manager builds the same code as `swift test` uses, so the
# shipped app and the tested library can never drift apart.
# SwiftPM links with --sysroot, so the binary records the deployment target
# (13.0) as its SDK and AppKit falls back to the pre-Liquid Glass look. Record
# the SDK actually used, so the system popover gets the current material.
# vtool stamps it after linking: newer SwiftPM hands -Xlinker flags to clang
# raw on universal builds, which rejects -platform_version.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
swift build -c release --arch arm64 --arch x86_64
BIN_SRC=""
for candidate in .build/out/Products/Release/PiStatusBar .build/apple/Products/Release/PiStatusBar .build/release/PiStatusBar; do
  if [[ -f "$candidate" ]]; then BIN_SRC="$candidate"; break; fi
done
if [[ -z "$BIN_SRC" ]]; then
  echo "error: SwiftPM did not produce a PiStatusBar binary" >&2
  exit 1
fi
vtool -set-build-version macos 13.0 "$SDK_VERSION" -replace -output "$BIN" "$BIN_SRC"

# Sparkle installs the updates. Its XPC services are for sandboxed apps and the
# headers for compilers; this app needs neither.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$SPARKLE"
for part in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "$SPARKLE/$part" "$SPARKLE/Versions/B/$part"
done
install_name_tool -add_rpath @executable_path/../Frameworks "$BIN"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PeekNotch</string>
  <key>CFBundleDisplayName</key><string>PeekNotch</string>
  <key>CFBundleIdentifier</key><string>io.github.sabuz796.pistatusbar</string>
  <key>CFBundleExecutable</key><string>PiStatusBar</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>A click on a session can then show its exact tab, not only the terminal.</string>$UPDATE_PLIST
</dict>
</plist>
PLIST

# Bundle the Pi extension so first launch can install it.
mkdir -p "$APP/Contents/Resources"
cp extensions/pi-statusbar.ts "$APP/Contents/Resources/pi-statusbar.ts"

# The notices the Thinking Orbs and Sparkle licenses ask every copy to carry.
cp licenses/thinking-orbs.txt licenses/sparkle.txt "$APP/Contents/Resources/"

# Real language and model marks. Vector SVG, loaded straight by AppKit, no conversion step.
for marks in languages models; do
  mkdir -p "$APP/Contents/Resources/$marks"
  cp "images/$marks/"*.svg "$APP/Contents/Resources/$marks/"
done

# App icon. The SVG is the only source; the .icns is generated on every build,
# so no binary icon is kept in the repository.
echo "Rendering app icon from images/app-icon.svg…"
ICON_TOOL="build/AppIconTool"
ICONSET="build/AppIcon.iconset"
swiftc -O tools/AppIcon/main.swift -o "$ICON_TOOL" -framework Cocoa
"$ICON_TOOL" images/app-icon.svg "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

xattr -cr "$APP"
# A failed signature must fail the build, not ship an unsigned app. Inside out:
# the app's signature covers the framework's.
codesign --force --sign - "$SPARKLE"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--dmg" ]]; then
  echo "Packaging DMG…"
  DMG="build/PeekNotch.dmg"
  STAGE="build/dmg-stage"
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "PeekNotch" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  echo "Built $DMG"
fi
