# 用 AI 製陶：MCP 伺服器

製陶大師附了一個 [MCP](https://modelcontextprotocol.io) 伺服器（`tools/mcp/server.py`）。
連上之後，可以直接用一句話請 Claude 等 AI 工具做陶器：它會寫出作品檔、看預覽圖、自己修改，最後匯出 3D 模型。

伺服器只用 Python 內建的模組，不必另外安裝套件；實際的工作交給命令列工具 `tools/pottery`
（和 App 用同一份程式），所以做出來的作品在 App 裡打開完全一樣。只能在 Mac 上用。

## 需要什麼

- Mac，裝好 Xcode（命令列工具要用它編譯，第一次約 1～2 分鐘）與 Python 3
- 要轉 .usdz 的話，再裝 [Blender](https://www.blender.org)（4.5 LTS 測過）

## 啟用

### Claude Code（終端機或 Claude 桌面 App 的 Code 分頁）

專案根目錄的 `.mcp.json` 已經設定好了。用 Claude Code 打開這個專案時，會問要不要啟用 `pottery` 伺服器，選同意就好。
之後可以用這個指令確認狀態：

```bash
claude mcp get pottery
```

### 其他 MCP 用戶端（例如 Claude 桌面 App 的對話）

在用戶端的 MCP 設定裡加上這一段，路徑換成你電腦上這個專案的位置（要寫完整路徑）：

```json
{
  "mcpServers": {
    "pottery": {
      "command": "python3",
      "args": ["/完整路徑/3d-pottery/tools/mcp/server.py"]
    }
  }
}
```

## 工具

| 工具 | 做什麼 |
|---|---|
| `pottery_format_guide` | 讀 [.pottery 格式說明](pottery-format.md)。AI 建立作品前會先讀這份 |
| `create_pottery` | 建立作品：寫入 .pottery、補齊欄位、檢查，並回傳預覽圖讓 AI 看結果 |
| `validate_pottery` | 檢查作品檔，列出尺寸、釉色、配件，以及被調整或忽略的數值（可以給資料夾） |
| `normalize_pottery` | 把手寫的作品檔整理成 App 讀得懂的標準格式 |
| `render_preview` | 渲染預覽圖並回傳（角度：standard、front、side、top、solid） |
| `export_glb` | 匯出 .glb，可選再轉成 .usdz |
| `convert_usdz` | 用 Blender 把 .glb 轉成 .usdz |

相對路徑都從專案根目錄算起，例如 `works/茶壺.pottery`。

## 可以這樣說

- 「做一把朱泥的西施壺，壺嘴、壺口、把手要三山齊，存到 works/西施壺.pottery」
- 「參考經典範例的梅瓶，做一個青瓷的版本，肩部加一圈如意雲頭」
- 「把 examples 裡的作品全部匯出成 .usdz，放到 out 資料夾」
- 「檢查 works 裡的作品有沒有問題」

AI 會先讀格式說明，建立作品後看預覽圖，覺得不對就修改再建一次。做好的 .pottery 可以用 App 的「開啟作品」打開繼續捏。

## 疑難排解

| 狀況 | 怎麼辦 |
|---|---|
| 第一次呼叫工具很久 | 命令列工具正在編譯（約 1～2 分鐘）；伺服器一啟動就會在背景先編譯 |
| 工具說找不到 Blender | 安裝 Blender，或在伺服器設定加上環境變數 `"env": {"BLENDER": "/路徑/Blender"}` |
| 想看伺服器的訊息 | 在專案資料夾執行 `python3 tools/mcp/server.py`，訊息會寫在 stderr |
