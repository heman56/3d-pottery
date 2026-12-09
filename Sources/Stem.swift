import Foundation
import simd

/// 高足：杯柄＋杯腳，像高腳杯、高足杯底下那一根。實心的，壺身整個坐在它上面（壺身往上墊高「高足的高度」）。
/// 輪廓是一條貝氏曲線，座標和壺身一樣（x 半徑、y 高度，公尺，y = 0 在轉盤上）：
/// 最底的錨點是杯腳的外緣，最頂的錨點接在壺身底部——半徑跟著壺身底部走，只能上下拉（改變高足的高度）
struct Stem: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// 直柄：一根細細的直柄，底下一片圓杯腳
        case straight
        /// 球節：柄的中段鼓起一顆圓球（像圖片上的高腳杯）
        case knop
        /// 喇叭：從杯腳一路收細上去，像喇叭口（元代高足杯的樣子）
        case trumpet

        var id: Self { self }

        var title: String {
            switch self {
            case .straight: "直柄"
            case .knop: "球節"
            case .trumpet: "喇叭"
            }
        }
    }

    var kind: Kind
    /// 輪廓的錨點（由下往上）：杯腳外緣（高度 0）→ … → 接壺身底部
    var anchors: [ProfileCurve.Anchor]

    /// 相鄰兩個錨點至少差多高：杯腳的邊只有幾公釐厚，比壺身的小很多
    static let gap: Float = 0.003
    /// 高足的高度範圍（公尺）
    static let heights: ClosedRange<Float> = 0.015...0.20
    /// 杯柄最細、杯腳最寬的半徑
    static let minRadius: Float = 0.003
    static let maxRadius: Float = 0.20

    var curve: ProfileCurve { ProfileCurve(anchors: anchors, gap: Self.gap) }

    /// 高足的高度 = 最頂的錨點的高度
    var height: Float { anchors.last?.point.y ?? 0 }

    /// 新的高足：bottomRadius 是壺身底部的半徑（最頂的錨點接在那裡）
    init(kind: Kind, bottomRadius r0: Float) {
        self.kind = kind
        typealias A = ProfileCurve.Anchor
        func corner(_ x: Float, _ y: Float) -> A {
            var a = A(x, y)
            a.corner = true   // 控制桿在下面用 makeCorner 補上
            return a
        }
        // 杯腳：外緣一圈 4 mm 厚的邊（兩個尖角），再往內收
        let foot: Float = 0.036
        switch kind {
        case .straight:
            anchors = [corner(foot, 0), corner(foot, 0.004), A(0.010, 0.022), A(0.0075, 0.06), A(r0, 0.085)]
        case .knop:
            anchors = [corner(foot, 0), corner(foot, 0.004), A(0.010, 0.022), A(0.0075, 0.036),
                       A(0.016, 0.050), A(0.0075, 0.064), A(r0, 0.085)]
        case .trumpet:
            anchors = [corner(foot * 0.95, 0), corner(foot * 0.95, 0.004), A(foot * 0.6, 0.016), A(0.013, 0.045), A(r0, 0.06)]
        }
        // 自動的控制桿依相鄰的錨點算：直接放進去即可；尖角的控制桿要指向鄰點（相鄰的段才是直線）
        var c = curve
        for i in c.anchors.indices where c.anchors[i].corner { c.makeCorner(i) }
        anchors = c.anchors
    }

    /// 外壁的輪廓（由杯腳外緣往上到接壺身的地方），網格和花紋的尺寸都用這一串點
    static func outline(_ curve: ProfileCurve) -> [SIMD2<Float>] {
        var samples: [SIMD2<Float>] = []
        for segment in curve.segments {
            for k in 0...16 where !(k == 0 && !samples.isEmpty) {
                let p = segment.point(at: Float(k) / 16)
                samples.append([max(p.x, minRadius * 0.5), p.y])
            }
        }
        return samples
    }

    /// 外壁沿著輪廓的長度（公尺）
    static func outlineLength(_ curve: ProfileCurve) -> Float {
        let points = outline(curve)
        return zip(points, points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
    }

    /// 實際用的曲線：最頂的錨點接在壺身底部（半徑等於壺身最底一層的半徑），最底的錨點貼著轉盤
    func resolved(bottomRadius r0: Float) -> ProfileCurve {
        var c = curve
        guard c.count >= 2 else { return c }
        c.anchors[0].point.y = 0
        c.anchors[c.count - 1].point.x = r0
        return c
    }

    /// 檔案裡讀來的高足：錨點不對就換回這一種的預設形狀
    func validated(bottomRadius r0: Float) -> Stem {
        let c = curve
        guard c.count >= ProfileCurve.minAnchors, c.count <= ProfileCurve.maxAnchors,
              abs(c.anchors[0].point.y) < 1e-4, Self.heights.contains(c.height),
              c.anchors.allSatisfy({ $0.point.x.isFinite && $0.point.y.isFinite && $0.point.x >= 0 }) else {
            return Stem(kind: kind, bottomRadius: r0)
        }
        for i in 1..<c.count where c.anchors[i].point.y <= c.anchors[i - 1].point.y {
            return Stem(kind: kind, bottomRadius: r0)
        }
        return self
    }
}

extension PotteryScene {
    /// 高足的網格：底面（朝下的一片圓）→ 沿著輪廓往上的外壁，頂端剛好接上壺身底部。
    /// 實心的，所以沒有內壁；頂端不封口，由壺身的外底面蓋住。和壺身同一個材質（上釉、有花紋）。
    /// 底面形狀跟著壺身（四方的壺身配四方的高足），扭轉角度在壺身底部是 0，所以接得剛好
    static func makeStemGeometry(_ curve: ProfileCurve, spec: VesselSpec) -> VesselGeometry {
        let samples = Stem.outline(curve)
        guard let bottom = samples.first else { return .empty }
        let columns = makeColumns(sides: spec.sides)
        var mesh = MeshBuilder()
        // 底面：藏在下面，v 固定在 0（花紋的最下緣）。
        // 外加的圈足：底下只有一圈著地，往上是挖空處的內牆，頂端由壺身的外底面蓋住
        if let inner = spec.ringFootInner, let top = samples.last?.y {
            revolve([[[inner, 0], [bottom.x, 0]], [[inner, top], [inner, 0]]], columns: columns, twist: 0,
                    tiles: spec.tiles, shift: spec.patternShift, arcV: (0, 1e6), into: &mesh)
        } else {
            revolve([[[0, 0], [bottom.x, 0]]], columns: columns, twist: 0, tiles: spec.tiles, shift: spec.patternShift,
                    arcV: (0, 1e6), into: &mesh)
        }
        // 外壁：v 從杯腳外緣沿表面量起，和壺身接在一起
        revolve([samples], columns: columns, twist: 0, tiles: spec.tiles, shift: spec.patternShift,
                arcV: (0, spec.surfaceLength), into: &mesh)
        return mesh.geometry
    }
}
