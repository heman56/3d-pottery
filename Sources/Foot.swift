import Foundation

/// 圈足：碗盤底下那一圈凸起的底座。外面就是壺身輪廓的最底部，底面往上挖空，只留一圈著地
struct Foot: Codable, Equatable {
    /// 圈足的高度、圈的寬度：0…1（滑桿）
    var height: Float = 0.4
    var width: Float = 0.4

    /// 換算成公尺：高 4～16 mm，圈寬 4～16 mm（不超過底部半徑的 4 成）
    func spec(bottomRadius: Float) -> FootSpec {
        FootSpec(height: 0.004 + 0.012 * height,
                 width: min(0.004 + 0.012 * width, bottomRadius * 0.4))
    }

    func validated() -> Foot {
        Foot(height: min(max(height, 0), 1), width: min(max(width, 0), 1))
    }
}

/// 擠出圈足用的尺寸（公尺）
struct FootSpec: Equatable {
    var height: Float
    var width: Float
}

extension VesselSpec {
    /// 內底的高度：底下是實心的，約兩倍杯壁厚（6 mm 的杯壁是 12 mm，和以前一樣）。
    /// 有圈足時，內底要比挖空的地方再高一個杯壁厚
    var floorHeight: Float {
        let solid = max(2 * wallThickness, 0.005)
        guard let foot else { return solid }
        return max(solid, foot.height + wallThickness)
    }
}
