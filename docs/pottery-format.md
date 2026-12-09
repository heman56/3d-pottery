# .pottery 作品檔格式

`.pottery` 是製陶大師的存檔，內容是 UTF-8 的 JSON：重新做出同一件作品需要的參數，不含網格。
這份文件寫給想用程式（Python、腳本、AI）直接產生或修改作品檔的人。

## 快速開始

不必寫出每個欄位。先寫「形狀和配件」，再交給命令列工具補齊、檢查、預覽：

```bash
tools/pottery normalize 我的茶壺.pottery     # 補上省略的欄位、算出 radii，改寫成 App 讀得懂的標準格式
tools/pottery validate 我的茶壺.pottery      # 列出尺寸、配件，以及被調整或忽略的數值
tools/pottery render 我的茶壺.pottery        # 渲染預覽圖（我的茶壺.png），和 App 裡看到的一樣
tools/pottery export 我的茶壺.pottery --usdz # 匯出 .glb，再轉成 .usdz
```

也可以透過 [MCP 伺服器](mcp.md) 請 AI 直接建立作品（`create_pottery` 會自動做完上面這些步驟並回傳預覽圖）。

一把最精簡的茶壺（`normalize` 之後 App 就打得開）：

```json
{
  "glaze": "clay",
  "finish": "satin",
  "profile": [
    {"point": [0.035, 0]},
    {"point": [0.060, 0.035]},
    {"point": [0.040, 0.075]},
    {"point": [0.033, 0.085]}
  ],
  "lid": {"anchors": [{"point": [0.034, 0], "handleOut": [0, 0.008]},
                      {"point": [0, 0.014], "handleIn": [0.02, 0]}]},
  "handle": {"kind": "side", "anchors": [{"point": [0.05, 0.02]}, {"point": [0.10, 0.045]}, {"point": [0.05, 0.07]}]},
  "spout": {"kind": "curved", "anchors": [{"point": [0.05, 0.025]}, {"point": [0.09, 0.05]}, {"point": [0.11, 0.087]}]},
  "foot": {"style": "ring"}
}
```

> **App 讀檔比較嚴格**：App 要求每個欄位都要有（連有預設值的也是，例如錨點的 `corner`）。
> 手寫的檔案先用 `normalize` 整理；`validate`、`export`、`render` 和 App 一樣嚴格，缺欄位時會說出是哪一個。

## 單位與座標

- 長度一律是**公尺**（0.3 = 30 cm），角度是**弧度**。
- **半徑**指底面的外接圓半徑：圓形就是半徑；正多邊形是中心到頂點的距離。
- 壺身的輪廓畫在右半邊：`x` 是離轉軸的距離（半徑），`y` 是高度，`y = 0` 是壺身底部。
- 方向（從上往下看）：壺嘴在正面 **+X**，側把、提梁在背面 **−X**，雙耳在兩側（存的是 **+Z** 那一個）。
- 預覽圖與 App 剛開啟時，相機從 +Z 看過來：壺嘴在右、把手在左。

## 曲線的錨點

壺身、蓋子、把手、壺嘴、高足的形狀都是一串「三次貝氏曲線」的錨點，**由下往上**排列：

| 欄位 | 型別 | 說明 |
|---|---|---|
| `point` | `[x, y]` | 錨點的位置 |
| `handleIn` | `[dx, dy]`（可省略） | 「入」控制桿：從錨點指向前一段曲線的控制點（相對位置） |
| `handleOut` | `[dx, dy]`（可省略） | 「出」控制桿：從錨點指向下一段曲線的控制點 |
| `corner` | `true`／`false` | 尖角：兩根控制桿各自獨立。`false` 時拉一根，另一根會轉到正對面（normalize 預設 `false`） |

- `handleIn`、`handleOut` 都省略時是**圓滑**：App 依前後的錨點自動算出控制桿（切線方向是前一點到後一點，長度是距離的 1/3）。大部分情況只寫 `point` 就好。
- 想要一段直線，把兩端的控制桿設成 `[0, 0]`。
- 錨點的 `y` 必須一個比一個高，最多 10 個、至少 2 個。

## 最上層欄位

