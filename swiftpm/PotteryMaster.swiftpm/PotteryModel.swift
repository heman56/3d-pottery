import SwiftUI
import UIKit
import simd

/// 陶器的資料：從底到口每一層的外半徑（公尺）、底面形狀、扭轉角度與釉色。
/// 「半徑」一律指底面的外接圓半徑（正多邊形的中心到頂點，正方形就是對角線的一半）
@Observable
final class PotteryModel {
    static let sliceCount = 48
    /// 預設的高度（公尺）。用曲線塑形時，拉最頂的錨點可以在 minHeight 到 maxHeight 之間改變高度
    static let defaultHeight: Float = 0.3
    static let minHeight: Float = 0.04
    static let maxHeight: Float = 0.45
    static let minRadius: Float = 0.01
    static let maxRadius: Float = 0.28
    /// 轉盤的半徑：比陶器最大的半徑再寬一點點，畫面才不會被空蕩蕩的轉盤佔滿
    static let turntableRadius: Float = 0.30
    /// 從底到口最多扭轉的角度（弧度），正負各一圈
    static let maxTwist: Float = 2 * .pi

    var radii: [Float] = Preset.clay.radii
    /// 陶器的高度（公尺）：48 層半徑平均分布在 0 到這個高度之間
    private(set) var height: Float = PotteryModel.defaultHeight
    /// 用貝氏曲線塑形時的輪廓。有值時 radii 一律由它算出來；用手捏改過形狀就變成 nil
    private(set) var profile: ProfileCurve? = Preset.clay.curve
    /// 塑形工具：拉曲線或用手捏
    var tool: SculptTool = .curve

    enum SculptTool { case curve, hand }
    /// 蓋子（nil 就是沒有蓋子）
    private(set) var lid: Lid?
    /// 拉曲線時改的是壺身還是蓋子
    var editTarget: EditTarget = .body
    /// 檢視時把蓋子掀開（只是看，不存檔、不進復原紀錄）
    var lidOpen = false

    /// 把手（nil 就是沒有把手）
    private(set) var handle: Handle?
    /// 圈足（nil 就是平底）
    private(set) var foot: Foot?
    /// 壺嘴（nil 就是沒有壺嘴）
    private(set) var spout: Spout?
    /// 高足：杯柄＋杯腳（nil 就是沒有高足，壺身直接放在轉盤上）
    private(set) var stem: Stem?
    /// 分段紋飾：由下往上一段段的二方連續紋樣與線條（空的就只有整面花紋）
    private(set) var bands: [Band] = []
    /// 蓋子的分段紋飾：從蓋緣（0）沿著表面量到蓋頂（1）。空的就是素面的蓋子
    private(set) var lidBands: [Band] = []
    /// 杯托（nil 就是沒有杯托）
    private(set) var saucer: Saucer?
    /// 杯壁厚度（公尺）。玻璃最多 3 mm
    private(set) var wall: Float = PotteryModel.defaultWall
    static let defaultWall: Float = 0.006
    static let walls: ClosedRange<Float> = 0.002...0.010
    /// 分段紋飾現在改的是壺身還是蓋子（只是畫面狀態，不存檔、不進復原紀錄）
    var bandPart: BandPart = .body

    enum BandPart { case body, lid }

    enum EditTarget { case body, lid, handle, spout, stem }
    private(set) var glaze: Glaze = .clay
    private(set) var baseShape: BaseShape = .circle
    private(set) var twist: Float = 0
    private(set) var pattern: Pattern = .stripes
    private(set) var finish: Finish = .matte
    /// 玻璃質感的不透明度與霧面（只有選「玻璃」時用得到，但一直記著，換回玻璃時還是原來的設定）
    private(set) var glass = GlassStyle()
    private(set) var ridges = true
    /// 拉坯紋的亂數種子：每件新陶器、每次重新打開拉坯紋都換一個，紋路就不一樣；存進 .pottery
    private(set) var ridgeSeed = PotteryModel.randomSeed()
    /// 下一次要用的種子：先決定好，畫面就能提前在背景把貼圖算好
    private(set) var nextRidgeSeed = PotteryModel.randomSeed()

    private func takeNextRidgeSeed() -> UInt32 {
        let seed = nextRidgeSeed
        nextRidgeSeed = Self.randomSeed()
        return seed
    }

    static func randomSeed() -> UInt32 { UInt32.random(in: 1...UInt32.max) }
    /// 貼滿陶器外面的照片（只有「照片」花紋會用到）。照片會被縮放成「繞一圈 tilesAround 張、
    /// 從底到口 tilesUp 張」，張數都是整數，所以四方連續的圖案接得起來
    private(set) var photo: UIImage?
    private(set) var tilesAround = 4
    private(set) var tilesUp = 2

    /// 重新擠出陶器所需的全部資料
    var spec: VesselSpec {
        // 有分段紋飾時，紋理與照片的拼貼直接畫進紋飾的貼圖裡，網格就不用拼貼的 UV
        let tiled = ((pattern == .photo && photo != nil) || pattern.isTexture) && bands.isEmpty
        let tiles = tiled ? TileSpec(around: tilesAround, up: tilesUp) : nil
        return VesselSpec(radii: radii, height: height, sides: baseShape.sides, twist: twist, tiles: tiles,
                          wallThickness: wallThickness, ledge: lid?.style == .inset,
                          foot: foot?.style == .carved ? foot?.spec(bottomRadius: radii[0]) : nil,
                          ringFootInner: ringFoot?.inner,
                          // 有壺嘴時，花紋的中心從正面（壺嘴的位置）轉到側面
                          patternShift: spout == nil ? 0 : 0.25,
                          stemHeight: stemHeight, stemLength: stemCurve.map(Stem.outlineLength) ?? 0)
    }

    /// 高足（或外加圈足）的高度：壺身往上墊高這麼多（都沒有是 0）
    var stemHeight: Float { stemCurve?.height ?? 0 }

    /// 外加圈足的尺寸（挖足、沒有圈足是 nil）
    var ringFoot: RingFoot? {
        guard let foot, foot.style == .ring, stem == nil else { return nil }
        return foot.ring(bottomRadius: radii[0])
    }

    /// 實際的杯壁厚度：玻璃最多 3 mm
    var wallThickness: Float { finish == .glass ? min(wall, 0.003) : wall }

    /// 坐在杯托上的地方的半徑：有高足是杯腳的外緣，否則是壺身底部
    var saucerContactRadius: Float { stemCurve?.anchors.first?.point.x ?? radii[0] }

    /// 杯托的盤心有多高：高足（或壺身）坐在這個高度上（沒有杯托是 0）
    var saucerSeat: Float { saucer?.seat(cupRadius: saucerContactRadius, wall: wallThickness) ?? 0 }

    /// 壺身底部離轉盤多高（杯托＋高足）
    var bodyBase: Float { saucerSeat + stemHeight }

    /// 整件的高度（杯托＋高足＋壺身），相機要看的範圍
    var totalHeight: Float { bodyBase + height }

    /// 現在正在拉的是高足的曲線
    var isEditingStem: Bool { editTarget == .stem && stem != nil }

    /// 高足實際的曲線：最頂的錨點接在壺身底部。外加圈足也是壺身底下墊高的東西，用同一套（網格、墊高、紋飾、匯出）
    var stemCurve: ProfileCurve? {
        if let stem { return stem.resolved(bottomRadius: radii[0]) }
        guard let foot, foot.style == .ring else { return nil }
        return foot.ringCurve(bottomRadius: radii[0])
    }

