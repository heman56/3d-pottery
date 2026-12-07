import Foundation
import CoreGraphics
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

/// 分段紋飾的紋樣：二方連續（一個單位紋樣左右一直重複）與線條。
/// 單位紋樣是 Resources/Ornaments 裡的灰階 PNG（白色是圖案），由 tools/ornaments/make_ornaments.py 畫出來
enum Ornament: String, Codable, CaseIterable, Identifiable {
    case keyFret, ruyi, lotus, bananaLeaf, scrollVine, flowerScroll, lotusScroll, seaWaves, coins, beads, triangles, swags, clouds, lozenges, rope
    case lineSingle, lineDouble, lineThickThin, lineTriple, lineDots, lineDashes, lineWave, lineZigzag

    var id: Self { self }

    var title: String {
        switch self {
        case .keyFret: "回紋"
        case .ruyi: "如意雲頭"
        case .lotus: "蓮瓣"
        case .bananaLeaf: "蕉葉"
        case .scrollVine: "卷草"
        case .flowerScroll: "纏枝花"
        case .lotusScroll: "纏枝蓮"
        case .seaWaves: "海水"
        case .coins: "錢紋"
        case .beads: "聯珠"
        case .triangles: "山形"
        case .swags: "瓔珞"
        case .clouds: "雲紋"
        case .lozenges: "菱格"
        case .rope: "繩紋"
        case .lineSingle: "單線"
        case .lineDouble: "雙線"
        case .lineThickThin: "粗細線"
        case .lineTriple: "三線"
        case .lineDots: "點線"
        case .lineDashes: "虛線"
        case .lineWave: "波浪線"
        case .lineZigzag: "鋸齒線"
        }
    }

    /// 圖檔名（不含 .png）
    var file: String {
        switch self {
        case .keyFret: "ornament-key-fret"
        case .ruyi: "ornament-ruyi"
        case .lotus: "ornament-lotus"
        case .bananaLeaf: "ornament-banana-leaf"
        case .scrollVine: "ornament-scroll-vine"
        case .flowerScroll: "ornament-flower-scroll"
        case .lotusScroll: "ornament-lotus-scroll"
        case .seaWaves: "ornament-sea-waves"
        case .coins: "ornament-coins"
        case .beads: "ornament-beads"
        case .triangles: "ornament-triangles"
        case .swags: "ornament-swags"
        case .clouds: "ornament-clouds"
        case .lozenges: "ornament-lozenges"
        case .rope: "ornament-rope"
        case .lineSingle: "ornament-line-single"
        case .lineDouble: "ornament-line-double"
        case .lineThickThin: "ornament-line-thick-thin"
        case .lineTriple: "ornament-line-triple"
        case .lineDots: "ornament-line-dots"
        case .lineDashes: "ornament-line-dashes"
        case .lineWave: "ornament-line-wave"
        case .lineZigzag: "ornament-line-zigzag"
        }
    }

    /// 單位紋樣的寬高比（和 make_ornaments.py 裡的寬度一致）。繞一圈重複幾次由它決定，紋樣才不會變形
    var aspect: Float {
        switch self {
        case .keyFret, .beads, .lineDots, .lineDashes: 1.0
        case .ruyi, .swags, .clouds: 1.2
        case .lotus: 0.7
        case .bananaLeaf: 0.6
        case .scrollVine: 1.4
        case .flowerScroll: 1.5
        case .lotusScroll: 1.1
        case .seaWaves, .coins, .lozenges, .lineZigzag: 0.8
        case .triangles: 0.9
        case .rope: 0.4
        case .lineSingle, .lineDouble, .lineThickThin, .lineTriple: 0.5
        case .lineWave: 1.6
        }
    }

    var isLine: Bool { rawValue.hasPrefix("line") }

    static var borders: [Ornament] { allCases.filter { !$0.isLine } }
    static var lines: [Ornament] { allCases.filter(\.isLine) }
}

/// 紋飾的顏色：青花、釉裡紅……「金」畫在釉上是金屬的（描金）；「同釉色」是釉色加深（和整面花紋一樣）
enum InkColor: String, Codable, CaseIterable, Identifiable {
    case cobalt, copperRed, black, gold, white, green, yellow, pink, glaze

    var id: Self { self }

