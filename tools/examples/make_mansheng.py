#!/usr/bin/env python3
"""仿「曼生十八式」：產生十八把紫砂壺（examples/曼生十八式/NN-名稱.pottery）。

曼生十八式沒有定本，這裡是仿其意趣自擬的十八式。尺寸以公分寫在 DESIGNS，
程式換算成公尺，並依壺身曲線算出接點處的表面法線，讓把手、壺嘴順著法線插進壺身
（端面不會露在壺身外面）。寫出後再用 tools/pottery normalize 補齊欄位。

    python3 tools/examples/make_mansheng.py
    tools/pottery normalize examples/曼生十八式
"""
import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from make_examples import anchor, make_corners, sample  # noqa: E402  和 App 相同的曲線算法

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "examples" / "曼生十八式"

# 泥料：紋理或釉色
CLAYS = {
    "紫泥": {"glaze": "clay", "pattern": "speckled", "finish": "satin"},
    "朱泥": {"glaze": "clay", "pattern": "plain", "finish": "satin"},
    "綠泥": {"glaze": "clay", "pattern": "greenStone", "finish": "satin"},
    "段泥": {"glaze": "clay", "pattern": "dryMud", "finish": "satin"},
    "黑泥": {"glaze": "black", "pattern": "plain", "finish": "satin"},
}


def P(*pts):
    """壺身輪廓：(x, y) 或 (x, y, "c") 尖角，公分"""
    return make_corners([anchor(p[0], p[1], corner=len(p) > 2) for p in pts])


def surface(profile, y):
    """壺身在高度 y（公尺）的半徑與往外的法線"""
    pts = sample(profile, 64)
    for a, b in zip(pts, pts[1:]):
        if a[1] <= y <= b[1] and b[1] > a[1]:
            f = (y - a[1]) / (b[1] - a[1])
            x = a[0] + (b[0] - a[0]) * f
            tx, ty = b[0] - a[0], b[1] - a[1]
            l = math.hypot(tx, ty)
            return x, (ty / l, -tx / l)
    raise ValueError(f"高度 {y} 不在壺身範圍內")


def max_radius(profile, y0, y1):
    return max(p[0] for p in sample(profile, 64) if y0 <= p[1] <= y1)


def rot(v, ang):
    c, s = math.cos(ang), math.sin(ang)
    return (v[0] * c - v[1] * s, v[0] * s + v[1] * c)


def r3(v):
    return [round(v[0], 4), round(v[1], 4)]


def side_handle(profile, yb, yt, reach, thickness=None, section="round"):
    """側把：下接點 yb、上接點 yt（公分），環往外伸到最寬處再 reach 公分"""
    if thickness is None:
        thickness = 0.45 if section == "flat" else 0.2  # 扁把手要粗一點才不會像鐵絲
    yb, yt = yb / 100, yt / 100
    rb, nb = surface(profile, yb)
    rt, nt = surface(profile, yt)
    ym = yb + (yt - yb) * 0.55
    s = max_radius(profile, yb, yt) + reach / 100
    L = 0.010
    k = (yt - yb) / 0.04  # 控制桿長度跟著把手高度
    return {
        "kind": "side", "section": section, "thickness": thickness,
        "anchors": [
            {"point": r3((rb, yb)), "handleOut": r3((nb[0] * L, nb[1] * L))},
            {"point": r3((s, ym)), "handleIn": r3((-0.001, -0.010 * k)), "handleOut": r3((0.001, 0.008 * k))},
            {"point": r3((rt, yt)), "handleIn": r3((nt[0] * L * 1.1, nt[1] * L * 1.1))},
        ],
    }


def bail_handle(profile, yb, top, thickness=0.25):
    """提梁：肩上的接點 yb → 轉軸正上方的 top（公分）"""
    yb, top = yb / 100, top / 100
    rb, nb = surface(profile, yb)
    up = rot(nb, math.radians(25))
    return {
        "kind": "bail", "section": "round", "thickness": thickness,
        "anchors": [
            {"point": r3((rb, yb)), "handleOut": r3((up[0] * 0.012, up[1] * 0.012))},
            {"point": r3((rb + 0.008, yb + (top - yb) * 0.6))},
            {"point": [0, round(top, 4)], "handleIn": [0.02, 0]},
        ],
    }