    /// 正在拉的曲線在畫面上要往上移多少：高足從轉盤算起；壺身、蓋子、把手、壺嘴都坐在高足上面
    var curveBase: Float { isEditingStem ? saucerSeat : bodyBase }

    /// 蓋子和壺口怎麼合（沒有蓋子就是 nil）
    var lidFit: LidFit? { lid.map { LidFit(spec: spec, style: $0.style) } }

    /// 蓋子頂面的曲線，已換算到目前的壺口大小
    var lidCurve: ProfileCurve? {
        guard let lid, let fit = lidFit else { return nil }
        return lid.curve(edge: fit.edge)
    }

    /// 現在正在拉的是蓋子的曲線
    var isEditingLid: Bool { editTarget == .lid && lid != nil }

    /// 現在正在拉的是把手的曲線
    var isEditingHandle: Bool { editTarget == .handle && handle != nil }

    /// 提梁的頂端至少要這麼高：高過蓋子和紐（沒有蓋子就是口沿）再留一點空間
    var minBailApex: Float {
        let spec = self.spec
        if let lid, let fit = lidFit { return fit.seat + lid.top(fit: fit) + 0.025 }
        return spec.height + 0.025
    }

    /// 現在正在拉的是壺嘴的曲線
    var isEditingSpout: Bool { editTarget == .spout && spout != nil }

    /// 壺嘴實際的曲線：根部貼在壺身表面
    var spoutCurve: ProfileCurve? { spout?.resolved(spec: spec) }

    /// 把手實際的曲線：接點貼在壺身表面
    var handleCurve: ProfileCurve? {
        handle?.resolved(spec: spec, minApex: minBailApex)
    }

    /// 畫面上要顯示、可以拉的曲線：壺身、蓋子或把手
    var editingCurve: ProfileCurve {
        if isEditingLid, let curve = lidCurve { return curve }
        if isEditingHandle, let curve = handleCurve { return curve }
        if isEditingSpout, let curve = spoutCurve { return curve }
        if isEditingStem, let curve = stemCurve { return curve }
        return editableProfile
    }
    var mode: Mode = .sculpt
    var showWireframe = false
    var camera = CameraPose.start

    // MARK: 檔案狀態

    /// 目前作品的檔名（不含副檔名）；還沒存過、也不是開啟的就是 nil
    private(set) var fileName: String?
    /// 目前作品存在哪裡；有的話「儲存」直接覆蓋，沒有就要問存哪裡
    private(set) var fileURL: URL?
    /// 上次存檔（或開啟）時的樣子；和現在不同就是「有改動還沒存」
    private var savedMark: Mark?

    /// 作品內容的指紋（形狀、釉色、花紋、質感、照片），用來判斷有沒有改動。
    /// 照片只比是不是同一張，不比像素
    struct Mark: Equatable {
        var radii: [Float]
        var glaze: Glaze
        var baseShape: BaseShape
        var twist: Float
        var pattern: Pattern
        var finish: Finish
        var glass: GlassStyle
        var ridges: Bool
        var ridgeSeed: UInt32
        var tilesAround: Int
        var tilesUp: Int
        var photo: ObjectIdentifier?
        var profile: ProfileCurve?
        var height: Float
        var lid: Lid?
        var handle: Handle?
        var foot: Foot?
        var spout: Spout?
        var stem: Stem?
        var bands: [Band]
        var lidBands: [Band]
        var saucer: Saucer?
        var wall: Float
    }

    var mark: Mark {
        Mark(radii: radii, glaze: glaze, baseShape: baseShape, twist: twist, pattern: pattern, finish: finish, glass: glass,
             ridges: ridges, ridgeSeed: ridgeSeed, tilesAround: tilesAround, tilesUp: tilesUp, photo: photo.map(ObjectIdentifier.init),
             profile: profile, height: height, lid: lid, handle: handle, foot: foot, spout: spout, stem: stem,
             bands: bands, lidBands: lidBands, saucer: saucer, wall: wall)
    }

    /// 有改動還沒存。退回到存檔時的樣子就又算沒改動
    var isDirty: Bool { mark != savedMark }

    init() { savedMark = mark }

    /// 存好了（或剛開啟）：記下檔名與位置，並把現在的樣子當作已存
    func markSaved(name: String?, url: URL?) {
        fileName = name
        fileURL = url
        savedMark = mark
    }

    /// 全新的泥團。前一件作品進復原紀錄，按錯還可以退回
    func startNew() {
        record(snapshot)
        setProfile(Preset.clay.curve)
        baseShape = .circle
        twist = 0
        glaze = .clay
        pattern = .stripes
        finish = .matte
        glass = GlassStyle()
        ridges = true
        ridgeSeed = takeNextRidgeSeed()
        photo = nil
        tilesAround = 4
        tilesUp = 2
        lid = nil
        handle = nil
        foot = nil
        spout = nil
        stem = nil
        bands = []
        lidBands = []
        saucer = nil
        wall = Self.defaultWall
        bandPart = .body
        editTarget = .body
        lidOpen = false
        markSaved(name: nil, url: nil)
    }

    enum Mode { case sculpt, look }

    // MARK: 復原 / 重做

    private struct Snapshot {
        var radii: [Float]
        var glaze: Glaze
        var baseShape: BaseShape
        var twist: Float
        var pattern: Pattern
        var finish: Finish
        var glass: GlassStyle
        var ridges: Bool
        var tilesAround: Int
        var tilesUp: Int
        var profile: ProfileCurve?
        var height: Float
        var lid: Lid?
        var handle: Handle?
        var foot: Foot?
        var spout: Spout?
        var stem: Stem?
        var bands: [Band]
        var lidBands: [Band]
        var saucer: Saucer?
        var wall: Float
    }

    private static let historyLimit = 60
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    /// 一次拖曳（一筆）開始時的樣子，第一次真的改到形狀時才存進復原紀錄
    @ObservationIgnored private var strokeStart: Snapshot?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var snapshot: Snapshot {
        Snapshot(radii: radii, glaze: glaze, baseShape: baseShape, twist: twist, pattern: pattern, finish: finish, glass: glass, ridges: ridges,
                 tilesAround: tilesAround, tilesUp: tilesUp, profile: profile, height: height, lid: lid, handle: handle, foot: foot, spout: spout,
                 stem: stem, bands: bands, lidBands: lidBands, saucer: saucer, wall: wall)
    }

    private func restore(_ s: Snapshot) {
        radii = s.radii
        glaze = s.glaze
        baseShape = s.baseShape
        twist = s.twist
        pattern = s.pattern
        finish = s.finish
        glass = s.glass
        ridges = s.ridges
        tilesAround = s.tilesAround
        tilesUp = s.tilesUp
        profile = s.profile
        height = s.height
        lid = s.lid
        handle = s.handle
        foot = s.foot
        spout = s.spout
        stem = s.stem
        bands = s.bands
        lidBands = s.lidBands
        saucer = s.saucer
        wall = s.wall
        if lid == nil {
            lidOpen = false
            if editTarget == .lid { editTarget = .body }
            bandPart = .body
        }
        if handle == nil && editTarget == .handle { editTarget = .body }
        if spout == nil && editTarget == .spout { editTarget = .body }
        if stem == nil && editTarget == .stem { editTarget = .body }
    }

