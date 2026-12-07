import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// 製陶大師的存檔（內容是 JSON）。型別在 Info.plist 的 UTExportedTypeDeclarations 宣告
    static let pottery = UTType(exportedAs: "com.hemanlu.pottery", conformingTo: .json)
    /// glTF 二進位（.glb）。Blender、macOS 預覽程式等都讀得懂
    static let glb = UTType("org.khronos.gltf-binary") ?? UTType(filenameExtension: "glb", conformingTo: .data) ?? .data
}

/// .pottery 檔的內容：重新做出同一件陶器所需的參數，不含網格。
/// 加欄位時把 currentVersion 加一，讀檔時依版本補預設值
struct PotteryDocument: Codable {
    static let currentVersion = 1

    var version = PotteryDocument.currentVersion
    var radii: [Float]
    var baseShape: PotteryModel.BaseShape
    var twist: Float
    var glaze: PotteryModel.Glaze
    var pattern: PotteryModel.Pattern
    var finish: Finish
    var ridges: Bool
    /// 拉坯紋的亂數種子；舊檔沒有這個欄位，載入時用最早版本固定的紋路（0）
    var ridgeSeed: UInt32?
    var tilesAround: Int
    var tilesUp: Int
    /// 照片貼紙用的照片（JPEG；JSON 裡自動變成 base64）
    var photo: Data?
    /// 貝氏曲線的錨點（舊檔、手捏的作品沒有）。radii 仍然照存，舊版 App 也打得開
    var profile: [ProfileCurve.Anchor]?
    /// 陶器的高度（公尺）。舊檔沒有，載入時用原本固定的 0.3
    var height: Float?
    /// 玻璃質感的不透明度、霧面（舊檔沒有）
    var glassOpacity: Float?
    var frosted: Bool?
    /// 蓋子（舊檔、沒有蓋子的作品沒有）
    var lid: Lid?
    /// 把手（舊檔、沒有把手的作品沒有）
    var handle: Handle?
    /// 圈足（舊檔、平底的作品沒有）
    var foot: Foot?
    /// 壺嘴（舊檔、沒有壺嘴的作品沒有）
    var spout: Spout?
    /// 高足（舊檔、沒有高足的作品沒有）
    var stem: Stem?
    /// 分段紋飾（舊檔、沒有紋飾的作品沒有）
    var bands: [Band]?
    /// 蓋子的分段紋飾（舊檔、蓋子沒有紋飾的作品沒有）
    var lidBands: [Band]?
    /// 杯托（舊檔、沒有杯托的作品沒有）
    var saucer: Saucer?
    /// 杯壁厚度（公尺）。舊檔沒有，載入時用原本固定的 6 mm
    var wallThickness: Float?

    enum LoadError: LocalizedError {
        case unreadable, newerVersion, badShape

        var errorDescription: String? {
            switch self {
            case .unreadable: "這不是製陶大師的作品檔。"
            case .newerVersion: "這個作品是用比較新的製陶大師存的，請先更新 App。"
            case .badShape: "作品檔裡的形狀資料不正確。"
            }
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> PotteryDocument {
        guard let document = try? JSONDecoder().decode(PotteryDocument.self, from: data) else { throw LoadError.unreadable }
        guard document.version <= currentVersion else { throw LoadError.newerVersion }
        guard document.radii.count == PotteryModel.Preset.clay.radii.count else { throw LoadError.badShape }
        return document
    }
}

/// 給 fileExporter／fileImporter 用的包裝：.pottery 與 .glb 共用，只差內容與型別
struct PotteryFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pottery] }
    static var writableContentTypes: [UTType] { [.pottery, .glb] }

    var data: Data

    init(data: Data = Data()) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw PotteryDocument.LoadError.unreadable }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 「我的作品」：App 自己的文件夾（在「檔案」App 的「我的 iPad › 製陶大師」裡看得到）。
/// 打開經典範例時複製一份到這裡，之後按「儲存」就直接存回這個檔案
enum Workspace {
    static var folder: URL? {
        try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    /// 這個名字的作品檔（不管存不存在）
    static func url(named name: String) -> URL? {
        folder?.appendingPathComponent(name + ".pottery")
    }

    static func exists(named name: String) -> Bool {
        guard let url = url(named: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 還沒用過的名字：「玉壺春瓶」已經有了就用「玉壺春瓶 2」「玉壺春瓶 3」……
    static func freshURL(named name: String) -> URL? {
        guard exists(named: name) else { return url(named: name) }
        for n in 2...999 where !exists(named: "\(name) \(n)") {
            return url(named: "\(name) \(n)")
        }
        return nil
    }
}

/// 自動暫存：App 進背景或隔一段時間，把還沒存的作品寫進 App 自己的資料夾，下次開啟時問要不要接續
enum Autosave {
    struct Record: Codable {
        var name: String?
        var document: PotteryDocument
    }

    private static var url: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("autosave.pottery")
    }

    static func write(name: String?, document: PotteryDocument) {
        guard let url, let data = try? JSONEncoder().encode(Record(name: name, document: document)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read() -> Record? {
        guard let url, let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              (try? PotteryDocument.decode(try JSONEncoder().encode(record.document))) != nil else { return nil }
        return record
    }

    static func remove() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