def spout(profile, yr, reach, kind="curved", thickness=0.4, tip_size=0.35, lift=0, clear=0.8, face=1.0):
    """壺嘴：根部 yr（公分），嘴口伸出根部表面 reach 公分。
    嘴口高度自動對齊壺口（三山齊），並且至少伸出壺身最寬處 clear 公分，不會被壺身擋住。
    根部方向是表面法線往上轉 lift 度。face：壺嘴方向上的表面離轉軸是外接圓半徑的幾倍
    （圓形與六角是 1；四方的 +X 是面的中心，是 cos45°）。"""
    yr = yr / 100
    rr, nr = surface(profile, yr)
    rr *= face
    d = rot(nr, math.radians(lift))
    height = profile[-1]["point"][1]
    tx = max(rr + reach / 100, max_radius(profile, 0, height) * face + clear / 100)
    ty = height - 0.001
    span = math.hypot(tx - rr, ty - yr)
    root = {"point": r3((rr, yr)), "handleOut": r3((d[0] * span * 0.4, d[1] * span * 0.4))}
    # 嘴口那一段斜向上約 53 度，控制桿長度跟著壺嘴長短
    end = {"point": r3((tx, ty)), "handleIn": r3((-0.6 * span * 0.35, -0.8 * span * 0.35)), "handleOut": [0, 0]}
    anchors = [root, end]
    if kind == "sCurve":
        mid = (rr + (tx - rr) * 0.45, yr + (ty - yr) * 0.35)
        anchors = [root, {"point": r3(mid)}, end]
    elif kind == "straight":
        # 直嘴：根部仍順著法線（往上轉 30 度）插進壺身，端面才不會歪出壺壁；
        # 前段很快轉向嘴口，嘴口一段對準連線，看起來還是直的
        dx, dy = tx - rr, ty - yr
        l = math.hypot(dx, dy)
        d = rot(nr, math.radians(30))
        root["handleOut"] = r3((d[0] * 0.006, d[1] * 0.006))
        end["handleIn"] = r3((-dx / l * l * 0.4, -dy / l * l * 0.4))
    return {"kind": kind, "holes": "mesh", "thickness": thickness, "tip": tip_size, "anchors": anchors}


def lid(r, shape, style="inset", knob="ball", size=0.5, height=0.5):
    """蓋子：r 是壺口半徑（公分）；shape 是 flat／dome／cone／raised"""
    m = r / 100
    a = {
        "flat":   [{"point": [m, 0], "handleOut": [0, 0.001]}, {"point": [0, 0.004], "handleIn": [m * 0.4, 0]}],
        "dome":   [{"point": [m, 0], "handleOut": [0, 0.004]}, {"point": [0, round(m * 0.38, 4)], "handleIn": [m * 0.45, 0]}],
        "cone":   [{"point": [m, 0], "corner": True, "handleIn": [0, 0], "handleOut": [-m * 0.33, 0.004]},
                   {"point": [0, round(m * 0.5, 4)], "corner": True, "handleIn": [m * 0.33, -0.004], "handleOut": [0, 0]}],
        "raised": [{"point": [m, 0], "handleOut": [0, 0.003]}, {"point": [round(m * 0.7, 4), 0.006]},
                   {"point": [0, 0.009], "handleIn": [m * 0.3, 0]}],
    }[shape]
    return {"style": style, "knob": knob, "knobSize": size, "knobHeight": height, "anchors": a}


def ring_foot(h=0.25, w=0.35, flare=0.1):
    return {"style": "ring", "height": h, "width": w, "flare": flare}


def band(orn, start, end, ink="glaze", flipped=False, density=0):
    return {"ornament": orn, "start": start, "end": end, "ink": ink, "flipped": flipped, "density": density}


def design(name, clay, profile, mouth, lid_, handle, spout_, foot=None, base="circle", wall=0.0035, bands=None, idea=""):
    d = dict(CLAYS[clay])
    d.update({"baseShape": base, "wallThickness": wall, "ridges": False, "profile": profile, "lid": lid_,
              "handle": handle, "spout": spout_})
    if foot:
        d["foot"] = foot
    if bands:
        d["bands"] = bands
    return name, clay, idea, d


