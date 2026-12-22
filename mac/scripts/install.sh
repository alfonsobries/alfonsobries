#!/usr/bin/env bash
# Builds the Mac app and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
xcodebuild -project AlfonsoMac.xcodeproj -scheme AlfonsoMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/release -quiet build
app=build/release/Build/Products/Release/Alfonso.app
codesign --verify --strict --deep "$app"

target=/Applications/Alfonso.app
if [[ -d "$target" && "$(defaults read "$target/Contents/Info" CFBundleIdentifier)" != com.alfonsobries.mac ]]; then
  echo "$target is another app. Move it first." >&2
  exit 1
fi
osascript -e 'tell application id "com.alfonsobries.mac" to quit' >/dev/null 2>&1 || true
rm -rf "$target"
ditto "$app" "$target"
open "$target"

# What cleans the disk and the memory, from the terminal.
mkdir -p "$HOME/.local/bin"
for command in espacio memoria; do
  printf '#!/bin/sh\nexec "%s/Contents/MacOS/Alfonso" --%s "$@"\n' "$target" "$command" >"$HOME/.local/bin/$command"
  chmod +x "$HOME/.local/bin/$command"
done
echo "Installed $target"
