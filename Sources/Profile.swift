import Foundation
import simd

/// 陶器右半邊的輪廓曲線：錨點由下往上排，每兩個錨點之間是一段「三次貝氏曲線」。
/// 座標都是公尺：x 是離轉軸的距離（半徑），y 是高度。
///
/// 每段曲線用 4 個點決定（和 Path.addCurve 一樣）：
///   起點 = 下面的錨點、控制點 1 = 起點 + 起點的「出」控制桿、
///   控制點 2 = 終點 + 終點的「入」控制桿、終點 = 上面的錨點
struct ProfileCurve: Codable, Equatable {
    var anchors: [Anchor]
    /// 相鄰兩個錨點至少差多高（公尺）。壺身用 minGap；蓋子很矮，用比較小的值
    var gap: Float = ProfileCurve.minGap

    /// 存檔只存錨點（gap 不存，讀回來用預設值）
    enum CodingKeys: String, CodingKey { case anchors }

    struct Anchor: Codable, Equatable {
        /// 錨點的位置：x 半徑、y 高度
        var point: SIMD2<Float>
        /// 控制桿（從錨點指向控制點的向量）。兩根都是 nil 代表「圓滑」：程式依前後的錨點自動算
        var handleIn: SIMD2<Float>?
        var handleOut: SIMD2<Float>?
        /// 尖角：兩根控制桿各自獨立；不是尖角時，拉一根另一根會轉到正對面，曲線保持圓滑
        var corner = false

        init(_ x: Float, _ y: Float) {
            point = [x, y]
        }

        var isAuto: Bool { handleIn == nil || handleOut == nil }
    }

    /// 一段三次貝氏曲線的 4 個點
    struct Segment {
        var p0, p1, p2, p3: SIMD2<Float>

        func point(at t: Float) -> SIMD2<Float> {
            let u = 1 - t
            return u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3
        }
    }

    static let minAnchors = 2
    static let maxAnchors = 10
    /// 相鄰兩個錨點至少差這麼高（公尺），曲線才不會擠成一團
    static let minGap: Float = 0.012

    var count: Int { anchors.count }

    /// 陶器的高度 = 最頂的錨點的高度
    var height: Float { anchors.last?.point.y ?? 0 }

    // MARK: 控制桿

    /// 自動（圓滑）的控制桿：切線方向是「前一點 → 後一點」，長度是到相鄰錨點距離的 1/3。
    /// 最底和最頂的錨點只有一邊有鄰居，用「拋物線端點」的算法：切線 = 2 × 弦 − 鄰點的切線
    private func autoHandles(_ i: Int) -> (in: SIMD2<Float>, out: SIMD2<Float>) {
        let p = anchors.map(\.point)
        let n = p.count
        guard n >= 2 else { return (.zero, .zero) }
        if n == 2 {
            let chord = (p[1] - p[0]) / 3
            return i == 0 ? (.zero, chord) : (-chord, .zero)
        }
        func interiorDirection(_ k: Int) -> SIMD2<Float> { simd_normalize(p[k + 1] - p[k - 1]) }
        switch i {
        case 0:
            let chord = p[1] - p[0]
            var m = 2 * chord - interiorDirection(1) * simd_length(chord)
            m.y = max(m.y, 0)
            return (.zero, m / 3)
        case n - 1:
            let chord = p[n - 1] - p[n - 2]
            var m = 2 * chord - interiorDirection(n - 2) * simd_length(chord)
            m.y = max(m.y, 0)
            return (-m / 3, .zero)
        default:
            let direction = interiorDirection(i)
            return (-direction * simd_length(p[i] - p[i - 1]) / 3, direction * simd_length(p[i + 1] - p[i]) / 3)
        }
    }

    /// 錨點 i 現在的兩根控制桿（還沒做高度限制）
    func handles(_ i: Int) -> (in: SIMD2<Float>, out: SIMD2<Float>) {
        let a = anchors[i]
        if let handleIn = a.handleIn, let handleOut = a.handleOut { return (handleIn, handleOut) }
        return autoHandles(i)
    }

    /// 每一段曲線的 4 個點。
    /// 限制：同一段裡 4 個點的高度要由下往上排（y0 ≤ y1 ≤ y2 ≤ y3），曲線就保證一路往上、不會往回彎，
    /// 每個高度剛好一個半徑。兩根控制桿加起來太高時，把它們等比例縮短（方向不變，圓滑處仍然圓滑）
    var segments: [Segment] {
        guard count >= 2 else { return [] }
        return (0..<count - 1).map { i in
            let a = anchors[i].point, b = anchors[i + 1].point
            var out = handles(i).out, inn = handles(i + 1).in
            out.y = max(out.y, 0)
            inn.y = min(inn.y, 0)
            let span = b.y - a.y
            let used = out.y - inn.y
            if used > span, used > 0 {
                let scale = span / used
                out *= scale
                inn *= scale
            }
            return Segment(p0: a, p1: a + out, p2: b + inn, p3: b)
        }
    }