    var title: String {
        switch self {
        case .cobalt: "青花"
        case .copperRed: "釉裡紅"
        case .black: "墨"
        case .gold: "描金"
        case .white: "粉白"
        case .green: "翠綠"
        case .yellow: "明黃"
        case .pink: "胭脂"
        case .glaze: "同釉色"
        }
    }

    /// 金是金屬：畫面上反光，匯出的 .glb 也是金屬
    var isMetal: Bool { self == .gold }

    func color(glaze: UIColor) -> UIColor {
        switch self {
        case .cobalt: UIColor(red: 0.12, green: 0.22, blue: 0.55, alpha: 1)
        case .copperRed: UIColor(red: 0.62, green: 0.12, blue: 0.13, alpha: 1)
        case .black: UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1)
        case .gold: UIColor(red: 0.86, green: 0.68, blue: 0.30, alpha: 1)
        case .white: UIColor(red: 0.97, green: 0.96, blue: 0.92, alpha: 1)
        case .green: UIColor(red: 0.16, green: 0.52, blue: 0.36, alpha: 1)
        case .yellow: UIColor(red: 0.93, green: 0.74, blue: 0.16, alpha: 1)
        case .pink: UIColor(red: 0.85, green: 0.45, blue: 0.55, alpha: 1)
        case .glaze: glaze.shaded(by: 0.62)
        }
    }
}

/// 一段紋飾：從 start 到 end（0 是杯腳或底部，1 是口沿，沿著外表面量），畫一種紋樣、一種顏色
struct Band: Codable, Equatable, Identifiable {
    var id = UUID()
    var ornament: Ornament
    var ink: InkColor = .cobalt
    var start: Float
    var end: Float
    /// 上下翻轉（如意雲頭在肩部朝下、在足部朝上）
    var flipped = false
    /// 疏密：-1…1，繞一圈的個數乘上 2 的這個次方（0 是依形狀自動算，紋樣不變形）
    var density: Float = 0

    /// id 只給畫面用（選到哪一段），不存檔，讀檔時重新產生
    enum CodingKeys: String, CodingKey { case ornament, ink, start, end, flipped, density }

    static let minWidth: Float = 0.008
    static let maxCount = 8

    var width: Float { end - start }

    func validated() -> Band {
        var b = self
        b.start = min(max(start.isFinite ? start : 0, 0), 1 - Self.minWidth)
        b.end = min(max(end.isFinite ? end : 1, b.start + Self.minWidth), 1)
        b.density = min(max(density.isFinite ? density : 0, -1), 1)
        return b
    }

    /// 一鍵套用的青花瓷常見配置：足部弦紋、下腹蓮瓣、肩部如意雲頭、口沿回紋
    static var blueAndWhite: [Band] {
        [
            Band(ornament: .lineDouble, start: 0.0, end: 0.025),
            Band(ornament: .lotus, start: 0.04, end: 0.19),
            Band(ornament: .lineSingle, start: 0.20, end: 0.21),
            Band(ornament: .lineSingle, start: 0.64, end: 0.65),
            Band(ornament: .ruyi, start: 0.66, end: 0.80, flipped: false),
            Band(ornament: .keyFret, start: 0.87, end: 0.95),
            Band(ornament: .lineThickThin, start: 0.965, end: 1.0),
        ]
    }

    /// 青花的蓋子：蓋緣雙線、蓋面一圈往蓋頂指的蓮瓣、紐下一道線
    static var blueAndWhiteLid: [Band] {
        [
            Band(ornament: .lineDouble, start: 0.0, end: 0.12),
            Band(ornament: .lotus, start: 0.2, end: 0.62),
            Band(ornament: .lineSingle, start: 0.8, end: 0.84),
        ]
    }

    /// 琺瑯彩的高腳杯：杯腳蕉葉、杯身纏枝花與聯珠、口沿描金
    static var enamel: [Band] {
        [
            Band(ornament: .lineSingle, ink: .gold, start: 0.0, end: 0.02),
            Band(ornament: .bananaLeaf, ink: .green, start: 0.03, end: 0.16),
            Band(ornament: .beads, ink: .gold, start: 0.30, end: 0.34),
            Band(ornament: .flowerScroll, ink: .copperRed, start: 0.45, end: 0.70),
            Band(ornament: .lotus, ink: .gold, start: 0.78, end: 0.93, flipped: true),
            Band(ornament: .lineSingle, ink: .gold, start: 0.97, end: 1.0),
        ]
    }
}

