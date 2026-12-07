import Foundation
import simd

/// 杯托（茶托）：墊在杯子底下的淺盤，端熱茶時不燙手。和杯子成套：同釉色、花紋、質感，但不畫分段紋飾。
/// 形狀由三個滑桿決定：直徑、深度、托圈（中間一圈凸起，把杯底圍住）。
/// 座標和壺身一樣（x 半徑、y 高度，公尺，y = 0 在轉盤上）；杯子（或高足）坐在杯托的盤心上
struct Saucer: Codable, Equatable {
    /// 杯托的外半徑（公尺）
    var radius: Float
    /// 從底面到口沿的高度（公尺）
    var depth: Float = 0.016
    /// 托圈的高度：0…1（滑桿，0 是沒有托圈）
    var ring: Float = 0

    static let radii: ClosedRange<Float> = 0.03...0.20
    static let depths: ClosedRange<Float> = 0.006...0.04

    /// 新的杯托：依杯底和杯口的大小給一個合適的直徑
    init(cupRadius: Float, rimRadius: Float) {
        radius = min(max(max(cupRadius * 2.4, rimRadius * 1.35), Self.radii.lowerBound), Self.radii.upperBound)
    }

    init(radius: Float, depth: Float, ring: Float) {
        self.radius = radius
        self.depth = depth
        self.ring = ring
    }

    func validated() -> Saucer {
        func clamp(_ v: Float, _ r: ClosedRange<Float>) -> Float { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : r.lowerBound }
        return Saucer(radius: clamp(radius, Self.radii), depth: clamp(depth, Self.depths), ring: clamp(ring, 0...1))
    }

    /// 盤子的厚度：跟著杯壁，但不超過 6 mm、不少於 2 mm
    static func thickness(_ wall: Float) -> Float { min(max(wall, 0.002), 0.006) }

    /// 外面（底下往上到口沿）的輪廓：平底的盤心 → 一條往外往上翹的曲線
    var outerCurve: ProfileCurve {
        let flat = radius * 0.5
        var bottom = ProfileCurve.Anchor(flat, 0)
        bottom.handleIn = .zero
        bottom.handleOut = [(radius - flat) * 0.55, 0]
        var rim = ProfileCurve.Anchor(radius, depth)
        rim.handleIn = [-(radius - flat) * 0.15, -depth * 0.6]
        rim.handleOut = .zero
        return ProfileCurve(anchors: [bottom, rim], gap: 0.001)
    }

    /// 外壁的取樣點（由盤心外緣往上到口沿）與頂面（盤面）的取樣點（由盤心外緣往外到口沿，比外壁高一個厚度）
    func outlines(thickness t: Float) -> (outer: [SIMD2<Float>], top: [SIMD2<Float>]) {
        var outer: [SIMD2<Float>] = []
        for segment in outerCurve.segments {
            for k in 0...24 where !(k == 0 && !outer.isEmpty) {
                outer.append(segment.point(at: Float(k) / 24))
            }
        }
        var top: [SIMD2<Float>] = []
        for i in outer.indices {
            let d = outer[min(i + 1, outer.count - 1)] - outer[max(i - 1, 0)]
            // 往上、往內的法線（前進方向的左手邊）
            let n = simd_length(d) > 1e-9 ? simd_normalize(SIMD2<Float>(-d.y, d.x)) : SIMD2<Float>(0, 1)
            var p = outer[i] + n * t
            p.x = max(p.x, 0)
            // 頂面一路往外、往上（不往回折）
            if let last = top.last { p = [max(p.x, last.x + 1e-5), max(p.y, last.y)] }
            top.append(p)
        }
        return (outer, top)
    }

    /// 盤面在半徑 r 處的高度
    static func topHeight(_ top: [SIMD2<Float>], at r: Float, thickness t: Float) -> Float {
        guard let first = top.first, r > first.x else { return t }
        for i in top.indices.dropFirst() where top[i].x >= r {
            let a = top[i - 1], b = top[i]
            let f = b.x > a.x ? (r - a.x) / (b.x - a.x) : 0
            return a.y + (b.y - a.y) * f
        }
        return top.last?.y ?? t
    }

    /// 托圈的尺寸：內半徑（貼著杯底外面留一點縫）、寬度、高度（沒有托圈是 nil）
    func ringSpec(cupRadius: Float, thickness t: Float) -> (inner: Float, width: Float, height: Float)? {
        guard ring > 0.01 else { return nil }
        let inner = cupRadius + 0.0015
        let width = max(0.003, t * 0.9)
        guard inner + width < radius * 0.95 else { return nil }
        return (inner, width, 0.002 + 0.012 * ring)
    }

    /// 杯子坐下去的高度：杯底外緣（cupRadius）那裡的盤面高度
    func seat(cupRadius: Float, wall: Float) -> Float {
        let t = Self.thickness(wall)
        return Self.topHeight(outlines(thickness: t).top, at: min(cupRadius, radius * 0.9), thickness: t)
    }
}

extension PotteryScene {
    /// 杯托的網格：底面 → 外壁 → 圓弧的口沿 → 盤面 → 盤心（＋托圈）。全部屬於外側（上釉）。
    /// 底面形狀跟著杯子（四方的杯子配四方的杯托），不扭轉
    static func makeSaucerGeometry(_ saucer: Saucer, cupRadius: Float, wall: Float, sides: Int) -> VesselGeometry {
        let t = Saucer.thickness(wall)
        let (outer, top) = saucer.outlines(thickness: t)
        guard let start = outer.first, let end = outer.last, let topStart = top.first, let topEnd = top.last else { return .empty }
        let columns = makeColumns(sides: sides)
        var mesh = MeshBuilder()

        // 口沿：外壁頂端和盤面外緣之間接一個半圓
        let center = (end + topEnd) / 2
        let half = (end - topEnd) / 2
        let radius = simd_length(half)
        var bulge = SIMD2<Float>(half.y, -half.x)
        let tangent = outer[outer.count - 1] - outer[max(outer.count - 2, 0)]
        if simd_dot(bulge, tangent) < 0 { bulge = -bulge }
        var reach = SIMD2<Float>(0, 0)
        if radius > 1e-6 { reach = simd_normalize(bulge) * radius }
        var lip: [SIMD2<Float>] = []
        for k in 0...8 {
            let phi = Float.pi * Float(k) / 8
            let p: SIMD2<Float> = center + half * cos(phi) + reach * sin(phi)
            lip.append(p)
        }

        var pieces: [[SIMD2<Float>]] = [
            [[0, 0], start],                                  // 底面（往外走，朝下）
            outer,                                            // 外壁（往上走，朝外）
            lip,                                              // 口沿
            Array(top.reversed()) + [SIMD2<Float>(0, topStart.y)],   // 盤面 → 盤心（往中心走，朝上）
        ]
        if let ring = saucer.ringSpec(cupRadius: cupRadius, thickness: t) {
            let ri = ring.inner, ro = ring.inner + ring.width
            let base = Saucer.topHeight(top, at: ri, thickness: t) - 0.0005
            let h = ring.height
            let round = ring.width / 2
            // 外壁往上 → 圓頂 → 內壁往下
            var ringPath: [SIMD2<Float>] = [[ro, base], [ro, base + h - round]]
            for k in 1...7 {
                let a = Float.pi * Float(k) / 8
                ringPath.append([ri + round + round * cos(a), base + h - round + round * sin(a)])
            }
            ringPath += [[ri, base + h - round], [ri, base]]
            pieces.append(ringPath)
        }
        revolve(pieces, columns: columns, twist: 0, tiles: nil, into: &mesh)
        return mesh.geometry
    }
}
