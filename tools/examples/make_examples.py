#!/usr/bin/env python3
"""產生內建的經典器形範例（Resources/Examples/exampleNN-*.pottery，NN 是 EXAMPLES 裡的順序，和 App 選單的編號相同）。

尺寸以公分寫在下面的 EXAMPLES（照博物館常見的實物），程式換算成公尺，
用和 App 一樣的貝氏曲線算法（Sources/Profile.swift）算出 48 層半徑，
分段紋飾也依高度換算成 App 用的「沿表面的比例」。

    python3 tools/examples/make_examples.py              # 寫出 .pottery
    python3 tools/examples/make_examples.py preview.png  # 另外畫一張同比例尺的預覽圖

在 App 裡手動調整過、直接放回 Resources/Examples 的範例，把 key 加進 TUNED，
這支程式就不會再覆蓋它（預覽圖仍然會畫，用的是這裡的數字，可能和調整後的不同）。
"""
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "Resources" / "Examples"
ORNAMENTS = ROOT / "Resources" / "Ornaments"

# 手動調整過的範例（key），不覆蓋
TUNED: set[str] = {
    "meiping", "yuhuchun", "tianqiuping", "gourd", "willowLeaf", "generalJar",
    "gaiwan", "stemCup", "enamelGoblet", "teapot", "bailTeapot", "hexTwist",
}

SLICES = 48
MIN_R, MAX_R = 0.01, 0.28


# ---------------------------------------------------------------- 曲線（和 Profile.swift 相同）

def anchor(x, y, corner=False, hin=None, hout=None):
    """x、y、控制桿都用公分寫"""
    a = {"point": [x / 100, y / 100], "corner": corner}
    if hin is not None:
        a["handleIn"] = [hin[0] / 100, hin[1] / 100]
        a["handleOut"] = [hout[0] / 100, hout[1] / 100]
    return a


def sub(a, b): return (a[0] - b[0], a[1] - b[1])
def add(a, b): return (a[0] + b[0], a[1] + b[1])
def mul(a, k): return (a[0] * k, a[1] * k)
def length(a): return math.hypot(a[0], a[1])
def norm(a):
    l = length(a)
    return (a[0] / l, a[1] / l) if l > 0 else (0.0, 0.0)


def make_corners(anchors):
    """尖角的錨點：沒有給控制桿的，指向相鄰錨點的 1/3（和 makeCorner 一樣）"""
    for i, a in enumerate(anchors):
        if a["corner"] and "handleIn" not in a:
            p = a["point"]
            a["handleIn"] = list(mul(sub(anchors[i - 1]["point"], p), 1 / 3)) if i > 0 else [0.0, 0.0]
            a["handleOut"] = list(mul(sub(anchors[i + 1]["point"], p), 1 / 3)) if i < len(anchors) - 1 else [0.0, 0.0]
    return anchors


def auto_handles(anchors, i):
    p = [tuple(a["point"]) for a in anchors]
    n = len(p)
    if n == 2:
        chord = mul(sub(p[1], p[0]), 1 / 3)
        return ((0, 0), chord) if i == 0 else (mul(chord, -1), (0, 0))
    def interior(k): return norm(sub(p[k + 1], p[k - 1]))
    if i == 0:
        chord = sub(p[1], p[0])
        m = sub(mul(chord, 2), mul(interior(1), length(chord)))
        m = (m[0], max(m[1], 0))
        return (0, 0), mul(m, 1 / 3)
    if i == n - 1:
        chord = sub(p[n - 1], p[n - 2])
        m = sub(mul(chord, 2), mul(interior(n - 2), length(chord)))
        m = (m[0], max(m[1], 0))
        return mul(m, -1 / 3), (0, 0)
    d = interior(i)
    return mul(d, -length(sub(p[i], p[i - 1])) / 3), mul(d, length(sub(p[i + 1], p[i])) / 3)