    /// 畫在畫面上的控制點位置（套用過高度限制，和真正做出來的形狀一致）
    func controlPoints(_ i: Int) -> (in: SIMD2<Float>?, out: SIMD2<Float>?) {
        let s = segments
        return (i > 0 ? s[i - 1].p2 : nil, i < count - 1 ? s[i].p1 : nil)
    }

    // MARK: 取樣成每一層的半徑

    /// 沿著曲線取很多點，再算出每一層高度上的半徑（線性內插）
    func radii(layers: Int, minRadius: Float, maxRadius: Float) -> [Float] {
        var points: [SIMD2<Float>] = []
        for segment in segments {
            let steps = 64
            for k in 0...steps where !(k == 0 && !points.isEmpty) {
                points.append(segment.point(at: Float(k) / Float(steps)))
            }
        }
        guard points.count >= 2 else { return Array(repeating: minRadius, count: layers) }
        var result: [Float] = []
        var j = 0
        for i in 0..<layers {
            let y = height * Float(i) / Float(layers - 1)
            while j < points.count - 2 && points[j + 1].y < y { j += 1 }
            let a = points[j], b = points[j + 1]
            let f = b.y > a.y ? min(max((y - a.y) / (b.y - a.y), 0), 1) : 0
            let r = a.x + (b.x - a.x) * f
            result.append(min(max(r, minRadius), maxRadius))
        }
        return result
    }

    // MARK: 編輯

    /// 拖曳錨點：高度夾在上下兩個錨點之間。最底的錨點貼著轉盤（高度 0）；
    /// 最頂的錨點決定陶器的高度，可以在 topHeights 的範圍內上下拉
    mutating func moveAnchor(_ i: Int, to target: SIMD2<Float>, minRadius: Float, maxRadius: Float, topHeights: ClosedRange<Float>) {
        var p = target
        p.x = min(max(p.x, minRadius), maxRadius)
        if i == 0 {
            p.y = 0
        } else if i == count - 1 {
            let lowest = max(topHeights.lowerBound, anchors[i - 1].point.y + gap)
            p.y = min(max(p.y, lowest), topHeights.upperBound)
        } else {
            p.y = min(max(p.y, anchors[i - 1].point.y + gap), anchors[i + 1].point.y - gap)
        }
        anchors[i].point = p
    }

    /// 拖曳控制點（target 是控制點要去的位置）。圓滑的錨點第一次被拉時，先把自動算的控制桿固定下來
    mutating func moveHandle(_ i: Int, outgoing: Bool, to target: SIMD2<Float>) {
        let current = handles(i)
        var handleIn = current.in, handleOut = current.out
        let anchor = anchors[i].point
        var target = target
        target.x = max(target.x, 0)
        var vector = target - anchor
        if outgoing {
            let above = i < count - 1 ? anchors[i + 1].point.y - anchor.y : 0
            vector.y = min(max(vector.y, 0), above)
            handleOut = vector
            if !anchors[i].corner, simd_length(vector) > 1e-5 {
                handleIn = -simd_normalize(vector) * simd_length(handleIn)
            }
        } else {
            let below = i > 0 ? anchor.y - anchors[i - 1].point.y : 0
            vector.y = max(min(vector.y, 0), -below)
            handleIn = vector
            if !anchors[i].corner, simd_length(vector) > 1e-5 {
                handleOut = -simd_normalize(vector) * simd_length(handleOut)
            }
        }
        anchors[i].handleIn = handleIn
        anchors[i].handleOut = handleOut
    }

    /// 改回「圓滑」：控制桿交給程式自動算
    mutating func makeAuto(_ i: Int) {
        anchors[i].handleIn = nil
        anchors[i].handleOut = nil
        anchors[i].corner = false
    }

    /// 改成「尖角」：控制桿各指向相鄰錨點的 1/3 處（相鄰的兩段變成直線），之後兩根可以分開拉
    mutating func makeCorner(_ i: Int) {
        let p = anchors[i].point
        anchors[i].handleIn = i > 0 ? (anchors[i - 1].point - p) / 3 : .zero
        anchors[i].handleOut = i < count - 1 ? (anchors[i + 1].point - p) / 3 : .zero
        anchors[i].corner = true
    }