/// 一段紋飾實際要畫的樣子：紋樣、顏色、範圍、繞一圈重複幾次（依形狀算好）
struct ResolvedBand: Equatable, Sendable {
    var ornament: Ornament
    var ink: SIMD3<Float>
    var metal: Bool
    var start: Float
    var end: Float
    var flipped: Bool
    var repeats: Int
}

/// 有分段紋飾時，整面外側的貼圖怎麼畫：底（整面花紋、紋理或照片）＋一段段紋飾
struct DecorationSpec: Equatable, Sendable {
    var bands: [ResolvedBand]
    var pattern: PotteryModel.Pattern
    var glaze: SIMD3<Float>
    var tilesAround: Int
    var tilesUp: Int
}

/// 畫好的貼圖：顏色、金屬（描金的地方是 1；沒有描金就是 nil）、彩繪玻璃的不透明度（玻璃才有）
struct DecorationImages: @unchecked Sendable {
    var color: CGImage
    var metallic: CGImage?
    var roughness: CGImage?
    var opacity: CGImage?
}

enum DecorationRenderer {
    /// 貼圖大小：橫向繞一圈、縱向從杯腳到口沿
    static let width = 2048
    static let height = 2048

    /// 讀單位紋樣。Xcode 與 Swift Playgrounds 打包時可能把子資料夾攤平，兩種位置都找
    static func tile(_ ornament: Ornament) -> CGImage? {
        let url = Bundle.main.url(forResource: ornament.file, withExtension: "png", subdirectory: "Ornaments")
            ?? Bundle.main.url(forResource: ornament.file, withExtension: "png")
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 畫出整張貼圖。base：整面花紋（程式畫的花紋是白底灰圖、要乘上釉色；紋理或照片是 tiled，本身有顏色）。
    /// glassOpacity：玻璃的不透明度（有值才畫彩繪玻璃的不透明度貼圖：紋飾和花紋不透明，其餘是玻璃）
    static func render(_ spec: DecorationSpec, base: CGImage?, baseTiled: Bool, glassOpacity: Float?) -> DecorationImages? {
        let w = width, h = height
        let rgb = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        context.interpolationQuality = .high
        // (1) 底：釉色，乘上整面花紋；或是拼貼的紋理／照片
        context.setFillColor(red: CGFloat(spec.glaze.x), green: CGFloat(spec.glaze.y), blue: CGFloat(spec.glaze.z), alpha: 1)
        context.fill(full)
        if let base {
            if baseTiled {
                let around = max(spec.tilesAround, 1), up = max(spec.tilesUp, 1)
                let tw = CGFloat(w) / CGFloat(around), th = CGFloat(h) / CGFloat(up)
                for i in 0..<around {
                    for j in 0..<up {
                        context.draw(base, in: CGRect(x: CGFloat(i) * tw, y: CGFloat(j) * th, width: tw, height: th))
                    }
                }
            } else {
                context.setBlendMode(.multiply)
                context.draw(base, in: full)
                context.setBlendMode(.normal)
            }
        }
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: w * h * 4)

        // 彩繪玻璃：底的不透明度 = 玻璃；整面花紋（程式畫的）的地方接近不透明
        let inkOpacity: Float = 0.95
        var opacity: [UInt8]?
        if let glassOpacity {
            var values = [UInt8](repeating: UInt8(glassOpacity * 255), count: w * h)
            if let base, !baseTiled, let gray = grayPixels(base, width: w, height: h) {
                for i in 0..<(w * h) {
                    let amount = min(max((1 - Float(gray[i]) / 255) / (1 - 0.66), 0), 1)
                    values[i] = UInt8((glassOpacity + (inkOpacity - glassOpacity) * amount) * 255)
                }
            }
            opacity = values
        }

        // (2) 一段段紋飾：先把這一段的單位紋樣排滿一圈（灰階，CoreGraphics 幫忙縮放與反鋸齒），再用它當透明度疊上顏色
        var metal: [UInt8]?
        for band in spec.bands {
            // 圖的第 0 列是貼圖的頂端（口沿，v = 1）
            let top = Int(((1 - band.end) * Float(h)).rounded())
            let bottom = Int(((1 - band.start) * Float(h)).rounded())
            let rows = min(bottom, h) - max(top, 0)
            guard rows >= 1, let alpha = bandStrip(band, width: w, rows: bottom - top) else { continue }
            if band.metal && metal == nil { metal = [UInt8](repeating: 0, count: w * h) }
            let r = band.ink.x, g = band.ink.y, b = band.ink.z
            for row in max(top, 0)..<min(bottom, h) {
                let stripRow = row - top
                for x in 0..<w {
                    let a = Float(alpha[stripRow * w + x]) / 255
                    guard a > 0.002 else { continue }
                    let i = (row * w + x) * 4
                    pixels[i] = UInt8(Float(pixels[i]) * (1 - a) + r * 255 * a)
                    pixels[i + 1] = UInt8(Float(pixels[i + 1]) * (1 - a) + g * 255 * a)
                    pixels[i + 2] = UInt8(Float(pixels[i + 2]) * (1 - a) + b * 255 * a)
                    let k = row * w + x
                    if let m = metal?[k] {
                        if band.metal { metal?[k] = max(m, UInt8(a * 255)) } else if a > 0.5 { metal?[k] = UInt8(Float(m) * (1 - a)) }
                    }
                    if let glassOpacity {
                        if let o = opacity?[k] {
                            opacity?[k] = max(o, UInt8((glassOpacity + (inkOpacity - glassOpacity) * a) * 255))
                        }
                    }
                }
            }
        }
        guard let color = context.makeImage() else { return nil }
        // 描金的地方粗糙度降到 3 成（乘上質感本來的粗糙度），比較亮
        let roughness = metal.map { $0.map { UInt8(255 - Float($0) * 0.7) } }
        return DecorationImages(color: color, metallic: metal.flatMap { grayImage($0, width: w, height: h) },
                                roughness: roughness.flatMap { grayImage($0, width: w, height: h) },
                                opacity: opacity.flatMap { grayImage($0, width: w, height: h) })
    }