def handles(anchors, i):
    a = anchors[i]
    if "handleIn" in a:
        return tuple(a["handleIn"]), tuple(a["handleOut"])
    return auto_handles(anchors, i)


def segments(anchors):
    out = []
    for i in range(len(anchors) - 1):
        a, b = tuple(anchors[i]["point"]), tuple(anchors[i + 1]["point"])
        o = handles(anchors, i)[1]
        inn = handles(anchors, i + 1)[0]
        o = (o[0], max(o[1], 0))
        inn = (inn[0], min(inn[1], 0))
        span, used = b[1] - a[1], o[1] - inn[1]
        if used > span and used > 0:
            o, inn = mul(o, span / used), mul(inn, span / used)
        out.append((a, add(a, o), add(b, inn), b))
    return out


def bez(s, t):
    u = 1 - t
    return tuple(u ** 3 * s[0][k] + 3 * u * u * t * s[1][k] + 3 * u * t * t * s[2][k] + t ** 3 * s[3][k] for k in range(2))


def sample(anchors, steps):
    pts = []
    for s in segments(anchors):
        for k in range(steps + 1):
            if k == 0 and pts:
                continue
            pts.append(bez(s, k / steps))
    return pts


def radii(anchors):
    pts = sample(anchors, 64)
    h = anchors[-1]["point"][1]
    out, j = [], 0
    for i in range(SLICES):
        y = h * i / (SLICES - 1)
        while j < len(pts) - 2 and pts[j + 1][1] < y:
            j += 1
        a, b = pts[j], pts[j + 1]
        f = min(max((y - a[1]) / (b[1] - a[1]), 0), 1) if b[1] > a[1] else 0
        out.append(min(max(a[0] + (b[0] - a[0]) * f, MIN_R), MAX_R))
    return out


def radius_at(rs, height, y):
    pos = min(max(y / height, 0), 1) * (SLICES - 1)
    lo = int(pos)
    hi = min(lo + 1, SLICES - 1)
    return rs[lo] + (rs[hi] - rs[lo]) * (pos - lo)


def inner_radius_at(rs, height, wall, y):
    """和 VesselSpec.innerRadius 一樣（圓形底面）"""
    dy = height / (SLICES - 1)
    def scale(i):
        lo, hi = max(i - 1, 0), min(i + 1, SLICES - 1)
        slope = (rs[hi] - rs[lo]) / max(dy * (hi - lo), 1e-6)
        off = wall * min(math.sqrt(1 + slope * slope), 3)
        return max(rs[i] - off, rs[i] * 0.3) / max(rs[i], 1e-6)
    pos = min(max(y / height, 0), 1) * (SLICES - 1)
    lo = int(pos)
    hi = min(lo + 1, SLICES - 1)
    a, b = rs[lo] * scale(lo), rs[hi] * scale(hi)
    return a + (b - a) * (pos - lo)


# ---------------------------------------------------------------- 範例

def foot(height_mm, width_mm):
    """圈足：高 4～16 mm、寬 4～16 mm 換成滑桿的 0…1"""
    return {"height": round((height_mm - 4) / 12, 4), "width": round((width_mm - 4) / 12, 4)}


def lband(ornament, start, end, ink="cobalt", flipped=False, density=0):
    """蓋子的紋飾：start、end 直接是沿蓋子表面的比例（0 蓋緣、1 蓋頂中心）"""
    return {"ornament": ornament, "ink": ink, "start": start, "end": end, "flipped": flipped, "density": density}


def band(ornament, y0, y1, ink="cobalt", flipped=False, density=0):
    """y0、y1：從轉盤量起的高度（公分，含高足），之後換算成沿表面的比例"""
    return {"ornament": ornament, "ink": ink, "y": (y0, y1), "flipped": flipped, "density": density}


A = anchor

