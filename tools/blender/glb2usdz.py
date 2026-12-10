# 把 .glb 轉成 .usdz（給 iPhone／iPad 的 AR 快速查看、Keynote、Reality Composer 用）
#
# 用法（不開 Blender 視窗）：
#   /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python tools/blender/glb2usdz.py -- 輸入.glb [更多.glb 或資料夾…] [-o 輸出資料夾]
# 沒給 -o 時，.usdz 存在 .glb 旁邊（同檔名）。也可以用 tools/glb2usdz.sh，它會幫你找 Blender。
#
# 已在 Blender 4.5 LTS、5.3 測過：貼圖（花紋、拉坯紋的法線、彩繪玻璃的透明度）都會帶進 .usdz，
# 座標轉回 Y 軸朝上、單位公尺，和 App 匯出的 .glb 一樣大。
import bpy, os, sys
import numpy as np


def _to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def _to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def bake_color_factors():
    """glTF 的 baseColorFactor（釉色）乘在貼圖上；Blender 匯入後是「貼圖 → 混合（相乘）→ 基礎色」，
    但匯出 USD 時只會接貼圖、丟掉相乘的顏色（UsdUVTexture 沒有寫 scale）。
    素面作品的貼圖是全白的，轉出來釉色就不見了。這裡在匯出前把顏色先算進去：
    貼圖是單一顏色就直接填基礎色，有花紋的就把顏色乘進像素，再讓貼圖直接接基礎色。"""
    for mat in bpy.data.materials:
        if not mat.use_nodes:
            continue
        tree = mat.node_tree
        for bsdf in [n for n in tree.nodes if n.type == "BSDF_PRINCIPLED"]:
            base = bsdf.inputs["Base Color"]
            if not base.is_linked or base.links[0].from_node.type != "MIX":
                continue
            mix = base.links[0].from_node
            if mix.blend_type != "MULTIPLY" or mix.data_type != "RGBA":
                continue
            a, b = mix.inputs["A"], mix.inputs["B"]
            if not a.is_linked or b.is_linked or a.links[0].from_node.type != "TEX_IMAGE":
                continue
            tex = a.links[0].from_node
            factor = np.array(b.default_value[:3])
            image = tex.image
            w, h = image.size
            px = np.empty(w * h * 4, dtype=np.float32)
            image.pixels.foreach_get(px)
            px = px.reshape(-1, 4)
            srgb = image.colorspace_settings.name == "sRGB"
            rgb = _to_linear(px[:, :3]) if srgb else px[:, :3]
            if np.ptp(rgb, axis=0).max() < 1e-3 and np.ptp(px[:, 3]) < 1e-3:
                # 單一顏色（素面）：不用貼圖，直接填基礎色
                color = rgb[0] * factor
                tree.links.remove(base.links[0])
                base.default_value = (*color, 1.0)
                print("COLOR_FACTOR", mat.name, "填入單色", np.round(color, 4).tolist())
                continue
            if np.allclose(factor, 1.0, atol=1e-4):
                tree.links.new(tex.outputs["Color"], base)
                continue
            # 有花紋：把顏色乘進像素（另存一張新貼圖，不改到別的材質共用的那張）
            baked = image.copy()
            baked.name = image.name + "_" + mat.name
            rgb = rgb * factor
            px[:, :3] = _to_srgb(rgb) if srgb else rgb
            baked.pixels.foreach_set(px.ravel())
            baked.pack()
            tex.image = baked
            tree.links.new(tex.outputs["Color"], base)
            print("COLOR_FACTOR", mat.name, "乘進貼圖", np.round(factor, 4).tolist())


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
        bake_color_factors()
        kwargs = dict(filepath=os.path.abspath(dst), export_materials=True, generate_preview_surface=True)
        # Blender 4.x 是 export_textures=True；5.x 改成 export_textures_mode="NEW"（貼圖另存，打包進 .usdz）
        if "export_textures_mode" in props:
            kwargs["export_textures_mode"] = "NEW"
        else:
            kwargs["export_textures"] = True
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
