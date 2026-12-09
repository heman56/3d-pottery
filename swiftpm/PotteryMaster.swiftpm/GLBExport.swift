import UIKit
import simd

/// 把陶器匯出成 glTF 二進位（.glb），可以直接拖進 Blender。
/// 單位公尺、Y 軸朝上、逆時針為正面，和畫面上的座標一致；外側、內壁、內底是三個材質（三個 primitive）。
/// 有蓋子時，蓋子是另一個物件（node「Lid」，蓋在壺口上），在 Blender 裡可以單獨移動；把手、壺嘴、高足、杯托也各是一個物件（node「Handle」「Spout」「Stem」「Saucer」）。
/// 材質對照：baseColor＝釉色×花紋貼圖，roughness／metallic 依質感，亮釉加 KHR_materials_clearcoat，
/// 發光用 emissive，拉坯紋是 normalTexture。
/// 玻璃用 alphaMode BLEND（一般檢視器看得到半透明），再加上 KHR_materials_transmission／ior／volume：
/// Blender 讀得懂這些，算圖時就是有折射的真玻璃（iPad 上的 RealityKit 做不到折射）。
/// 和畫面不一樣的地方：glTF 的 v 軸朝下（貼圖左上是原點），所以 v 要換成 1 - v；顏色因子要轉成線性色彩空間
@MainActor
enum GLBExport {
    struct Input {
        var spec: VesselSpec
        var glaze: PotteryModel.Glaze
        var pattern: PotteryModel.Pattern
        var finish: Finish
        var glass = GlassStyle()
        var lid: Lid?
        var handle: Handle?
        var handleCurve: ProfileCurve?
        var spout: Spout?
        var spoutCurve: ProfileCurve?
        /// 高足的輪廓（已接上壺身底部）；有高足時壺身和其他配件都往上墊高
        var stemCurve: ProfileCurve?
        /// 分段紋飾（有的話，壺身與高足用紋飾的貼圖；蓋子、把手、壺嘴用整面花紋的另一個材質）
        var decoration: DecorationSpec?
        /// 蓋子的分段紋飾（有的話，蓋子外面用自己的紋飾貼圖）
        var lidDecoration: DecorationSpec?
        /// 杯托：杯子（或高足）坐在盤心上，整件往上墊高 saucerSeat
        var saucer: Saucer?
        var saucerContact: Float = 0
        var saucerSeat: Float = 0
        var ridges: Bool
        var ridgeSeed: UInt32 = 0
        var photo: UIImage?
    }

    /// 依目前的作品準備匯出資料。App 的「匯出 .glb」和命令列工具（tools/cli）都用這裡，兩邊的結果才會一樣
    static func input(for model: PotteryModel) -> Input {
        Input(spec: model.spec, glaze: model.glaze, pattern: model.pattern,
              finish: model.finish, glass: model.glass, lid: model.lid,
              handle: model.handle, handleCurve: model.handleCurve,
              spout: model.spout, spoutCurve: model.spoutCurve, stemCurve: model.stemCurve,
              decoration: model.decoration, lidDecoration: model.lidDecoration,
              saucer: model.saucer, saucerContact: model.saucerContactRadius, saucerSeat: model.saucerSeat,
              ridges: model.ridges, ridgeSeed: model.ridgeSeed, photo: model.photo)
    }

    /// 彩繪玻璃的顏色貼圖：花紋的顏色，加上不透明度當 alpha（和畫面上的不透明度貼圖相同）
    static func stainedGlassImage(_ pattern: PotteryModel.Pattern, opacity: Float) -> CGImage? {
        guard let color = PotteryScene.patternImage(pattern), let mask = PotteryScene.stainedGlassMask(pattern, opacity: opacity) else { return nil }
        return withAlpha(color, mask: mask)
    }

    /// 顏色貼圖加上 alpha（mask 的亮度），尺寸照 mask
    static func withAlpha(_ color: CGImage, mask: CGImage) -> CGImage? {
        let width = mask.width, height = mask.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let maskContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data, let maskData = maskContext.data else { return nil }
        context.draw(color, in: CGRect(x: 0, y: 0, width: width, height: height))
        maskContext.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let alphas = maskData.bindMemory(to: UInt8.self, capacity: width * height)
        for i in 0..<(width * height) {
            let a = UInt16(alphas[i])
            // 這個 CGContext 存的是「預乘 alpha」的顏色：RGB 要先乘上 alpha
            for c in 0..<3 { pixels[4 * i + c] = UInt8(UInt16(pixels[4 * i + c]) * a / 255) }
            pixels[4 * i + 3] = UInt8(a)
        }
        return context.makeImage()
    }

