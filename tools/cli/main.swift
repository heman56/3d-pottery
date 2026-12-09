// 製陶大師的命令列工具（macOS）。用法見 usage，或執行 tools/pottery help
//
// 這個工具直接編譯 App 的 Sources/（以 Mac Catalyst 的方式，所以 UIKit 也能用），
// 讀檔用 PotteryModel.load、匯出用 GLBExport.input(for:)，和 App 選單裡的「匯出 .glb」走同一段程式，結果一樣。
import Foundation

let usage = """
製陶大師命令列工具

用法：
  pottery export <作品.pottery 或資料夾…> [-o 輸出資料夾] [--usdz]
      匯出 .glb（和 App 選單的「匯出 3D 模型」相同）。資料夾會處理裡面所有的 .pottery。
      沒給 -o 時存在 .pottery 旁邊。加 --usdz 會再用 Blender 轉成 .usdz（由 tools/pottery 處理）。
  pottery validate <作品.pottery 或資料夾…>
      檢查作品檔：能不能讀、哪些數值超出範圍會被調整、哪些欄位不認得，並列出尺寸與配件。
  pottery render <作品.pottery 或資料夾…> [-o 輸出資料夾] [--view standard|front|side|top|solid] [--size 像素]
      渲染預覽圖（.png），看起來和 App 裡一樣。預設角度 standard（App 剛開啟時的角度）、1024×1024。
  pottery normalize <作品.pottery 或資料夾…> [-o 輸出資料夾]
      整理成 App 讀得懂的標準格式：補上省略的欄位（預設值）、由曲線算出 radii、數值夾回範圍內。
      沒給 -o 時直接改寫原檔。格式說明見 docs/pottery-format.md。
  pottery help
      顯示這段說明。
"""

/// 找出要處理的 .pottery：檔案照給的順序，資料夾裡的依檔名排序
func potteryFiles(_ paths: [String]) -> [URL] {
    var result: [URL] = []
    for path in paths {
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            printError("找不到：\(path)")
            continue
        }
        if isDirectory.boolValue {
            let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            result += items.filter { $0.pathExtension.lowercased() == "pottery" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } else {
            result.append(url)
        }
    }
    return result
}

func printError(_ message: String) {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
}

/// 讀檔；讀不懂時說出是哪個欄位出錯（App 只會說「這不是製陶大師的作品檔」）
func readDocument(_ url: URL) throws -> PotteryDocument {
    let data = try Data(contentsOf: url)
    do {
        _ = try JSONDecoder().decode(PotteryDocument.self, from: data)
    } catch let error as DecodingError {
        throw CLIError(describe(error))
    } catch {
        throw CLIError("不是 JSON：\(error.localizedDescription)")
    }
    do {
        return try PotteryDocument.decode(data)
    } catch let error as PotteryDocument.LoadError {
        throw CLIError(error.errorDescription ?? "讀不懂")
    }
}

struct CLIError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

func describe(_ error: DecodingError) -> String {
    func path(_ context: DecodingError.Context) -> String {
        let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
        return keys.isEmpty ? "（最上層）" : String(keys.dropFirst(keys.hasPrefix(".") ? 1 : 0))
    }
    switch error {
    case .keyNotFound(let key, let context):
        return "缺少欄位 \(context.codingPath.isEmpty ? "" : path(context) + ".")\(key.stringValue)（pottery normalize 可以補上預設值）"
    case .typeMismatch(let type, let context):
        return "\(path(context)) 的型別不對（應該是 \(type)）"
    case .valueNotFound(let type, let context):
        return "\(path(context)) 不能是 null（應該是 \(type)）"
    case .dataCorrupted(let context):
        return "\(path(context)) 的值不正確：\(context.debugDescription)"
    @unknown default:
        return "\(error)"
    }
}

/// 載入成和 App 裡一模一樣的作品
@MainActor func loadModel(_ document: PotteryDocument, name: String) -> PotteryModel {
    let model = PotteryModel()
    model.load(document, name: name)
    return model
}

// MARK: export

@MainActor func export(_ args: [String]) -> Int32 {
    var args = args
    var outDir: URL?
    if let i = args.firstIndex(of: "-o") {
        guard i + 1 < args.count else { printError("-o 後面要接資料夾"); return 2 }
        outDir = URL(fileURLWithPath: args[i + 1])
        args.removeSubrange(i...(i + 1))
    }
    let files = potteryFiles(args)
    guard !files.isEmpty else { printError(usage); return 2 }
    if let outDir { try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true) }

    var failed = 0
    for url in files {
        let name = url.deletingPathExtension().lastPathComponent
        let target = (outDir ?? url.deletingLastPathComponent()).appendingPathComponent(name + ".glb")
        do {
            let model = loadModel(try readDocument(url), name: name)
            guard let data = GLBExport.make(GLBExport.input(for: model)) else { throw CLIError("匯出失敗") }
            try data.write(to: target)
            print("✓ \(target.path)（\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))）")
        } catch {
            failed += 1
            print("✗ \(url.path)：\(error)")
        }
    }
    return failed == 0 ? 0 : 1
}

// MARK: validate