EXAMPLES = [
    # ---------------- 瓶
    dict(key="meiping", wall=5, title="梅瓶", note="明永樂青花纏枝花梅瓶：高 34.5、口徑 6、腹徑 21、底徑 13 cm",
         body=[A(6.6, 0), A(6.35, 3), A(8.4, 13), A(10.5, 23.2), A(8.6, 28.8), A(3.4, 31.6),
               A(3.05, 32.8, corner=True, hin=(0.15, -0.35), hout=(0, 0.35)), A(3.45, 34.5)],
         glaze="porcelain", finish="glossy",
         bands=[band("lineSingle", 0.3, 0.7), band("lotus", 1.4, 7.0), band("lineDouble", 7.6, 8.1),
                band("lotusScroll", 9.0, 20.8), band("lineDouble", 21.6, 22.1), band("ruyi", 23.0, 28.2),
                band("lineDouble", 29.0, 29.5), band("lineSingle", 32.9, 33.5)]),
    dict(key="yuhuchun", wall=4.5, title="玉壺春瓶", note="明洪武釉裡紅玉壺春瓶：高 32、口徑 8.4、腹徑 19、足徑 11.4 cm",
         body=[A(5.7, 0), A(7.4, 3.0), A(9.45, 8.6), A(7.6, 14.4), A(3.7, 20.4), A(2.75, 23.8),
               A(3.25, 28.4), A(4.2, 32.0)],
         foot=foot(9, 7), glaze="porcelain", finish="glossy",
         bands=[band("scrollVine", 0.4, 2.3, "copperRed"), band("lineDouble", 2.6, 3.0, "copperRed"),
                band("lotus", 3.3, 8.0, "copperRed"), band("lotusScroll", 8.8, 15.6, "copperRed"),
                band("ruyi", 16.2, 19.6, "copperRed"), band("bananaLeaf", 20.4, 27.4, "copperRed"),
                band("scrollVine", 28.3, 30.6, "copperRed"), band("lineSingle", 31.3, 31.8, "copperRed")]),
    dict(key="tianqiuping", wall=6, title="天球瓶", note="明永樂青花天球瓶：高 42、腹徑 33、口徑 9.4 cm",
         body=[A(8.9, 0), A(13.25, 4), A(16.6, 14), A(13.25, 24), A(8.9, 28),
               A(4.7, 30.0, corner=True, hin=(1.4, -0.4), hout=(0, 1.5)), A(4.7, 40.6), A(5.0, 42.0)],
         foot=foot(6, 9), glaze="porcelain", finish="glossy",
         bands=[band("seaWaves", 0.5, 4.2), band("lineDouble", 4.6, 5.0), band("lotusScroll", 6.8, 21.0),
                band("lineDouble", 23.4, 23.8), band("scrollVine", 24.3, 28.0), band("keyFret", 30.6, 32.2),
                band("bananaLeaf", 32.8, 39.6), band("lineDouble", 40.8, 41.4)]),
    dict(key="gourd", wall=4.5, title="葫蘆瓶", note="明嘉靖黃地青花葫蘆瓶：高 30、下腹徑 18.4、上腹徑 12.6 cm",
         body=[A(6.2, 0), A(9.2, 7.0), A(7.2, 13.4), A(3.7, 17.4, corner=True, hin=(1.0, -1.1), hout=(0.9, 0.9)),
               A(6.3, 21.8), A(3.1, 26.8), A(2.4, 28.5), A(2.55, 30.0)],
         glaze="yellow", finish="glossy",
         bands=[band("lineDouble", 0.3, 0.7), band("lotus", 1.0, 5.0), band("lotusScroll", 6.0, 12.6),
                band("lineDouble", 15.4, 15.9), band("lineDouble", 19.2, 19.7), band("scrollVine", 20.4, 24.6),
                band("bananaLeaf", 26.4, 29.2), band("lineSingle", 29.5, 30.0)]),
    dict(key="willowLeaf", wall=3, title="柳葉瓶", note="清康熙豇豆紅柳葉瓶：高 16、口徑 3.8、足徑 4 cm",
         body=[A(1.95, 0), A(2.3, 3.5), A(3.15, 10.2), A(1.6, 13.5), A(1.35, 14.7), A(1.85, 16.0)],
         foot=foot(5, 4), glaze="peachBloom", finish="satin", bands=[]),
    # ---------------- 罐、蓋器
    dict(key="generalJar", wall=6, title="將軍罐", note="清康熙青花將軍罐：通高 49、罐高 37.5、口徑 15.6、腹徑 31、底徑 21 cm",
         body=[A(10.5, 0), A(11.4, 6), A(14.6, 17.5), A(15.5, 24.5), A(12.8, 31.0), A(8.4, 34.7),
               A(7.8, 35.4, corner=True, hin=(0.3, -0.15), hout=(0, 0.6)), A(7.8, 37.5, corner=True)],
         lid=dict(style="overlay", knob="ball", knobSize=1.0, knobHeight=0.55,
                  top=[(1.0, 0), (0.96, 2.2), (0.62, 5.6), (0, 6.8)],
                  bands=[lband("lineDouble", 0.0, 0.06), lband("lotus", 0.10, 0.50), lband("lineSingle", 0.55, 0.58),
                         lband("lineSingle", 0.93, 0.96)]),
         glaze="porcelain", finish="glossy",
         bands=[band("lineSingle", 0.2, 0.6), band("lotus", 1.4, 8.0), band("lineDouble", 8.6, 9.1),
                band("lotusScroll", 10.0, 23.6), band("lineDouble", 24.3, 24.8), band("ruyi", 25.6, 31.6),
                band("keyFret", 35.6, 37.2)]),
    dict(key="teaCaddy", wall=3.5, title="茶葉罐", note="清青花直筒茶葉罐：高 11.5、徑 9.2 cm，嵌蓋",
         body=[A(4.3, 0, corner=True), A(4.6, 0.6, corner=True), A(4.6, 10.6, corner=True), A(4.45, 11.2, corner=True)],
         lid=dict(style="inset", knob="ball", knobSize=0.15, knobHeight=0.3,
                  top=[(1.0, 0), (0.55, 0.45), (0, 0.6)],
                  bands=[lband("lineDouble", 0.12, 0.2), lband("keyFret", 0.3, 0.52), lband("lineSingle", 0.66, 0.7)]),
         glaze="porcelain", finish="glossy",
         bands=[band("lineDouble", 0.6, 1.0), band("keyFret", 1.4, 2.6), band("lotusScroll", 3.2, 8.4),
                band("keyFret", 9.0, 10.2), band("lineDouble", 10.5, 10.9)]),
    dict(key="gaiwan", wall=2.5, title="三才蓋碗", note="清青花蓋碗：碗高 6.8、口徑 10.6、足徑 4.4 cm，蓋子嵌在碗口（托盤另做）",
         body=[A(2.2, 0, corner=True), A(2.25, 0.7, corner=True), A(3.9, 2.0), A(4.8, 4.2), A(5.0, 5.8), A(5.35, 6.8)],
         foot=foot(6, 4.5),
         lid=dict(style="inset", knob="post", knobSize=1.0, knobHeight=0.0,
                  top=[(1.0, 0), (0, 1.3)], dome=True,
                  bands=[lband("lineDouble", 0.14, 0.2), lband("lotusScroll", 0.26, 0.64), lband("lineDouble", 0.7, 0.76)]),
         saucer=dict(radius=6.8, depth=1.5, ring=0.25),
         glaze="porcelain", finish="glossy",
         bands=[band("lineDouble", 0.8, 1.15), band("lotusScroll", 2.1, 5.2), band("lineDouble", 5.9, 6.25),
                band("lineSingle", 6.6, 6.8)]),
    # ---------------- 碗、杯
    dict(key="conicalBowl", wall=3, title="斗笠碗", note="宋黑釉斗笠碗：口徑 15、高 5.2、足徑 3.5 cm，口沿金扣",
         body=[A(1.75, 0, corner=True), A(1.8, 0.6, corner=True), A(4.85, 2.9), A(7.5, 5.2)],
         foot=foot(5, 4), glaze="black", finish="glossy",
         bands=[band("lineSingle", 5.0, 5.2, "gold")]),
    dict(key="heartBowl", wall=3, title="雞心碗", note="明宣德霽紅雞心碗：口徑 15.5、高 7.6、足徑 4.4 cm，白色燈草口",
         body=[A(2.2, 0, corner=True), A(2.3, 0.7, corner=True), A(4.6, 2.4), A(6.6, 4.6), A(7.75, 7.6)],
         foot=foot(6, 4.5), glaze="jihong", finish="glossy",
         bands=[band("lineSingle", 0.0, 0.5, "white"), band("lineSingle", 7.4, 7.6, "white")]),
    dict(key="stemCup", wall=2.5, title="高足杯", note="元青花高足杯：通高 9.6、口徑 11.2、足徑 4.2 cm",
         body=[A(1.7, 0), A(3.6, 1.0), A(5.0, 2.8), A(5.6, 5.0)],
         stem=dict(kind="trumpet", anchors=[A(2.1, 0, corner=True), A(2.1, 0.35, corner=True), A(1.55, 1.1),
                                           A(1.2, 3.0), A(1.7, 4.6)]),
         glaze="porcelain", finish="glossy",
         bands=[band("lineDouble", 0.4, 0.75), band("lineSingle", 2.6, 2.8), band("lineDouble", 4.6, 5.0),
                band("flowerScroll", 5.8, 8.6), band("lineDouble", 8.9, 9.2), band("lineSingle", 9.45, 9.6)]),
    dict(key="enamelGoblet", wall=2.5, title="琺瑯高腳杯", note="畫琺瑯高腳杯：通高 17、口徑 7.8、足徑 6.6 cm",
         body=[A(1.1, 0), A(2.9, 3.4), A(3.5, 7.2), A(3.9, 10.0)],
         stem=dict(kind="knop", anchors=[A(3.3, 0, corner=True), A(3.3, 0.35, corner=True), A(0.9, 1.6),
                                        A(0.65, 2.8), A(1.3, 4.0), A(0.65, 5.2), A(1.1, 7.0)]),
         glaze="porcelain", finish="enamel",
         bands=[band("lineSingle", 0.0, 0.35, "gold"), band("bananaLeaf", 0.5, 1.5, "green"),
                band("beads", 3.6, 4.4, "gold"), band("lineDouble", 7.4, 7.8, "gold"),
                band("flowerScroll", 10.2, 14.4, "copperRed"), band("lotus", 14.9, 16.3, "gold", flipped=True),
                band("lineSingle", 16.75, 17.0, "gold")]),
    # ---------------- 壺、其他
    dict(key="teapot", wall=3.5, title="側把茶壺", note="朱泥西施壺：壺身高 6.8、腹徑 11.6、口徑 6.2 cm，約 250 ml",
         body=[A(3.7, 0), A(5.5, 1.6), A(5.8, 3.0), A(4.6, 5.6), A(3.15, 6.8)],
         foot=foot(4, 4),
         lid=dict(style="overlay", knob="ball", knobSize=0.35, knobHeight=0.45, top=[(1.0, 0), (0, 1.2)], dome=True),
         handle=dict(kind="side", section="flat", thickness=0.45, width=0.35, y0=1.7, y1=6.1, reach=3.0),
         spout=dict(kind="curved", holes="mesh", thickness=0.35, tip=0.25, y=2.0, reach=3.4),
         glaze="clay", finish="satin", bands=[]),
    dict(key="bailTeapot", wall=4.5, title="提梁壺", note="黑釉提梁壺（土瓶）：壺身高 10、腹徑 15.4、通高約 21 cm",
         body=[A(5.0, 0), A(7.3, 3.0), A(7.7, 5.0), A(5.8, 8.6), A(3.7, 10.0)],
         lid=dict(style="overlay", knob="ball", knobSize=0.3, knobHeight=0.4, top=[(1.0, 0), (0, 1.5)], dome=True),
         handle=dict(kind="bail", section="round", thickness=0.45, y0=8.8, apex=21.0),
         spout=dict(kind="curved", holes="mesh", thickness=0.45, tip=0.35, y=3.0, reach=3.6),
         glaze="black", finish="satin", ridges=True, bands=[]),
    dict(key="twinEars", wall=4.5, title="雙耳瓶", note="南宋龍泉窯青瓷雙耳瓶：高 25、口徑 10、腹徑 15 cm",
         body=[A(5.6, 0), A(6.6, 6.5), A(7.45, 9.6), A(4.4, 11.0), A(3.3, 12.2, corner=True, hin=(0.35, -0.35), hout=(0, 1.0)),
               A(3.3, 22.4, corner=True, hin=(0, -1.0), hout=(0.4, 0.5)), A(4.9, 24.2), A(5.0, 25.0)],
         foot=foot(6, 8),
         handle=dict(kind="ears", section="round", thickness=0.3, y0=15.2, y1=20.0, reach=1.6),
         glaze="celadon", finish="jade", bands=[]),
    dict(key="hexTwist", wall=2.5, title="六方扭轉瓶", note="現代黃銅花器：高 25、六方、從底到口扭轉 60°",
         body=[A(5.6, 0), A(7.6, 8.5), A(5.4, 16.5), A(3.3, 21.0), A(4.2, 25.0)],
         baseShape="hexagon", twist=math.pi / 3, glaze="yellow", finish="metallic", bands=[]),
]