    /// glTF 的金屬／粗糙度貼圖：G 是粗糙度、B 是金屬（R 不用）
    static func metalRoughImage(metallic: CGImage, roughness: CGImage) -> CGImage? {
        let width = metallic.width, height = metallic.height
        func gray(_ image: CGImage) -> [UInt8]? {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = context.data else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return Array(UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: width * height), count: width * height))
        }
        guard let metal = gray(metallic), let rough = gray(roughness) else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[4 * i + 1] = rough[i]
            pixels[4 * i + 2] = metal[i]
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func make(_ input: Input) -> Data? {
        let geometry = PotteryScene.makeGeometry(input.spec)
        var binary = BinaryBuilder()

        /// 一份網格 → glTF 的 primitive：頂點屬性大家共用，依材質把三角形分組，每組一個 primitive。
        /// SIMD3<Float> 在記憶體裡佔 16 位元組（有補位），glTF 要緊密的 12 位元組，所以先攤平成 Float
        /// layerMaterials：網格的第幾層用第幾號材質（壺嘴的第 2 層是深色的出水孔，不是內底）
        func primitives(of geometry: VesselGeometry, layerMaterials: [Int] = [0, 1, 2]) -> [[String: Any]] {
            func flat(_ values: [SIMD3<Float>]) -> [Float] { values.flatMap { [$0.x, $0.y, $0.z] } }
            let flippedUVs = geometry.uvs.flatMap { [$0.x, 1 - $0.y] }
            let positionAccessor = binary.addAccessor(flat(geometry.positions), type: "VEC3", target: 34962, bounds: true)
            let normalAccessor = binary.addAccessor(flat(geometry.normals), type: "VEC3", target: 34962)
            let uvAccessor = binary.addAccessor(flippedUVs, type: "VEC2", target: 34962)
            var result: [[String: Any]] = []
            for (layer, materialIndex) in layerMaterials.enumerated() {
                var indices: [UInt32] = []
                for face in 0..<geometry.faceMaterials.count where geometry.faceMaterials[face] == UInt32(layer) {
                    indices += geometry.indices[(3 * face)..<(3 * face + 3)]
                }
                guard !indices.isEmpty else { continue }
                let indexAccessor = binary.addAccessor(indices, type: "SCALAR", target: 34963)
                result.append([
                    "attributes": ["POSITION": positionAccessor, "NORMAL": normalAccessor, "TEXCOORD_0": uvAccessor],
                    "indices": indexAccessor,
                    "material": materialIndex,
                    "mode": 4,
                ])
            }
            return result
        }

        // 貼圖
        var images: [[String: Any]] = []
        func addImage(_ cgImage: CGImage?) -> Int? {
            guard let cgImage, let png = UIImage(cgImage: cgImage).pngData() else { return nil }
            images.append(["bufferView": binary.addBytes(png, target: nil), "mimeType": "image/png"])
            return images.count - 1
        }
        let usePhoto = input.pattern == .photo && input.photo != nil
        let isGlass = input.finish == .glass
        // 彩繪玻璃：程式畫的花紋把不透明度放進貼圖的 alpha（glTF 的 alpha = baseColorFactor 的 alpha × 貼圖的 alpha）
        let stained = isGlass && !usePhoto && !input.pattern.isTexture
        let colorImage = addImage(usePhoto ? input.photo.flatMap(PotteryScene.photoImage)
                                  : stained ? stainedGlassImage(input.pattern, opacity: input.glass.opacity)
                                  : PotteryScene.patternImage(input.pattern))
        let normalImage = input.ridges ? addImage(PotteryMaterial.ridgeNormalImage(seed: input.ridgeSeed)) : nil
        // textures: 0 = 顏色，1 = 法線（沒有的就不存在）
        var textures: [[String: Any]] = []
        var colorTexture: Int?, normalTexture: Int?
        if let colorImage { textures.append(["source": colorImage, "sampler": 0]); colorTexture = textures.count - 1 }
        if let normalImage { textures.append(["source": normalImage, "sampler": 0]); normalTexture = textures.count - 1 }

        // 分段紋飾：和畫面上同一張貼圖（玻璃時不透明度放進 alpha）；有描金時再加金屬／粗糙度貼圖
        func decorationTextures(_ decoration: DecorationSpec) -> (color: Int?, metalRough: Int?) {
            let usesPhoto = decoration.pattern == .photo && input.photo != nil
            let base: CGImage? = decoration.pattern == .plain ? nil
                : usesPhoto ? input.photo.flatMap(PotteryScene.photoImage)
                : decoration.pattern == .photo ? nil : PotteryScene.patternImage(decoration.pattern)
            guard let images = DecorationRenderer.render(decoration, base: base, baseTiled: usesPhoto || decoration.pattern.isTexture,
                                                         glassOpacity: isGlass ? input.glass.opacity : nil) else { return (nil, nil) }
            var result: (color: Int?, metalRough: Int?) = (nil, nil)
            let color = images.opacity.flatMap { withAlpha(images.color, mask: $0) } ?? images.color
            if let index = addImage(color) {
                textures.append(["source": index, "sampler": 0])
                result.color = textures.count - 1
            }
            if let metallic = images.metallic, let roughness = images.roughness,
               let index = addImage(metalRoughImage(metallic: metallic, roughness: roughness)) {
                textures.append(["source": index, "sampler": 0])
                result.metalRough = textures.count - 1
            }
            return result
        }
        var bodyTextures: (color: Int?, metalRough: Int?) = (nil, nil)
        if let decoration = input.decoration { bodyTextures = decorationTextures(decoration) }
        let decoratedTexture = bodyTextures.color, metalRoughTexture = bodyTextures.metalRough
        var lidTextures: (color: Int?, metalRough: Int?) = (nil, nil)
        if input.lid != nil, let decoration = input.lidDecoration { lidTextures = decorationTextures(decoration) }

        // 材質：0 外側、1 內壁、2 內底
        let glaze = input.glaze.color
        let outerColor = (usePhoto || input.pattern.isTexture) ? UIColor.white : glaze
        let interiorColor = isGlass ? ((usePhoto || input.pattern.isTexture) ? UIColor.white : glaze) : glaze.shaded(by: 0.5)
        var extensionsUsed: Set<String> = []
        /// textureAlpha：顏色貼圖的 alpha 就是不透明度（彩繪玻璃）；metalRough：描金的金屬／粗糙度貼圖
        func material(name: String, color: UIColor, finish: Finish, colorTexture: Int?, normalTexture: Int?,
                      textureAlpha: Bool? = nil, metalRough: Int? = nil) -> [String: Any] {
            let alphaInTexture = textureAlpha ?? stained
            let alpha = finish != .glass ? 1 : (colorTexture != nil && alphaInTexture ? 1 : Double(input.glass.opacity))
            var base: [String: Any] = ["baseColorFactor": linear(color, alpha: alpha)]
            if let colorTexture { base["baseColorTexture"] = ["index": colorTexture] }
            var roughness = 0.95, metallic = 0.0
            var result: [String: Any] = ["name": name]
            var extensions: [String: Any] = [:]
            switch finish {
            case .matte: break
            case .satin:
                roughness = 0.55
                extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 0.3, "clearcoatRoughnessFactor": 0.35]
            case .glossy:
                roughness = 0.35
                extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 1.0, "clearcoatRoughnessFactor": 0.06]
            case .enamel:
                roughness = 0.12
                extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 1.0, "clearcoatRoughnessFactor": 0.01]
            case .jade:
                // 玉質：Blender 讀得懂 KHR_materials_volume 與 transmission，但玉不是透明的；
                // 用 KHR_materials_diffuse_transmission 一般檢視器不支援，所以只給柔和的清漆，加一點同色自發光
                roughness = 0.4
                extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 0.6, "clearcoatRoughnessFactor": 0.18]
                result["emissiveFactor"] = linear(color, alpha: 1).prefix(3).map { $0 * 0.22 }
                if let colorTexture { result["emissiveTexture"] = ["index": colorTexture] }
            case .pearl:
                // 珠光：KHR_materials_iridescence（薄膜干涉的彩虹光）在 Blender 4.2 以後讀得到
                roughness = 0.3
                extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 1.0, "clearcoatRoughnessFactor": 0.12]
                extensions["KHR_materials_iridescence"] = ["iridescenceFactor": 0.6, "iridescenceIor": 1.3,
                                                           "iridescenceThicknessMinimum": 200, "iridescenceThicknessMaximum": 500]
                base["baseColorFactor"] = linear(color.lightened(by: 0.25), alpha: alpha)
            case .metallic:
                roughness = 0.28; metallic = 1
            case .brushedMetal:
                roughness = 0.55; metallic = 1
            case .glass:
                roughness = input.glass.frosted ? 0.5 : 0.03
                result["alphaMode"] = "BLEND"
                result["doubleSided"] = true
                if !input.glass.frosted {
                    extensions["KHR_materials_clearcoat"] = ["clearcoatFactor": 1.0, "clearcoatRoughnessFactor": 0.03]
                }
                extensions["KHR_materials_transmission"] = ["transmissionFactor": Double(1 - input.glass.opacity)]
                extensions["KHR_materials_ior"] = ["ior": 1.5]
                extensions["KHR_materials_volume"] = ["thicknessFactor": Double(input.spec.wallThickness)]
            case .glow:
                roughness = 0.6
                result["emissiveFactor"] = Array(linear(color, alpha: 1).prefix(3))
                if let colorTexture { result["emissiveTexture"] = ["index": colorTexture] }
                extensions["KHR_materials_emissive_strength"] = ["emissiveStrength": 2.0]
            }
            if let metalRough, finish != .glass, !finish.isMetal {
                // 貼圖裡描金的地方金屬是 1、粗糙度比較低；其餘照這種質感
                base["metallicRoughnessTexture"] = ["index": metalRough]
                metallic = 1
            }
            base["roughnessFactor"] = roughness
            base["metallicFactor"] = metallic
            result["pbrMetallicRoughness"] = base
            if let normalTexture { result["normalTexture"] = ["index": normalTexture] }
            if !extensions.isEmpty {
                result["extensions"] = extensions
                extensionsUsed.formUnion(extensions.keys)
            }
            return result
        }
        var materials: [[String: Any]] = [
            material(name: "Glaze", color: outerColor, finish: input.finish, colorTexture: colorTexture, normalTexture: normalTexture),
            material(name: "Interior", color: interiorColor, finish: isGlass ? .glass : .matte, colorTexture: nil, normalTexture: isGlass ? nil : normalTexture),
            material(name: "InteriorFloor", color: interiorColor, finish: isGlass ? .glass : .matte, colorTexture: nil, normalTexture: nil),
            // 3：壺嘴的出水孔與管子深處（深色）
            material(name: "SpoutHole", color: glaze.shaded(by: 0.12), finish: .matte, colorTexture: nil, normalTexture: nil),
        ] + (decoratedTexture == nil ? [] : [
            // 4：有分段紋飾時，蓋子、把手、壺嘴用整面花紋（0 號材質換成壺身與高足的紋飾）
            material(name: "Parts", color: outerColor, finish: input.finish, colorTexture: colorTexture, normalTexture: normalTexture),
        ])
        if let decoratedTexture {
            materials[0] = material(name: "Glaze", color: .white, finish: input.finish, colorTexture: decoratedTexture,
                                    normalTexture: normalTexture, textureAlpha: isGlass, metalRough: metalRoughTexture)
        }
        let parts = decoratedTexture == nil ? 0 : 4
        // 蓋子有自己的紋飾：再加一個材質給蓋子外面
        var lidMaterial = parts
        if let lidColor = lidTextures.color {
            materials.append(material(name: "LidGlaze", color: .white, finish: input.finish, colorTexture: lidColor,
                                      normalTexture: normalTexture, textureAlpha: isGlass, metalRough: lidTextures.metalRough))
            lidMaterial = materials.count - 1
        }

        // 壺身；有蓋子就再加一個物件，蓋在壺口上（蓋子外面用 0 號材質、底下用 1 號，和壺身成套）
        // 有高足時，壺身和蓋子、把手、壺嘴都坐在高足上面（往上移高足的高度）
        let seat = Double(input.saucer == nil ? 0 : input.saucerSeat)
        let base = seat + Double(input.stemCurve?.height ?? 0)
        var meshes: [[String: Any]] = [["name": "Pottery", "primitives": primitives(of: geometry)]]
        var nodes: [[String: Any]] = [["name": "Pottery", "mesh": 0, "translation": [0, base, 0]]]
        if let lid = input.lid {
            let made = PotteryScene.makeLidGeometry(lid, spec: input.spec, decorated: lidTextures.color != nil)
            meshes.append(["name": "Lid", "primitives": primitives(of: made.geometry, layerMaterials: [lidMaterial, 1, 2])])
            nodes.append(["name": "Lid", "mesh": meshes.count - 1, "translation": [0, base + Double(made.fit.seat), 0]])
        }
        if let handle = input.handle, let curve = input.handleCurve {
            meshes.append(["name": "Handle", "primitives": primitives(of: PotteryScene.makeHandleGeometry(handle, curve: curve, spec: input.spec),
                                                                       layerMaterials: [parts])])
            nodes.append(["name": "Handle", "mesh": meshes.count - 1, "translation": [0, base, 0]])
        }
        if let spout = input.spout, let curve = input.spoutCurve {
            let made = PotteryScene.makeSpoutGeometry(spout, curve: curve, spec: input.spec, holes: !isGlass)
            meshes.append(["name": "Spout", "primitives": primitives(of: made, layerMaterials: [parts, 1, 3])])
            nodes.append(["name": "Spout", "mesh": meshes.count - 1, "translation": [0, base, 0]])
        }
        if let curve = input.stemCurve {
            meshes.append(["name": "Stem", "primitives": primitives(of: PotteryScene.makeStemGeometry(curve, spec: input.spec))])
            nodes.append(["name": "Stem", "mesh": meshes.count - 1, "translation": [0, seat, 0]])
        }
        if let saucer = input.saucer {
            let geometry = PotteryScene.makeSaucerGeometry(saucer, cupRadius: input.saucerContact, wall: input.spec.wallThickness,
                                                           sides: input.spec.sides)
            meshes.append(["name": "Saucer", "primitives": primitives(of: geometry, layerMaterials: [parts])])
            nodes.append(["name": "Saucer", "mesh": meshes.count - 1])
        }

        var root: [String: Any] = [
            "asset": ["version": "2.0", "generator": "製陶大師"],
            "scene": 0,
            "scenes": [["nodes": Array(nodes.indices)]],
            "nodes": nodes,
            "meshes": meshes,
            "materials": materials,
            "accessors": binary.accessors,
            "bufferViews": binary.bufferViews,
            "buffers": [["byteLength": binary.data.count]],
        ]
        if !images.isEmpty {
            root["images"] = images
            root["textures"] = textures
            // 10497 = REPEAT：照片拼貼的 UV 超過 0…1，要重複
            root["samplers"] = [["magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497]]
        }
        if !extensionsUsed.isEmpty { root["extensionsUsed"] = extensionsUsed.sorted() }

        guard var json = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return nil }
        while json.count % 4 != 0 { json.append(0x20) }
        var bin = binary.data
        while bin.count % 4 != 0 { bin.append(0) }

        var out = Data()
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        append(0x4654_6C67)                                   // "glTF"
        append(2)
        append(UInt32(12 + 8 + json.count + 8 + bin.count))
        append(UInt32(json.count)); append(0x4E4F_534A); out.append(json)   // JSON
        append(UInt32(bin.count)); append(0x004E_4942); out.append(bin)     // BIN
        return out
    }

    /// sRGB 的 UIColor → glTF 用的線性色彩 [r, g, b, a]
    private static func linear(_ color: UIColor, alpha: CGFloat) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func convert(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return [convert(r), convert(g), convert(b), Double(alpha)]
    }
}