/// 檔案裡的值和「載入後再存檔」的值比一比：不一樣的就是被 App 調整或忽略的
func compare(_ original: Any, _ loaded: Any?, path: String, into notes: inout [String]) {
    switch (original, loaded) {
    case (let a as [String: Any], let b as [String: Any]):
        for key in a.keys.sorted() {
            compare(a[key]!, b[key], path: path.isEmpty ? key : "\(path).\(key)", into: &notes)
        }
    case (let a as [Any], let b as [Any]):
        if a.count != b.count {
            notes.append("\(path)：\(a.count) 個，載入後剩 \(b.count) 個")
        }
        for (i, item) in a.prefix(b.count).enumerated() {
            compare(item, b[i], path: "\(path)[\(i)]", into: &notes)
        }
    case (_, nil):
        if path.contains(".") || path.contains("[") {
            notes.append("\(path)：不認得或被忽略")
        } else if knownKeys.contains(path) {
            notes.append("\(path)：資料不正確，被忽略")
        } else {
            notes.append("\(path)：不認得的欄位")
        }
    case (let a as NSNumber, let b as NSNumber):
        let x = a.doubleValue, y = b.doubleValue
        if abs(x - y) > 1e-4 * max(1, abs(x)) {
            notes.append("\(path)：\(format(x)) → \(format(y))")
        }
    case (let a as String, let b as String):
        if a != b { notes.append("\(path)：\(a) → \(b)") }
    default:
        notes.append("\(path)：型別和預期的不同")
    }
}

/// .pottery 最上層的欄位名稱（從 PotteryDocument 的屬性取得）
let knownKeys: Set<String> = Set(Mirror(reflecting: PotteryDocument(radii: [], baseShape: .circle, twist: 0, glaze: .clay, pattern: .plain,
                                                                    finish: .matte, ridges: false, tilesAround: 1, tilesUp: 1))
    .children.compactMap(\.label))

func format(_ value: Double) -> String { String(format: "%.4g", value) }

func cm(_ meters: Float) -> String { String(format: "%.1f cm", meters * 100) }

@MainActor func validate(_ args: [String]) -> Int32 {
    let files = potteryFiles(args)
    guard !files.isEmpty else { printError(usage); return 2 }
    var failed = 0
    for url in files {
        let name = url.deletingPathExtension().lastPathComponent
        do {
            let document = try readDocument(url)
            let model = loadModel(document, name: name)
            // 載入後再存成 JSON，和原檔逐欄比較
            let original = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
            let loaded = try JSONSerialization.jsonObject(with: try model.makeDocument().encoded())
            var notes: [String] = []
            var originalDict = original as? [String: Any] ?? [:]
            // 照片會重新壓縮；有曲線時半徑一律由曲線重算，這兩個不算問題
            originalDict["photo"] = nil
            if document.profile != nil, model.makeDocument().profile != nil { originalDict["radii"] = nil }
            compare(originalDict, loaded, path: "", into: &notes)

            let parts = [model.foot.map { $0.style.title }, model.stem.map { _ in "高足" }, model.lid.map { _ in "蓋子" },
                         model.handle.map { _ in "把手" }, model.spout.map { _ in "壺嘴" }, model.saucer.map { _ in "杯托" }]
                .compactMap { $0 }
            let widest = (model.radii.max() ?? 0) * 2
            print("\(notes.isEmpty ? "✓" : "⚠︎") \(url.lastPathComponent)")
            print("  高 \(cm(model.totalHeight))（壺身 \(cm(model.spec.height))）、最寬 \(cm(widest))、壁厚 \(String(format: "%.1f mm", model.wallThickness * 1000))")
            print("  底面 \(model.baseShape.rawValue)、釉色 \(model.glaze.rawValue)、花紋 \(model.pattern.rawValue)、質感 \(model.finish.rawValue)"
                  + (model.bands.isEmpty ? "" : "、紋飾 \(model.bands.count) 段"))
            print("  配件：\(parts.isEmpty ? "無" : parts.joined(separator: "、"))")
            for note in notes { print("  調整：\(note)") }
        } catch {
            failed += 1
            print("✗ \(url.lastPathComponent)：\(error)")
        }
    }
    return failed == 0 ? 0 : 1
}

// MARK: render

/// 取出「選項 值」（例如 -o 資料夾），找不到就是 nil；值缺少時回傳空字串
func takeOption(_ name: String, from args: inout [String]) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { args.remove(at: i); return "" }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

@MainActor func render(_ args: [String]) async -> Int32 {
    var args = args
    let outDir = takeOption("-o", from: &args).map { URL(fileURLWithPath: $0) }
    let viewName = takeOption("--view", from: &args) ?? PreviewView.standard.rawValue
    guard let view = PreviewView(rawValue: viewName) else {
        printError("--view 只能是 \(PreviewView.allCases.map(\.rawValue).joined(separator: "、"))")
        return 2
    }
    let sizeText = takeOption("--size", from: &args) ?? "1024"
    guard let size = Int(sizeText), (64...4096).contains(size) else {
        printError("--size 要是 64 到 4096 的整數")
        return 2
    }
    let files = potteryFiles(args)
    guard !files.isEmpty else { printError(usage); return 2 }
    if let outDir { try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true) }

    var failed = 0
    for url in files {
        let name = url.deletingPathExtension().lastPathComponent
        let target = (outDir ?? url.deletingLastPathComponent()).appendingPathComponent(name + ".png")
        do {
            let model = loadModel(try readDocument(url), name: name)
            try await renderPreview(model, to: target, view: view, size: size)
            print("✓ \(target.path)")
        } catch {
            failed += 1
            print("✗ \(url.path)：\(error)")
        }
    }
    return failed == 0 ? 0 : 1
}

// MARK: main

let arguments = Array(CommandLine.arguments.dropFirst())
Task { @MainActor in
    let rest = Array(arguments.dropFirst())
    let status: Int32
    switch arguments.first {
    case "export": status = export(rest)
    case "validate": status = validate(rest)
    case "render": status = await render(rest)
    case "normalize": status = normalize(rest)
    case nil, "help", "-h", "--help": print(usage); status = 0
    default: printError("不認得的指令：\(arguments[0])\n\n" + usage); status = 2
    }
    exit(status)
}
// RealityKit 的貼圖、渲染要在主執行緒的 run loop 上跑
RunLoop.main.run()