    private func record(_ before: Snapshot) {
        undoStack.append(before)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
    }

    func setGlaze(_ newGlaze: Glaze) {
        guard newGlaze != glaze else { return }
        record(snapshot)
        glaze = newGlaze
    }

    /// 選了照片就自動切到「照片」花紋（照片本身不進復原紀錄，太大）
    func setPhoto(_ image: UIImage?) {
        if image != nil, pattern != .photo {
            record(snapshot)
            pattern = .photo
        }
        photo = image
        if image != nil {
            tilesAround = 4
            refitTiles()
        }
    }

    static let maxTiles = 12

    func setTilesAround(_ value: Int) {
        commitStrokeStart()
        tilesAround = min(max(value, 1), Self.maxTiles)
    }

    func setTilesUp(_ value: Int) {
        commitStrokeStart()
        tilesUp = min(max(value, 1), Self.maxTiles)
    }

    /// 「自動比例」按鈕：依目前的陶器形狀，挑上下的張數，讓每一張的長寬比最接近照片（或紋理）原本的比例
    func fitTiles() {
        record(snapshot)
        refitTiles()
    }

    /// 現在貼的圖的長寬比：內建紋理都是正方形
    private var tileAspect: Float? {
        if pattern.isTexture { return 1 }
        guard pattern == .photo, let photo, photo.size.height > 0 else { return nil }
        return Float(photo.size.width / photo.size.height)
    }

    private func refitTiles() {
        guard let aspect = tileAspect else { return }
        let sides = baseShape.sides
        let perimeterUnit = Self.outlinePerimeter(sides: sides)
        let meanCircumference = radii.reduce(0, +) / Float(radii.count) * perimeterUnit
        var profileLength: Float = 0
        for i in 1..<radii.count {
            let dr = radii[i] - radii[i - 1]
            let dy = height / Float(radii.count - 1)
            profileLength += (dr * dr + dy * dy).squareRoot()
        }
        let tileWidth = meanCircumference / Float(tilesAround)
        let tileHeight = tileWidth / aspect
        tilesUp = min(max(Int((profileLength / tileHeight).rounded()), 1), Self.maxTiles)
    }

    // MARK: 存檔 / 讀檔

    func makeDocument() -> PotteryDocument {
        PotteryDocument(radii: radii, baseShape: baseShape, twist: twist, glaze: glaze, pattern: pattern,
                        finish: finish, ridges: ridges, ridgeSeed: ridgeSeed, tilesAround: tilesAround, tilesUp: tilesUp,
                        photo: photo?.jpegData(compressionQuality: 0.85), profile: profile?.anchors, height: height,
                        glassOpacity: glass.opacity, frosted: glass.frosted, lid: lid, handle: handle, foot: foot, spout: spout,
                        stem: stem, bands: bands.isEmpty ? nil : bands, lidBands: lidBands.isEmpty ? nil : lidBands,
                        saucer: saucer, wallThickness: wall)
    }

    /// 載入作品。載入前的樣子進復原紀錄，讀錯檔可以退回；照片不進紀錄（和 setPhoto 一樣）
    /// saved 為 false 時（接續自動暫存的作品）仍算「有改動還沒存」
    func load(_ document: PotteryDocument, name: String? = nil, url: URL? = nil, saved: Bool = true) {
        record(snapshot)
        // 有曲線（而且資料正確）就用曲線重新算半徑；舊檔或手捏的作品只有半徑
        let curve = document.profile.map { ProfileCurve(anchors: $0) }
        if let curve, curve.isValid(heights: Self.minHeight...Self.maxHeight) {
            setProfile(curve)
        } else {
            profile = nil
            // 舊檔沒有高度，就是原本固定的 0.3 公尺
            height = min(max(document.height ?? Self.defaultHeight, Self.minHeight), Self.maxHeight)
            radii = document.radii.map { min(max($0, Self.minRadius), Self.maxRadius) }
        }
        baseShape = document.baseShape
        twist = min(max(document.twist, -Self.maxTwist), Self.maxTwist)
        glaze = document.glaze
        finish = document.finish
        // 舊檔沒有玻璃設定，用預設值
        glass = GlassStyle(opacity: min(max(document.glassOpacity ?? GlassStyle().opacity, GlassStyle.minOpacity), GlassStyle.maxOpacity),
                           frosted: document.frosted ?? false)
        ridges = document.ridges
        ridgeSeed = document.ridgeSeed ?? 0
        tilesAround = min(max(document.tilesAround, 1), Self.maxTiles)
        tilesUp = min(max(document.tilesUp, 1), Self.maxTiles)
        photo = document.photo.flatMap { UIImage(data: $0) }
        // 沒有照片就不能停在「照片」花紋
        pattern = (document.pattern == .photo && photo == nil) ? .stripes : document.pattern
        // 舊檔沒有蓋子
        lid = document.lid?.validated()
        handle = document.handle?.validated()
        foot = document.foot?.validated()
        spout = document.spout?.validated()
        stem = document.stem?.validated(bottomRadius: radii[0])
        // 高足和圈足不會同時有（舊版 App 存不出來；保險起見以高足為準）
        if stem != nil { foot = nil }
        bands = (document.bands ?? []).prefix(Band.maxCount).map { $0.validated() }
        lidBands = lid == nil ? [] : (document.lidBands ?? []).prefix(Band.maxCount).map { $0.validated() }
        saucer = document.saucer?.validated()
        // 舊檔沒有杯壁厚度：原本固定 6 mm（玻璃 3 mm，讀進來時一樣會限制在 3 mm）
        wall = document.wallThickness.map { $0.isFinite ? min(max($0, Self.walls.lowerBound), Self.walls.upperBound) : Self.defaultWall }
            ?? Self.defaultWall
        bandPart = .body
        editTarget = .body
        lidOpen = false
        fileName = name
        fileURL = url
        savedMark = saved ? mark : nil
    }

    /// 多邊形轉角的圓弧倒角：從頂點往兩邊各退「邊長的這個比例」開始彎
    static let cornerRounding: Float = 0.22

    /// 外接圓半徑為 1 的底面輪廓周長（含倒角）。圓形是 2π；
    /// 多邊形：每邊剩下直線 e - 2d，每個轉角是半徑 ρ = d / tan(π/n)、張角 2π/n 的圓弧
    static func outlinePerimeter(sides: Int) -> Float {
        guard sides > 0 else { return 2 * .pi }
        let n = Float(sides)
        let edge = 2 * sin(Float.pi / n)
        let d = cornerRounding * edge
        let rho = d / tan(Float.pi / n)
        return n * (edge - 2 * d) + 2 * Float.pi * rho
    }

    func setFinish(_ newFinish: Finish) {
        guard newFinish != finish else { return }
        record(snapshot)
        finish = newFinish
    }

    /// 玻璃的透明度滑桿：拖一次算一步
    func setGlassOpacity(_ value: Float) {
        commitStrokeStart()
        glass.opacity = min(max(value, GlassStyle.minOpacity), GlassStyle.maxOpacity)
    }

    func setFrosted(_ on: Bool) {
        guard on != glass.frosted else { return }
        record(snapshot)
        glass.frosted = on
    }

