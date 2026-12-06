import Foundation
import simd

/// 把手：側把、提梁或雙耳。路徑是一條貝氏曲線，畫在「通過轉軸」的直立平面上：
/// 座標 (s, y)，s 是沿著把手方向離轉軸的距離、y 是高度（公尺，和壺身的輪廓一樣）。
/// 曲線兩端（提梁是肩上那一端）黏在壺身表面：只記高度，離轉軸多遠由壺身決定，壺身變胖變瘦時跟著移動
struct Handle: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// 側把（端把）：一個 C 形的環，接在壺的背面
        case side
        /// 提梁：從背面的壺肩跨過蓋子到正面的壺肩（左右對稱，只存一半）
        case bail
        /// 雙耳：左右兩側各一個小環（互為鏡像，只存一個）
        case ears

        var id: Self { self }

        var title: String {
            switch self {
            case .side: "側把"
            case .bail: "提梁"
            case .ears: "雙耳"
            }
        }
    }

    /// 截面：圓的，或扁的（像馬克杯的把手，比較好握）
    enum Section: String, Codable, CaseIterable, Identifiable {
        case round, flat

        var id: Self { self }

        var title: String {
            switch self {
            case .round: "圓"
            case .flat: "扁"
            }
        }
    }

    var kind: Kind
    var section: Section = .round
    /// 粗細、寬度（扁的才用）：0…1（滑桿）
    var thickness: Float = 0.5
    var width: Float = 0.5
    /// 路徑的錨點（由下往上）。側把、雙耳：下面的接點 → 上面的接點；提梁：肩上的接點 → 頂端（s = 0）
    var anchors: [ProfileCurve.Anchor]

    static let gap: Float = 0.004

    var curve: ProfileCurve { ProfileCurve(anchors: anchors, gap: Self.gap) }

    /// 把手所在平面的方向（陶器座標裡的水平單位向量）。
    /// 側把、提梁在背面（-X，正好是花紋的接縫，被把手擋住）；雙耳在兩側，存的是右邊那一個
    var direction: SIMD3<Float> { kind == .ears ? [0, 0, 1] : [-1, 0, 0] }

    /// 截面的半徑：along 是在路徑平面內（厚度），across 是垂直於平面（寬度）
    var halfSizes: (along: Float, across: Float) {
        let r = 0.003 + 0.006 * thickness
        switch section {
        case .round: return (r, r)
        case .flat: return (r * 0.6, r * (1.3 + 1.2 * width))
        }
    }

    /// 這兩個錨點黏在壺身上（提梁只有肩上那一個）
    func isAttached(_ i: Int) -> Bool { i == 0 || (kind != .bail && i == anchors.count - 1) }

    /// 接點的高度範圍：不碰轉盤、不超過口沿
    static func attachHeights(_ spec: VesselSpec) -> ClosedRange<Float> {
        0.005...max(spec.height - 0.003, 0.006)
    }

    /// 實際用的曲線：接點貼到壺身表面；提梁的頂端在轉軸上，而且一定高過蓋子和紐（minApex），不夠高就整條往上拉
    func resolved(spec: VesselSpec, minApex: Float) -> ProfileCurve {
        var c = curve
        let n = c.count
        guard n >= 2 else { return c }
        let heights = Self.attachHeights(spec)
        for i in 0..<n where isAttached(i) {
            let y = min(max(c.anchors[i].point.y, heights.lowerBound), heights.upperBound)
            c.anchors[i].point = [spec.surfaceDistance(at: y, direction: direction), y]
        }
        if kind == .bail {
            c.anchors[n - 1].point.x = 0
            let base = c.anchors[0].point.y, apex = c.anchors[n - 1].point.y
            if apex < minApex, apex > base {
                let k = (minApex - base) / (apex - base)
                for i in 0..<n {
                    c.anchors[i].point.y = base + (c.anchors[i].point.y - base) * k
                    c.anchors[i].handleIn?.y *= k
                    c.anchors[i].handleOut?.y *= k
                }
            }
        }
        return c
    }

    /// 新的把手：依壺身的大小給一個合適的樣子
    init(kind: Kind, spec: VesselSpec, minApex: Float) {
        self.kind = kind
        let h = spec.height
        let d: SIMD3<Float> = kind == .ears ? [0, 0, 1] : [-1, 0, 0]
        func surface(_ y: Float) -> Float { spec.surfaceDistance(at: y, direction: d) }
        switch kind {
        case .side, .ears:
            let y0: Float, y1: Float, reach: Float
            if kind == .side {
                y0 = h * 0.3
                y1 = max(h * 0.8, y0 + 0.02)
                reach = min(max(h * 0.25, 0.03), 0.07)
            } else {
                let half = min(max(h * 0.08, 0.012), 0.03)
                y1 = h * 0.72 + half
                y0 = y1 - 2 * half
                reach = min(max(h * 0.08, 0.015), 0.03)
                thickness = 0.35
            }
            let r0 = surface(y0), r1 = surface(y1)
            var bottom = ProfileCurve.Anchor(r0, y0)
            bottom.handleIn = .zero
            bottom.handleOut = [reach * 0.55, 0]
            let middle = ProfileCurve.Anchor(max(r0, r1) + reach, (y0 + y1) / 2)
            var top = ProfileCurve.Anchor(r1, y1)
            top.handleIn = [reach * 0.55, 0]
            top.handleOut = .zero
            anchors = [bottom, middle, top]
        case .bail:
            let ys = min(h * 0.88, h - 0.01)
            let rs = surface(ys)
            let apex = minApex + max(0.04, h * 0.25)
            var shoulder = ProfileCurve.Anchor(rs, ys)
            shoulder.handleIn = .zero
            shoulder.handleOut = [0, (apex - ys) * 0.55]
            var top = ProfileCurve.Anchor(0, apex)
            top.handleIn = [rs * 0.6, 0]
            top.handleOut = .zero
            anchors = [shoulder, top]
            thickness = 0.4
        }
    }

    /// 從檔案讀來的把手要先檢查：點數對、由下往上排、數值合理
    func validated() -> Handle? {
        guard anchors.count >= ProfileCurve.minAnchors, anchors.count <= ProfileCurve.maxAnchors,
              anchors.allSatisfy({ $0.point.x.isFinite && $0.point.y.isFinite }) else { return nil }
        for i in 1..<anchors.count where anchors[i].point.y <= anchors[i - 1].point.y { return nil }
        var handle = self
        handle.thickness = min(max(thickness, 0), 1)
        handle.width = min(max(width, 0), 1)
        return handle
    }
}

