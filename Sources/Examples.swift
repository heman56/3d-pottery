import Foundation

/// 內建的經典器形範例：Resources/Examples 裡的 .pottery 檔（由 tools/examples/make_examples.py 產生，
/// 在 App 裡手動調整過的會直接放回去取代）。
/// 尺寸照博物館常見的實物，打開後可以直接修改，再另存成自己的作品
enum PotteryExample: String, CaseIterable, Identifiable {
    case meiping, yuhuchun, tianqiuping, gourd, willowLeaf
    case generalJar, teaCaddy, gaiwan
    case conicalBowl, heartBowl, stemCup, enamelGoblet
    case teapot, bailTeapot, twinEars, hexTwist

    var id: Self { self }

    var title: String {
        switch self {
        case .meiping: "梅瓶"
        case .yuhuchun: "玉壺春瓶"
        case .tianqiuping: "天球瓶"
        case .gourd: "葫蘆瓶"
        case .willowLeaf: "柳葉瓶"
        case .generalJar: "將軍罐"
        case .teaCaddy: "茶葉罐"
        case .gaiwan: "三才蓋碗"
        case .conicalBowl: "斗笠碗"
        case .heartBowl: "雞心碗"
        case .stemCup: "高足杯"
        case .enamelGoblet: "琺瑯高腳杯"
        case .teapot: "側把茶壺"
        case .bailTeapot: "提梁壺"
        case .twinEars: "雙耳瓶"
        case .hexTwist: "六方扭轉瓶"
        }
    }

    /// 範例編號：01～16，依上面列出的順序
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    /// 選單上顯示的名字，前面加編號（例如「01 梅瓶」）。複製到「我的作品」的檔名仍然只用 title
    var numberedTitle: String { String(format: "%02d ", number) + title }

    /// 檔名（不含 .pottery），例如 example01-meiping
    var file: String { String(format: "example%02d-", number) + rawValue }

    enum Category: CaseIterable, Identifiable {
        case vase, jar, bowl, pot

        var id: Self { self }

        var title: String {
            switch self {
            case .vase: "瓶"
            case .jar: "罐・蓋器"
            case .bowl: "碗・杯"
            case .pot: "壺・其他"
            }
        }

        var examples: [PotteryExample] {
            switch self {
            case .vase: [.meiping, .yuhuchun, .tianqiuping, .gourd, .willowLeaf]
            case .jar: [.generalJar, .teaCaddy, .gaiwan]
            case .bowl: [.conicalBowl, .heartBowl, .stemCup, .enamelGoblet]
            case .pot: [.teapot, .bailTeapot, .twinEars, .hexTwist]
            }
        }
    }

    /// 讀出範例。Xcode 與 Swift Playgrounds 打包時可能把子資料夾攤平，兩種位置都找
    func document() throws -> PotteryDocument {
        guard let url = Bundle.main.url(forResource: file, withExtension: "pottery", subdirectory: "Examples")
                ?? Bundle.main.url(forResource: file, withExtension: "pottery") else {
            throw PotteryDocument.LoadError.unreadable
        }
        return try PotteryDocument.decode(try Data(contentsOf: url))
    }
}