    func setRidges(_ on: Bool) {
        guard on != ridges else { return }
        record(snapshot)
        ridges = on
        if on { ridgeSeed = takeNextRidgeSeed() }
    }

    /// 換花紋。換成內建紋理時，張數重新從「繞一圈 4 張」開始，上下張數依陶器形狀自動算，每一塊才會是正方形
    func setPattern(_ newPattern: Pattern) {
        guard newPattern != pattern else { return }
        record(snapshot)
        pattern = newPattern
        if newPattern.isTexture {
            tilesAround = 4
            refitTiles()
        }
    }

    func setBaseShape(_ shape: BaseShape) {
        guard shape != baseShape else { return }
        record(snapshot)
        baseShape = shape
    }

    /// 「歸零」按鈕：算一步，可以退回
    func resetTwist() {
        guard twist != 0 else { return }
        record(snapshot)
        twist = 0
    }

    /// 扭轉滑桿：拖一次算一步
    func setTwist(_ value: Float) {
        commitStrokeStart()
        twist = min(max(value, -Self.maxTwist), Self.maxTwist)
    }

    func beginStroke() { strokeStart = snapshot }
    func endStroke() { strokeStart = nil }

    /// 這一筆第一次真的改到東西時，才把筆畫開始前的樣子存進復原紀錄
    private func commitStrokeStart() {
        if let start = strokeStart {
            record(start)
            strokeStart = nil
        }
    }

    // MARK: 相機

    /// 檢視模式：單指拖曳轉動相機（dx、dy 為螢幕上移動的點數）
    func orbit(dx: CGFloat, dy: CGFloat) {
        camera.yaw -= Float(dx) * 0.008
        camera.pitch = min(max(camera.pitch + Float(dy) * 0.006, 0), CameraPose.maxPitch)
    }

    func zoom(to distance: Float) {
        camera.distance = min(max(distance, 0.3), 2.0)
    }

    func setView(_ preset: CameraPose.Preset) {
        var pose = preset.pose
        // 轉最短的方向
        var delta = (pose.yaw - camera.yaw).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        pose.yaw = camera.yaw + delta
        camera = pose
    }

    // MARK: 塑形

    /// 這一筆開始時，陶壁與手指的距離。之後手指移到哪，陶壁就保持這個距離跟著走，
    /// 所以剛點下去、還沒移動時形狀不會變
    @ObservationIgnored private var grabOffset: Float = 0
    /// 上一個事件的位置，用來補齊手指快速移動時漏掉的中間軌跡
    @ObservationIgnored private var lastBrush: (height: Float, radius: Float)?

    func surfaceRadius(atHeight y: Float) -> Float {
        let position = min(max(y / height, 0), 1) * Float(Self.sliceCount - 1)
        let lower = Int(position)
        let upper = min(lower + 1, Self.sliceCount - 1)
        return radii[lower] + (radii[upper] - radii[lower]) * (position - Float(lower))
    }

    /// 手指剛碰到陶器（高度 y、離轉軸 fingerRadius）：只記下距離，不改形狀
    func beginSculpt(atHeight y: Float, fingerRadius: Float) {
        grabOffset = surfaceRadius(atHeight: y) - fingerRadius
        lastBrush = nil
    }

    /// 手指移動到高度 y、離轉軸 fingerRadius：沿著手指的軌跡把陶壁推過去
    func sculpt(atHeight y: Float, fingerRadius: Float) {
        commitStrokeStart()
        profile = nil   // 手捏過就不再是曲線
        let target = min(max(fingerRadius + grabOffset, Self.minRadius), Self.maxRadius)
        let from = lastBrush ?? (y, target)
        lastBrush = (y, target)

        let layerHeight = height / Float(Self.sliceCount - 1)
        let distance: Float = abs(y - from.height)
        let stepSize: Float = layerHeight * 0.5
        let steps: Int = max(1, Int((distance / stepSize).rounded(.up)))
        var next = radii
        for step in 1...steps {
            let f = Float(step) / Float(steps)
            paint(&next, atHeight: from.height + (y - from.height) * f, radius: from.radius + (target - from.radius) * f)
        }
        radii = next
    }

    /// 筆刷是一個「帽子形」：正中央那一層完全跟到手指，離開不到一層就不再影響。
    /// 這樣手指軌跡上比一層還細的轉折也不會被前後的事件抹平，造型才會貼著畫出的曲線
    private func paint(_ values: inout [Float], atHeight y: Float, radius: Float) {
        let n = Self.sliceCount
        let center = y / (height / Float(n - 1))
        for i in max(0, Int(center))...min(n - 1, Int(center) + 1) {
            let distance = abs(Float(i) - center)
            let weight = min(max(1.6 * (1 - distance), 0), 1)
            values[i] += (radius - values[i]) * weight
        }
    }

    func apply(_ preset: Preset) {
        record(snapshot)
        setProfile(preset.curve)
        // 高腳杯：杯身配一根有球節的高足（已經有高足就保留原本的，只換杯身）
        if preset == .goblet && stem == nil {
            stem = Stem(kind: .knop, bottomRadius: radii[0])
            foot = nil
        }
    }

    // MARK: 貝氏曲線

    private func setProfile(_ curve: ProfileCurve) {
        profile = curve
        // 最頂的錨點有多高，陶器就有多高
        height = curve.height
        radii = curve.radii(layers: Self.sliceCount, minRadius: Self.minRadius, maxRadius: Self.maxRadius)
    }

    @ObservationIgnored private var fitCache: (radii: [Float], curve: ProfileCurve)?

    /// 畫面上要顯示、可以拉的曲線。手捏過的形狀沒有曲線，就先估一條近似的給使用者看，
    /// 真的拉了才換成曲線（那一刻形狀會稍微變一點，可以退回）
    var editableProfile: ProfileCurve {
        if let profile { return profile }
        if let cache = fitCache, cache.radii == radii { return cache.curve }
        let curve = ProfileCurve.fit(radii: radii, height: height)
        fitCache = (radii, curve)
        return curve
    }

    /// 拉好的曲線放回去：蓋子的曲線存進蓋子，壺身的曲線重新算半徑
    private func applyEdited(_ curve: ProfileCurve) {
        if isEditingLid {
            lid?.anchors = curve.anchors
        } else if isEditingHandle {
            handle?.anchors = curve.anchors
        } else if isEditingSpout {
            spout?.anchors = curve.anchors
        } else if isEditingStem {
            stem?.anchors = curve.anchors
        } else {
            setProfile(curve)
        }
    }

    /// 拖曳錨點（拖一次算一步，和手捏一樣用 beginStroke / endStroke 包起來）。
    /// 蓋子：最底的錨點是蓋緣，位置由壺口決定，不能拖；其他錨點不能超出蓋緣
    func moveAnchor(_ i: Int, to point: SIMD2<Float>) {
        var curve = editingCurve
        guard curve.anchors.indices.contains(i) else { return }
        if isEditingHandle, let handle {
            commitStrokeStart()
            moveHandleAnchor(i, of: handle, in: &curve, to: point)
        } else if isEditingSpout {
            commitStrokeStart()
            moveSpoutAnchor(i, in: &curve, to: point)
        } else if isEditingStem {
            commitStrokeStart()
            // 最底的錨點貼著轉盤（杯腳的外緣，只能左右拉）；最頂的錨點接在壺身底部，只能上下拉（高足的高度）
            curve.moveAnchor(i, to: point, minRadius: Stem.minRadius, maxRadius: Stem.maxRadius, topHeights: Stem.heights)
            if i == curve.count - 1 { curve.anchors[i].point.x = radii[0] }
        } else if isEditingLid {
            guard i > 0, let fit = lidFit else { return }
            commitStrokeStart()
            curve.moveAnchor(i, to: point, minRadius: 0, maxRadius: fit.edge, topHeights: Lid.topHeights)
        } else {
            commitStrokeStart()
            curve.moveAnchor(i, to: point, minRadius: Self.minRadius, maxRadius: Self.maxRadius, topHeights: Self.minHeight...Self.maxHeight)
        }
        applyEdited(curve)
    }

