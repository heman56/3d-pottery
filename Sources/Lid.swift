import Foundation
import simd

/// 蓋子：頂面的輪廓（貝氏曲線）、合法（壓蓋或嵌蓋）和紐。
/// 蓋子的大小、底面形狀、扭轉角度都跟著壺身的口沿走，壺身改了，蓋子自動跟著改
struct Lid: Codable, Equatable {
    /// 蓋子和壺口怎麼合
    enum Style: String, Codable, CaseIterable, Identifiable {
        /// 壓蓋：蓋沿蓋住口沿，下面一圈子口伸進壺口
        case overlay
        /// 嵌蓋：蓋子嵌進壺口、和口沿齊平，坐在壺口內的一圈承口上
        case inset

        var id: Self { self }

        var title: String {
            switch self {
            case .overlay: "壓蓋"
            case .inset: "嵌蓋"
            }
        }
    }

    /// 紐：手拿蓋子的地方
    enum Knob: String, Codable, CaseIterable, Identifiable {
        case none, ball, post, bridge

        var id: Self { self }

        var title: String {
            switch self {
            case .none: "無紐"
            case .ball: "珠紐"
            case .post: "柱紐"
            case .bridge: "橋紐"
            }
        }
    }

    var style: Style = .overlay
    var knob: Knob = .ball
    /// 紐的大小、高度：0…1（滑桿），實際尺寸依蓋子大小換算
    var knobSize: Float = 0.5
    var knobHeight: Float = 0.5
    /// 蓋子頂面的輪廓：x 是半徑，y 從蓋緣的頂端往上量（公尺）。最底的錨點就是蓋緣，位置由壺口決定
    var anchors: [ProfileCurve.Anchor]

    /// 蓋子很矮，相鄰錨點只要差 3 mm
    static let gap: Float = 0.003
    /// 蓋子頂面最高的錨點可以拉到的高度
    static let topHeights: ClosedRange<Float> = 0.004...0.15

    /// 換算到目前蓋緣半徑的曲線：壺口變大變小時，整條曲線（含控制桿）左右等比例縮放
    func curve(edge: Float) -> ProfileCurve {
        let scale = edge / max(anchors.first?.point.x ?? edge, 1e-4)
        let scaled = anchors.map { anchor -> ProfileCurve.Anchor in
            var a = anchor
            a.point.x *= scale
            a.handleIn?.x *= scale
            a.handleOut?.x *= scale
            return a
        }
        return ProfileCurve(anchors: scaled, gap: Self.gap)
    }

    /// 新蓋子：微微隆起的圓頂（四分之一個橢圓），頂上一顆珠紐
    init(edge: Float) {
        let height = min(max(edge * 0.3, 0.01), 0.05)
        var rim = ProfileCurve.Anchor(edge, 0)
        rim.handleIn = .zero
        rim.handleOut = [0, height * 0.55]
        var top = ProfileCurve.Anchor(0, height)
        top.handleIn = [edge * 0.55, 0]
        top.handleOut = .zero
        anchors = [rim, top]
    }

    /// 從檔案讀來的蓋子要先檢查曲線，數值夾在合理範圍內
    func validated() -> Lid? {
        guard ProfileCurve(anchors: anchors, gap: Self.gap).isValid(heights: Self.topHeights),
              (anchors.first?.point.x ?? 0) > 1e-4 else { return nil }
        var lid = self
        lid.knobSize = min(max(knobSize, 0), 1)
        lid.knobHeight = min(max(knobHeight, 0), 1)
        return lid
    }
}

/// 蓋子和壺身怎麼合在一起：全部由壺身的口沿算出來（公尺；半徑都是外接圓半徑）。
/// 蓋子自己的座標：y = 0 是蓋子坐落的高度（seat），蓋緣直立的部分高 band，頂面曲線從 band 開始往上
struct LidFit: Equatable {
    /// 子口和壺壁之間留的縫（3D 列印出來也蓋得上）
    static let gap: Float = 0.001
    /// 嵌蓋：第二圈口沿在口沿下多深、往內縮多少
    static let insetDepth: Float = 0.005
    static let insetStep: Float = 0.002

