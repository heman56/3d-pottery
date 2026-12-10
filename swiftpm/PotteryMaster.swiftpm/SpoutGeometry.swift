import Foundation
import simd

/// 壺嘴的網格：中空、由粗漸細的管子，嘴口是圓弧的唇；壺身內側畫出水孔。
/// 三層材質：0 外面（上釉，和壺身一樣）、1 管子裡面（和壺的內側一樣）、2 深色（出水孔、管子深處）
extension PotteryScene {
    static func makeSpoutGeometry(_ spout: Spout, curve: ProfileCurve, spec: VesselSpec, holes drawHoles: Bool) -> VesselGeometry {
        var samples: [SIMD2<Float>] = []
        for segment in curve.segments {
            for k in 0...24 where !(k == 0 && !samples.isEmpty) {
                samples.append(segment.point(at: Float(k) / 24))
            }
        }
        guard samples.count >= 2 else { return .empty }
        let d = Spout.direction
        let up = SIMD3<Float>(0, 1, 0)
        let planeNormal = simd_normalize(simd_cross(d, up))
        var path = samples.map { d * $0.x + up * $0.y }
        // 根部先彎成順著壺面法線插進去（alignEnds），根部那一圈才平行於壺面
        alignEnds(&path, radius: spout.baseRadius * 1.25, start: true, end: false, spec: spec)
        // 根部順著切線往壺裡多伸一段，粗的壺嘴斜斜接上去時，下緣也碰得到壺壁（伸進去的部分會被藏進杯壁）
        let embed = spec.wallThickness + spout.baseRadius
        path.insert(path[0] + simd_normalize(path[0] - path[1]) * embed, at: 0)

        var distance: [Float] = [0]
        for j in 1..<path.count { distance.append(distance[j - 1] + simd_distance(path[j], path[j - 1])) }
        let baseDistance = distance[1]
        let length = max(distance[distance.count - 1] - baseDistance, 1e-6)
        let wall = Spout.wall(spec)
        let zone = 2 * spout.baseRadius
        /// 外徑：從根部到嘴口漸細；根部附近稍微變粗，像手工黏上去的
        func outerRadius(_ j: Int) -> Float {
            let along = max(0, distance[j] - baseDistance)
            let f = along / length
            let r = spout.tipRadius + (spout.baseRadius - spout.tipRadius) * pow(1 - f, 1.3)
            return r * (1 + 0.25 * pow(max(0, 1 - along / zone), 2))
        }
        func innerRadius(_ j: Int) -> Float { max(outerRadius(j) - wall, 0.0015) }

        let frames: [(t: SIMD3<Float>, n: SIMD3<Float>, b: SIMD3<Float>)] = path.indices.map { j in
            var t = path[min(j + 1, path.count - 1)] - path[max(j - 1, 0)]
            t = simd_length(t) > 1e-9 ? simd_normalize(t) : [0, 1, 0]
            var n = simd_cross(planeNormal, t)
            n = simd_length(n) > 1e-9 ? simd_normalize(n) : [1, 0, 0]
            return (t, n, simd_cross(t, n))
        }
        let sides = 24
        func radial(_ j: Int, _ k: Int) -> SIMD3<Float> {
            let phi = 2 * Float.pi * Float(k) / Float(sides)
            return frames[j].n * cos(phi) + frames[j].b * sin(phi)
        }

        /// 管子裡面從哪裡開始：整圈都已經在壺身外面的第一個位置。那裡封一片深色的底，
        /// 從嘴口往裡看是黑黑的，不會看到壺身的外壁
        var start = path.count - 2
        for j in 1..<(path.count - 1) {
            let outside = (0..<12).allSatisfy { k in
                let p = path[j] + radial(j, k * 2) * innerRadius(j)
                let horizontal = SIMD2<Float>(p.x, p.z)
                let r = simd_length(horizontal)
                guard p.y <= spec.height + spec.wallThickness, r > 1e-6 else { return true }
                return r > spec.surfaceDistance(at: p.y, direction: [p.x / r, 0, p.z / r]) + 0.0005
            }
            if outside { start = j; break }
        }

        var mesh = MeshBuilder()
        /// 一根管子：inward 為 true 時法線朝管子中心（管子的裡面）
        func tube(from first: Int, radius: (Int) -> Float, inward: Bool) {
            let base = mesh.geometry.positions.count
            for j in first..<path.count {
                for k in 0...sides {
                    let r = radial(j, k)
                    mesh.vertex(path[j] + r * radius(j), normal: inward ? -r : r, tangent: frames[j].t,
                                uv: [Float(k) / Float(sides), distance[j] / distance[distance.count - 1]])
                }
            }
            let ring = sides + 1
            for j in 0..<(path.count - 1 - first) {
                for k in 0..<sides {
                    let p = base + j * ring + k, q = p + 1, r = q + ring, s = p + ring
                    let facing = mesh.geometry.normals[p] + mesh.geometry.normals[r]
                    mesh.triangle(p, q, r, facing: facing)
                    mesh.triangle(p, r, s, facing: facing)
                }
            }
        }

        mesh.material = 0
        let outerStart = mesh.geometry.positions.count
        tube(from: 0, radius: outerRadius, inward: false)
        // 根部貼合壺面：第 0 圈（順著切線多伸進去的點）改成從接點那一圈逐點找到壺面，接合線落在壺面上，
        // 粗的壺嘴斜斜接上去、或接在圓鼓的凸面上，下緣也不會露在壺身外面
        conformEnd(&mesh.geometry, endRing: outerStart, attachRing: outerStart + sides + 1, count: sides + 1,
                   axis: path[0] - path[1], reach: 5 * spout.baseRadius + embed, fallback: embed, spec: spec)
        // 嘴口：外壁和內壁之間一道半圓的唇
        let e = path.count - 1
        let ro = outerRadius(e), ri = innerRadius(e)
        let middle = (ro + ri) / 2, half = (ro - ri) / 2
        let lipSteps = 8
        let lipStart = mesh.geometry.positions.count
        for i in 0...lipSteps {
            let psi = Float.pi * Float(i) / Float(lipSteps)
            for k in 0...sides {
                let r = radial(e, k)
                let normal = r * cos(psi) + frames[e].t * sin(psi)
                mesh.vertex(path[e] + r * (middle + half * cos(psi)) + frames[e].t * (half * sin(psi)),
                            normal: normal, tangent: simd_cross(frames[e].t, r), uv: [Float(k) / Float(sides), 1])
            }
        }
        for i in 0..<lipSteps {
            for k in 0..<sides {
                let p = lipStart + i * (sides + 1) + k, q = p + 1, r = q + sides + 1, s = p + sides + 1
                let facing = mesh.geometry.normals[p] + mesh.geometry.normals[r]
                mesh.triangle(p, q, r, facing: facing)
                mesh.triangle(p, r, s, facing: facing)
            }
        }

        mesh.material = 1
        tube(from: start, radius: innerRadius, inward: true)

        if drawHoles {
            // 管子深處封起來（深色）
            mesh.material = 2
            let center = mesh.geometry.positions.count
            let facing = frames[start].t
            mesh.vertex(path[start], normal: facing, tangent: frames[start].n, uv: [0.5, 0.5])
            for k in 0...sides {
                mesh.vertex(path[start] + radial(start, k) * innerRadius(start), normal: facing, tangent: frames[start].n, uv: [0.5, 0.5])
            }
            for k in 0..<sides { mesh.triangle(center, center + 1 + k, center + 2 + k, facing: facing) }
        }

        hideInsideWall(&mesh.geometry, spec: spec)

        if drawHoles {
            mesh.material = 2
            addWaterHoles(spout, curve: curve, spec: spec, into: &mesh)
        }
        return mesh.geometry
    }

