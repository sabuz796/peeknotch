#!/bin/bash
# Writes build/appcast.xml, the feed the app checks for updates, for the DMG
# build/PeekNotch-<version>.dmg. Reads the private signing key from stdin.
# Usage: scripts/appcast.sh <version> [download address]
set -euo pipefail
cd "$(dirname "$0")/.."

V="$1"
FROM="${2:-https://github.com/sabuz796/peeknotch/releases/download/v$V/}"
FEED="build/feed"
rm -rf "$FEED" build/appcast.xml
mkdir -p "$FEED"
trap 'rm -rf "$FEED"' EXIT
cp "build/PeekNotch-$V.dmg" "$FEED/"
# What's new: this version's part of the changelog.
awk -v head="## [$V]" '/^## /{on = ($0 == head); next} on' docs/CHANGELOG.md > "$FEED/PeekNotch-$V.md"
grep -q '^- ' "$FEED/PeekNotch-$V.md" || { echo "error: docs/CHANGELOG.md says nothing under [$V]" >&2; exit 1; }

.build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - --embed-release-notes \
  --download-url-prefix "$FROM" --link https://github.com/sabuz796/peeknotch --maximum-versions 1 "$FEED"
# Without a signature every app would refuse the update.
grep -q 'sparkle:edSignature="' "$FEED/appcast.xml" || { echo "error: the update is not signed" >&2; exit 1; }
mv "$FEED/appcast.xml" build/appcast.xml
echo "Built build/appcast.xml"