    func moveHandle(_ i: Int, outgoing: Bool, to point: SIMD2<Float>) {
        var curve = editingCurve
        guard curve.anchors.indices.contains(i) else { return }
        commitStrokeStart()
        curve.moveHandle(i, outgoing: outgoing, to: point)
        applyEdited(curve)
    }

    /// 在曲線上加錨點，回傳新錨點的索引
    func insertAnchor(segment k: Int, t: Float) -> Int? {
        var curve = editingCurve
        guard let index = curve.insert(segment: k, t: t) else { return nil }
        record(snapshot)
        applyEdited(curve)
        return index
    }

    func removeAnchor(_ i: Int) {
        var curve = editingCurve
        guard i > 0, i < curve.count - 1, curve.count > ProfileCurve.minAnchors else { return }
        record(snapshot)
        curve.remove(i)
        applyEdited(curve)
    }

    func setAnchorCorner(_ i: Int, _ corner: Bool) {
        var curve = editingCurve
        guard curve.anchors.indices.contains(i) else { return }
        let anchor = curve.anchors[i]
        if corner ? anchor.corner : (anchor.isAuto && !anchor.corner) { return }
        record(snapshot)
        if corner { curve.makeCorner(i) } else { curve.makeAuto(i) }
        applyEdited(curve)
    }

    // MARK: 蓋子

    /// 加上或拿掉蓋子。新蓋子是壓蓋、微微隆起、頂上一顆珠紐
    func setLidEnabled(_ on: Bool) {
        guard on != (lid != nil) else { return }
        record(snapshot)
        if on {
            lid = Lid(edge: LidFit(spec: spec, style: .overlay).edge)
        } else {
            lid = nil
            lidBands = []
            bandPart = .body
            lidOpen = false
            if editTarget == .lid { editTarget = .body }
        }
    }

    func setLidStyle(_ style: Lid.Style) {
        guard let current = lid, current.style != style else { return }
        record(snapshot)
        lid?.style = style
    }

    func setKnob(_ knob: Lid.Knob) {
        guard let current = lid, current.knob != knob else { return }
        record(snapshot)
        lid?.knob = knob
    }

    /// 紐的大小、高度滑桿：拖一次算一步
    func setKnobSize(_ value: Float) {
        guard lid != nil else { return }
        commitStrokeStart()
        lid?.knobSize = min(max(value, 0), 1)
    }

    func setKnobHeight(_ value: Float) {
        guard lid != nil else { return }
        commitStrokeStart()
        lid?.knobHeight = min(max(value, 0), 1)
    }

    // MARK: 圈足

    /// 加上圈足時拿掉高足（兩個都是壺身底下的東西，只能選一個）
    func setFootEnabled(_ on: Bool) {
        guard on != (foot != nil) else { return }
        record(snapshot)
        foot = on ? Foot() : nil
        if on {
            stem = nil
            if editTarget == .stem { editTarget = .body }
        }
    }

    // MARK: 高足

    /// 加上高足、換種類或拿掉（nil）。換種類時換成那一種的預設形狀。加上高足時拿掉圈足
    func setStemKind(_ kind: Stem.Kind?) {
        guard kind != stem?.kind else { return }
        record(snapshot)
        if let kind {
            stem = Stem(kind: kind, bottomRadius: radii[0])
            foot = nil
        } else {
            stem = nil
            if editTarget == .stem { editTarget = .body }
        }
    }

    /// 圈足的高度、寬度滑桿：拖一次算一步
    func setFootHeight(_ value: Float) {
        guard foot != nil else { return }
        commitStrokeStart()
        foot?.height = min(max(value, 0), 1)
    }

    func setFootWidth(_ value: Float) {
        guard foot != nil else { return }
        commitStrokeStart()
        foot?.width = min(max(value, 0), 1)
    }

    func setFootFlare(_ value: Float) {
        guard foot != nil else { return }
        commitStrokeStart()
        foot?.flare = min(max(value, 0), 1)
    }

    /// 挖足／外加圈足：換樣式時高度換成那一種的預設（外加的圈足矮一點）
    func setFootStyle(_ style: Foot.Style) {
        guard let foot, foot.style != style else { return }
        record(snapshot)
        self.foot = Foot(style: style, height: style == .ring ? 0.3 : 0.4, width: foot.width, flare: foot.flare)
    }

    // MARK: 杯托

    /// 加上或拿掉杯托。新杯托的直徑依杯底與杯口的大小決定
    func setSaucerEnabled(_ on: Bool) {
        guard on != (saucer != nil) else { return }
        record(snapshot)
        saucer = on ? Saucer(cupRadius: saucerContactRadius, rimRadius: radii[radii.count - 1]) : nil
    }

    /// 杯托的直徑、深度、托圈滑桿：拖一次算一步
    func setSaucerRadius(_ value: Float) {
        guard saucer != nil else { return }
        commitStrokeStart()
        saucer?.radius = min(max(value, Saucer.radii.lowerBound), Saucer.radii.upperBound)
    }

    func setSaucerDepth(_ value: Float) {
        guard saucer != nil else { return }
        commitStrokeStart()
        saucer?.depth = min(max(value, Saucer.depths.lowerBound), Saucer.depths.upperBound)
    }

    func setSaucerRing(_ value: Float) {
        guard saucer != nil else { return }
        commitStrokeStart()
        saucer?.ring = min(max(value, 0), 1)
    }

    // MARK: 杯壁厚度

    /// 杯壁厚度滑桿：拖一次算一步
    func setWall(_ value: Float) {
        commitStrokeStart()
        wall = min(max(value, Self.walls.lowerBound), Self.walls.upperBound)
    }

    // MARK: 把手

    /// 把手的錨點：接點只能沿著壺身上下滑；提梁的頂端在轉軸上、一定高過蓋子；其他錨點自由拉
    private func moveHandleAnchor(_ i: Int, of handle: Handle, in curve: inout ProfileCurve, to point: SIMD2<Float>) {
        let n = curve.count
        if handle.isAttached(i) {
            var y = point.y
            if i == 0 { y = min(y, curve.anchors[1].point.y - Handle.gap) } else { y = max(y, curve.anchors[n - 2].point.y + Handle.gap) }
            let heights = Handle.attachHeights(spec)
            y = min(max(y, heights.lowerBound), heights.upperBound)
            curve.anchors[i].point = [spec.surfaceDistance(at: y, direction: handle.direction), y]
        } else if handle.kind == .bail && i == n - 1 {
            let y = min(max(point.y, minBailApex, curve.anchors[n - 2].point.y + Handle.gap), 0.9)
            curve.anchors[i].point = [0, y]
        } else {
            curve.moveAnchor(i, to: point, minRadius: 0, maxRadius: 0.6, topHeights: 0...1)
        }
    }

