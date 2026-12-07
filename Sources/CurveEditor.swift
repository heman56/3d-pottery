import SwiftUI

/// 拉曲線時，手指抓住的東西：錨點，或錨點的一根控制桿
enum CurveTarget: Equatable {
    case anchor(Int)
    case handle(Int, outgoing: Bool)
}

/// 一次拖曳抓住了什麼。side：抓的是陶器右邊（1）還是左邊鏡像（-1）的點；
/// offset：手指和點的距離，拖曳時保持不變，點才不會一按下去就跳到手指底下
struct CurveGrab {
    var target: CurveTarget
    var side: Float
    var offset: CGSize
    var moved = false
}

/// 在螢幕上找手指碰到的錨點、控制點或曲線
@MainActor
enum CurveHitTest {
    /// 手指離點多近算碰到（點）。小朋友的手指粗，給大一點
    static let grabRadius: CGFloat = 32
    /// 點在曲線上多近算點到曲線（加錨點）
    static let curveRadius: CGFloat = 22

    /// 找最近的錨點或控制點。選到的錨點的控制點優先（它們常常和錨點靠得很近）
    /// offset：曲線座標的 y 要加多少才是陶器座標（拉蓋子時是蓋子抬起來的高度）
    /// planar：曲線在通過轉軸的平面上（把手）；sides：畫在右邊（1）、左邊鏡像（-1）或兩邊
    static func target(at location: CGPoint, curve: ProfileCurve, selected: Int?, offset: Float = 0, planar: Bool = false,
                       sides: [Float] = [1, -1], scene: PotteryScene) -> (target: CurveTarget, side: Float, screen: CGPoint)? {
        var best: (target: CurveTarget, side: Float, screen: CGPoint)?
        var bestDistance = grabRadius
        func consider(_ target: CurveTarget, _ p: SIMD2<Float>?, side: Float, bonus: CGFloat = 0) {
            guard let p, let screen = scene.screenPoint([p.x, p.y + offset], side: side, planar: planar) else { return }
            let distance = hypot(screen.x - location.x, screen.y - location.y) - bonus
            if distance < bestDistance {
                bestDistance = distance
                best = (target, side, screen)
            }
        }
        for side in sides {
            if let i = selected, curve.anchors.indices.contains(i) {
                let control = curve.controlPoints(i)
                consider(.handle(i, outgoing: false), control.in, side: side, bonus: 6)
                consider(.handle(i, outgoing: true), control.out, side: side, bonus: 6)
            }
            for (i, anchor) in curve.anchors.enumerated() {
                consider(.anchor(i), anchor.point, side: side)
            }
        }
        return best
    }

    /// 點到曲線的哪裡：回傳第幾段、段內的 t
    static func segment(at location: CGPoint, curve: ProfileCurve, offset: Float = 0, planar: Bool = false,
                        sides: [Float] = [1, -1], scene: PotteryScene) -> (segment: Int, t: Float)? {
        var best: (segment: Int, t: Float)?
        var bestDistance = curveRadius
        let steps = 40
        for side in sides {
            for (k, segment) in curve.segments.enumerated() {
                for step in 0...steps {
                    let t = Float(step) / Float(steps)
                    let p = segment.point(at: t)
                    guard let screen = scene.screenPoint([p.x, p.y + offset], side: side, planar: planar) else { continue }
                    let distance = hypot(screen.x - location.x, screen.y - location.y)
                    if distance < bestDistance {
                        bestDistance = distance
                        best = (k, t)
                    }
                }
            }
        }
        return best
    }
}

/// 疊在 3D 畫面上的曲線、錨點與控制桿。陶器左右兩邊都畫（左邊是鏡像），哪一邊都可以拉。
/// 相機在動、轉盤在轉，所以每一幀重畫；只負責畫，手勢由 ContentView 處理
struct CurveOverlay: View {
    let curve: ProfileCurve
    let selected: Int?
    let scene: PotteryScene
    /// 畫的是蓋子的曲線：每一幀加上蓋子目前抬起來的高度（蓋子正在往上移）
    var isLid = false
    /// 曲線座標的 y 再加多少才是畫面上的高度：有高足時壺身墊高了（拉高足本身的曲線時是 0）
    var base: Float = 0
    /// 把手：曲線在通過轉軸的平面上；側把只畫右邊
    var planar = false
    var sides: [Float] = [-1, 1]
    /// 壺嘴：口沿高度的虛線（三山齊），從口沿的左緣（-guideStart）畫到嘴口外面一點
    var guide: Float?
    var guideStart: Float = 0

