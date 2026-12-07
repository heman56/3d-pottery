import Foundation
import simd

/// 組網格的小工具：頂點一筆一筆加；三角形的頂點順序依「想朝向的方向」自動決定（逆時針為正面）
struct MeshBuilder {
    var geometry = VesselGeometry.empty
    /// 接下來的三角形用哪個材質（0 外側、1 內側）
    var material: UInt32 = 0

    mutating func vertex(_ p: SIMD3<Float>, normal: SIMD3<Float>, tangent: SIMD3<Float>, uv: SIMD2<Float>) {
        geometry.positions.append(p)
        geometry.normals.append(normal)
        geometry.tangents.append(tangent)
        let b = simd_cross(normal, tangent)
        geometry.bitangents.append(simd_length(b) > 1e-9 ? simd_normalize(b) : [0, 1, 0])
        geometry.uvs.append(uv)
    }

    mutating func triangle(_ a: Int, _ b: Int, _ c: Int, facing n: SIMD3<Float>) {
        let pa = geometry.positions[a], pb = geometry.positions[b], pc = geometry.positions[c]
        if simd_dot(simd_cross(pb - pa, pc - pa), n) >= 0 {
            geometry.indices += [UInt32(a), UInt32(b), UInt32(c)]
        } else {
            geometry.indices += [UInt32(a), UInt32(c), UInt32(b)]
        }
        geometry.faceMaterials.append(material)
    }
}

/// 蓋子、紐、嵌蓋的承口：都是「一條輪廓繞轉軸轉一圈」（橋紐是一根彎成拱形的圓管）
extension PotteryScene {
    /// 蓋子的網格，加上它怎麼合（LidFit）和最高點的高度（從坐落處算起，用來移相機）。
    /// 座標：蓋子自己的 y = 0 在坐落處；面向方向、扭轉角度和口沿一致
    /// decorated：蓋子有分段紋飾。外面的 v 從蓋緣（0）沿表面量到蓋頂中心（1），紐取蓋頂的顏色
    static func makeLidGeometry(_ lid: Lid, spec: VesselSpec, decorated: Bool = false) -> (geometry: VesselGeometry, fit: LidFit, top: Float) {
        let tiles = decorated ? nil : spec.tiles
        let fit = LidFit(spec: spec, style: lid.style)
        let curve = lid.curve(edge: fit.edge)
        let edge = fit.edge, band = fit.band

        // 頂面曲線取樣（從蓋緣往中心、由下往上）
        var samples: [SIMD2<Float>] = []
        for segment in curve.segments {
            for k in 0...20 where !(k == 0 && !samples.isEmpty) {
                let p = segment.point(at: Float(k) / 20)
                samples.append([max(p.x, 0), p.y])
            }
        }
        let topY = band + curve.height
        let topRadius = samples.last?.x ?? 0
        let columns = makeColumns(sides: spec.sides)
        var mesh = MeshBuilder()

        /// 頂面上半徑 r 處的高度（橋紐的兩腳要插進蓋子裡）
        func surfaceHeight(_ r: Float) -> Float {
            if r <= topRadius { return topY }
            for j in stride(from: samples.count - 2, through: 0, by: -1) where samples[j].x >= r && samples[j + 1].x < r {
                let a = samples[j], b = samples[j + 1]
                let f = (r - a.x) / (b.x - a.x)
                return band + a.y + (b.y - a.y) * f
            }
            return band
        }

        // (1) 外面（上釉、有花紋）：直立的蓋緣 → 頂面 → 頂上的平面（頂端不在中心時）
        var outer: [[SIMD2<Float>]] = [[[edge, 0], [edge, band]], samples.map { [$0.x, $0.y + band] }]
        if topRadius > 0.0005 { outer.append([[topRadius, topY], [0, topY]]) }
        revolve(outer, columns: columns, twist: spec.twist, tiles: tiles, shift: spec.patternShift, into: &mesh)

        // (2) 紐：一律是圓的，和蓋子同一個材質
        let top = addKnob(lid, edge: edge, base: topY, surfaceHeight: surfaceHeight, twist: spec.twist,
                          pinnedV: decorated ? 0.999 : nil, into: &mesh)

        // (3) 底下（不上釉）：坐在口沿（或承口）上的一圈 → 子口 → 蓋子裡面的天花板
        mesh.material = 1
        var under: [[SIMD2<Float>]] = []
        if fit.hasFlange {
            let fo = fit.flangeOuter, fi = fit.flangeInner, depth = fit.flangeDepth
            under.append([[fo, 0], [edge, 0]])
            under.append([[fo, -depth], [fo, 0]])
            under.append([[fi, -depth], [fo, -depth]])
            // 天花板：頂面往下一個蓋子厚度，超出子口的部分貼著子口的內側
            var ceiling: [SIMD2<Float>] = samples.reversed().map { [min($0.x, fi), max($0.y + band - fit.thickness, 0)] }
            if topRadius > 0.0005 { ceiling.insert([0, ceiling[0].y], at: 0) }
            under.append(ceiling)
            under.append([[fi, ceiling[ceiling.count - 1].y], [fi, -depth]])
        } else {
            under.append([[0, 0], [edge, 0]])
        }
        revolve(under, columns: columns, twist: spec.twist, tiles: tiles, shift: spec.patternShift, into: &mesh)
        return (mesh.geometry, fit, top)
    }

