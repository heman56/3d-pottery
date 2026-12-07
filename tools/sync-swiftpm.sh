#!/bin/bash
# 把 Sources/ 的 .swift 檔同步到 swiftpm/PotteryMaster.swiftpm（Swift Playgrounds 要求程式碼放在套件根目錄）
# Package.swift、Info-additions.plist、Resources/ 只在 swiftpm 裡維護，不會被覆蓋
set -euo pipefail
cd "$(dirname "$0")/.."
cp Sources/*.swift swiftpm/PotteryMaster.swiftpm/
echo "已同步 $(ls Sources/*.swift | wc -l | tr -d ' ') 個 .swift 檔到 swiftpm/PotteryMaster.swiftpm"
# 分段紋飾的單位紋樣（tools/ornaments/make_ornaments.py 產生）也要一起放進 swiftpm 的 Resources
mkdir -p swiftpm/PotteryMaster.swiftpm/Resources/Ornaments
cp Resources/Ornaments/*.png swiftpm/PotteryMaster.swiftpm/Resources/Ornaments/
echo "已同步 $(ls Resources/Ornaments/*.png | wc -l | tr -d ' ') 個紋樣圖檔"
# 內建的經典範例（tools/examples/make_examples.py 產生）
mkdir -p swiftpm/PotteryMaster.swiftpm/Resources/Examples
rm -f swiftpm/PotteryMaster.swiftpm/Resources/Examples/*.pottery   # 改名或刪掉的範例不要留著
cp Resources/Examples/*.pottery swiftpm/PotteryMaster.swiftpm/Resources/Examples/
echo "已同步 $(ls Resources/Examples/*.pottery | wc -l | tr -d ' ') 個範例"