extension VesselSpec {
    /// 高度 y 的外壁半徑（外接圓半徑，層與層之間線性內插）
    func outerRadius(at y: Float) -> Float {
        let position = min(max(y / height, 0), 1) * Float(radii.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, radii.count - 1)
        return radii[lower] + (radii[upper] - radii[lower]) * (position - Float(lower))
    }

    /// 在高度 y、沿著水平方向 direction（陶器座標）走出去，碰到外壁時離轉軸多遠。
    /// 多邊形的底面在不同方向的距離不一樣，扭轉時每一層的方向也不同
    func surfaceDistance(at y: Float, direction d: SIMD3<Float>) -> Float {
        let theta = twist * min(max(y / height, 0), 1)
        // 陶器座標的 (x, z) → 底面輪廓的局部座標（和 point() 的換算相反）
        let x = d.x, z = -d.z
        let local = SIMD2<Float>(x * cos(theta) + z * sin(theta), -x * sin(theta) + z * cos(theta))
        return outerRadius(at: y) * PotteryScene.outlineScale(sides: sides, direction: local)
    }
}

extension Lid {
    /// 蓋子（含紐）最高點離坐落處多高。和 LidGeometry 的紐用同樣的算法
    func top(fit: LidFit) -> Float {
        let topY = fit.band + curve(edge: fit.edge).height
        let radius = min(max(fit.edge * (0.10 + 0.22 * knobSize), 0.005), 0.045)
        let base = topY - 0.002
        switch knob {
        case .none:
            return topY
        case .ball:
            let neck = radius * 0.5
            return base + radius * (0.15 + 0.9 * knobHeight) + (radius * radius - neck * neck).squareRoot() + radius
        case .post:
            return base + radius * (0.8 + 2.2 * knobHeight)
        case .bridge:
            return topY + radius * (1.0 + 2.2 * knobHeight) + max(0.0025, radius * 0.3)
        }
    }
}