    /// 紐。回傳紐的最高點（蓋子座標）
    /// pinnedV：有值時紐的 v 都是這個值（蓋子有紋飾時，紐和蓋頂同一個顏色，不會把紋飾整圈印在紐上）
    private static func addKnob(_ lid: Lid, edge: Float, base topY: Float, surfaceHeight: (Float) -> Float,
                                twist: Float, pinnedV: Float? = nil, into mesh: inout MeshBuilder) -> Float {
        // 把 v 固定住：arcV 的起點放在很遠的地方，紐本身的長度相對就小到可以忽略
        let pin: (start: Float, total: Float)? = pinnedV.map { (start: $0 * 1_000_000, total: Float(1_000_000)) }
        let radius = min(max(edge * (0.10 + 0.22 * lid.knobSize), 0.005), 0.045)
        let tall = lid.knobHeight
        let base = topY - 0.002   // 稍微插進蓋子裡，接縫才不會露出來
        let circle = makeColumns(sides: 0)
        switch lid.knob {
        case .none:
            return topY

        case .ball:
            // 珠紐：短短的頸，上面一顆圓珠
            let neck = radius * 0.5
            let stem = radius * (0.15 + 0.9 * tall)
            let center = base + stem + (radius * radius - neck * neck).squareRoot()
            let start = -acos(neck / radius)
            let arc: [SIMD2<Float>] = (0...16).map { k in
                let a = start + (Float.pi / 2 - start) * Float(k) / 16
                return [radius * cos(a), center + radius * sin(a)]
            }
            revolve([[[neck, base], [neck, base + stem]], arc], columns: circle, twist: 0, tiles: nil, arcV: pin, into: &mesh)
            return center + radius

        case .post:
            // 柱紐：底部微微外擴的短圓柱，頂端圓弧收邊
            let r = radius * 0.75
            let height = radius * (0.8 + 2.2 * tall)
            let fillet = r * 0.35
            let flare = min(height * 0.2, 0.004)
            var body: [SIMD2<Float>] = [[r, base + flare], [r, base + height - fillet]]
            for k in 1...8 {
                let a = Float.pi / 2 * Float(k) / 8
                body.append([r - fillet + fillet * cos(a), base + height - fillet + fillet * sin(a)])
            }
            body.append([0, base + height])
            revolve([[[r * 1.2, base], [r, base + flare]], body], columns: circle, twist: 0, tiles: nil, arcV: pin, into: &mesh)
            return base + height

        case .bridge:
            // 橋紐：一根圓管彎成拱形，兩腳插進蓋子；方向跟著口沿的扭轉角度
            let halfSpan = min(radius * 1.6, edge * 0.8)
            let tube = max(0.0025, radius * 0.3)
            let foot = surfaceHeight(halfSpan) - tube * 0.6
            let crown = topY + radius * (1.0 + 2.2 * tall)
            let along = SIMD3<Float>(cos(twist), 0, -sin(twist))
            let path: [SIMD3<Float>] = (0...24).map { k in
                let phi = Float.pi * Float(k) / 24
                return along * (-halfSpan * cos(phi)) + SIMD3<Float>(0, foot + (crown - foot) * sin(phi), 0)
            }
            self.tube(path, radius: tube, binormal: SIMD3<Float>(sin(twist), 0, cos(twist)), pinnedV: pinnedV, into: &mesh)
            return crown + tube
        }
    }

