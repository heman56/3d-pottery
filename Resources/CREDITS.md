# 素材來源

- `brown_photostudio_03_1k.hdr`：Brown Photostudio 03（1K），作者 Sergej Majboroda，
  取自 Poly Haven（https://polyhaven.com/a/brown_photostudio_03），授權 CC0（公眾領域，可自由使用）。
  用來當作陶器材質的環境光（反射與打光），不當背景顯示。

## 內建紋理（`Textures/`）

全部授權 CC0（公眾領域，可自由使用、修改與散布，不必標示作者）。只取顏色貼圖，縮成 1024×1024 JPG。

| 檔案 | 名稱 | 原始素材 |
|---|---|---|
| texture-ice-crackle.jpg | 冰裂 | ambientCG Ice001（https://ambientcg.com/view?id=Ice001） |
| texture-jade-crackle.jpg | 翠玉開片 | ambientCG Ice003（https://ambientcg.com/view?id=Ice003） |
| texture-crackle.jpg | 開片 | Poly Haven Worn Cracked Plaster（https://polyhaven.com/a/worn_cracked_plaster） |
| texture-dry-mud.jpg | 泥裂 | Poly Haven Mud Cracked Dry 03（https://polyhaven.com/a/mud_cracked_dry_03） |
| texture-deep-blue.jpg | 霽藍 | ambientCG GlazedTerracotta002（https://ambientcg.com/view?id=GlazedTerracotta002） |
| texture-blue-agate.jpg | 藍瑪瑙 | ambientCG Onyx006（https://ambientcg.com/view?id=Onyx006） |
| texture-red-agate.jpg | 紅瑪瑙 | ambientCG Onyx010（https://ambientcg.com/view?id=Onyx010） |
| texture-flambe.jpg | 窯變 | ambientCG Lava004（https://ambientcg.com/view?id=Lava004） |
| texture-black-marble.jpg | 黑大理石 | ambientCG Marble016（https://ambientcg.com/view?id=Marble016） |
| texture-green-stone.jpg | 青石 | ambientCG Travertine011（https://ambientcg.com/view?id=Travertine011） |
| texture-star-terrazzo.jpg | 星空 | ambientCG Terrazzo015（https://ambientcg.com/view?id=Terrazzo015） |
| texture-speckled.jpg | 粗陶 | ambientCG Granite006A（https://ambientcg.com/view?id=Granite006A） |

## 分段紋飾的紋樣（`Ornaments/`）

回紋、如意雲頭、蓮瓣、蕉葉、卷草、纏枝花、海水、錢紋、聯珠、山形、瓔珞、雲紋、菱格、繩紋與八種線條，
都是製陶大師自己用程式畫的（`tools/ornaments/make_ornaments.py`），和程式碼一樣以 MIT 授權釋出。
改了那支程式之後重新執行，再跑 `tools/sync-swiftpm.sh` 同步到 Swift Playgrounds 的套件。