# ---------------------------------------------------------------- 換算成 .pottery

def lid_doc(spec, rs, height, wall):
    edge = (rs[-1] + 0.001) if spec["style"] == "overlay" else \
        max(min(inner_radius_at(rs, height, wall, height - 0.005 + k * 0.005 / 8) for k in range(9)) - 0.001, 0.004)
    top = spec["top"]
    anchors = []
    for i, (fx, y) in enumerate(top):
        anchors.append(A(fx * edge * 100, y))
    if spec.get("dome") or len(top) == 2:
        # 兩點的圓頂：和 App 新蓋子一樣的四分之一橢圓
        h = top[-1][1] / 100
        anchors[0]["handleIn"], anchors[0]["handleOut"] = [0.0, 0.0], [0.0, h * 0.55]
        anchors[-1]["handleIn"], anchors[-1]["handleOut"] = [edge * 0.55, 0.0], [0.0, 0.0]
    return {"style": spec["style"], "knob": spec["knob"], "knobSize": spec["knobSize"],
            "knobHeight": spec["knobHeight"], "anchors": anchors}, edge


def handle_doc(spec, rs, height):
    kind = spec["kind"]
    def surf(y): return radius_at(rs, height, y / 100) * 100
    doc = {"kind": kind, "section": spec["section"], "thickness": spec["thickness"], "width": spec.get("width", 0.5)}
    if kind == "bail":
        ys, apex = spec["y0"], spec["apex"]
        rs_ = surf(ys)
        doc["anchors"] = [A(rs_, ys, hin=(0, 0), hout=(0, (apex - ys) * 0.55)),
                          A(0, apex, hin=(rs_ * 0.6, 0), hout=(0, 0))]
    else:
        y0, y1, reach = spec["y0"], spec["y1"], spec["reach"]
        r0, r1 = surf(y0), surf(y1)
        doc["anchors"] = [A(r0, y0, hin=(0, 0), hout=(reach * 0.55, 0)),
                          A(max(r0, r1) + reach, (y0 + y1) / 2),
                          A(r1, y1, hin=(reach * 0.55, 0), hout=(0, 0))]
    return doc