/// 組 glb 的二進位區塊：每塊資料 4 位元組對齊，記下 bufferView 與 accessor 的 JSON
private struct BinaryBuilder {
    var data = Data()
    var bufferViews: [[String: Any]] = []
    var accessors: [[String: Any]] = []

    mutating func addBytes(_ bytes: Data, target: Int?) -> Int {
        while data.count % 4 != 0 { data.append(0) }
        var view: [String: Any] = ["buffer": 0, "byteOffset": data.count, "byteLength": bytes.count]
        if let target { view["target"] = target }
        data.append(bytes)
        bufferViews.append(view)
        return bufferViews.count - 1
    }

    /// values 是攤平的數值（Float 或 UInt32）；type 決定幾個一組
    mutating func addAccessor<T>(_ values: [T], type: String, target: Int, bounds: Bool = false) -> Int {
        let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3][type] ?? 1
        let bytes = values.withUnsafeBytes { Data($0) }
        let view = addBytes(bytes, target: target)
        var accessor: [String: Any] = ["bufferView": view, "componentType": T.self == UInt32.self ? 5125 : 5126,
                                       "count": values.count / components, "type": type]
        if bounds, let floats = values as? [Float], components == 3, floats.count >= 3 {
            var low = [floats[0], floats[1], floats[2]], high = low
            for i in stride(from: 0, to: floats.count, by: 3) {
                for k in 0..<3 { low[k] = min(low[k], floats[i + k]); high[k] = max(high[k], floats[i + k]) }
            }
            accessor["min"] = low
            accessor["max"] = high
        }
        accessors.append(accessor)
        return accessors.count - 1
    }
}
