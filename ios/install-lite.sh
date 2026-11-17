#!/bin/bash
# 免费版：编译并装到连着的 iPhone 上。免费开发者账号签的 App 7 天后会过期，过期了再跑一次就行。
# 用法：./install-lite.sh [设备 ID]（不填就用第一台连着的 iPhone）
set -euo pipefail
cd "$(dirname "$0")"
# 新版 Xcode 的设备清单里也有模拟器（最后一列是 simulated），只挑真机
# 设备名可能带空格，按格式找设备 ID 那一列（一长串十六进制和横线）
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '(/connected/ || /available/) && /iPhone/ && /physical/ {
    for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-Fa-f]+(-[0-9A-Fa-f]+)+$/) { print $i; exit } }')}"
[ -n "$DEVICE" ] || { echo "没找到连着的 iPhone：用数据线连上，并在手机上打开“开发者模式”"; exit 1; }
xcodegen generate --spec project-lite.yml >/dev/null
xcodebuild -project WhaleUpLite.xcodeproj -scheme WhaleUpLite -destination 'generic/platform=iOS' \
    -derivedDataPath build-lite -allowProvisioningUpdates -quiet build
APP=build-lite/Build/Products/Debug-iphoneos/WhaleUpLite.app
BUNDLE=io.github.realyin.whaleup.lite2
# xcodebuild 偶尔编译失败也返回成功：装之前确认装的是这次编出来的（不是上次留下的旧包）
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist" 2>/dev/null)" = "$BUNDLE" ] \
    && [ "$APP/Info.plist" -nt project-lite.yml ] || { echo "编译没成功（上面有错误信息），没有安装"; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE" >/dev/null
echo "已装到 iPhone 并打开。第一次装要在手机“设置 → 通用 → VPN 与设备管理”里信任你的开发者证书。"
