import Foundation
import simd

/// 把手的網格：一根沿著貝氏曲線彎曲的管子（截面圓或扁），兩端稍微變粗、插進壺壁
extension PotteryScene {
    /// 底面輪廓（外接圓半徑 1）沿著局部方向 direction 走出去，碰到輪廓時離中心多遠。圓形永遠是 1
    /// outline：事先算好的輪廓點（同一次要算很多方向時傳進來，省得每次重算）
    nonisolated static func outlineScale(sides: Int, direction: SIMD2<Float>, outline precomputed: [SIMD2<Float>]? = nil) -> Float {
        guard sides > 0, simd_length(direction) > 1e-6 else { return 1 }
        let u = simd_normalize(direction)
        let outline = precomputed ?? makeColumns(sides: sides).map(\.unit)
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }
        var best: Float = 0
        for (p, q) in zip(outline, outline.dropFirst()) {
            let e = q - p
            let denominator = cross(u, e)
            guard abs(denominator) > 1e-9 else { continue }
            let t = cross(p, e) / denominator
            let s = cross(p, u) / denominator
            if s >= -1e-4, s <= 1 + 1e-4, t > best { best = t }
        }
        return best > 0 ? best : 1
    }

    /// 把手的網格（陶器座標）。curve 是已經貼好壺身的曲線（Handle.resolved）
    static func makeHandleGeometry(_ handle: Handle, curve: ProfileCurve, spec: VesselSpec) -> VesselGeometry {
        var samples: [SIMD2<Float>] = []
        for segment in curve.segments {
            for k in 0...24 where !(k == 0 && !samples.isEmpty) {
                samples.append(segment.point(at: Float(k) / 24))
            }
        }
        guard samples.count >= 2 else { return .empty }
        let up = SIMD3<Float>(0, 1, 0)
        let sizes = handle.halfSizes
        var mesh = MeshBuilder()

        /// 平面上的一條路徑（s, y）→ 陶器座標，沿著 direction 那個方向的平面
        func addPath(_ points: [SIMD2<Float>], direction d: SIMD3<Float>, attachedStart: Bool, attachedEnd: Bool) {
            var path = points.map { d * $0.x + up * $0.y }
            // 根部順著壺面法線插進去（末端截面才平行於壺面，再由 sweep 逐點貼合）
            alignEnds(&path, radius: max(sizes.along, sizes.across) * 1.35, start: attachedStart, end: attachedEnd, spec: spec)
            // 接進壺壁：兩端順著切線往裡面多伸一點（杯壁厚度的一半多一點），看起來是黏上去的
            let embed = spec.wallThickness * 0.6 + sizes.along * 0.3
            if attachedStart, path.count >= 2 {
                path.insert(path[0] + simd_normalize(path[0] - path[1]) * embed, at: 0)
            }
            if attachedEnd, path.count >= 2 {
                let n = path.count
                path.append(path[n - 1] + simd_normalize(path[n - 1] - path[n - 2]) * embed)
            }
            sweep(path, along: sizes.along, across: sizes.across, planeNormal: simd_normalize(simd_cross(d, up)),
                  flareStart: attachedStart, flareEnd: attachedEnd, spec: spec, into: &mesh)
        }

        let d = handle.direction
        switch handle.kind {
        case .side:
            addPath(samples, direction: d, attachedStart: true, attachedEnd: true)
        case .ears:
            // 右邊一個，左邊是它的鏡像（在對面的方向）
            addPath(samples, direction: d, attachedStart: true, attachedEnd: true)
            addPath(samples, direction: -d, attachedStart: true, attachedEnd: true)
        case .bail:
            // 存的是背面的一半（肩 → 頂），正面那一半鏡像過去，接成一整道拱
            let full = samples + samples.dropLast().reversed().map { SIMD2<Float>(-$0.x, $0.y) }
            addPath(full, direction: d, attachedStart: true, attachedEnd: true)
        }
        hideInsideWall(&mesh.geometry, spec: spec)
        return mesh.geometry
    }

    /// 壺身外壁在 p 這個高度、這個方向上的法線（往外）。從 surfaceDistance 在上下各一點的差算出斜率
    nonisolated static func surfaceNormal(at p: SIMD3<Float>, spec: VesselSpec) -> SIMD3<Float> {
        let horizontal = SIMD2<Float>(p.x, p.z)
        let r = simd_length(horizontal)
        let radial: SIMD3<Float> = r > 1e-6 ? [p.x / r, 0, p.z / r] : [1, 0, 0]
        let h: Float = 0.001
        let y0 = min(max(p.y - h, 0), spec.height), y1 = min(max(p.y + h, 0), spec.height)
        guard y1 > y0 else { return radial }
        let slope = (spec.surfaceDistance(at: y1, direction: radial) - spec.surfaceDistance(at: y0, direction: radial)) / (y1 - y0)
        return simd_normalize(radial - SIMD3<Float>(0, 1, 0) * slope)
    }

    /// 順著法線插進壺身：接點附近一小段（截面半徑的 2.5 倍，最多全長的四成）改成一段貝氏曲線，
    /// 從接點沿著壺面法線出發，再接回原本的路徑和方向（像手工把壺嘴、把手的根部彎過來正對壺壁黏上去）。
    /// 斜斜插進去時，截面圓有一側要走很遠才碰得到壺面（拖出一片裙擺，或乾脆露在外面）；
    /// 方向對了之後再由 conformEnd 處理壺面的曲度。原本就順著法線的路徑幾乎不會變。
    nonisolated static func alignEnds(_ path: inout [SIMD3<Float>], radius: Float, start: Bool, end: Bool, spec: VesselSpec) {
        func bend(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
            let n = points.count
            guard n >= 3 else { return points }
            var distance: [Float] = [0]
            for j in 1..<n { distance.append(distance[j - 1] + simd_distance(points[j], points[j - 1])) }
            let length = min(radius * 4, distance[n - 1] * 0.35)
            guard length > 1e-5, let m = distance.firstIndex(where: { $0 >= length }), m >= 1, m < n - 1 else { return points }
            let normal = surfaceNormal(at: points[0], spec: spec)
            let leaving = simd_normalize(points[1] - points[0])
            guard simd_dot(normal, leaving) < cos(Float.pi / 36) else { return points }   // 差不到 5 度就不動
            // 不完全轉到法線（轉四分之三），彎得比較緩，剩下的角度由 conformEnd 逐點貼合處理
            let start = simd_normalize(leaving * 0.25 + normal * 0.75)
            let target = points[m]
            let tangent = simd_normalize(points[m + 1] - points[m - 1])
            let arm = simd_distance(points[0], target) / 3
            let b0 = points[0], b1 = b0 + start * arm, b2 = target - tangent * arm, b3 = target
            var out = points
            for k in 0...m {
                let t = Float(k) / Float(m), u = 1 - t
                out[k] = b0 * (u * u * u) + b1 * (3 * u * u * t) + b2 * (3 * u * t * t) + b3 * (t * t * t)
            }
            return out
        }
        if start { path = bend(path) }
        if end { path = Array(bend(path.reversed()).reversed()) }
    }

    /// 末端貼合壺面：管子斜斜插進壺身、或接在圓鼓的凸面上時，垂直於管子的截面圓有一側離壺面比較遠，
    /// 只沿中心線往裡伸固定長度，那一側會露在壺身外面。這裡讓接點那一圈（attachRing）的每個頂點
    /// 各自沿著 axis（指向壺裡）找到碰到外壁的位置，再往裡多插 depth，放到末端那一圈（endRing）；
    /// 接合線就剛好落在壺面上。碰不到壺面（太靠近口沿、底部，或幾乎平貼著壺面）時，退回固定長度 fallback。
    nonisolated static func conformEnd(_ geometry: inout VesselGeometry, endRing: Int, attachRing: Int, count: Int,
                                       axis: SIMD3<Float>, reach: Float, fallback: Float, spec: VesselSpec) {
        guard simd_length(axis) > 1e-6 else { return }
        let axis = simd_normalize(axis)
        let depth = min(spec.wallThickness * 0.5, 0.0015)
        /// 在壺身外壁裡面（杯壁或壺裡）嗎？口沿以上、底面以下都算外面
        func inside(_ p: SIMD3<Float>) -> Bool {
            guard p.y > 0.0005, p.y < spec.height else { return false }
            let r = simd_length(SIMD2<Float>(p.x, p.z))
            guard r > 1e-6 else { return true }
            return r < spec.surfaceDistance(at: p.y, direction: [p.x / r, 0, p.z / r])
        }
        let steps = 32
        for k in 0..<count {
            let q = geometry.positions[attachRing + k]
            var target = q + axis * fallback
            if inside(q) {
                target = q + axis * depth
            } else {
                // 往裡走，找到第一個在壺面裡面的位置，再用二分法夾出壺面
                var outsideT: Float = 0
                for step in 1...steps {
                    let t = reach * Float(step) / Float(steps)
                    if inside(q + axis * t) {
                        var lo = outsideT, hi = t
                        for _ in 0..<14 {
                            let mid = (lo + hi) / 2
                            if inside(q + axis * mid) { hi = mid } else { lo = mid }
                        }
                        target = q + axis * (hi + depth)
                        break
                    }
                    outsideT = t
                }
            }
            geometry.positions[endRing + k] = target
        }
    }

    /// 把手比杯壁粗，斜斜插進壺壁時，管子的側面和封口會穿出內壁、從壺裡看得到。
    /// 跑進壺裡面的頂點一律推回內壁外面一點點（藏在杯壁裡），從內側就看不到了
    static func hideInsideWall(_ geometry: inout VesselGeometry, spec: VesselSpec) {
        let outline = spec.sides > 0 ? makeColumns(sides: spec.sides).map(\.unit) : nil
        let scales = spec.innerScales
        let margin = min(0.0008, spec.wallThickness * 0.2)
        let floor = spec.floorHeight   // 內底的高度（底下是實心的）
        for i in geometry.positions.indices {
            let p = geometry.positions[i]
            // 口沿的半圓比杯壁頂端高一點：接得很靠近口沿時，從上面也不能看到穿出來的部分
            guard p.y > floor, p.y < spec.height + spec.wallThickness else { continue }
            let distance = simd_length(SIMD2<Float>(p.x, p.z))
            guard distance > 1e-6 else { continue }
            // 這個高度、這個方向的內壁離轉軸多遠（和 surfaceDistance 一樣的換算，只是用內壁）
            let position = min(max(p.y / spec.height, 0), 1) * Float(spec.radii.count - 1)
            let lower = Int(position), upper = min(lower + 1, spec.radii.count - 1)
            let f = position - Float(lower)
            let innerRadius = spec.radii[lower] * scales[lower] * (1 - f) + spec.radii[upper] * scales[upper] * f
            let theta = spec.twist * min(p.y / spec.height, 1)
            let x = p.x / distance, z = -p.z / distance
            let local = SIMD2<Float>(x * cos(theta) + z * sin(theta), -x * sin(theta) + z * cos(theta))
            let inner = innerRadius * outlineScale(sides: spec.sides, direction: local, outline: outline)
            if distance < inner + margin {
                let k = (inner + margin) / distance
                geometry.positions[i] = [p.x * k, p.y, p.z * k]
            }
        }
    }

    /// 沿路徑掃出一根管子。截面是橢圓：along 是在路徑平面內的半徑，across 是垂直於平面的半徑。
    /// flare：那一端接在壺壁上，靠近接點的地方漸漸變粗（像手工黏上去的把手），末端並且貼合壺面（conformEnd）；
    /// 兩端用平面封起來（藏在壺壁裡）
    private static func sweep(_ path: [SIMD3<Float>], along a: Float, across b: Float, planeNormal: SIMD3<Float>,
                              flareStart: Bool, flareEnd: Bool, spec: VesselSpec, into mesh: inout MeshBuilder) {
        guard path.count >= 2 else { return }
        let sides = 20
        // 沿路徑量的距離，用來決定兩端變粗的範圍
        var distance: [Float] = [0]
        for j in 1..<path.count { distance.append(distance[j - 1] + simd_distance(path[j], path[j - 1])) }
        let total = max(distance[distance.count - 1], 1e-6)
        let zone = 3 * max(a, b)
        func flare(_ j: Int) -> Float {
            var scale: Float = 1
            if flareStart { scale = max(scale, 1 + 0.35 * pow(max(0, 1 - distance[j] / zone), 2)) }
            if flareEnd { scale = max(scale, 1 + 0.35 * pow(max(0, 1 - (total - distance[j]) / zone), 2)) }
            return scale
        }

        let first = mesh.geometry.positions.count
        var frames: [(t: SIMD3<Float>, n: SIMD3<Float>, b: SIMD3<Float>)] = []
        for j in path.indices {
            var t = path[min(j + 1, path.count - 1)] - path[max(j - 1, 0)]
            t = simd_length(t) > 1e-9 ? simd_normalize(t) : [0, 1, 0]
            var n = simd_cross(planeNormal, t)
            n = simd_length(n) > 1e-9 ? simd_normalize(n) : [1, 0, 0]
            let binormal = simd_cross(t, n)
            frames.append((t, n, binormal))
            let scale = flare(j)
            for k in 0...sides {
                let phi = 2 * Float.pi * Float(k) / Float(sides)
                let offset = n * (a * scale * cos(phi)) + binormal * (b * scale * sin(phi))
                // 橢圓的法線：(cos φ / a, sin φ / b)
                let normal = simd_normalize(n * (cos(phi) / a) + binormal * (sin(phi) / b))
                mesh.vertex(path[j] + offset, normal: normal, tangent: t, uv: [Float(k) / Float(sides), distance[j] / total])
            }
        }
        let ring = sides + 1
        // 接在壺壁上的那端：第 0（或最後一）圈是順著切線多伸進去的點，改成從接點那一圈逐點貼合壺面
        let n = path.count
        if n >= 3 {
            let reach = 4 * max(a, b) + simd_distance(path[0], path[1])
            if flareStart {
                conformEnd(&mesh.geometry, endRing: first, attachRing: first + ring, count: ring,
                           axis: path[0] - path[1], reach: reach, fallback: simd_distance(path[0], path[1]), spec: spec)
            }
            if flareEnd {
                conformEnd(&mesh.geometry, endRing: first + (n - 1) * ring, attachRing: first + (n - 2) * ring, count: ring,
                           axis: path[n - 1] - path[n - 2], reach: 4 * max(a, b) + simd_distance(path[n - 1], path[n - 2]),
                           fallback: simd_distance(path[n - 1], path[n - 2]), spec: spec)
            }
        }
        for j in 0..<(path.count - 1) {
            for k in 0..<sides {
                let p = first + j * ring + k, q = p + 1, r = q + ring, s = p + ring
                let facing = mesh.geometry.normals[p] + mesh.geometry.normals[r]
                mesh.triangle(p, q, r, facing: facing)
                mesh.triangle(p, r, s, facing: facing)
            }
        }

        // 兩端的封口（藏在壺壁裡，玻璃看得穿時才不會看到開口）。末端貼合壺面之後那一圈不再是平的，
        // 封口的中心改用那一圈的平均位置，三角形才不會從壺面穿出來
        for (j, outward) in [(0, -frames[0].t), (path.count - 1, frames[path.count - 1].t)] {
            let center = mesh.geometry.positions.count
            var middle = SIMD3<Float>.zero
            for k in 0..<sides { middle += mesh.geometry.positions[first + j * ring + k] }
            mesh.vertex(middle / Float(sides), normal: outward, tangent: frames[j].n, uv: [0.5, 0.5])
            let rimStart = mesh.geometry.positions.count
            for k in 0...sides {
                mesh.vertex(mesh.geometry.positions[first + j * ring + k], normal: outward, tangent: frames[j].n, uv: [0.5, 0.5])
            }
            for k in 0..<sides {
                mesh.triangle(center, rimStart + k, rimStart + k + 1, facing: outward)
            }
        }
    }
}
