"""把範例畫成同一比例尺的正面圖（給人核對尺寸與紋飾比例用，不是 App 的算繪）。
陶器正面朝相機：側把在左、壺嘴在右；紋飾依 App 的算法排一圈，畫出看得到的半圈。"""
import math

import numpy as np
from PIL import Image, ImageDraw

from make_examples import segments, bez, radius_at

SCALE = 9          # 每公分幾個像素
PANEL = (360, 500)
COLS = 4

GLAZE = {
    "clay": (0.72, 0.45, 0.30), "red": (0.85, 0.22, 0.20), "blue": (0.20, 0.42, 0.80), "green": (0.25, 0.65, 0.40),
    "yellow": (0.96, 0.78, 0.20), "white": (0.95, 0.93, 0.88), "porcelain": (0.92, 0.94, 0.94),
    "celadon": (0.56, 0.71, 0.59), "peachBloom": (0.80, 0.50, 0.48), "jihong": (0.58, 0.10, 0.11),
    "black": (0.09, 0.075, 0.065),
}
INK = {
    "cobalt": (0.12, 0.22, 0.55), "copperRed": (0.62, 0.12, 0.13), "black": (0.12, 0.11, 0.10),
    "gold": (0.86, 0.68, 0.30), "white": (0.97, 0.96, 0.92), "green": (0.16, 0.52, 0.36),
    "yellow": (0.93, 0.74, 0.16), "pink": (0.85, 0.45, 0.55),
}
ASPECT = {
    "keyFret": 1.0, "beads": 1.0, "lineDots": 1.0, "lineDashes": 1.0, "ruyi": 1.2, "swags": 1.2, "clouds": 1.2,
    "lotus": 0.7, "bananaLeaf": 0.6, "scrollVine": 1.4, "flowerScroll": 1.5, "lotusScroll": 1.1, "seaWaves": 0.8, "coins": 0.8,
    "lozenges": 0.8, "lineZigzag": 0.8, "triangles": 0.9, "rope": 0.4, "lineSingle": 0.5, "lineDouble": 0.5,
    "lineThickThin": 0.5, "lineTriple": 0.5, "lineWave": 1.6,
}
FILE = {
    "keyFret": "key-fret", "ruyi": "ruyi", "lotus": "lotus", "bananaLeaf": "banana-leaf", "scrollVine": "scroll-vine",
    "flowerScroll": "flower-scroll", "lotusScroll": "lotus-scroll", "seaWaves": "sea-waves", "coins": "coins", "beads": "beads",
    "triangles": "triangles", "swags": "swags", "clouds": "clouds", "lozenges": "lozenges", "rope": "rope",
    "lineSingle": "line-single", "lineDouble": "line-double", "lineThickThin": "line-thick-thin",
    "lineTriple": "line-triple", "lineDots": "line-dots", "lineDashes": "line-dashes", "lineWave": "line-wave",
    "lineZigzag": "line-zigzag",
}


def outline_perimeter(sides):
    if sides == 0:
        return 2 * math.pi
    n = sides
    edge = 2 * math.sin(math.pi / n)
    d = 0.22 * edge
    rho = d / math.tan(math.pi / n)
    return n * (edge - 2 * d) + 2 * math.pi * rho


def repeats(b, geo, sides):
    target = (b["start"] + b["end"]) / 2 * geo["total"]
    pts, arcs = geo["pts"], geo["arcs"]
    radius = pts[0][0]
    for i in range(1, len(pts)):
        if arcs[i] >= target:
            f = (target - arcs[i - 1]) / (arcs[i] - arcs[i - 1]) if arcs[i] > arcs[i - 1] else 0
            radius = pts[i - 1][0] + (pts[i][0] - pts[i - 1][0]) * f
            break
    circ = radius * outline_perimeter(sides)
    cell = max((b["end"] - b["start"]) * geo["total"], 0.001) * ASPECT[b["ornament"]]
    return min(max(round(circ / cell * 2 ** b["density"]), 1), 240)