| 欄位 | 型別 | 範圍／預設 | 說明 |
|---|---|---|---|
| `version` | 整數 | 目前是 `1` | 檔案格式版本。比 App 新的檔案打不開 |
| `profile` | 錨點陣列 | 2～10 個 | 壺身外側的輪廓。第一個錨點 `y = 0`，最頂的錨點的 `y` 就是壺身高度（0.04～0.45）。`x` 建議 0.01～0.28 |
| `radii` | 48 個數字 | 0.01～0.28 | 從底到口平均分布的 48 層半徑。有 `profile` 時一律由曲線重算（normalize 會自動算）；沒有 `profile`（手捏的作品）才用它 |
| `height` | 數字 | 0.04～0.45，預設 0.3 | 只有沒有 `profile` 時才用：48 層半徑平均分布在 0 到這個高度之間 |
| `baseShape` | 字串 | 預設 `circle` | 底面形狀，見[列舉值](#列舉值) |
| `twist` | 數字 | −2π～2π，預設 0 | 從底到口扭轉的角度（弧度）。六角瓶扭 90° 是 1.5708 |
| `wallThickness` | 數字 | 0.002～0.010，預設 0.006 | 杯壁厚度。玻璃質感最多 0.003 |
| `glaze` | 字串 | 預設 `clay` | 釉色，見[列舉值](#列舉值) |
| `pattern` | 字串 | normalize 預設 `plain` | 整面花紋。`photo` 需要 `photo` 欄位，沒有照片時會換成條紋 |
| `finish` | 字串 | 預設 `matte` | 質感 |
| `glassOpacity` | 數字 | 0.08～0.85，預設 0.3 | 玻璃質感的不透明度 |
| `frosted` | 布林 | 預設 `false` | 玻璃是不是霧面 |
| `ridges` | 布林 | 預設 `true` | 拉坯紋（表面一圈圈的細紋） |
| `ridgeSeed` | 整數 | 0～4294967295 | 拉坯紋的亂數種子。同一個種子紋路就一樣；normalize 會隨機產生 |
| `tilesAround`、`tilesUp` | 整數 | 1～12，預設 4、2 | 照片與內建紋理（`isTexture` 的花紋）繞一圈、從底到口各拼幾張 |
| `photo` | 字串（base64 的 JPEG） | 可省略 | 「照片」花紋用的照片 |
| `foot` | 物件 | 可省略 | 圈足 |
| `stem` | 物件 | 可省略 | 高足（杯柄＋杯腳）。有高足時圈足會被忽略 |
| `lid` | 物件 | 可省略 | 蓋子 |
| `handle` | 物件 | 可省略 | 把手 |
| `spout` | 物件 | 可省略 | 壺嘴 |
| `saucer` | 物件 | 可省略 | 杯托 |
| `bands` | 陣列 | 最多 8 段 | 壺身（含高足）的分段紋飾 |
| `lidBands` | 陣列 | 最多 8 段 | 蓋子的分段紋飾（沒有蓋子時忽略） |

## 配件

「必填」是 normalize 不會幫你補的欄位；其他欄位省略時用括號裡的預設值。0～1 的欄位對應 App 裡的滑桿。

### 圈足 `foot`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `style` | `ring`／`carved`（省略是 `carved`） | `ring` 外加圈足、`carved` 挖足，見下面 |
| `height` | 0～1（`ring` 0.3、`carved` 0.4） | 足的高度：`ring` 3～12 mm、`carved` 4～16 mm |
| `width` | 0～1（0.4） | 著地那一圈的寬度：`ring` 3～10 mm、`carved` 4～16 mm（都不超過底部半徑的 4 成） |
| `flare` | 0～1（0.3） | 只有 `ring`：往外撇多少，0 是直的，1 著地處比頂端寬 18%（不超過壺身底部） |

兩種樣式：

- **`ring` 外加圈足**：壺身底下另外接一圈短短的足，頂端比壺身底部內縮 12%，側面看得到一道內收線。整件往上墊高足的高度（`height` 是壺身的高度，不含足）。紫砂壺、杯、罐大多用這種，**做茶壺請用 `{"style": "ring"}`**。
- **`carved` 挖足**：外側就是壺身輪廓的最底部，只把底面往上挖空，側面看不出來。適合碗、盤。舊檔的圈足沒有 `style`，都是挖足。

### 高足 `stem`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `kind` | 必填 | `straight` 直柄、`knop` 球節、`trumpet` 喇叭 |
| `anchors` | 必填 | 輪廓（x 半徑、y 高度，y = 0 在桌面）：杯腳外緣（y = 0）→ … → 接壺身底部。高足高度 0.015～0.20，`x` 0.003～0.20 |

最頂的錨點的半徑一律接到壺身底部的半徑。曲線不正確時，App 改用這個 `kind` 的預設高足。壺身會整個往上墊高。

### 蓋子 `lid`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `anchors` | 必填 | 蓋子頂面的輪廓：第一個錨點是蓋緣（`y = 0`），最後一個通常在轉軸上（`x = 0`）。最頂的高度 0.004～0.15，相鄰錨點至少差 3 mm |
| `style` | `overlay` | `overlay` 壓蓋（蓋沿蓋住口沿）、`inset` 嵌蓋（嵌進壺口、和口沿齊平） |
| `knob` | `ball` | 紐：`none` 無紐、`ball` 珠紐、`post` 柱紐、`bridge` 橋紐 |
| `knobSize`、`knobHeight` | 0～1（0.5） | 紐的大小、高度 |

蓋子的大小、底面形狀、扭轉都跟著壺口走：整條曲線依「壺口半徑 ÷ 第一個錨點的 x」左右等比例縮放，所以第一個錨點的 `x` 寫成壺口的半徑最直觀。

### 把手 `handle`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `kind` | 必填 | `side` 側把、`bail` 提梁、`ears` 雙耳 |
| `anchors` | 必填 | 路徑（見下） |
| `section` | `round` | 截面：`round` 圓、`flat` 扁 |
| `thickness` | 0～1（0.5） | 粗細：截面半徑 3～9 mm |
| `width` | 0～1（0.5） | 寬度（扁的才用） |

路徑畫在通過轉軸的直立平面上，座標 `[s, y]`：`s` 是沿著把手方向離轉軸的距離，`y` 是高度。

- **側把、雙耳**：下面的接點 → … → 上面的接點。兩個接點**只看高度**（0.005～壺高 − 0.003），`s` 會自動貼到壺身表面；中間的錨點決定環往外伸多遠。
- **提梁**：肩上的接點 → … → 頂端（`s = 0`，在轉軸正上方），只存一半，另一半左右對稱。頂端不夠高時，App 會整條往上拉到蓋子和紐的上面。

### 壺嘴 `spout`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `kind` | 必填 | `straight` 直嘴、`curved` 一彎嘴、`sCurve` 二彎嘴 |
| `anchors` | 必填 | 中心線 `[s, y]`（和把手一樣，在正面 +X）：根部 → … → 嘴口 |
| `holes` | `mesh` | 壺身內的出水孔：`single` 單孔、`mesh` 網孔 |
| `thickness` | 0～1（0.5） | 根部的粗細：外半徑 6～16 mm |
| `tip` | 0～1（0.5） | 嘴口的大小：外半徑 3～8 mm（不超過根部） |

根部的錨點**只看高度**（建議 0.012～壺高 − 0.015），會自動接到壺身表面。嘴口可以自由放；傳統茶壺講究「三山齊」：嘴口、壺口、把手頂端一樣高。

### 杯托 `saucer`

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `radius` | 必填，0.03～0.20 | 外半徑 |
| `depth` | 0.006～0.04（0.016） | 從底面到口沿的高度 |
| `ring` | 0～1（0） | 托圈的高度（0 是沒有托圈） |

杯子（或高足）坐在杯托的盤心上，整件往上墊高。

### 分段紋飾 `bands`、`lidBands`

每一段是一個物件：

| 欄位 | 範圍 | 說明 |
|---|---|---|
| `ornament` | 必填 | 紋樣，見[列舉值](#列舉值) |
| `start`、`end` | 必填，0～1 | 從哪裡畫到哪裡：沿著外表面量，0 是底部（有高足時是杯腳），1 是口沿。蓋子是 0 蓋緣、1 蓋頂。至少寬 0.008 |
| `ink` | `cobalt` | 顏色 |
| `flipped` | `false` | 上下翻轉（如意雲頭在肩部朝下、在足部朝上） |
| `density` | −1～1（0） | 疏密：繞一圈的個數乘上 2 的這個次方；0 是依形狀自動算，紋樣不變形 |

有紋飾時，整面花紋（`pattern`）變成紋飾的底。

## 列舉值

| 欄位 | 可以用的值 |
|---|---|
| `baseShape` | `circle` 圓形、`triangle` 三角、`square` 四方、`hexagon` 六角 |
| `glaze` | `clay` 陶土、`red` 紅、`blue` 藍、`green` 綠、`yellow` 黃、`white` 白、`porcelain` 瓷白、`celadon` 青瓷、`peachBloom` 豇豆紅、`jihong` 霽紅、`black` 黑釉 |
| `finish` | `matte` 啞光、`satin` 絲光、`glossy` 亮釉、`enamel` 琺瑯、`jade` 玉質、`pearl` 珠光、`metallic` 金屬、`brushedMetal` 拉絲金屬、`glass` 玻璃、`glow` 發光 |
| `pattern`（程式畫的） | `plain` 素面、`stripes` 條紋、`checker` 方格、`dots` 圓點、`waves` 波浪、`bands` 橫條、`diagonal` 斜紋、`diamonds` 菱形、`zigzag` 鋸齒、`scales` 魚鱗、`hearts` 愛心、`stars` 星星、`flowers` 花朵、`key` 回紋、`rings` 圓圈、`plaid` 格紋、`leaves` 葉子、`photo` 照片 |
| `pattern`（內建紋理） | `iceCrackle` 冰裂、`jadeCrackle` 翠玉開片、`crackle` 開片、`dryMud` 泥裂、`deepBlue` 霽藍、`blueAgate` 藍瑪瑙、`redAgate` 紅瑪瑙、`flambe` 窯變、`blackMarble` 黑大理石、`greenStone` 青石、`starTerrazzo` 星空、`speckled` 粗陶 |
| `ornament`（紋樣） | `keyFret` 回紋、`ruyi` 如意雲頭、`lotus` 蓮瓣、`bananaLeaf` 蕉葉、`scrollVine` 卷草、`flowerScroll` 纏枝花、`lotusScroll` 纏枝蓮、`seaWaves` 海水、`coins` 錢紋、`beads` 聯珠、`triangles` 山形、`swags` 瓔珞、`clouds` 雲紋、`lozenges` 菱格、`rope` 繩紋 |
| `ornament`（線條） | `lineSingle` 單線、`lineDouble` 雙線、`lineThickThin` 粗細線、`lineTriple` 三線、`lineDots` 點線、`lineDashes` 虛線、`lineWave` 波浪線、`lineZigzag` 鋸齒線 |
| `ink` | `cobalt` 青花、`copperRed` 釉裡紅、`black` 墨、`gold` 描金、`white` 粉白、`green` 翠綠、`yellow` 明黃、`pink` 胭脂、`glaze` 同釉色（釉色調暗） |

## 讀檔時的規則

App 讀檔時會做這些事，`validate` 和 `normalize` 會把它們列成「調整」：

- 數值超出範圍時夾回範圍內（例如 `twist: 99` 變成 6.283）。
- `profile` 不正確（錨點太少或太多、`y` 沒有一個比一個高、第一個不在 `y = 0`、高度超出範圍）時，改用 `radii`。
- 蓋子、把手、壺嘴的曲線不正確時，這個配件會被拿掉；高足不正確時換成預設的高足。
- 同時有高足和圈足時，只留高足；沒有蓋子時 `lidBands` 被忽略。
- 不認得的欄位（例如拼錯的 `colour`）會被忽略。

## 參考範例

- `Resources/Examples/`：App「經典範例」選單裡的 16 件作品（`example01-meiping.pottery` …）。
- `examples/`：用 App 做的作品，附匯出的 .glb／.usdz。
- `tools/examples/make_examples.py`：用 Python 產生作品檔的例子。