    /// 嵌蓋的承口：壺口內往下一點的一圈小平台，蓋子坐在上面（屬於內壁）
    static func makeLedge(_ spec: VesselSpec) -> VesselGeometry? {
        let fit = LidFit(spec: spec, style: .inset)
        guard let y = fit.ledgeY, y > 0.01 else { return nil }
        let inner = fit.ledgeInner
        // 第二圈口沿順著內壁往下：平台 → 往下一段直壁 → 慢慢收回內壁（和內壁重疊一點點，才不會有縫）
        let drop = min(0.006, y * 0.3), taper = min(0.010, y * 0.4)
        let wallTop = spec.innerRadius(at: y) + 0.0005
        let wallBottom = spec.innerRadius(at: max(y - drop - taper, 0)) + 0.0005
        var mesh = MeshBuilder()
        mesh.material = 1
        revolve([[[wallTop, y], [inner, y]], [[inner, y], [inner, y - drop]], [[inner, y - drop], [wallBottom, y - drop - taper]]],
                columns: makeColumns(sides: spec.sides), twist: spec.twist * y / spec.height, tiles: nil, into: &mesh)
        return mesh.geometry
    }

    /// 把幾段折線（x = 外接圓半徑、y = 高度，公尺）繞轉軸轉一圈，做成曲面。
    /// 法線在折線前進方向的右手邊：往上走的外壁朝外、往中心走的頂面朝上、往下走的內壁朝軸心。
    /// 每一段各自算法線，段與段之間是尖角。v 依整條折線的長度從 0 到 1。
    /// arcV：有值（而且不是照片拼貼）時，v = (start + 沿折線走過的長度) / total。
    /// 高足和壺身用同一把尺（整件從杯腳沿著表面量到口沿是 0 到 1），花紋和分段紋飾才接得起來
    static func revolve(_ pieces: [[SIMD2<Float>]], columns: [Column], twist: Float, tiles: TileSpec?, shift: Float = 0,
                        arcV: (start: Float, total: Float)? = nil, into mesh: inout MeshBuilder) {
        let strips = (0..<(columns.count - 1)).filter { columns[$0].segment == columns[$0 + 1].segment }
        let cosT = cos(twist), sinT = sin(twist)
        /// 局部的 (x, y) → 世界的 (x, 0, -y)，含扭轉（和陶壁的 point() 相同）
        func world(_ v: SIMD2<Float>) -> SIMD3<Float> {
            [v.x * cosT - v.y * sinT, 0, -(v.x * sinT + v.y * cosT)]
        }
        struct Frame { var direction: SIMD3<Float>; var outward: SIMD3<Float>; var around: SIMD3<Float>; var cosine: Float; var u: Float }
        let frames: [Frame] = columns.indices.map { c in
            let previous = c > 0 && columns[c - 1].segment == columns[c].segment ? c - 1 : c
            let next = c < columns.count - 1 && columns[c + 1].segment == columns[c].segment ? c + 1 : c
            let unit = columns[c].unit
            let a = columns[next].unit - columns[previous].unit
            // 輪廓在這一欄的水平外法線（多邊形的平面上垂直於邊）
            var h = simd_length(a) > 1e-9 ? simd_normalize(SIMD2<Float>(a.y, -a.x)) : SIMD2<Float>(1, 0)
            if simd_dot(h, unit) < 0 { h = -h }
            let u = tiles.map { (columns[c].t + shift) * Float($0.around) } ?? columns[c].patternU + shift
            return Frame(direction: world(unit), outward: world(h),
                         around: simd_length(a) > 1e-9 ? simd_normalize(world(a)) : [1, 0, 0],
                         cosine: simd_dot(h, unit), u: u)
        }

        // 去掉連續重複的點（夾在子口內側時會出現）
        let cleaned: [[SIMD2<Float>]] = pieces.map { piece in
            var result: [SIMD2<Float>] = []
            for p in piece where result.last.map({ simd_distance($0, p) > 1e-6 }) ?? true { result.append(p) }
            return result
        }
        let lengths = cleaned.map { piece in zip(piece, piece.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) } }
        let total = max(lengths.reduce(0, +), 1e-6)
        let vScale = Float(tiles?.up ?? 1)
        var travelled: Float = 0
        let ring = frames.count