    /// 把錨點 i 目前的控制桿（含高度限制）固定下來，之後鄰居改變時它不會跟著變
    private mutating func freeze(_ i: Int) {
        let control = controlPoints(i)
        let p = anchors[i].point
        anchors[i].handleIn = control.in.map { $0 - p } ?? .zero
        anchors[i].handleOut = control.out.map { $0 - p } ?? .zero
    }

    /// 在第 k 段的 t 處加一個錨點。用 de Casteljau 演算法把一段切成兩段，形狀完全不變。
    /// 回傳新錨點的索引；太靠近上下的錨點、或錨點已經太多就不加
    mutating func insert(segment k: Int, t: Float) -> Int? {
        guard count < Self.maxAnchors, k >= 0, k < count - 1 else { return nil }
        let s = segments[k]
        let p01 = mix(s.p0, s.p1, t: t), p12 = mix(s.p1, s.p2, t: t), p23 = mix(s.p2, s.p3, t: t)
        let p012 = mix(p01, p12, t: t), p123 = mix(p12, p23, t: t)
        let p = mix(p012, p123, t: t)
        guard p.y - s.p0.y >= gap, s.p3.y - p.y >= gap else { return nil }

        // 相鄰兩個錨點的控制桿要固定下來；最底、最頂的自動控制桿還會看隔一個的鄰居，也一起固定
        freeze(k)
        freeze(k + 1)
        if k == 1 && anchors[0].isAuto { freeze(0) }
        if k + 2 == count - 1 && anchors[count - 1].isAuto { freeze(count - 1) }
        anchors[k].handleOut = p01 - s.p0
        anchors[k + 1].handleIn = p23 - s.p3
        var anchor = Anchor(p.x, p.y)
        anchor.handleIn = p012 - p
        anchor.handleOut = p123 - p
        anchors.insert(anchor, at: k + 1)
        return k + 1
    }

    /// 刪除錨點（最底和最頂的不能刪）
    mutating func remove(_ i: Int) {
        guard i > 0, i < count - 1, count > Self.minAnchors else { return }
        anchors.remove(at: i)
    }

    /// 檔案裡讀來的曲線要先檢查：點數對、由下往上排、從 0 開始、最頂的高度在允許的範圍內
    func isValid(heights: ClosedRange<Float>) -> Bool {
        guard count >= Self.minAnchors, count <= Self.maxAnchors,
              abs(anchors[0].point.y) < 1e-4, heights.contains(height) else { return false }
        for i in 1..<count where anchors[i].point.y <= anchors[i - 1].point.y { return false }
        return anchors.allSatisfy { $0.point.x.isFinite && $0.point.y.isFinite }
    }

    // MARK: 從手捏的形狀換成曲線

    /// 用 Ramer–Douglas–Peucker 演算法挑出最能代表形狀的幾個轉折點當錨點（控制桿自動算），
    /// 是近似：曲線和原本手捏的形狀會有一點點差別
    static func fit(radii: [Float], height: Float) -> ProfileCurve {
        let n = radii.count
        let points = (0..<n).map { SIMD2<Float>(radii[$0], height * Float($0) / Float(n - 1)) }
        var tolerance: Float = 0.006
        var keep = simplify(points, tolerance: tolerance)
        while keep.count > maxAnchors - 1 {
            tolerance *= 1.5
            keep = simplify(points, tolerance: tolerance)
        }
        // 直直的泥團只會剩上下兩點：在中間補一個，才有地方可以拉
        if keep.count == 2 { keep.insert(n / 2, at: 1) }
        return ProfileCurve(anchors: keep.map { Anchor(points[$0].x, points[$0].y) })
    }

    /// 回傳保留下來的點的索引（由小到大，一定包含頭尾）
    private static func simplify(_ points: [SIMD2<Float>], tolerance: Float) -> [Int] {
        var keep: Set<Int> = [0, points.count - 1]
        func recurse(_ first: Int, _ last: Int) {
            guard last > first + 1 else { return }
            let a = points[first], b = points[last]
            let ab = b - a
            let length = max(simd_length(ab), 1e-6)
            var farthest = first, maxDistance: Float = 0
            for i in first + 1..<last {
                let ap = points[i] - a
                let distance = abs(ab.x * ap.y - ab.y * ap.x) / length
                if distance > maxDistance { maxDistance = distance; farthest = i }
            }
            // 相鄰錨點至少要隔一點高度
            let gapOK = points[farthest].y - a.y >= minGap && b.y - points[farthest].y >= minGap
            if maxDistance > tolerance && gapOK {
                keep.insert(farthest)
                recurse(first, farthest)
                recurse(farthest, last)
            }
        }
        recurse(0, points.count - 1)
        return keep.sorted()
    }
}
