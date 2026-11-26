#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
launcher='/Applications/Claude.app'
original='/Applications/.Claude-original.noindex/Claude.app'
register='/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
desktop_launcher="$HOME/Desktop/Claude.app"
launcher_id='local.claude.clash-verge-launcher'

if [[ ! -f "$original/Contents/Resources/electron.icns" ]]; then
    printf '%s\n' "The original Claude app is missing from $original." >&2
    exit 1
fi

if [[ -e "$launcher" ]] &&
   [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$launcher/Contents/Info.plist")" != "$launcher_id" ]]; then
    printf '%s\n' "Another app already occupies $launcher." >&2
    exit 1
fi

if [[ -e "$desktop_launcher" || -L "$desktop_launcher" ]] &&
   [[ "$(readlink "$desktop_launcher" || true)" != "$launcher" ]]; then
    printf '%s\n' "Another item already occupies $desktop_launcher." >&2
    exit 1
fi

staging="$(mktemp -d /Applications/.claude-launcher.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Claude.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$original/Contents/Resources/electron.icns" "$bundle/Contents/Resources/Claude.icns"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$launcher_id</string>
    <key>CFBundleExecutable</key><string>ClaudeLauncher</string>
    <key>CFBundleName</key><string>Claude</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleIconFile</key><string>Claude.icns</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

xcrun --sdk macosx swiftc -swift-version 5 -warnings-as-errors -O \
    -target "$(uname -m)-apple-macosx11.0" \
    "$root/src-tauri/macos/claude-launcher.swift" -o "$bundle/Contents/MacOS/ClaudeLauncher"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

backup="$staging/previous.app"
if [[ -d "$launcher" ]]; then
    mv "$launcher" "$backup"
fi

if ! mv "$bundle" "$launcher"; then
    if [[ -d "$backup" ]]; then mv "$backup" "$launcher"; fi
    exit 1
fi

"$register" -f "$launcher"
if [[ ! -L "$desktop_launcher" ]]; then
    ln -s "$launcher" "$desktop_launcher"
fi