    /// 一段紋飾排滿一圈的灰階圖（第 0 列是這一段的頂端）
    private static func bandStrip(_ band: ResolvedBand, width w: Int, rows: Int) -> [UInt8]? {
        guard rows > 0, let tile = tile(band.ornament),
              let context = CGContext(data: nil, width: w, height: rows, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: rows))
        if band.flipped {
            context.translateBy(x: 0, y: CGFloat(rows))
            context.scaleBy(x: 1, y: -1)
        }
        let n = max(band.repeats, 1)
        let cell = CGFloat(w) / CGFloat(n)
        for k in 0..<n {
            context.draw(tile, in: CGRect(x: CGFloat(k) * cell, y: 0, width: cell, height: CGFloat(rows)))
        }
        let bytes = data.bindMemory(to: UInt8.self, capacity: w * rows)
        return Array(UnsafeBufferPointer(start: bytes, count: w * rows))
    }

    /// 任一張圖縮放成 width × height 的灰階像素（第 0 列是頂端）
    private static func grayPixels(_ image: CGImage, width w: Int, height h: Int) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.bindMemory(to: UInt8.self, capacity: w * h)
        return Array(UnsafeBufferPointer(start: bytes, count: w * h))
    }

    private static func grayImage(_ pixels: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: 選單的小圖

    @MainActor private static var thumbnails: [Ornament: UIImage] = [:]

    /// 紋樣選單的小圖：青花藍的紋樣在白底上，排成一條帶子
    @MainActor static func thumbnail(_ ornament: Ornament) -> UIImage? {
        if let cached = thumbnails[ornament] { return cached }
        let side = 96, bandRows = 40
        let repeats = max(1, Int((Float(side) / (Float(bandRows) * ornament.aspect)).rounded()))
        let band = ResolvedBand(ornament: ornament, ink: .zero, metal: false, start: 0, end: 1, flipped: false, repeats: repeats)
        guard let alpha = bandStrip(band, width: side, rows: bandRows) else { return nil }
        // 白底；中間那一條塗上青花藍
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let ink: (Float, Float, Float) = (0.12 * 255, 0.22 * 255, 0.55 * 255)
        let top = (side - bandRows) / 2
        for row in 0..<bandRows {
            for x in 0..<side {
                let a = Float(alpha[row * side + x]) / 255
                let i = ((top + row) * side + x) * 4
                pixels[i] = UInt8(255 * (1 - a) + ink.0 * a)
                pixels[i + 1] = UInt8(255 * (1 - a) + ink.1 * a)
                pixels[i + 2] = UInt8(255 * (1 - a) + ink.2 * a)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: cgImage)
        thumbnails[ornament] = image
        return image
    }
}
