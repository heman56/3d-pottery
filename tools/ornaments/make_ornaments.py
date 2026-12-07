#!/usr/bin/env python3
"""產生「分段紋飾」用的二方連續紋樣與線條花紋。

每個紋樣是一塊「單位紋樣」：灰階 PNG，白色（255）是圖案、黑色（0）是空白，App 再上色。
圖的上緣朝口沿、下緣朝足部；左右兩邊接得起來（畫的時候在左右各多畫一份，再切掉）。
高 256 像素，寬度依紋樣的比例；App 依這個比例決定繞一圈要重複幾次，紋樣才不會被拉長或壓扁。

紋樣都是這支程式自己畫的（不是取自別處），和製陶大師的程式碼一樣以 MIT 授權釋出。

用法：python3 tools/ornaments/make_ornaments.py [輸出資料夾] [預覽圖路徑]
"""
import math
import os
import sys

from PIL import Image, ImageDraw

HEIGHT = 256          # 輸出的高度（像素）
SS = 4                # 先畫大 4 倍再縮小（反鋸齒）
UNIT = HEIGHT * SS / 100.0   # 設計時的座標：高 = 100 單位


class Tile:
    """一塊單位紋樣。座標以「單位」計：寬 w、高 100，y 往下"""

    def __init__(self, w):
        self.w = w
        self.size = (int(round(w * UNIT)), int(round(100 * UNIT)))
        self.image = Image.new("L", self.size, 0)
        self.draw = ImageDraw.Draw(self.image)

    def px(self, p, dx=0.0):
        return ((p[0] + dx) * UNIT, p[1] * UNIT)

    def _each(self, wrap):
        return (-self.w, 0.0, self.w) if wrap else (0.0,)

    def polygon(self, pts, ink=255, wrap=True):
        for dx in self._each(wrap):
            self.draw.polygon([self.px(p, dx) for p in pts], fill=ink)

    def line(self, pts, width, ink=255, wrap=True, caps=True):
        r = width * UNIT / 2
        for dx in self._each(wrap):
            q = [self.px(p, dx) for p in pts]
            self.draw.line(q, fill=ink, width=max(1, int(round(width * UNIT))), joint="curve")
            if caps:
                for x, y in (q[0], q[-1]):
                    self.draw.ellipse((x - r, y - r, x + r, y + r), fill=ink)

    def disc(self, c, r, ink=255, wrap=True):
        for dx in self._each(wrap):
            x, y = self.px(c, dx)
            self.draw.ellipse((x - r * UNIT, y - r * UNIT, x + r * UNIT, y + r * UNIT), fill=ink)

    def ring(self, c, r, width, ink=255, wrap=True):
        for dx in self._each(wrap):
            x, y = self.px(c, dx)
            R = r * UNIT
            self.draw.ellipse((x - R, y - R, x + R, y + R), outline=ink, width=max(1, int(round(width * UNIT))))

    def rect(self, x0, y0, x1, y1, ink=255, wrap=True):
        self.polygon([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], ink, wrap)

    def outlined(self, pts, stroke, inner_scale=None, center=None, ink_inner=True):
        """有邊框的形狀：外框一圈線；inner_scale 有值時，裡面再填一個縮小的同樣形狀"""
        self.line(pts + [pts[0]], stroke, caps=False)
        if inner_scale:
            cx, cy = center
            self.polygon([(cx + (x - cx) * inner_scale, cy + (y - cy) * inner_scale) for x, y in pts])

    def save(self, path):
        out = self.image.resize((self.size[0] // SS, self.size[1] // SS), Image.LANCZOS)
        out.save(path, optimize=True)
        return out


def bezier(p0, p1, p2, p3, n=24):
    pts = []
    for k in range(n + 1):
        t = k / n
        u = 1 - t
        pts.append((u ** 3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t ** 3 * p3[0],
                    u ** 3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t ** 3 * p3[1]))
    return pts


def path(*segments):
    """把幾段貝氏曲線（每段 4 個點，相鄰兩段共用端點）接成一串點"""
    pts = []
    for s in segments:
        b = bezier(*s)
        pts += b if not pts else b[1:]
    return pts


def arc(c, r, a0, a1, n=32):
    return [(c[0] + r * math.cos(a0 + (a1 - a0) * k / n), c[1] + r * math.sin(a0 + (a1 - a0) * k / n)) for k in range(n + 1)]


def spiral(c, r0, r1, a0, turns, n=60):
    """阿基米德螺線：從半徑 r0、角度 a0 開始，轉 turns 圈，半徑變成 r1（角度順時針為正，因為 y 往下）"""
    pts = []
    for k in range(n + 1):
        t = k / n
        a = a0 + 2 * math.pi * turns * t
        r = r0 + (r1 - r0) * t
        pts.append((c[0] + r * math.cos(a), c[1] + r * math.sin(a)))
    return pts


# ---------------------------------------------------------------- 二方連續紋樣

def key_fret():
    """回紋：方形的螺旋一個接一個，下面一條底線把它們串起來；上下各一條邊線"""
    t = Tile(100)
    s = 8.5
    t.rect(0, 0, 100, 6)
    t.rect(0, 94, 100, 100)
    spiral_pts = [(-2, 80), (84, 80), (84, 18), (16, 18), (16, 62), (64, 62), (64, 38), (38, 38), (38, 50)]
    t.line(spiral_pts, s, caps=False)
    t.rect(34, 46, 42, 51)   # 螺旋的尾端收方
    return t


def ruyi():
    """如意雲頭：三瓣的如意頭，尖端朝下（肩部常見）；上面一條邊線把它們連起來"""
    t = Tile(120)
    cx = 60
    outline = path(
        ((cx, 92), (cx - 14, 80), (cx - 44, 66), (cx - 46, 42)),
        ((cx - 46, 42), (cx - 48, 22), (cx - 26, 14), (cx - 15, 24)),
        ((cx - 15, 24), (cx - 14, 10), (cx + 14, 10), (cx + 15, 24)),
        ((cx + 15, 24), (cx + 26, 14), (cx + 48, 22), (cx + 46, 42)),
        ((cx + 46, 42), (cx + 44, 66), (cx + 14, 80), (cx, 92)),
    )
    t.outlined(outline, 6.5, inner_scale=0.55, center=(cx, 46))
    t.rect(0, 0, 120, 5)
    # 兩個如意頭之間的小捲雲
    t.line(spiral((0, 30), 9, 2, math.pi * 0.5, 0.9), 4.5)
    return t


def lotus_panels():
    """蓮瓣：一瓣一瓣的蓮花瓣，尖端朝上（足部常見）。雙層外框，中間一點"""
    t = Tile(70)
    cx = 35
    petal = path(
        ((cx - 30, 98), (cx - 31, 70), (cx - 31, 40), (cx - 18, 26)),
        ((cx - 18, 26), (cx - 8, 16), (cx - 2, 12), (cx, 3)),
        ((cx, 3), (cx + 2, 12), (cx + 8, 16), (cx + 18, 26)),
        ((cx + 18, 26), (cx + 31, 40), (cx + 31, 70), (cx + 30, 98)),
    )
    t.line(petal, 6, caps=False)
    inner = [(cx + (x - cx) * 0.62, 98 - (98 - y) * 0.72) for x, y in petal]
    t.line(inner, 4.5, caps=False)
    t.disc((cx, 62), 6)
    t.rect(0, 95, 70, 100)
    return t


def banana_leaves():
    """蕉葉：細長的葉子，尖端朝上；中間葉脈，兩旁斜的細脈"""
    t = Tile(60)
    cx = 30
    leaf = path(((cx, 2), (cx + 6, 30), (cx + 26, 60), (cx + 24, 98)),
                ((cx + 24, 98), (cx + 8, 98), (cx - 8, 98), (cx - 24, 98)),
                ((cx - 24, 98), (cx - 26, 60), (cx - 6, 30), (cx, 2)))
    t.line(leaf, 4.5, caps=False)
    t.line([(cx, 14), (cx, 98)], 4)
    for k in range(5):
        y = 34 + k * 13
        w = 6 + k * 3.2
        t.line([(cx, y + 6), (cx - w, y - 2)], 2.6)
        t.line([(cx, y + 6), (cx + w, y - 2)], 2.6)
    return t


def wave_stem(t, amp=20, mid=50, width=5):
    w = t.w
    pts = [(x, mid + amp * math.sin(2 * math.pi * x / w)) for x in [w * k / 80 for k in range(81)]]
    t.line(pts, width, caps=False)
    return lambda x: mid + amp * math.sin(2 * math.pi * x / w)


def leaf(t, base, angle, length, width):
    """一片葉子：從 base 往 angle 方向長出去"""
    ca, sa = math.cos(angle), math.sin(angle)
    def p(a, b):
        return (base[0] + a * ca - b * sa, base[1] + a * sa + b * ca)
    pts = path((p(0, 0), p(length * 0.3, width), p(length * 0.7, width), p(length, 0)),
               (p(length, 0), p(length * 0.7, -width), p(length * 0.3, -width), p(0, 0)))
    t.polygon(pts)


def scroll_vine():
    """卷草：一條起伏的藤，每個彎裡長出一個捲鬚和兩片葉子"""
    t = Tile(140)
    y = wave_stem(t, amp=18, width=5)
    w = t.w
    # 波峰（上方）下面、波谷（下方）上面各一個捲鬚
    for x0, up in ((w * 0.25, True), (w * 0.75, False)):
        # x0 = w/4 是波谷（畫面下方，y 大），凹的那一側在上面
        sign = -1 if up else 1
        start = (x0 + 6, y(x0 + 6))
        c = (x0 + 16, start[1] + sign * 20)
        a0 = math.atan2(start[1] - c[1], start[0] - c[0])
        t.line(spiral(c, math.dist(start, c), 3, a0, 0.95 * sign), 4.2)
        leaf(t, (x0 - 6, y(x0 - 6)), math.radians(150 if up else -150), 22, 6.5)
        leaf(t, (x0 + 26, y(x0 + 26)), math.radians(35 if up else -35), 18, 5.5)
    return t


def flower(t, c, r, petals=6):
    for k in range(petals):
        a = 2 * math.pi * k / petals - math.pi / 2
        pc = (c[0] + r * 0.62 * math.cos(a), c[1] + r * 0.62 * math.sin(a))
        t.disc(pc, r * 0.42)
    t.disc(c, r * 0.34, ink=0)
    t.disc(c, r * 0.2)


def flower_scroll():
    """纏枝花：起伏的藤上，每個彎裡開一朵花，旁邊兩片葉子"""
    t = Tile(150)
    y = wave_stem(t, amp=20, width=4.5)
    w = t.w
    for x0, up in ((w * 0.25, True), (w * 0.75, False)):
        sign = -1 if up else 1
        c = (x0 + 4, y(x0) + sign * 36)
        t.line(path(((x0 - 10, y(x0 - 10)), (x0 - 6, y(x0 - 6) + sign * 14), (c[0] - 12, c[1] - sign * 8), c)), 3.5)
        flower(t, c, 15)
        leaf(t, (x0 + 14, y(x0 + 14)), math.radians(25 if up else -25), 24, 6)
        leaf(t, (x0 - 22, y(x0 - 22)), math.radians(160 if up else -160), 18, 5)
    return t


def sea_waves():
    """海水（青海波）：一層層的同心半圓，像魚鱗一樣疊起來"""
    t = Tile(80)
    for row, (cy, dx) in enumerate(((50, 0), (75, 40), (100, 0), (125, 40))):
        for k in (-1, 0, 1):
            c = (40 + dx + 80 * k, cy)
            t.disc(c, 38, ink=0, wrap=True)
            for r in (36, 26, 16, 6):
                t.ring(c, r, 4.2) if r > 6 else t.disc(c, 6)
    return t


def coins():
    """錢紋：一個個圓圈互相套在一起，交疊的地方成了橄欖形"""
    t = Tile(80)
    for cx in (0, 40, 80):
        t.ring((cx, 50), 40, 5.5, wrap=False)
    for cx in (0, 80):
        t.disc((cx, 50), 7)
    t.disc((40, 50), 7)
    return t


def beads():
    """聯珠：一顆顆圓珠排成一列"""
    t = Tile(100)
    t.disc((50, 50), 36)
    return t


def triangles():
    """山形：一排三角形，尖端朝上"""
    t = Tile(90)
    t.polygon([(4, 100), (45, 4), (86, 100)])
    t.polygon([(26, 100), (45, 52), (64, 100)], ink=0)
    return t


def swags():
    """垂幛（瓔珞）：從上緣垂下的一條條弧形帶子，接頭處掛著水滴形的墜子"""
    t = Tile(120)
    t.rect(0, 0, 120, 5)
    t.line(path(((0, 8), (20, 62), (100, 62), (120, 8))), 5)
    t.line(path(((10, 8), (28, 44), (92, 44), (110, 8))), 3)
    for cx in (0, 120):
        t.line([(cx, 5), (cx, 62)], 3, wrap=False)
        drop = path(((cx, 62), (cx + 9, 74), (cx + 7, 88), (cx, 94)), ((cx, 94), (cx - 7, 88), (cx - 9, 74), (cx, 62)))
        t.polygon(drop, wrap=False)
    t.disc((60, 70), 5)
    return t


def clouds():
    """雲紋：兩個相對捲起的雲頭，連成一朵朵祥雲"""
    t = Tile(120)
    t.line(path(((0, 66), (30, 66), (40, 50), (60, 50)), ((60, 50), (80, 50), (90, 66), (120, 66))), 5, caps=False)
    for c, a0, turns in (((44, 40), math.pi * 0.6, -1.15), ((76, 40), math.pi * 0.4, 1.15)):
        t.line(spiral(c, 13, 3, a0, turns), 5)
    t.line(spiral((0, 80), 12, 3, -math.pi / 2, 1.0), 4.5)
    t.line(spiral((120, 80), 12, 3, -math.pi / 2, -1.0), 4.5)
    return t


def lozenges():
    """菱格：菱形一個接一個，中間一點；上下各一條邊線"""
    t = Tile(80)
    t.rect(0, 0, 80, 5)
    t.rect(0, 95, 80, 100)
    t.line([(0, 50), (40, 12), (80, 50), (40, 88), (0, 50)], 5, caps=False)
    t.disc((40, 50), 9)
    return t


def rope():
    """繩紋：一股股斜斜的繩子扭在一起"""
    t = Tile(40)
    for dx in (-40, 0, 40):
        pts = path(((dx + 2, 96), (dx + 2, 60), (dx + 34, 40), (dx + 38, 4)))
        t.line(pts, 11, wrap=False)
    for dx in (-40, 0, 40):
        pts = path(((dx + 2, 96), (dx + 2, 60), (dx + 34, 40), (dx + 38, 4)))
        t.line([(x + 14, y) for x, y in pts], 3, ink=0, wrap=False, caps=False)
    return t


# ---------------------------------------------------------------- 線條花紋（寬度不重要的另外標比例）

def line_single():
    """單線：整條帶子塗滿（線的粗細就是這一段的寬度）"""
    t = Tile(50)
    t.rect(0, 0, 50, 100)
    return t


def line_double():
    """雙線"""
    t = Tile(50)
    t.rect(0, 0, 50, 32)
    t.rect(0, 68, 50, 100)
    return t


def line_thick_thin():
    """粗細線：一粗一細"""
    t = Tile(50)
    t.rect(0, 0, 50, 52)
    t.rect(0, 78, 50, 100)
    return t


def line_triple():
    """三線"""
    t = Tile(50)
    for y in (0, 40, 80):
        t.rect(0, y, 50, y + 20)
    return t


def line_dots():
    """點線"""
    t = Tile(100)
    t.disc((50, 50), 26)
    return t


def line_dashes():
    """虛線"""
    t = Tile(100)
    t.rect(15, 25, 85, 75)
    return t


def line_wave():
    """波浪線"""
    t = Tile(160)
    wave_stem(t, amp=30, width=16)
    return t


def line_zigzag():
    """鋸齒線"""
    t = Tile(80)
    t.line([(-20, 18), (0, 82), (40, 18), (80, 82), (100, 18)], 14, caps=False)
    return t


ORNAMENTS = [
    ("key-fret", key_fret), ("ruyi", ruyi), ("lotus", lotus_panels), ("banana-leaf", banana_leaves),
    ("scroll-vine", scroll_vine), ("flower-scroll", flower_scroll), ("sea-waves", sea_waves), ("coins", coins),
    ("beads", beads), ("triangles", triangles), ("swags", swags), ("clouds", clouds), ("lozenges", lozenges),
    ("rope", rope),
    ("line-single", line_single), ("line-double", line_double), ("line-thick-thin", line_thick_thin),
    ("line-triple", line_triple), ("line-dots", line_dots), ("line-dashes", line_dashes),
    ("line-wave", line_wave), ("line-zigzag", line_zigzag),
]


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "..", "Resources", "Ornaments")
    preview = sys.argv[2] if len(sys.argv) > 2 else None
    os.makedirs(out_dir, exist_ok=True)
    rows = []
    for name, make in ORNAMENTS:
        img = make().save(os.path.join(out_dir, f"ornament-{name}.png"))
        rows.append((name, img))
    if preview:
        # 預覽：每個紋樣重複 5 次，青花藍印在白底上
        width = 1400
        band = 110
        sheet = Image.new("RGB", (width, band * len(rows)), (246, 243, 235))
        draw = ImageDraw.Draw(sheet)
        for i, (name, img) in enumerate(rows):
            h = band - 24
            w = max(1, round(img.width * h / img.height))
            scaled = img.resize((w, h), Image.LANCZOS)
            ink = Image.new("RGB", scaled.size, (30, 58, 138))
            x = 170
            while x < width:
                sheet.paste(ink, (x, i * band + 12), scaled)
                x += w
            draw.text((10, i * band + band // 2 - 6), name, fill=(80, 50, 30))
        sheet.save(preview)


if __name__ == "__main__":
    main()