    private static let ink = Color(red: 0.45, green: 0.25, blue: 0.12)
    private static let highlight = Color.orange

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, _ in
                _ = timeline.date   // 每一幀都重新投影（相機可能正在轉）
                if let guide { drawGuide(in: &context, height: guide) }
                for side in sides {
                    draw(in: &context, side: side)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// 三山齊的虛線：嘴口對齊口沿時變成橘色
    private func drawGuide(in context: inout GraphicsContext, height: Float) {
        guard let tip = curve.anchors.last?.point,
              let start = scene.screenPoint([-guideStart, height + base], side: 1, planar: planar),
              let end = scene.screenPoint([tip.x + 0.02, height + base], side: 1, planar: planar) else { return }
        let level = abs(tip.y - height) < 0.0005
        var line = Path()
        line.move(to: start)
        line.addLine(to: end)
        let color = level ? Self.highlight : Self.ink
        context.stroke(line, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8, 6]))
        let label = Text(level ? "三山齊 ✓" : "三山齊")
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(color)
        context.draw(label, at: CGPoint(x: end.x + 6, y: end.y), anchor: .leading)
    }

    private func draw(in context: inout GraphicsContext, side: Float) {
        let offset = (isLid ? scene.lidCurveOffset : 0) + base
        func screen(_ p: SIMD2<Float>) -> CGPoint? { scene.screenPoint([p.x, p.y + offset], side: side, planar: planar) }
        // 左邊是鏡像，淡一點，讓人知道主要是拉右邊
        context.opacity = side > 0 ? 1 : 0.55

        // (1) 曲線：每段取 24 個點連起來；先畫白邊再畫咖啡色，在什麼釉色上都看得清楚
        var path = Path()
        for segment in curve.segments {
            for step in 0...24 {
                guard let p = screen(segment.point(at: Float(step) / 24)) else { continue }
                if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(Self.ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

        // (2) 選到的錨點：畫兩根控制桿和控制點（小方塊）
        if let i = selected, curve.anchors.indices.contains(i),
           let anchor = screen(curve.anchors[i].point) {
            let control = curve.controlPoints(i)
            for handle in [control.in, control.out].compactMap({ $0 }) {
                guard let p = screen(handle) else { continue }
                var line = Path()
                line.move(to: anchor)
                line.addLine(to: p)
                context.stroke(line, with: .color(Self.highlight), lineWidth: 2)
                let square = Path(CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
                context.fill(square, with: .color(.white))
                context.stroke(square, with: .color(Self.highlight), lineWidth: 2.5)
            }
        }

        // (3) 錨點：圓圈；尖角畫成菱形；選到的塗橘色、大一點
        for (i, anchor) in curve.anchors.enumerated() {
            guard let p = screen(anchor.point) else { continue }
            let isSelected = i == selected
            let r: CGFloat = isSelected ? 12 : 9
            let shape: Path
            if anchor.corner {
                var diamond = Path()
                diamond.move(to: CGPoint(x: p.x, y: p.y - r * 1.2))
                diamond.addLine(to: CGPoint(x: p.x + r * 1.2, y: p.y))
                diamond.addLine(to: CGPoint(x: p.x, y: p.y + r * 1.2))
                diamond.addLine(to: CGPoint(x: p.x - r * 1.2, y: p.y))
                diamond.closeSubpath()
                shape = diamond
            } else {
                shape = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
            context.fill(shape, with: .color(isSelected ? Self.highlight : .white))
            context.stroke(shape, with: .color(Self.ink), lineWidth: 3)
        }
    }
}