def spout_doc(spec, rs, height, wall):
    def surf(y): return radius_at(rs, height, y / 100) * 100
    yb = spec["y"]
    top_r = rs[-1]
    inner = top_r - wall
    tip_y = height * 100 + (top_r - inner) / 2 * 100  # 三山齊：和口沿一樣高
    widest = max(surf(yb + (min(tip_y, height * 100) - yb) * k / 20) for k in range(21))
    r0 = surf(yb)
    xt = widest + spec["reach"]
    rise = tip_y - yb
    kind = spec["kind"]
    if kind == "straight":
        anchors = [A(r0, yb, corner=True, hin=(0, 0), hout=(0, 0)), A(xt, tip_y, corner=True, hin=(0, 0), hout=(0, 0))]
    elif kind == "curved":
        anchors = [A(r0, yb, hin=(0, 0), hout=((xt - r0) * 0.55, rise * 0.1)),
                   A(xt, tip_y, hin=(-(xt - r0) * 0.12, -rise * 0.5), hout=(0, 0))]
    else:
        anchors = [A(r0, yb, hin=(0, 0), hout=((xt - r0) * 0.35, 0)), A(r0 + (xt - r0) * 0.6, yb + rise * 0.55),
                   A(xt, tip_y, hin=(-(xt - r0) * 0.2, -rise * 0.05), hout=(0, 0))]
    return {"kind": kind, "holes": spec["holes"], "thickness": spec["thickness"], "tip": spec["tip"], "anchors": anchors}


