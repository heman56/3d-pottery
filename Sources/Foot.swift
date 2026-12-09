import Foundation
import simd

/// 圈足：壺身底下著地的那一圈。有兩種做法：
/// - 挖足（carved）：外面就是壺身輪廓的最底部，只把底面往上挖空，留一圈著地（側面看不出來）
/// - 圈足（ring）：壺身底下另外接一圈短短的足，比壺身底部內縮一點、可以往外撇；整件往上墊高足的高度，
///   側面看得到壺身和足之間的一道內收線（紫砂壺的圈足、一捺底）
struct Foot: Codable, Equatable {
    enum Style: String, Codable, CaseIterable, Identifiable {
        case carved
        case ring

        var id: Self { self }

        var title: String {
            switch self {
            case .carved: "挖足"
            case .ring: "圈足"
            }
        }
    }

    /// 新加的圈足用「圈足」；舊檔沒有這個欄位，讀進來是「挖足」（外觀和以前一樣）
    var style: Style = .ring
    /// 圈足的高度、圈的寬度、往外撇多少：0…1（滑桿）
    var height: Float = 0.3
    var width: Float = 0.4
    var flare: Float = 0.3

    init(style: Style = .ring, height: Float = 0.3, width: Float = 0.4, flare: Float = 0.3) {
        self.style = style
        self.height = height
        self.width = width
        self.flare = flare
    }

    private enum CodingKeys: String, CodingKey { case style, height, width, flare }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? .carved
        height = try c.decodeIfPresent(Float.self, forKey: .height) ?? (style == .carved ? 0.4 : 0.3)
        width = try c.decodeIfPresent(Float.self, forKey: .width) ?? 0.4
        flare = try c.decodeIfPresent(Float.self, forKey: .flare) ?? 0.3
    }

    /// 挖足換算成公尺：高 4～16 mm，圈寬 4～16 mm（不超過底部半徑的 4 成）
    func spec(bottomRadius: Float) -> FootSpec {
        FootSpec(height: 0.004 + 0.012 * height,
                 width: min(0.004 + 0.012 * width, bottomRadius * 0.4))
    }

    func validated() -> Foot {
        func clamp(_ v: Float) -> Float { v.isFinite ? min(max(v, 0), 1) : 0 }
        return Foot(style: style, height: clamp(height), width: clamp(width), flare: clamp(flare))
    }

    // MARK: 外加的圈足

    /// 足的頂端比壺身底部內縮多少（比例）：留出一道看得見的內收線
    static let ringInset: Float = 0.12

    /// 外加圈足的尺寸（公尺）。r0 是壺身底部的半徑
    func ring(bottomRadius r0: Float) -> RingFoot {
        let top = r0 * (1 - Self.ringInset)
        // 往外撇：著地的地方最多比頂端寬 18%，但不超過壺身底部
        let bottom = min(top * (1 + 0.18 * flare), r0)
        let h = 0.003 + 0.009 * height
        let w = min(0.003 + 0.007 * width, bottom * 0.4)
        return RingFoot(topRadius: top, bottomRadius: bottom, height: h, inner: bottom - w)
    }

    /// 外加圈足的外壁輪廓（由著地的外緣往上到接壺身底部），沿用高足的網格與墊高
    func ringCurve(bottomRadius r0: Float) -> ProfileCurve {
        let r = ring(bottomRadius: r0)
        typealias A = ProfileCurve.Anchor
        func corner(_ x: Float, _ y: Float) -> A {
            var a = A(x, y)
            a.corner = true
            return a
        }
        // 著地的外緣倒一個小角，再直直往上收到壺身底部（內縮的地方）
        let chamfer = min(0.0008, r.height * 0.2)
        var c = ProfileCurve(anchors: [corner(r.bottomRadius - chamfer, 0),
                                       corner(r.bottomRadius, chamfer),
                                       corner(r.topRadius, r.height)],
                             gap: chamfer * 0.5)
        for i in c.anchors.indices { c.makeCorner(i) }
        return c
    }
}

/// 擠出挖足用的尺寸（公尺）
struct FootSpec: Equatable {
    var height: Float
    var width: Float
}

/// 外加圈足的尺寸（公尺）：頂端（接壺身）與著地的外緣半徑、高度、挖空處的半徑
struct RingFoot: Equatable {
    var topRadius: Float
    var bottomRadius: Float
    var height: Float
    var inner: Float
}

extension VesselSpec {
    /// 內底的高度：底下是實心的，約兩倍杯壁厚（6 mm 的杯壁是 12 mm，和以前一樣）。
    /// 有挖足時，內底要比挖空的地方再高一個杯壁厚
    var floorHeight: Float {
        let solid = max(2 * wallThickness, 0.005)
        guard let foot else { return solid }
        return max(solid, foot.height + wallThickness)
    }
}
