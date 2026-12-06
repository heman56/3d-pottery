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
                  flareStart: attachedStart, flareEnd: attachedEnd, into: &mesh)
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

    /// 把手比杯壁粗，斜斜插進壺壁時，管子的側面和封口會穿出內壁、從壺裡看得到。
    /// 跑進壺裡面的頂點一律推回內壁外面一點點（藏在杯壁裡），從內側就看不到了
    private static func hideInsideWall(_ geometry: inout VesselGeometry, spec: VesselSpec) {
        let outline = spec.sides > 0 ? makeColumns(sides: spec.sides).map(\.unit) : nil
        let scales = spec.innerScales
        let margin = min(0.0008, spec.wallThickness * 0.2)
        let floor: Float = 0.012   // 內底的高度（底下是實心的）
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
    /// flare：那一端接在壺壁上，靠近接點的地方漸漸變粗（像手工黏上去的把手）；兩端用平面封起來
    private static func sweep(_ path: [SIMD3<Float>], along a: Float, across b: Float, planeNormal: SIMD3<Float>,
                              flareStart: Bool, flareEnd: Bool, into mesh: inout MeshBuilder) {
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
        for j in 0..<(path.count - 1) {
            for k in 0..<sides {
                let p = first + j * ring + k, q = p + 1, r = q + ring, s = p + ring
                let facing = mesh.geometry.normals[p] + mesh.geometry.normals[r]
                mesh.triangle(p, q, r, facing: facing)
                mesh.triangle(p, r, s, facing: facing)
            }
        }

        // 兩端的封口（藏在壺壁裡，玻璃看得穿時才不會看到開口）
        for (j, outward) in [(0, -frames[0].t), (path.count - 1, frames[path.count - 1].t)] {
            let center = mesh.geometry.positions.count
            mesh.vertex(path[j], normal: outward, tangent: frames[j].n, uv: [0.5, 0.5])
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