    /// 加上把手、換種類或拿掉（nil）。換種類時換成那一種的預設形狀
    func setHandleKind(_ kind: Handle.Kind?) {
        guard kind != handle?.kind else { return }
        record(snapshot)
        if let kind {
            var newHandle = Handle(kind: kind, spec: spec, minApex: minBailApex)
            if let old = handle {
                newHandle.section = old.section
                newHandle.width = old.width
            }
            handle = newHandle
        } else {
            handle = nil
            if editTarget == .handle { editTarget = .body }
        }
    }

    func setHandleSection(_ section: Handle.Section) {
        guard let current = handle, current.section != section else { return }
        record(snapshot)
        handle?.section = section
    }

    /// 粗細、寬度滑桿：拖一次算一步
    func setHandleThickness(_ value: Float) {
        guard handle != nil else { return }
        commitStrokeStart()
        handle?.thickness = min(max(value, 0), 1)
    }

    func setHandleWidth(_ value: Float) {
        guard handle != nil else { return }
        commitStrokeStart()
        handle?.width = min(max(value, 0), 1)
    }

    // MARK: 壺嘴

    /// 壺嘴的錨點：根部只能沿著壺身上下滑；嘴口靠近口沿的高度時自動對齊（三山齊）；其他錨點自由拉
    private func moveSpoutAnchor(_ i: Int, in curve: inout ProfileCurve, to point: SIMD2<Float>) {
        let n = curve.count
        if i == 0 {
            let heights = Spout.baseHeights(spec)
            let y = min(max(point.y, heights.lowerBound), min(heights.upperBound, curve.anchors[1].point.y - Spout.gap))
            curve.anchors[0].point = [spec.surfaceDistance(at: y, direction: Spout.direction), y]
            return
        }
        var target = point
        if i == n - 1 {
            let rim = spec.rimTop
            if abs(target.y - rim) < Spout.snapDistance { target.y = rim }
        }
        curve.moveAnchor(i, to: target, minRadius: 0, maxRadius: 0.6, topHeights: 0...1)
    }

    /// 嘴口和口沿一樣高（三山齊）
    var spoutLevelWithRim: Bool {
        guard let tip = spout?.anchors.last else { return false }
        return abs(tip.point.y - spec.rimTop) < 0.0005
    }

    /// 加上壺嘴、換種類或拿掉（nil）。換種類時換成那一種的預設形狀，粗細與出水孔沿用
    func setSpoutKind(_ kind: Spout.Kind?) {
        guard kind != spout?.kind else { return }
        record(snapshot)
        if let kind {
            var newSpout = Spout(kind: kind, spec: spec)
            if let old = spout {
                newSpout.holes = old.holes
                newSpout.thickness = old.thickness
                newSpout.tip = old.tip
            }
            spout = newSpout
        } else {
            spout = nil
            if editTarget == .spout { editTarget = .body }
        }
    }

    func setSpoutHoles(_ holes: Spout.Holes) {
        guard let current = spout, current.holes != holes else { return }
        record(snapshot)
        spout?.holes = holes
    }

    /// 粗細、嘴口滑桿：拖一次算一步
    func setSpoutThickness(_ value: Float) {
        guard spout != nil else { return }
        commitStrokeStart()
        spout?.thickness = min(max(value, 0), 1)
    }

    func setSpoutTip(_ value: Float) {
        guard spout != nil else { return }
        commitStrokeStart()
        spout?.tip = min(max(value, 0), 1)
    }

    // MARK: 分段紋飾

    /// 外表面的輪廓：從杯腳（或底部）沿著表面走到口沿，每一點的半徑與走過的長度（公尺）
    private var surfaceProfile: [(radius: Float, arc: Float)] {
        var points: [SIMD2<Float>] = stemCurve.map(Stem.outline) ?? []
        let base = stemHeight
        let dy = height / Float(max(radii.count - 1, 1))
        for (i, r) in radii.enumerated() { points.append([r, base + Float(i) * dy]) }
        var result: [(radius: Float, arc: Float)] = []
        var arc: Float = 0
        for (i, p) in points.enumerated() {
            if i > 0 { arc += simd_distance(p, points[i - 1]) }
            result.append((p.x, arc))
        }
        return result
    }

    /// 繞一圈重複幾次：依這一段中間的周長與這一段的寬度，讓單位紋樣保持原本的長寬比；再乘上疏密
    private func repeats(_ band: Band, profile: [(radius: Float, arc: Float)]) -> Int {
        guard let total = profile.last?.arc, total > 0 else { return 12 }
        let target = (band.start + band.end) / 2 * total
        var radius = profile[0].radius
        for i in profile.indices.dropFirst() where profile[i].arc >= target {
            let a = profile[i - 1], b = profile[i]
            let f = b.arc > a.arc ? (target - a.arc) / (b.arc - a.arc) : 0
            radius = a.radius + (b.radius - a.radius) * f
            break
        }
        let circumference = radius * Self.outlinePerimeter(sides: baseShape.sides)
        let cell = max(band.width * total, 0.001) * band.ornament.aspect
        let count = circumference / cell * pow(2, band.density)
        return min(max(Int(count.rounded()), 1), 240)
    }

    /// 畫面與匯出用的紋飾資料（沒有分段紋飾就是 nil）
    var decoration: DecorationSpec? {
        guard !bands.isEmpty else { return nil }
        let profile = surfaceProfile
        let resolved = bands.map { band in
            ResolvedBand(ornament: band.ornament, ink: band.ink.color(glaze: glaze.color).rgb, metal: band.ink.isMetal,
                         start: band.start, end: band.end, flipped: band.flipped, repeats: repeats(band, profile: profile))
        }
        return DecorationSpec(bands: resolved, pattern: pattern, glaze: glaze.color.rgb, tilesAround: tilesAround, tilesUp: tilesUp)
    }

    /// 正在改的那一組紋飾：壺身的，或蓋子的（有蓋子而且選了「蓋子」時）
    private var partBands: [Band] {
        get { bandPart == .lid && lid != nil ? lidBands : bands }
        set {
            if bandPart == .lid && lid != nil { lidBands = newValue } else { bands = newValue }
        }
    }

    /// 畫面上列出的紋飾（正在改的那一組）
    var editingBands: [Band] { partBands }

    /// 蓋子外面的輪廓：從蓋緣沿著直立的一圈往上，再沿著頂面走到中心（和蓋子網格的 v 一致）
    private var lidSurfaceProfile: [(radius: Float, arc: Float)]? {
        guard let lid, let fit = lidFit else { return nil }
        let curve = lid.curve(edge: fit.edge)
        var points: [SIMD2<Float>] = [[fit.edge, 0], [fit.edge, fit.band]]
        for segment in curve.segments {
            for k in 1...20 {
                let p = segment.point(at: Float(k) / 20)
                points.append([max(p.x, 0), p.y + fit.band])
            }
        }
        if let last = points.last, last.x > 0.0005 { points.append([0, last.y]) }
        var result: [(radius: Float, arc: Float)] = []
        var arc: Float = 0
        for (i, p) in points.enumerated() {
            if i > 0 { arc += simd_distance(p, points[i - 1]) }
            result.append((p.x, arc))
        }
        return result
    }