def lid_outline(doc, geo):
    """蓋子外面的輪廓（壺身座標、公尺）：蓋緣 → 直立的一圈 → 頂面到中心；和 LidGeometry / lidSurfaceProfile 一致"""
    lid = doc["lid"]
    rs, height, wall, edge = geo["rs"], geo["height"], geo["wall"], geo["edge"]
    rim_top = height + wall / 2
    if lid["style"] == "overlay":
        seat, band = rim_top, max(0.004, wall)
    else:
        seat = height - 0.005
        band = rim_top - seat
    anchors = [dict(a) for a in lid["anchors"]]
    k = edge / anchors[0]["point"][0]
    for a in anchors:
        a["point"] = [a["point"][0] * k, a["point"][1]]
        if "handleIn" in a:
            a["handleIn"] = [a["handleIn"][0] * k, a["handleIn"][1]]
            a["handleOut"] = [a["handleOut"][0] * k, a["handleOut"][1]]
    pts = [(edge, seat), (edge, seat + band)]
    for sgm in segments(anchors):
        for j in range(1, 21):
            x, y = bez(sgm, j / 20)
            pts.append((max(x, 0), seat + band + y))
    if pts[-1][0] > 0.0005:
        pts.append((0, pts[-1][1]))
    arcs = [0.0]
    for i in range(1, len(pts)):
        arcs.append(arcs[-1] + math.dist(pts[i], pts[i - 1]))
    top_y = seat + band + anchors[-1]["point"][1]
    return pts, arcs, top_y


