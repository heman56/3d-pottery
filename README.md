# 製陶大師

一個給學生玩的 3D 拉坯小遊戲：用手指在轉盤上捏出陶器，加上圈足、蓋子、把手、壺嘴（做得出一把茶壺），換花紋、上釉、入窯燒製，最後存檔或匯出 3D 模型。
使用 Swift、SwiftUI、RealityKit 製作，可在 iPad、iPhone 和 Mac（Mac Catalyst）上執行。

## 學生

- [下載與開啟說明](docs/student-guide.md)：下載 `PotteryMaster.swiftpm.zip`，用 Swift Playgrounds 在 iPad 上打開
- [操作手冊](docs/manual.md)：怎麼捏、加配件、上花紋、燒、存檔

## 專案結構

| 路徑 | 內容 |
|---|---|
| `Sources/` | 所有程式碼（唯一的來源） |
| `Resources/` | 環境光 HDRI 與素材授權說明 |
| `project.yml` | XcodeGen 設定，產生 `PotteryMaster.xcodeproj` |
| `swiftpm/PotteryMaster.swiftpm` | Swift Playgrounds 版本，程式碼從 `Sources/` 同步 |
| `tools/` | 同步、打包、命令列工具、離屏渲染測試的腳本 |
| `examples/` | 作品範例（.pottery 與匯出的 .glb／.usdz），給大家參考 |
| `docs/` | 操作手冊、學生說明、[.pottery 格式說明](docs/pottery-format.md)、[MCP 伺服器](docs/mcp.md) |

## 開發（Mac）

```bash
./run-mac.sh                    # 編譯並以 Mac Catalyst 執行
./tools/sync-swiftpm.sh         # 把 Sources/*.swift 同步到 .swiftpm
./tools/package-swiftpm.sh      # 打包成 dist/PotteryMaster.swiftpm.zip（上傳到 GitHub Releases）
```

需要 Xcode 16 以上與 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

## 命令列工具（Mac）

不開 App，直接批次處理作品檔。第一次執行（或 `Sources/` 改過之後）會先花 1～2 分鐘編譯。

```bash
tools/pottery validate examples                    # 檢查作品檔：讀不讀得懂、哪些數值會被調整，並列出尺寸與配件
tools/pottery render examples -o out               # 渲染預覽圖（.png），和 App 裡看到的一樣；--view front|side|top|solid、--size 像素
tools/pottery export examples -o out               # 每個 .pottery 匯出一個 .glb（和 App 的「匯出 3D 模型」相同）
tools/pottery export examples -o out --usdz        # 再用 Blender 轉成 .usdz（給 AR 快速查看）
tools/pottery normalize 手寫的作品.pottery          # 補上省略的欄位、由曲線算出 radii，整理成 App 讀得懂的格式
tools/glb2usdz.sh 作品.glb [更多…] [-o 資料夾]       # 只把 .glb 轉成 .usdz
```

- 命令列工具直接編譯 `Sources/` 裡 App 的程式，讀檔、匯出、渲染都和 App 走同一段程式碼，所以結果一樣。
- 想用程式或 AI 直接產生作品檔，看 [.pottery 格式說明](docs/pottery-format.md)：只寫形狀和配件，再用 `normalize` 補齊。

## 用 AI 製陶（MCP）

`tools/mcp/server.py` 是 MCP 伺服器，讓 Claude 等 AI 工具直接建立作品、看預覽圖、匯出 .glb／.usdz。
用 Claude Code 打開這個專案時會問要不要啟用（設定在 `.mcp.json`）。用法與其他用戶端的設定見 [docs/mcp.md](docs/mcp.md)。
- 轉 .usdz 需要安裝 [Blender](https://www.blender.org)（4.5 LTS 測過）；不在 `/Applications` 時用 `BLENDER=/路徑/Blender` 指定。

## 授權

[MIT License](LICENSE)：學生和老師都可以自由使用、修改、分享，教學與課堂使用都不需要另外申請。

## 素材

環境光 HDRI 來自 Poly Haven，授權 CC0，詳見 [Resources/CREDITS.md](Resources/CREDITS.md)。