    /// 蓋子的紋飾資料（蓋子沒有紋飾就是 nil）。蓋子用自己的一張貼圖：v = 0 在蓋緣、1 在蓋頂中心
    var lidDecoration: DecorationSpec? {
        guard !lidBands.isEmpty, let profile = lidSurfaceProfile else { return nil }
        let resolved = lidBands.map { band in
            ResolvedBand(ornament: band.ornament, ink: band.ink.color(glaze: glaze.color).rgb, metal: band.ink.isMetal,
                         start: band.start, end: band.end, flipped: band.flipped, repeats: repeats(band, profile: profile))
        }
        return DecorationSpec(bands: resolved, pattern: pattern, glaze: glaze.color.rgb, tilesAround: tilesAround, tilesUp: tilesUp)
    }

    /// 加一段紋飾：放在目前最大的空白裡。回傳新那一段的 id（已經滿了就是 nil）
    @discardableResult
    func addBand(_ ornament: Ornament = .keyFret) -> UUID? {
        guard partBands.count < Band.maxCount else { return nil }
        let sorted = partBands.sorted { $0.start < $1.start }
        var gap: (start: Float, end: Float) = (0, 0)
        var cursor: Float = 0
        for band in sorted {
            if band.start - cursor > gap.end - gap.start { gap = (cursor, band.start) }
            cursor = max(cursor, band.end)
        }
        if 1 - cursor > gap.end - gap.start { gap = (cursor, 1) }
        let room = gap.end - gap.start
        let width: Float = room > 0.02 ? min(0.1, room * 0.8) : 0.06
        let center: Float = room > 0.02 ? (gap.start + gap.end) / 2 : 0.5
        record(snapshot)
        let band = Band(ornament: ornament, start: center - width / 2, end: center + width / 2).validated()
        partBands.append(band)
        return band.id
    }

    func removeBand(_ id: UUID) {
        guard partBands.contains(where: { $0.id == id }) else { return }
        record(snapshot)
        partBands.removeAll { $0.id == id }
    }

    /// 換紋樣、顏色、翻轉：點一下算一步
    func updateBand(_ id: UUID, _ change: (inout Band) -> Void) {
        guard let i = partBands.firstIndex(where: { $0.id == id }) else { return }
        var band = partBands[i]
        change(&band)
        band = band.validated()
        guard band != partBands[i] else { return }
        record(snapshot)
        partBands[i] = band
    }

    /// 上緣、下緣、疏密滑桿：拖一次算一步。下緣不能超過上緣（至少留一點寬度）
    func setBandStart(_ id: UUID, _ value: Float) {
        guard let i = partBands.firstIndex(where: { $0.id == id }) else { return }
        commitStrokeStart()
        let end = partBands[i].end
        partBands[i].start = min(max(value, 0), end - Band.minWidth)
    }

    func setBandEnd(_ id: UUID, _ value: Float) {
        guard let i = partBands.firstIndex(where: { $0.id == id }) else { return }
        commitStrokeStart()
        let start = partBands[i].start
        partBands[i].end = max(min(value, 1), start + Band.minWidth)
    }

    func setBandDensity(_ id: UUID, _ value: Float) {
        guard let i = partBands.firstIndex(where: { $0.id == id }) else { return }
        commitStrokeStart()
        partBands[i].density = min(max(value, -1), 1)
    }

    /// 一鍵套用一組紋飾（取代原本的）；整面花紋改成素面，紋飾才清楚
    func applyBands(_ preset: [Band]) {
        record(snapshot)
        partBands = preset.map { $0.validated() }
        if pattern != .photo && !pattern.isTexture { pattern = .plain }
    }

    func clearBands() {
        guard !partBands.isEmpty else { return }
        record(snapshot)
        partBands = []
    }

    enum Preset: CaseIterable, Identifiable {
        case clay, cup, bowl, vase, goblet

        var id: Self { self }

        var title: String {
            switch self {
            case .clay: "泥團"
            case .cup: "杯子"
            case .bowl: "碗"
            case .vase: "花瓶"
            case .goblet: "高腳杯"
            }
        }

        var symbol: String {
            switch self {
            case .clay: "circle.fill"
            case .cup: "cup.and.saucer.fill"
            case .bowl: "fork.knife"
            case .vase: "drop.fill"
            case .goblet: "wineglass"
            }
        }

        /// 預設造型的輪廓曲線（半徑、高度，公尺）。控制桿都是自動算的
        var curve: ProfileCurve {
            typealias A = ProfileCurve.Anchor
            let h = PotteryModel.defaultHeight
            switch self {
            case .clay:
                return ProfileCurve(anchors: [A(0.10, 0), A(0.10, h / 2), A(0.10, h)])
            case .cup:
                return ProfileCurve(anchors: [A(0.08, 0), A(0.09, h / 2), A(0.10, h)])
            case .bowl:
                return ProfileCurve(anchors: [A(0.07, 0), A(0.15, 0.11), A(0.20, h)])
            case .vase:
                return ProfileCurve(anchors: [A(0.09, 0), A(0.145, 0.12), A(0.07, 0.25), A(0.05, h)])
            case .goblet:
                // 杯身：底部細細的接在高足上，往上鼓出再微微外撇（像圖片上的高腳杯）
                return ProfileCurve(anchors: [A(0.014, 0), A(0.034, 0.045), A(0.040, 0.10), A(0.046, 0.14)])
            }
        }

        var radii: [Float] {
            curve.radii(layers: PotteryModel.sliceCount, minRadius: PotteryModel.minRadius, maxRadius: PotteryModel.maxRadius)
        }
    }

    /// 釉面上的花紋。貼圖由程式畫出，再乘上釉色
    enum Pattern: String, Codable, CaseIterable, Identifiable, Hashable {
        /// 素面：只有釉色，沒有花紋（配分段紋飾用）
        case plain
        case stripes, checker, dots, waves, bands, diagonal, diamonds, zigzag, scales, hearts, stars, flowers, key, rings, plaid, leaves, photo
        /// 內建紋理（CC0 照片材質，見 Resources/CREDITS.md）。本身就有顏色，不乘釉色；和照片一樣重複拼貼
        case iceCrackle, jadeCrackle, crackle, dryMud, deepBlue, blueAgate, redAgate, flambe, blackMarble, greenStone, starTerrazzo, speckled

        var id: Self { self }

        /// 內建紋理在 Resources/Textures 裡的檔名（不含 .jpg）；程式畫的花紋與照片是 nil
        var textureFile: String? {
            switch self {
            case .iceCrackle: "texture-ice-crackle"
            case .jadeCrackle: "texture-jade-crackle"
            case .crackle: "texture-crackle"
            case .dryMud: "texture-dry-mud"
            case .deepBlue: "texture-deep-blue"
            case .blueAgate: "texture-blue-agate"
            case .redAgate: "texture-red-agate"
            case .flambe: "texture-flambe"
            case .blackMarble: "texture-black-marble"
            case .greenStone: "texture-green-stone"
            case .starTerrazzo: "texture-star-terrazzo"
            case .speckled: "texture-speckled"
            default: nil
            }
        }

        var isTexture: Bool { textureFile != nil }

        /// 花紋列（程式畫的花紋＋照片）與紋理列
        static var drawn: [Pattern] { allCases.filter { !$0.isTexture } }
        static var textures: [Pattern] { allCases.filter(\.isTexture) }