def saucer_outlines(sc, t):
    """和 Saucer.outlines 一樣：外壁與盤面的取樣點（公尺）"""
    R, D = sc["radius"], sc["depth"]
    flat = R * 0.5
    anchors = [{"point": [flat, 0], "corner": False, "handleIn": [0, 0], "handleOut": [(R - flat) * 0.55, 0]},
               {"point": [R, D], "corner": False, "handleIn": [-(R - flat) * 0.15, -D * 0.6], "handleOut": [0, 0]}]
    outer = sample(anchors, 24)
    top = []
    for i in range(len(outer)):
        d = sub(outer[min(i + 1, len(outer) - 1)], outer[max(i - 1, 0)])
        n = norm((-d[1], d[0])) if length(d) > 1e-9 else (0, 1)
        p = (max(outer[i][0] + n[0] * t, 0), outer[i][1] + n[1] * t)
        if top:
            p = (max(p[0], top[-1][0] + 1e-5), max(p[1], top[-1][1]))
        top.append(p)
    return outer, top


def saucer_seat(sc, contact, wall):
    t = min(max(wall, 0.002), 0.006)
    _, top = saucer_outlines(sc, t)
    r = min(contact, sc["radius"] * 0.9)
    if r <= top[0][0]:
        return t
    for i in range(1, len(top)):
        if top[i][0] >= r:
            a, b = top[i - 1], top[i]
            f = (r - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
            return a[1] + (b[1] - a[1]) * f
    return top[-1][1]


def stem_outline(anchors):
    pts = []
    for s in segments(anchors):
        for k in range(17):
            if k == 0 and pts:
                continue
            p = bez(s, k / 16)
            pts.append((max(p[0], 0.0015), p[1]))
    return pts


def build(ex):
    body = make_corners([dict(a) for a in ex["body"]])
    height = body[-1]["point"][1]
    assert 0.04 <= height <= 0.45, ex["key"]
    for i in range(1, len(body)):
        assert body[i]["point"][1] > body[i - 1]["point"][1], ex["key"]
    rs = radii(body)
    finish = ex["finish"]
    wall = ex["wall"] / 1000
    if finish == "glass":
        wall = min(wall, 0.003)
    doc = {
        "version": 1, "radii": rs, "height": height, "profile": body,
        "baseShape": ex.get("baseShape", "circle"), "twist": ex.get("twist", 0),
        "glaze": ex["glaze"], "pattern": "plain", "finish": finish,
        "ridges": ex.get("ridges", False), "ridgeSeed": 20261207,
        "tilesAround": 4, "tilesUp": 2, "glassOpacity": 0.3, "frosted": False,
        "wallThickness": ex["wall"] / 1000,
    }
    stem_pts = []
    stem_h = 0.0
    if "stem" in ex:
        st = make_corners([dict(a) for a in ex["stem"]["anchors"]])
        st[-1]["point"][0] = rs[0]
        doc["stem"] = {"kind": ex["stem"]["kind"], "anchors": st}
        stem_pts = stem_outline(st)
        stem_h = st[-1]["point"][1]
    if "foot" in ex:
        doc["foot"] = ex["foot"]
    edge = None
    if "lid" in ex:
        doc["lid"], edge = lid_doc(ex["lid"], rs, height, wall)
        if ex["lid"].get("bands"):
            doc["lidBands"] = ex["lid"]["bands"]
    seat = 0.0
    if "saucer" in ex:
        sc = ex["saucer"]
        doc["saucer"] = {"radius": sc["radius"] / 100, "depth": sc["depth"] / 100, "ring": sc["ring"]}
        contact = doc["stem"]["anchors"][0]["point"][0] if "stem" in doc else rs[0]
        seat = saucer_seat(doc["saucer"], contact, wall)
    if "handle" in ex:
        doc["handle"] = handle_doc(ex["handle"], rs, height)
    if "spout" in ex:
        doc["spout"] = spout_doc(ex["spout"], rs, height, wall)

    # 沿表面的長度（和 PotteryModel.surfaceProfile 一樣：高足的輪廓＋48 層半徑）
    pts = list(stem_pts) + [(r, stem_h + height * i / (SLICES - 1)) for i, r in enumerate(rs)]
    arcs = [0.0]
    for i in range(1, len(pts)):
        arcs.append(arcs[-1] + math.dist(pts[i], pts[i - 1]))
    total = arcs[-1]

    def arc_at(y_cm):
        y = y_cm / 100
        for i in range(1, len(pts)):
            if pts[i][1] >= y and pts[i][1] > pts[i - 1][1] - 1e-9:
                a, b = pts[i - 1], pts[i]
                f = (y - a[1]) / (b[1] - a[1]) if b[1] > a[1] else 0
                f = min(max(f, 0), 1)
                return arcs[i - 1] + (arcs[i] - arcs[i - 1]) * f
        return total

    bands = []
    for b in ex["bands"]:
        s, e = arc_at(b["y"][0]) / total, arc_at(b["y"][1]) / total
        assert e - s >= 0.008, (ex["key"], b)
        bands.append({"ornament": b["ornament"], "ink": b["ink"], "start": round(s, 5), "end": round(min(e, 1), 5),
                      "flipped": b["flipped"], "density": b["density"]})
    if bands:
        doc["bands"] = bands
    geo = dict(rs=rs, height=height, stem=stem_pts, stem_h=stem_h, pts=pts, arcs=arcs, total=total, edge=edge, wall=wall,
               seat=seat)
    return doc, geo


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    built = []
    for number, ex in enumerate(EXAMPLES, 1):
        doc, geo = build(ex)
        path = OUT / f"example{number:02d}-{ex['key']}.pottery"
        built.append((ex, doc, geo))
        if ex["key"] in TUNED:
            print(f"{path.name}: 手動調整過，不覆蓋")
            continue
        path.write_text(json.dumps(doc, ensure_ascii=False, indent=1, sort_keys=True) + "\n")
        print(f"{path.name}: 高 {(geo['height'] + geo['stem_h'] + geo['seat']) * 100:.1f} cm，"
              f"最寬 {max(geo['rs']) * 200:.1f} cm，杯壁 {ex['wall']} mm")
    if len(sys.argv) > 1:
        from preview import draw
        draw(built, sys.argv[1], ORNAMENTS)


if __name__ == "__main__":
    main()
