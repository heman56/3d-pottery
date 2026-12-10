#!/bin/bash
# 用 Blender（不開視窗）把 .glb 批次轉成 .usdz
#   tools/glb2usdz.sh 作品.glb [更多.glb 或資料夾…] [-o 輸出資料夾]
# Blender 不在 /Applications 時，用 BLENDER=/路徑/Blender 指定
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
if [ ! -x "$BLENDER" ]; then
  echo "找不到 Blender：${BLENDER}（請安裝 Blender，或設定 BLENDER=/路徑/Blender）" >&2
  exit 1
fi
"$BLENDER" -b --factory-startup --python "$ROOT/tools/blender/glb2usdz.py" -- "$@" 2>&1 \
  | grep -E "^USDZ_(OK|FAIL)|^用法|Error" | sed -e 's/^USDZ_OK /✓ /' -e 's/^USDZ_FAIL /✗ /'
exit "${PIPESTATUS[0]}"