    /// 出水孔：壺身內壁上、壺嘴根部的位置，畫一個大孔或一群小孔（深色的圓片，貼著內壁）
    private static func addWaterHoles(_ spout: Spout, curve: ProfileCurve, spec: VesselSpec, into mesh: inout MeshBuilder) {
        guard let base = curve.anchors.first?.point else { return }
        let area = max(spout.baseRadius - Spout.wall(spec), 0.002) * 0.85
        let lowest = spec.floorHeight + area + 0.001
        let yc = min(max(base.y, lowest), max(spec.height - area - 0.002, lowest))
        let outline = spec.sides > 0 ? makeColumns(sides: spec.sides).map(\.unit) : nil
        let scales = spec.innerScales

        /// 內壁上、方位角 angle（從 +X 量）、高度 y 的點，往壺裡退 0.5 mm；還有朝向壺裡的法線
        func onWall(angle: Float, y: Float) -> (p: SIMD3<Float>, n: SIMD3<Float>) {
            let direction = SIMD3<Float>(cos(angle), 0, -sin(angle))
            let position = min(max(y / spec.height, 0), 1) * Float(spec.radii.count - 1)
            let lower = Int(position), upper = min(lower + 1, spec.radii.count - 1)
            let f = position - Float(lower)
            let inner = spec.radii[lower] * scales[lower] * (1 - f) + spec.radii[upper] * scales[upper] * f
            let theta = spec.twist * min(max(y / spec.height, 0), 1)
            let x = direction.x, z = -direction.z
            let local = SIMD2<Float>(x * cos(theta) + z * sin(theta), -x * sin(theta) + z * cos(theta))
            let r = inner * outlineScale(sides: spec.sides, direction: local, outline: outline) - 0.0005
            return (direction * r + [0, y, 0], -direction)
        }
        let wallDistance = max(simd_length(SIMD2<Float>(onWall(angle: 0, y: yc).p.x, onWall(angle: 0, y: yc).p.z)), 0.005)

        /// 一個圓孔：中心在內壁上偏 (u 水平、v 垂直) 的位置，半徑 radius
        func hole(u: Float, v: Float, radius: Float) {
            let steps = 14
            let center = onWall(angle: u / wallDistance, y: yc + v)
            let first = mesh.geometry.positions.count
            mesh.vertex(center.p, normal: center.n, tangent: [0, 1, 0], uv: [0.5, 0.5])
            for k in 0...steps {
                let phi = 2 * Float.pi * Float(k) / Float(steps)
                let point = onWall(angle: (u + radius * cos(phi)) / wallDistance, y: yc + v + radius * sin(phi))
                mesh.vertex(point.p, normal: point.n, tangent: [0, 1, 0], uv: [0.5, 0.5])
            }
            for k in 0..<steps { mesh.triangle(first, first + 1 + k, first + 2 + k, facing: center.n) }
        }

        switch spout.holes {
        case .single:
            hole(u: 0, v: 0, radius: area * 0.8)
        case .mesh:
            // 蜂巢狀排列的小孔，都在 area 的圓裡面
            let r: Float = area > 0.006 ? 0.0013 : 0.001
            let dx = r * 3.2, dy = dx * 0.866
            let rows = Int(area / dy) + 1
            var count = 0
            for row in -rows...rows {
                let v = Float(row) * dy
                let offset: Float = row.isMultiple(of: 2) ? 0 : dx / 2
                let columns = Int(area / dx) + 1
                for column in -columns...columns {
                    let u = Float(column) * dx + offset
                    guard (u * u + v * v).squareRoot() + r <= area else { continue }
                    hole(u: u, v: v, radius: r)
                    count += 1
                }
            }
            if count == 0 { hole(u: 0, v: 0, radius: r) }
        }
    }
}
