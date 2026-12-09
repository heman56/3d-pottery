# 把 .glb 轉成 .usdz（給 iPhone／iPad 的 AR 快速查看、Keynote、Reality Composer 用）
#
# 用法（不開 Blender 視窗）：
#   /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python tools/blender/glb2usdz.py -- 輸入.glb [更多.glb 或資料夾…] [-o 輸出資料夾]
# 沒給 -o 時，.usdz 存在 .glb 旁邊（同檔名）。也可以用 tools/glb2usdz.sh，它會幫你找 Blender。
#
# 已在 Blender 4.5 LTS 測過：貼圖（花紋、拉坯紋的法線、彩繪玻璃的透明度）都會帶進 .usdz，
# 座標轉回 Y 軸朝上、單位公尺，和 App 匯出的 .glb 一樣大。
import bpy, os, sys

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out_dir = None
if "-o" in args:
    i = args.index("-o")
    out_dir = args[i + 1]
    del args[i:i + 2]

inputs = []
for path in args:
    if os.path.isdir(path):
        inputs += sorted(os.path.join(path, f) for f in os.listdir(path) if f.lower().endswith(".glb"))
    else:
        inputs.append(path)
if not inputs:
    print("用法：Blender -b --python glb2usdz.py -- 輸入.glb [更多…] [-o 輸出資料夾]")
    sys.exit(1)
if out_dir:
    os.makedirs(out_dir, exist_ok=True)

props = bpy.ops.wm.usd_export.get_rna_type().properties.keys()
failed = 0
for src in inputs:
    name = os.path.splitext(os.path.basename(src))[0] + ".usdz"
    dst = os.path.join(out_dir or os.path.dirname(os.path.abspath(src)), name)
    try:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=os.path.abspath(src))
        kwargs = dict(filepath=os.path.abspath(dst), export_textures=True, export_materials=True,
                      generate_preview_surface=True)
        # glTF 是 Y 軸朝上，匯入後 Blender 是 Z 軸朝上；匯出時再轉回 Y 軸朝上（AR 快速查看要的）
        if "convert_orientation" in props:
            kwargs.update(convert_orientation=True, export_global_up_selection="Y",
                          export_global_forward_selection="NEGATIVE_Z")
        if "root_prim_path" in props:
            kwargs["root_prim_path"] = "/root"
        bpy.ops.wm.usd_export(**kwargs)
        print("USDZ_OK", dst)
    except Exception as error:  # 一個檔失敗不影響其他檔
        failed += 1
        print("USDZ_FAIL", src, error)
sys.exit(1 if failed else 0)
