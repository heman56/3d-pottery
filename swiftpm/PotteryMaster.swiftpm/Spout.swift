import Foundation
import simd

/// 壺嘴：一根中空、由粗漸細的管子，接在壺的正面（+X，和側把相對）。
/// 中心線是一條貝氏曲線，畫在通過轉軸的直立平面上，座標 (s, y) 和把手一樣：
/// 最底的錨點黏在壺身表面（只記高度，壺身變胖變瘦時跟著移動），最頂的錨點是嘴口，可以自由拉
struct Spout: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// 直嘴：斜斜往上的一根直管
        case straight
        /// 一彎嘴：從壺身往外伸出，再彎向上
        case curved
        /// 二彎嘴：往外、往上，嘴口再往外翻（像天鵝的脖子）
        case sCurve

        var id: Self { self }

        var title: String {
            switch self {
            case .straight: "直嘴"
            case .curved: "一彎嘴"
            case .sCurve: "二彎嘴"
            }
        }
    }

    /// 壺身內側、壺嘴根部的出水孔：一個大孔，或很多小孔（網孔，擋茶葉）
    enum Holes: String, Codable, CaseIterable, Identifiable {
        case single, mesh

        var id: Self { self }

        var title: String {
            switch self {
            case .single: "單孔"
            case .mesh: "網孔"
            }
        }
    }

    var kind: Kind
    var holes: Holes = .mesh
    /// 根部的粗細、嘴口的大小：0…1（滑桿）
    var thickness: Float = 0.5
    var tip: Float = 0.5
    /// 中心線的錨點（由下往上）：根部（黏在壺身）→ … → 嘴口
    var anchors: [ProfileCurve.Anchor]

    static let gap: Float = 0.004
    /// 壺嘴在正面（花紋的中心原本在這裡，有壺嘴時花紋轉到側面）
    static let direction: SIMD3<Float> = [1, 0, 0]
    /// 三山齊：嘴口離口沿高度這麼近時，自動對齊到一樣高
    static let snapDistance: Float = 0.004

    var curve: ProfileCurve { ProfileCurve(anchors: anchors, gap: Self.gap) }

    /// 管子外徑：根部 12～32 mm，嘴口 6～16 mm（半徑）
    var baseRadius: Float { 0.006 + 0.010 * thickness }
    var tipRadius: Float { min(0.003 + 0.005 * tip, baseRadius) }

    /// 管壁厚度：比杯壁薄一點
    static func wall(_ spec: VesselSpec) -> Float { max(0.002, spec.wallThickness * 0.5) }

    /// 根部的高度範圍：不碰轉盤，也不超過口沿下面一點
    static func baseHeights(_ spec: VesselSpec) -> ClosedRange<Float> {
        0.012...max(spec.height - 0.015, 0.013)
    }

    /// 實際用的曲線：根部貼到壺身表面
    func resolved(spec: VesselSpec) -> ProfileCurve {
        var c = curve
        guard c.count >= 2 else { return c }
        let heights = Self.baseHeights(spec)
        let y = min(max(c.anchors[0].point.y, heights.lowerBound), min(heights.upperBound, c.anchors[1].point.y - Self.gap))
        c.anchors[0].point = [spec.surfaceDistance(at: y, direction: Self.direction), y]
        return c
    }

    /// 新的壺嘴：依壺身的大小給一個合適的樣子，嘴口和口沿一樣高（三山齊）
    init(kind: Kind, spec: VesselSpec) {
        self.kind = kind
        let h = spec.height
        let heights = Self.baseHeights(spec)
        let yb = min(max(h * 0.32, heights.lowerBound), heights.upperBound)
        let tipY = max(spec.rimTop, yb + 0.03)
        let r0 = spec.surfaceDistance(at: yb, direction: Self.direction)
        // 壺身在根部以上最胖的地方：嘴口要伸出去比它遠，壺嘴才不會穿進壺身
        var widest = r0
        for k in 0...20 {
            let y = yb + (min(tipY, h) - yb) * Float(k) / 20
            widest = max(widest, spec.surfaceDistance(at: y, direction: Self.direction))
        }
        let reach = min(max(h * 0.4, 0.04), 0.10)
        let rise = tipY - yb
        let xt = widest + reach
        var base = ProfileCurve.Anchor(r0, yb)
        var top = ProfileCurve.Anchor(xt, tipY)
        switch kind {
        case .straight:
            base.handleIn = .zero
            base.handleOut = .zero
            base.corner = true
            top.handleIn = .zero
            top.handleOut = .zero
            top.corner = true
            anchors = [base, top]
        case .curved:
            base.handleIn = .zero
            base.handleOut = [(xt - r0) * 0.55, rise * 0.1]
            top.handleIn = [-(xt - r0) * 0.12, -rise * 0.5]
            top.handleOut = .zero
            anchors = [base, top]
        case .sCurve:
            base.handleIn = .zero
            base.handleOut = [(xt - r0) * 0.35, 0]
            let middle = ProfileCurve.Anchor(r0 + (xt - r0) * 0.6, yb + rise * 0.55)
            top.handleIn = [-(xt - r0) * 0.2, -rise * 0.05]
            top.handleOut = .zero
            anchors = [base, middle, top]
        }
    }

    /// 從檔案讀來的壺嘴要先檢查：點數對、由下往上排、數值合理
    func validated() -> Spout? {
        guard anchors.count >= ProfileCurve.minAnchors, anchors.count <= ProfileCurve.maxAnchors,
              anchors.allSatisfy({ $0.point.x.isFinite && $0.point.y.isFinite }) else { return nil }
        for i in 1..<anchors.count where anchors[i].point.y <= anchors[i - 1].point.y { return nil }
        var spout = self
        spout.thickness = min(max(thickness, 0), 1)
        spout.tip = min(max(tip, 0), 1)
        return spout
    }
}

extension VesselSpec {
    /// 口沿最高點的高度：杯壁頂端再加上圓弧口沿的半徑
    var rimTop: Float {
        let top = radii.count - 1
        let outer = radii[top]
        let inner = outer * innerScales[top]
        return height + (outer - inner) / 2
    }
}
