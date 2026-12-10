#!/bin/bash
# 在這台 Mac 上直接執行（Mac Catalyst，不經過模擬器）：產生專案、編譯、簽章、開啟
set -euo pipefail
cd "$(dirname "$0")"

# xcodebuild 只在 Xcode 裡。開發者目錄指向 Command Line Tools 時改用 Xcode
# （一勞永逸的做法：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer）
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ] \
   && [[ "$(xcode-select -p 2>/dev/null)" == /Library/Developer/CommandLineTools* ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

xcodegen generate
xcodebuild -project PotteryMaster.xcodeproj -scheme PotteryMaster \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO -quiet build

APP="build/Build/Products/Debug-maccatalyst/PotteryMaster.app"
xattr -cr "$APP"   # 擴充屬性（Finder 資訊、來源標記）會讓 codesign 失敗
codesign --force --deep --sign - "$APP"   # 本機自用的臨時簽章
open "$APP"
