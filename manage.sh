#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
launcher='/Applications/Claude.app'
original_dir='/Applications/.Claude-original.noindex'
original="$original_dir/Claude.app"
launcher_id='local.claude.launch-check'
original_id='com.anthropic.claudefordesktop'
register='/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

bundle_id() {
    /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

check_closed() {
    if pgrep -f '^/Applications/(\.Claude-original\.noindex/)?Claude.app/Contents/MacOS/(Claude|ClaudeLaunchCheck)( |$)' >/dev/null; then
        fail '请先退出 Claude 和 Claude 启动检测窗口。'
    fi
}

build() {
    local destination="$1" vendor="$2"
    mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
    cp "$source_dir/Info.plist" "$destination/Contents/Info.plist"
    cp "$vendor/Contents/Resources/electron.icns" "$destination/Contents/Resources/Claude.icns"
    swiftc -swift-version 5 -warnings-as-errors -O "$source_dir/Launcher.swift" \
        -o "$destination/Contents/MacOS/ClaudeLaunchCheck"
    codesign --force --sign - "$destination"
    codesign --verify --strict "$destination"
}

case "${1:-}" in
    install)
        check_closed
        [[ "$(bundle_id "$launcher")" == "$original_id" ]] || fail '请先安装原版 Claude 到「应用程序」。'
        [[ ! -e "$original_dir" ]] || fail '发现已有的 Claude 隐藏目录。'
        staging="$(mktemp -d /Applications/.Claude-launcher-install.XXXXXX)"
        trap 'rm -rf "$staging"' EXIT
        build "$staging/Claude.app" "$launcher"
        codesign --verify --deep --strict "$launcher"
        mkdir -m 700 "$original_dir"
        "$register" -u "$launcher" || true
        if ! mv "$launcher" "$original"; then
            rmdir "$original_dir"
            "$register" -f "$launcher"
            fail '无法移动原版 Claude。'
        fi
        if ! mv "$staging/Claude.app" "$launcher"; then
            mv "$original" "$launcher"
            rmdir "$original_dir"
            "$register" -f "$launcher"
            fail '无法安装启动器，原版 Claude 已恢复。'
        fi
        "$register" -f "$launcher"
        printf '已安装。请从「应用程序」打开 Claude。\n'
        ;;
    check)
        [[ "$(bundle_id "$launcher")" == "$launcher_id" ]] || fail '找不到已安装的启动器。'
        exec "$launcher/Contents/MacOS/ClaudeLaunchCheck" --check-only
        ;;
    restore)
        check_closed
        [[ "$(bundle_id "$launcher")" == "$launcher_id" ]] || fail '找不到已安装的启动器。'
        [[ "$(bundle_id "$original")" == "$original_id" ]] || fail '找不到原版 Claude。'
        staging="$(mktemp -d /Applications/.Claude-launcher-restore.XXXXXX)"
        "$register" -u "$launcher" || true
        mv "$launcher" "$staging/Claude.app"
        if ! mv "$original" "$launcher"; then
            mv "$staging/Claude.app" "$launcher"
            "$register" -f "$launcher"
            rmdir "$staging"
            fail '无法恢复原版 Claude。'
        fi
        rm -rf "$staging"
        rmdir "$original_dir" 2>/dev/null || true
        "$register" -f "$launcher"
        printf '已恢复原版 Claude。\n'
        ;;
    *)
        printf '用法：%s {install|check|restore}\n' "$0" >&2
        exit 2
        ;;
esac