def draw_piece(ex, doc, geo, ornaments):
    W, H = PANEL
    img = np.ones((H, W, 3)) * np.array([0.965, 0.955, 0.94])
    base_y = H - 40
    cx = W // 2
    glaze = np.array(GLAZE[doc["glaze"]])
    sides = {"circle": 0, "triangle": 3, "square": 4, "hexagon": 6}[doc["baseShape"]]
    seat = geo.get("seat", 0.0)
    stem_h = geo["stem_h"]
    lift = seat            # 高足（或壺身）坐在杯托的盤心上
    body_lift = seat + stem_h
    rs, height = geo["rs"], geo["height"]

    def to_px(x_m, y_m):
        return cx + x_m * 100 * SCALE, base_y - y_m * 100 * SCALE

    def shade(color, n):
        return np.clip(color * (0.55 + 0.45 * n) + 0.18 * n ** 24, 0, 1)

    def overlay(layer):
        nonlocal img
        arr = np.asarray(layer).astype(float) / 255
        a = arr[..., 3:4]
        img = img * (1 - a) + arr[..., :3] * a

    def bezier_points(anchors):
        pts = []
        for sgm in segments(anchors):
            for k in range(25):
                pts.append(bez(sgm, k / 24))
        return pts

    def tiles_for(bands, profile_pts, profile_arcs):
        geo_like = {"pts": profile_pts, "arcs": profile_arcs, "total": profile_arcs[-1]}
        out = {}
        for b in bands:
            tile = np.asarray(Image.open(ornaments / f"ornament-{FILE[b['ornament']]}.png").convert("L")).astype(float) / 255
            out[id(b)] = (tile, repeats(b, geo_like, sides))
        return out

    def paint(pts, arcs, bands, dy, twist=0.0, twist_from=0.0, twist_h=1.0):
        """沿著 y 單調的輪廓逐列畫：每一點的半徑、沿表面的比例 v，貼上紋飾（看得到的半圈）"""
        ys = np.array([p[1] for p in pts]) + dy
        xs = np.array([p[0] for p in pts])
        ar = np.array(arcs)
        total = ar[-1]
        tiles = tiles_for(bands, pts, arcs)
        for row in range(H):
            y = (base_y - row) / (100 * SCALE)
            if y < ys[0] or y > ys[-1]:
                continue
            r = float(np.interp(y, ys, xs))
            v = float(np.interp(y, ys, ar)) / total
            half = int(r * 100 * SCALE)
            if half < 1:
                continue
            px = np.arange(-half, half + 1)
            theta = np.arcsin(np.clip(px / (r * 100 * SCALE), -1, 1))
            n = np.cos(theta)
            u = theta / (2 * math.pi) + 0.5
            if twist and y > twist_from:
                u = u + twist * (y - twist_from) / twist_h / (2 * math.pi)
            color = np.tile(glaze, (len(px), 1))
            for b in bands:
                if b["start"] <= v <= b["end"]:
                    tile, n_rep = tiles[id(b)]
                    th, tw = tile.shape
                    fy = (b["end"] - v) / (b["end"] - b["start"])
                    if b["flipped"]:
                        fy = 1 - fy
                    ty = min(int(fy * th), th - 1)
                    tx = ((u * n_rep) % 1 * tw).astype(int) % tw
                    alpha = tile[ty, tx][:, None]
                    color = color * (1 - alpha) + np.array(INK[b["ink"]]) * alpha
            img[row, cx - half:cx + half + 1] = shade(color, n[:, None])

    # (1) 杯托（最下面）
    if "saucer" in doc:
        from make_examples import saucer_outlines
        t = min(max(geo["wall"], 0.002), 0.006)
        outer, top = saucer_outlines(doc["saucer"], t)
        poly = [(0, 0)] + outer + list(reversed(top)) + [(0, top[0][1])]
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        sc = tuple(int(c * 255 * 0.9) for c in glaze) + (255,)
        d.polygon([to_px(x, y) for x, y in poly] + [to_px(-x, y) for x, y in reversed(poly)], fill=sc)
        overlay(layer)

    # (2) 把手、壺嘴（在壺身後面）
    parts = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    pd = ImageDraw.Draw(parts)
    col = tuple(int(c * 255 * 0.8) for c in glaze) + (255,)
    if "handle" in doc:
        h = doc["handle"]
        r = 0.003 + 0.006 * h["thickness"]
        if h["section"] == "flat":
            r *= 0.6
        anchors = [dict(a) for a in h["anchors"]]
        for i in (0, len(anchors) - 1):
            if i == 0 or h["kind"] != "bail":
                y = anchors[i]["point"][1]
                anchors[i]["point"] = [radius_at(rs, height, y), y]
        pts = bezier_points(anchors)
        for sgn in ((-1, 1) if h["kind"] in ("bail", "ears") else (-1,)):
            pd.line([to_px(sgn * x, y + body_lift) for x, y in pts], fill=col,
                    width=max(int(2 * r * 100 * SCALE), 2), joint="curve")
    if "spout" in doc:
        sp = doc["spout"]
        anchors = [dict(a) for a in sp["anchors"]]
        y = anchors[0]["point"][1]
        anchors[0]["point"] = [radius_at(rs, height, y), y]
        pts = bezier_points(anchors)
        rb = 0.006 + 0.010 * sp["thickness"]
        rt = min(0.003 + 0.005 * sp["tip"], rb)
        for k, (x, y) in enumerate(pts):
            rr = (rb + (rt - rb) * k / (len(pts) - 1)) * 100 * SCALE
            px, py = to_px(x, y + body_lift)
            pd.ellipse([px - rr, py - rr, px + rr, py + rr], fill=col)
    overlay(parts)

    # (3) 高足＋壺身
    paint(geo["pts"], geo["arcs"], doc.get("bands", []), lift, doc["twist"], body_lift, max(height, 1e-6))

    # (4) 蓋子（含紋飾）與紐
    if "lid" in doc:
        lid = doc["lid"]
        pts, arcs, top_y = lid_outline(doc, geo)
        paint(pts, arcs, doc.get("lidBands", []), body_lift)
        knob_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        kd = ImageDraw.Draw(knob_layer)
        lc = tuple(int(c * 255 * 0.92) for c in glaze) + (255,)
        edge = geo["edge"]
        kr = min(max(edge * (0.10 + 0.22 * lid["knobSize"]), 0.005), 0.045)
        base = top_y - 0.002
        if lid["knob"] == "ball":
            neck = kr * 0.5
            cyy = base + kr * (0.15 + 0.9 * lid["knobHeight"]) + math.sqrt(kr * kr - neck * neck)
            px, py = to_px(0, cyy + body_lift)
            rr = kr * 100 * SCALE
            kd.rectangle([px - neck * 100 * SCALE, py, px + neck * 100 * SCALE, to_px(0, base + body_lift)[1]], fill=lc)
            kd.ellipse([px - rr, py - rr, px + rr, py + rr], fill=lc)
        elif lid["knob"] == "post":
            r = kr * 0.75
            hh = kr * (0.8 + 2.2 * lid["knobHeight"])
            x0, y0 = to_px(-r, base + hh + body_lift)
            x1, y1 = to_px(r, base + body_lift)
            kd.rectangle([x0, y0, x1, y1], fill=lc)
        overlay(knob_layer)

    out = Image.fromarray((img * 255).astype(np.uint8))
    d = ImageDraw.Draw(out)
    d.line([(10, base_y), (W - 10, base_y)], fill=(120, 110, 100), width=1)
    for cm in range(0, 60, 5):
        yy = base_y - cm * SCALE
        if yy < 20:
            break
        d.line([(10, yy), (18, yy)], fill=(120, 110, 100))
        d.text((20, yy - 6), f"{cm}", fill=(120, 110, 100))
    d.text((10, 8), f"{ex['key']}  wall {ex.get('wall', 6)} mm", fill=(60, 40, 30))
    return out


def draw(built, path, ornaments):
    rows = math.ceil(len(built) / COLS)
    sheet = Image.new("RGB", (PANEL[0] * COLS, PANEL[1] * rows), (246, 243, 238))
    for i, (ex, doc, geo) in enumerate(built):
        sheet.paste(draw_piece(ex, doc, geo, ornaments), ((i % COLS) * PANEL[0], (i // COLS) * PANEL[1]))
    sheet.save(path)
    print("預覽圖：", path)
