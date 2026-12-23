#!/bin/bash
# 免费版（Lite）：打 Release 包，上传到 App Store Connect（TestFlight）。要付费开发者账号，并先在 App Store Connect 建好 App。
# 构建号用当前时间，保证每次都比上次大
set -euo pipefail
cd "$(dirname "$0")"
BUILD=$(date +%Y%m%d%H%M)
ARCHIVE=build-lite/WhaleUpLite-$BUILD.xcarchive
xcodegen generate --spec project-lite.yml >/dev/null
xcodebuild -project WhaleUpLite.xcodeproj -scheme WhaleUpLite -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath build-lite -archivePath "$ARCHIVE" -allowProvisioningUpdates -quiet CURRENT_PROJECT_VERSION="$BUILD" archive
# xcodebuild 偶尔失败也返回成功：确认包真的打出来了
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ARCHIVE/Products/Applications/WhaleUpLite.app/Info.plist" 2>/dev/null)" = "$BUILD" ] \
    || { echo "打包没成功（上面有错误信息），没有上传"; exit 1; }
[ "${1:-}" = "--no-upload" ] && { echo "打好了，没上传：$ARCHIVE"; exit 0; }
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ExportOptions-testflight.plist \
    -exportPath "build-lite/export-$BUILD" -allowProvisioningUpdates
echo "已上传，构建号 $BUILD。苹果处理几分钟后会出现在 App Store Connect 的 TestFlight 里。"