    var edge: Float
    var seat: Float
    var band: Float
    /// 子口：伸進壺口的一圈短牆，外半徑、內半徑、往下伸多深
    var flangeOuter: Float
    var flangeInner: Float
    var flangeDepth: Float
    /// 嵌蓋才有：壺口內第二圈口沿（承口）的頂面高度與內半徑
    var ledgeY: Float?
    var ledgeInner: Float = 0
    /// 蓋子的厚度（頂面到底下的天花板）
    var thickness: Float

    var hasFlange: Bool { flangeInner > 0.002 && flangeOuter - flangeInner > 0.0005 }

    init(spec: VesselSpec, style: Lid.Style) {
        let height = spec.height
        let t = spec.wallThickness
        let outer = spec.radii[spec.radii.count - 1]
        let inner = spec.innerRadius(at: height)
        // 口沿是半圓，最高點比杯壁頂端高半個杯壁厚
        let rimTop = height + max(outer - inner, 0) / 2
        thickness = max(t, 0.003)
        switch style {
        case .overlay:
            edge = outer + 0.001
            seat = rimTop
            band = max(0.004, t)
            flangeDepth = min(0.012, height * 0.12)
            flangeOuter = spec.minInnerRadius(from: height - flangeDepth, to: height) - Self.gap
        case .inset:
            // 嵌蓋（照真的嵌蓋壺）：壺口內往下 5 mm、往內縮 2 mm 是第二圈口沿（承口），順著內壁往下。
            // 蓋子兩層：外圈剛好填滿壺口、蓋頂和口沿齊平，坐在承口上；內圈（子口）再往下伸進承口裡
            let y = height - Self.insetDepth
            let opening = spec.minInnerRadius(from: y, to: height)
            edge = max(opening - Self.gap, 0.004)
            seat = y
            band = rimTop - y
            ledgeY = y
            ledgeInner = max(opening - Self.insetStep, opening * 0.6)
            flangeDepth = min(0.006, height * 0.1)
            flangeOuter = min(ledgeInner, spec.minInnerRadius(from: y - flangeDepth, to: y)) - Self.gap
        }
        flangeInner = flangeOuter - thickness
    }
}

extension VesselSpec {
    /// 每一層內壁對外壁的縮放比例：內壁 = 外壁往內推一個杯壁厚度。
    /// 厚度垂直於陶壁量，所以斜的地方水平方向要推多一點（÷ cos 傾斜角）；內壁最小留外壁的 3 成
    var innerScales: [Float] {
        let layers = radii.count
        let dy = height / Float(layers - 1)
        return (0..<layers).map { i in
            let r = radii[i]
            let dr = radii[min(i + 1, layers - 1)] - radii[max(i - 1, 0)]
            let span = dy * Float(min(i + 1, layers - 1) - max(i - 1, 0))
            let slope = dr / max(span, 1e-6)
            let offset = wallThickness * min((1 + slope * slope).squareRoot(), 3)
            return max(r - offset, r * 0.3) / max(r, 1e-6)
        }
    }

    /// 高度 y 的內壁半徑（外接圓半徑，層與層之間線性內插）
    func innerRadius(at y: Float) -> Float {
        let scales = innerScales
        let position = min(max(y / height, 0), 1) * Float(radii.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, radii.count - 1)
        let a = radii[lower] * scales[lower], b = radii[upper] * scales[upper]
        return a + (b - a) * (position - Float(lower))
    }

    /// 一段高度之間最窄的內壁半徑（蓋子和子口要放得進去）
    func minInnerRadius(from y0: Float, to y1: Float) -> Float {
        (0...8).map { innerRadius(at: y0 + (y1 - y0) * Float($0) / 8) }.min() ?? innerRadius(at: y1)
    }
}