        var title: String {
            switch self {
            case .plain: "素面"
            case .stripes: "條紋"
            case .checker: "方格"
            case .dots: "圓點"
            case .waves: "波浪"
            case .bands: "橫條"
            case .diagonal: "斜紋"
            case .diamonds: "菱形"
            case .zigzag: "鋸齒"
            case .scales: "魚鱗"
            case .hearts: "愛心"
            case .stars: "星星"
            case .flowers: "花朵"
            case .key: "回紋"
            case .rings: "圓圈"
            case .plaid: "格紋"
            case .leaves: "葉子"
            case .photo: "照片"
            case .iceCrackle: "冰裂"
            case .jadeCrackle: "翠玉開片"
            case .crackle: "開片"
            case .dryMud: "泥裂"
            case .deepBlue: "霽藍"
            case .blueAgate: "藍瑪瑙"
            case .redAgate: "紅瑪瑙"
            case .flambe: "窯變"
            case .blackMarble: "黑大理石"
            case .greenStone: "青石"
            case .starTerrazzo: "星空"
            case .speckled: "粗陶"
            }
        }
    }

    /// 底面的形狀。sides = 0 代表圓，其餘是正多邊形的邊數
    enum BaseShape: String, Codable, CaseIterable, Identifiable {
        case circle, triangle, square, hexagon

        var id: Self { self }

        var sides: Int {
            switch self {
            case .circle: 0
            case .triangle: 3
            case .square: 4
            case .hexagon: 6
            }
        }

        var title: String {
            switch self {
            case .circle: "圓形"
            case .triangle: "三角"
            case .square: "四方"
            case .hexagon: "六角"
            }
        }
    }

    enum Glaze: String, Codable, CaseIterable, Identifiable {
        case clay, red, blue, green, yellow, white
        /// 傳統色釉：瓷白（青花、釉裡紅的底）、青瓷、豇豆紅、霽紅、黑釉
        case porcelain, celadon, peachBloom, jihong, black

        var id: Self { self }

        var title: String {
            switch self {
            case .clay: "陶土"
            case .red: "紅"
            case .blue: "藍"
            case .green: "綠"
            case .yellow: "黃"
            case .white: "白"
            case .porcelain: "瓷白"
            case .celadon: "青瓷"
            case .peachBloom: "豇豆紅"
            case .jihong: "霽紅"
            case .black: "黑釉"
            }
        }

        var color: UIColor {
            switch self {
            case .clay: UIColor(red: 0.72, green: 0.45, blue: 0.30, alpha: 1)
            case .red: UIColor(red: 0.85, green: 0.22, blue: 0.20, alpha: 1)
            case .blue: UIColor(red: 0.20, green: 0.42, blue: 0.80, alpha: 1)
            case .green: UIColor(red: 0.25, green: 0.65, blue: 0.40, alpha: 1)
            case .yellow: UIColor(red: 0.96, green: 0.78, blue: 0.20, alpha: 1)
            case .white: UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1)
            case .porcelain: UIColor(red: 0.92, green: 0.94, blue: 0.94, alpha: 1)
            case .celadon: UIColor(red: 0.56, green: 0.71, blue: 0.59, alpha: 1)
            case .peachBloom: UIColor(red: 0.80, green: 0.50, blue: 0.48, alpha: 1)
            case .jihong: UIColor(red: 0.58, green: 0.10, blue: 0.11, alpha: 1)
            case .black: UIColor(red: 0.09, green: 0.075, blue: 0.065, alpha: 1)
            }
        }
    }
}

/// 擠出一件陶器所需的資料（相同就不用重建）
struct VesselSpec: Equatable {
    var radii: [Float]
    var height: Float
    var sides: Int
    var twist: Float
    var tiles: TileSpec?
    /// 杯壁厚度（公尺，垂直於陶壁量）：陶器 6 mm，玻璃 3 mm
    var wallThickness: Float = 0.006
    /// 嵌蓋要在壺口內做一圈承口
    var ledge = false
    /// 挖足（nil 就是平底，或是外加的圈足）
    var foot: FootSpec?
    /// 外加圈足挖空處的半徑：高足的網格底下改成一圈著地、中間挖空（nil 是實心的高足底面）
    var ringFootInner: Float?
    /// 花紋的 u 往後挪多少（一圈是 1）：有壺嘴時把花紋中心轉到側面
    var patternShift: Float = 0
    /// 高足的高度（公尺，沒有高足是 0）：壺身坐在高足上面
    var stemHeight: Float = 0
    /// 高足外壁沿著輪廓的長度（公尺）。花紋的 v 從杯腳沿著表面量到口沿，高足和壺身接得起來
    var stemLength: Float = 0

    /// 整件的高度（高足＋壺身）
    var totalHeight: Float { stemHeight + height }

    /// 壺身外壁從底到口沿著輪廓的長度（公尺）
    var bodyLength: Float {
        let dy = height / Float(max(radii.count - 1, 1))
        var length: Float = 0
        for i in radii.indices.dropFirst() {
            let dr = radii[i] - radii[i - 1]
            length += (dr * dr + dy * dy).squareRoot()
        }
        return length
    }

    /// 整件外表面從杯腳（或底部）量到口沿的長度
    var surfaceLength: Float { stemLength + bodyLength }
}

/// 照片拼貼：繞一圈、從底到口各幾張（整數）。張數改變時，網格的 UV 要重算
struct TileSpec: Equatable {
    var around: Int
    var up: Int
}

/// 相機繞著陶器轉：yaw 水平角、pitch 仰角（往下看為正）、distance 距離（公尺）
struct CameraPose: Equatable {
    var yaw: Float
    var pitch: Float
    var distance: Float

    static let maxPitch: Float = 1.5   // 約 86°，再高就和向上的方向重疊
    /// 預設的相機距離（公尺）。轉盤縮小之後，可以靠得比較近，預設的陶器在畫面裡就比較大
    static let defaultDistance: Float = 0.82
    static let start = CameraPose(yaw: 0, pitch: 0.5, distance: defaultDistance)

    enum Preset: CaseIterable, Identifiable {
        case front, side, top, solid

        var id: Self { self }

        var title: String {
            switch self {
            case .front: "前視"
            case .side: "側視"
            case .top: "上視"
            case .solid: "立體"
            }
        }

        var symbol: String {
            switch self {
            case .front: "rectangle.portrait"
            case .side: "rectangle.portrait.rotate"
            case .top: "circle.dashed"
            case .solid: "cube"
            }
        }

        var pose: CameraPose {
            switch self {
            case .front: CameraPose(yaw: 0, pitch: 0, distance: defaultDistance)
            case .side: CameraPose(yaw: .pi / 2, pitch: 0, distance: defaultDistance)
            case .top: CameraPose(yaw: 0, pitch: maxPitch, distance: defaultDistance)
            case .solid: CameraPose(yaw: 0.6, pitch: 0.5, distance: defaultDistance)
            }
        }
    }
}

extension UIColor {
    /// 紅綠藍（0…1）
    var rgb: SIMD3<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return [Float(r), Float(g), Float(b)]
    }

    /// 乘上係數讓顏色變暗（係數 < 1）
    func shaded(by factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * factor, green: g * factor, blue: b * factor, alpha: a)
    }
}