def designs():
    out = []

    b = P((5.6, 0), (5.3, 1.5), (4.4, 4.5), (3.2, 6.8))
    out.append(design("石瓢", "紫泥", b, 3.2, lid(3.2, "raised", knob="bridge", size=0.55),
                      side_handle(b, 1.6, 5.4, 2.2), spout(b, 3.0, 1.8, "straight", 0.42),
                      {"style": "carved"}, idea="上斂下豐的梯形身，直嘴、橋紐，如瓢似石"))

    b = P((5.0, 0, "c"), (4.4, 6.6), (3.9, 7.4), (3.5, 7.6))
    out.append(design("井欄", "朱泥", b, 3.5, lid(3.5, "flat", style="overlay", knob="ball"),
                      side_handle(b, 1.8, 6.4, 2.4), spout(b, 4.0, 1.8, "straight", 0.42),
                      ring_foot(), idea="仿井口石欄，直壁微收、平肩平蓋"))

    b = make_corners([anchor(3.2, 0), anchor(4.8, 1.2), anchor(5.6, 3.4, True, (-0.4, -1.0), (-0.4, 1.0)),
                      anchor(4.8, 5.6), anchor(3.0, 6.8)])
    out.append(design("合歡", "紫泥", b, 3.0, lid(3.0, "dome", knob="ball", size=0.6),
                      side_handle(b, 2.2, 5.6, 2.2), spout(b, 4.6, 1.5, "curved", 0.35),
                      ring_foot(), idea="上下兩缽相合，腰線一道，取「合歡」之意"))

    b = P((3.6, 0), (5.3, 2.0), (5.6, 3.8), (4.6, 6.2), (2.6, 7.4))
    out.append(design("匏瓜", "綠泥", b, 2.6, lid(2.6, "dome", knob="post", size=0.45, height=0.6),
                      side_handle(b, 2.2, 6.0, 2.4), spout(b, 4.4, 1.8, "curved", 0.35),
                      ring_foot(), idea="圓腹小口，柱紐如瓜蒂"))

    b = P((3.4, 0), (4.8, 1.6), (4.9, 3.4), (3.3, 5.6), (3.8, 7.4), (3.2, 9.0), (2.4, 9.6))
    out.append(design("葫蘆", "朱泥", b, 2.4, lid(2.4, "dome", knob="ball", size=0.5),
                      side_handle(b, 2.2, 7.6, 2.0), spout(b, 7.0, 1.8, "curved", 0.3),
                      ring_foot(), idea="上下雙球，二彎嘴，修長秀挺"))

    b = P((3.4, 0), (5.0, 1.6), (5.6, 3.6), (4.8, 5.8), (2.8, 7.0))
    out.append(design("圓珠", "紫泥", b, 2.8, lid(2.8, "dome", knob="ball", size=0.6),
                      side_handle(b, 2.0, 5.8, 2.2), spout(b, 4.1, 2.0, "curved", 0.35),
                      ring_foot(), idea="渾圓如珠，蓋面順著壺身弧線"))

    b = P((5.6, 0), (5.0, 1.2), (4.4, 4.0), (3.6, 6.6), (2.6, 7.6))
    out.append(design("牛鐸", "黑泥", b, 2.6, lid(2.6, "dome", style="overlay", knob="bridge", size=0.6),
                      side_handle(b, 1.8, 6.2, 2.4), spout(b, 3.6, 1.9, "straight", 0.4),
                      {"style": "carved"}, idea="形如牛頸鈴鐸，下擴上斂，橋紐似鈴環"))

    b = make_corners([anchor(4.2, 0), anchor(5.5, 1.2), anchor(5.9, 2.0, True, (-0.2, -0.4), (-0.6, 0.3)),
                      anchor(3.0, 4.6)])
    out.append(design("笠蔭", "段泥", b, 3.0, lid(3.0, "cone", style="overlay", knob="post", size=0.4, height=0.5),
                      side_handle(b, 1.0, 3.4, 2.4), spout(b, 2.8, 1.6, "curved", 0.3),
                      ring_foot(0.2), idea="斗笠覆頂，寬簷低身"))

    b = P((5.6, 0), (6.2, 1.2), (6.2, 3.2), (5.4, 4.2), (3.6, 4.6))
    out.append(design("周盤", "紫泥", b, 3.6, lid(3.6, "flat", knob="bridge", size=0.55),
                      side_handle(b, 1.4, 3.6, 2.2), spout(b, 2.4, 1.6, "curved", 0.33),
                      ring_foot(0.2), idea="仿周代銅盤，扁闊敦實"))

    b = P((4.6, 0), (5.8, 1.2), (6.0, 2.2), (5.0, 3.8), (3.0, 4.8))
    out.append(design("扁石", "朱泥", b, 3.0, lid(3.0, "flat", style="overlay", knob="ball", size=0.45),
                      side_handle(b, 1.2, 3.6, 2.2), spout(b, 2.9, 1.7, "curved", 0.33),
                      ring_foot(0.2), idea="溪石扁圓，低矮可親"))

    b = P((6.0, 0, "c"), (7.2, 5.2, "c"), (5.0, 6.4, "c"))
    out.append(design("合斗", "紫泥", b, 5.0, lid(5.0, "flat", style="overlay", knob="post", size=0.45),
                      side_handle(b, 1.6, 4.8, 2.0, section="flat"), spout(b, 3.2, 2.4, "straight", 0.4, face=0.7071),
                      {"style": "carved"}, base="square", idea="仿量米之斗，方身上豐下斂"))

    b = P((6.4, 0, "c"), (6.4, 7.8, "c"), (4.6, 8.8, "c"))
    out.append(design("汲直", "段泥", b, 4.6, lid(4.6, "flat", style="overlay", knob="post", size=0.45, height=0.6),
                      side_handle(b, 2.0, 7.2, 2.0, section="flat"), spout(b, 5.0, 2.4, "straight", 0.4, face=0.7071),
                      {"style": "carved"}, base="square", idea="方直如汲水之器，挺拔端正"))

    b = P((4.8, 0), (5.8, 1.6), (5.9, 3.2), (5.0, 4.8), (3.4, 5.6))
    out.append(design("橫雲", "朱泥", b, 3.4, lid(3.4, "dome", knob="ball", size=0.5),
                      side_handle(b, 1.6, 4.6, 2.2), spout(b, 3.0, 1.6, "curved", 0.35),
                      ring_foot(0.2), bands=[band("clouds", 0.55, 0.78)],
                      idea="扁圓身，肩上一道雲紋橫過"))

    b = P((3.8, 0), (5.4, 1.8), (5.6, 4.0), (4.6, 6.6), (3.0, 7.6))
    out.append(design("提梁", "紫泥", b, 3.0, lid(3.0, "dome", style="overlay", knob="ball", size=0.45),
                      bail_handle(b, 6.2, 14.0), spout(b, 4.6, 2.0, "curved", 0.35),
                      ring_foot(), idea="高提梁跨過壺頂，可提可執"))

    b = P((5.4, 0, "c"), (5.8, 5.6, "c"), (3.8, 6.8, "c"))
    out.append(design("六方", "黑泥", b, 3.8, lid(3.8, "flat", style="overlay", knob="post", size=0.45),
                      side_handle(b, 1.6, 5.2, 2.2, section="flat"), spout(b, 3.6, 1.8, "straight", 0.4),
                      {"style": "carved"}, base="hexagon", idea="六面方折，稜線分明"))

    b = P((5.8, 0), (5.4, 1.4), (4.6, 2.2), (4.4, 6.0), (3.8, 6.8), (3.2, 7.0))
    out.append(design("柱礎", "紫泥", b, 3.2, lid(3.2, "flat", style="overlay", knob="ball", size=0.5),
                      side_handle(b, 2.8, 6.2, 2.4), spout(b, 4.2, 1.8, "curved", 0.35),
                      None, idea="下有礎石、上立圓柱，穩重端方"))

    b = P((3.0, 0), (4.4, 1.6), (4.9, 4.0), (4.4, 6.6), (3.0, 8.6), (2.4, 9.0))
    out.append(design("玉乳", "朱泥", b, 2.4, lid(2.4, "dome", knob="ball", size=0.5),
                      side_handle(b, 2.4, 7.0, 2.2), spout(b, 4.4, 2.4, "sCurve", 0.33),
                      ring_foot(), idea="卵形修長，溫潤如乳"))

    b = P((4.6, 0, "c"), (5.4, 1.4), (5.6, 3.0), (5.4, 4.6), (4.6, 6.0, "c"), (3.6, 6.2, "c"))
    out.append(design("仿鼓", "紫泥", b, 3.6, lid(3.6, "flat", knob="ball", size=0.5),
                      side_handle(b, 1.8, 4.8, 2.2), spout(b, 3.8, 1.6, "curved", 0.35),
                      None, bands=[band("beads", 0.06, 0.13), band("beads", 0.80, 0.87)],
                      idea="鼓身鼓釘，上下各一圈"))
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    lines = []
    for i, (name, clay, idea, d) in enumerate(designs(), 1):
        path = OUT / f"{i:02d}-{name}.pottery"
        path.write_text(json.dumps(d, ensure_ascii=False, indent=2) + "\n")
        lines.append(f"{i:02d} {name}（{clay}）：{idea}")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
