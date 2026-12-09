// pottery normalize：把手寫（或程式、AI 產生）的作品檔整理成 App 讀得懂的標準格式。
// App 讀檔時每個欄位都要有（連有預設值的也是），這裡先補上預設值，再像 App 一樣載入、存檔：
// 半徑由曲線重算、超出範圍的數值夾回範圍內，輸出和 App「儲存」出來的檔案一樣
import Foundation

/// 把任何 Encodable 變成 JSON 字典（拿來當預設值）
func jsonObject<T: Encodable>(_ value: T) -> [String: Any] {
    guard let data = try? JSONEncoder().encode(value),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
}

/// 補預設值：dict 沒有的欄位用 defaults 的，有的不動。filled 記下補了哪些
func fill(_ dict: [String: Any], with defaults: [String: Any], path: String, filled: inout [String]) -> [String: Any] {
    var result = dict
    for (key, value) in defaults where result[key] == nil {
        result[key] = value
        filled.append(path.isEmpty ? key : "\(path).\(key)")
    }
    return result
}

/// 錨點只有 corner 有預設值（false）；控制桿不寫就是「圓滑」，由 App 自動算
func fillAnchors(_ value: Any?, path: String, filled: inout [String]) -> Any? {
    guard let anchors = value as? [Any] else { return value }
    return anchors.enumerated().map { i, item -> Any in
        guard let anchor = item as? [String: Any] else { return item }
        return fill(anchor, with: ["corner": false], path: "\(path)[\(i)]", filled: &filled)
    }
}

@MainActor func normalizedJSON(_ original: [String: Any], filled: inout [String]) -> [String: Any] {
    let base = PotteryModel()
    let spec = base.spec
    // 最上層：預設作品的值，但不帶它的曲線與高度（不然只給 radii 的手捏作品會被預設的曲線蓋掉）
    var top = jsonObject(base.makeDocument())
    top["profile"] = nil
    top["height"] = nil
    // App 的新作品預設是條紋；手寫的作品沒寫花紋時，素面比較符合預期
    top["pattern"] = PotteryModel.Pattern.plain.rawValue
    var doc = fill(original, with: top, path: "", filled: &filled)
    doc["profile"] = fillAnchors(doc["profile"], path: "profile", filled: &filled)

    /// 配件：kind、anchors 等「一定要自己決定」的欄位不補，其他用新配件的預設值
    func part(_ key: String, defaults: [String: Any], required: [String]) {
        guard let dict = doc[key] as? [String: Any] else { return }
        var d = defaults
        for name in required { d[name] = nil }
        var result = fill(dict, with: d, path: key, filled: &filled)
        result["anchors"] = fillAnchors(result["anchors"], path: "\(key).anchors", filled: &filled)
        doc[key] = result
    }
    part("lid", defaults: jsonObject(Lid(edge: 0.05)), required: ["anchors"])
    part("handle", defaults: jsonObject(Handle(kind: .side, spec: spec, minApex: spec.height)), required: ["kind", "anchors"])
    part("spout", defaults: jsonObject(Spout(kind: .curved, spec: spec)), required: ["kind", "anchors"])
    part("stem", defaults: jsonObject(Stem(kind: .straight, bottomRadius: spec.radii[0])), required: ["kind", "anchors"])
    // 圈足沒寫 style 是舊檔的「挖足」（和 App 讀檔的規則一樣），預設值跟著樣式走
    let footStyle = ((doc["foot"] as? [String: Any])?["style"] as? String).flatMap(Foot.Style.init) ?? .carved
    part("foot", defaults: jsonObject(Foot(style: footStyle, height: footStyle == .ring ? 0.3 : 0.4)), required: [])
    part("saucer", defaults: jsonObject(Saucer(radius: 0.08, depth: 0.016, ring: 0)), required: ["radius"])

    let band = jsonObject(Band(ornament: .lineSingle, start: 0, end: 0.1))
    for key in ["bands", "lidBands"] {
        guard let bands = doc[key] as? [Any] else { continue }
        doc[key] = bands.enumerated().map { i, item -> Any in
            guard let dict = item as? [String: Any] else { return item }
            var d = band
            for name in ["ornament", "start", "end"] { d[name] = nil }
            return fill(dict, with: d, path: "\(key)[\(i)]", filled: &filled)
        }
    }
    return doc
}

@MainActor func normalize(_ args: [String]) -> Int32 {
    var args = args
    let outDir = takeOption("-o", from: &args).map { URL(fileURLWithPath: $0) }
    let files = potteryFiles(args)
    guard !files.isEmpty else { printError(usage); return 2 }
    if let outDir { try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true) }

    var failed = 0
    for url in files {
        let name = url.deletingPathExtension().lastPathComponent
        let target = (outDir ?? url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent)
        do {
            guard let original = try JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any] else {
                throw CLIError("最上層要是 JSON 物件 { … }")
            }
            var filled: [String] = []
            let doc = normalizedJSON(original, filled: &filled)
            let data = try JSONSerialization.data(withJSONObject: doc)
            let document: PotteryDocument
            do {
                document = try JSONDecoder().decode(PotteryDocument.self, from: data)
            } catch let error as DecodingError {
                throw CLIError(describe(error))
            }
            guard document.radii.count == PotteryModel.sliceCount else {
                throw CLIError("radii 要剛好 \(PotteryModel.sliceCount) 個（有 profile 時可以省略 radii）")
            }
            let model = loadModel(document, name: name)
            let output = try model.makeDocument().encoded()
            // 和補完預設值的內容比，看 App 調整或忽略了什麼
            var notes: [String] = []
            var compared = doc
            compared["photo"] = nil
            if document.profile != nil, model.makeDocument().profile != nil { compared["radii"] = nil }
            compare(compared, try JSONSerialization.jsonObject(with: output), path: "", into: &notes)
            try output.write(to: target)
            print("✓ \(target.path)")
            // 錨點的 corner 很多，合併成一項；radii、ridgeSeed 是自動產生的，不列
            var shown = filled.filter { !$0.hasSuffix(".corner") && $0 != "radii" && $0 != "ridgeSeed" }.sorted()
            if filled.contains(where: { $0.hasSuffix(".corner") }) { shown.append("錨點的 corner") }
            if !shown.isEmpty { print("  補上預設值：\(shown.joined(separator: "、"))") }
            for note in notes { print("  調整：\(note)") }
        } catch {
            failed += 1
            print("✗ \(url.path)：\(error)")
        }
    }
    return failed == 0 ? 0 : 1
}