        for (index, piece) in cleaned.enumerated() {
            defer { travelled += lengths[index] }
            guard piece.count >= 2 else { continue }
            let first = mesh.geometry.positions.count
            let m = piece.count
            var along: Float = 0
            for i in 0..<m {
                if i > 0 { along += simd_distance(piece[i], piece[i - 1]) }
                let d = piece[min(i + 1, m - 1)] - piece[max(i - 1, 0)]
                let n2 = simd_length(d) > 1e-9 ? simd_normalize(SIMD2<Float>(d.y, -d.x)) : SIMD2<Float>(0, 1)
                let v: Float
                if tiles == nil, let arcV, arcV.total > 0 {
                    v = (arcV.start + travelled + along) / arcV.total
                } else {
                    v = (travelled + along) / total * vScale
                }
                for f in frames {
                    let p = f.direction * piece[i].x + SIMD3<Float>(0, piece[i].y, 0)
                    let n = f.outward * n2.x + SIMD3<Float>(0, n2.y * f.cosine, 0)
                    mesh.vertex(p, normal: simd_length(n) > 1e-9 ? simd_normalize(n) : [0, 1, 0], tangent: f.around, uv: [f.u, v])
                }
            }
            for i in 0..<(m - 1) {
                for c0 in strips {
                    let a = first + i * ring + c0, b = a + 1, c = b + ring, d = a + ring
                    let facing = mesh.geometry.normals[a] + mesh.geometry.normals[d]
                    mesh.triangle(a, b, c, facing: facing)
                    mesh.triangle(a, c, d, facing: facing)
                }
            }
        }
    }

    /// 沿著一條路徑的圓管。binormal：和路徑所在平面垂直的方向
    static func tube(_ path: [SIMD3<Float>], radius: Float, binormal: SIMD3<Float>, pinnedV: Float? = nil, into mesh: inout MeshBuilder) {
        guard path.count >= 2 else { return }
        let sides = 16
        let first = mesh.geometry.positions.count
        for j in path.indices {
            let t = simd_normalize(path[min(j + 1, path.count - 1)] - path[max(j - 1, 0)])
            let n = simd_normalize(simd_cross(binormal, t))
            let b = simd_cross(t, n)
            for k in 0...sides {
                let phi = 2 * Float.pi * Float(k) / Float(sides)
                let direction = n * cos(phi) + b * sin(phi)
                mesh.vertex(path[j] + direction * radius, normal: direction, tangent: t,
                            uv: [Float(k) / Float(sides), pinnedV ?? Float(j) / Float(path.count - 1)])
            }
        }
        let ring = sides + 1
        for j in 0..<(path.count - 1) {
            for k in 0..<sides {
                let a = first + j * ring + k, b = a + 1, c = b + ring, d = a + ring
                let facing = mesh.geometry.normals[a] + mesh.geometry.normals[c]
                mesh.triangle(a, b, c, facing: facing)
                mesh.triangle(a, c, d, facing: facing)
            }
        }
    }
}
