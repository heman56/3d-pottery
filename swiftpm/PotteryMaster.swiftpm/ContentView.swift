import SwiftUI
import RealityKit
import PhotosUI
import UniformTypeIdentifiers

/// 按鈕的咖啡色
private let potteryAccent: Color = Color(red: 0.62, green: 0.38, blue: 0.22)

struct ContentView: View {
    @State private var model = PotteryModel()
    @State private var scene = PotteryScene()
    /// 拖曳時上一個手指位置，用來算移動量
    @State private var lastDragPoint: CGPoint?
    @State private var zoomStart: Float?
    @State private var isSculpting = false
    /// 拉曲線：這次拖曳抓住的點、按下去時有沒有抓到東西（已經判斷過）、選到的錨點
    @State private var curveGrab: CurveGrab?
    @State private var curvePressChecked = false
    @State private var selectedAnchor: Int?
    @State private var isFiring = false
    @State private var exportFile = PotteryFile()
    @State private var exportType = UTType.pottery
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var fileMessage: String?
    @Environment(\.scenePhase) private var scenePhase
    /// 有未存檔的改動時，開啟或新作品之前先問
    private enum PendingAction { case open, new, example(PotteryExample) }
    @State private var pendingAction: PendingAction?
    @State private var askUnsaved = false
    /// 先存檔、存好再做的動作
    @State private var afterSave: PendingAction?
    /// 打開的範例在「我的作品」裡已經有一份：問要打開改過的，還是重新複製原版
    @State private var existingCopy: PotteryExample?
    /// 上次沒存的作品（自動暫存）；有值時問使用者要不要接續
    @State private var restoreRecord: Autosave.Record?
    @State private var lastAutosave: PotteryModel.Mark?
    @State private var patternScroll: PotteryModel.Pattern?
    @State private var textureScroll: PotteryModel.Pattern?
    @State private var ornamentScroll: Ornament?
    /// 分段紋飾：選到哪一段；花紋頁是「整面花紋」還是「分段紋飾」
    @State private var selectedBand: UUID?
    @AppStorage("patternPage") private var patternPageName = PatternPage.allOver.rawValue
    @State private var viewHeight: CGFloat = 0
    @State private var headerFrame = CGRect.zero
    @State private var controlsFrame = CGRect.zero
    @State private var pickedItem: PhotosPickerItem?
    /// 選單分成四類（形狀／配件／花紋／質感），一次只展開一類，再點一次就收起來，空間留給轉盤。
    /// 記住使用者上次開的是哪一類（空字串是全部收起來）、配件選到哪一個
    @AppStorage("menuSection") private var menuSectionName = ""
    @AppStorage("menuPart") private var menuPartName = MenuPart.lid.rawValue

    private static let brown = Color(red: 0.45, green: 0.25, blue: 0.12)

    // body 拆成幾段、每段各自指定回傳型別：一個 body 疊了十幾個修飾詞，編譯器要花幾十秒推論型別，
    // 在 Swift Playgrounds（iPad）上會直接放棄（"unable to type-check this expression in reasonable time"）
    var body: some View {
        let content = ZStack {
            sceneView
            if isEditingCurve {
                CurveOverlay(curve: model.editingCurve, selected: validSelection, scene: scene, isLid: model.isEditingLid,
                             base: model.curveBase, planar: curvePlanar, sides: curveSides,
                             guide: model.isEditingSpout ? model.spec.rimTop : nil,
                             guideStart: model.spec.surfaceDistance(at: model.height, direction: [-1, 0, 0]))
                    .ignoresSafeArea()
            }
            overlayView
        }
        return withDialogs(withLifecycle(content))
    }

    private var sceneView: some View {
        let view = RealityView { (content: inout RealityViewCameraContent) in
            content.camera = .virtual
            content.add(scene.root)
            scene.start(in: content)
            scene.setGlaze(model.glaze)
            scene.setPattern(model.pattern)
            scene.setFinish(model.finish)
            scene.setGlass(model.glass)
            scene.ridgeSeed = model.ridgeSeed
            scene.setRidges(model.ridges)
            scene.rebuild(model.spec)
            scene.setLid(model.lid, spec: model.spec, decorated: !model.lidBands.isEmpty)
            scene.setHandle(model.handle, curve: model.handleCurve, spec: model.spec)
            scene.setSpout(model.spout, curve: model.spoutCurve, spec: model.spec, holes: model.finish != .glass)
            updateSaucer()
            scene.setStem(model.stemCurve, spec: model.spec)
            scene.setDecoration(model.decoration)
            scene.setLidDecoration(model.lidDecoration)
            scene.setFocusHeight(model.height, immediately: true)
            await scene.loadTextures()
            await scene.prepareRidgeSeed(model.nextRidgeSeed)
        }
        .gesture(dragGesture)
        .simultaneousGesture(zoomGesture)
        return withLayoutObservers(withRidgeObservers(withMaterialObservers(withLidObservers(withShapeObservers(view)))))
            .ignoresSafeArea()
    }

    /// 形狀、模式、相機改變時，更新 3D 場景
    private func withShapeObservers<V: View>(_ view: V) -> some View {
        view
            .onChange(of: model.spec) {
                scene.rebuild(model.spec)
                scene.setLid(model.lid, spec: model.spec, decorated: !model.lidBands.isEmpty)
                updateHandle()
                updateSpout()
                updateSaucer()
                updateStem()
            }
            // 拖曳中不移相機，放開時（curveDragEnded）再移
            .onChange(of: model.height) { if curveGrab == nil { scene.setFocusHeight(model.height) } }
            .onChange(of: model.mode) { scene.setMode(model.mode) }
            .onChange(of: model.showWireframe) { scene.setWireframe(model.showWireframe) }
            .onChange(of: model.camera) { scene.setCamera(model.camera) }
    }

    /// 蓋子改了就重做蓋子；拉蓋子的曲線、掀蓋時移動蓋子
    private func withLidObservers<V: View>(_ view: V) -> some View {
        view
            .onChange(of: model.lid) {
                scene.setLid(model.lid, spec: model.spec, decorated: !model.lidBands.isEmpty)
                updateHandle()   // 提梁要高過蓋子
            }
            .onChange(of: model.handle) { updateHandle() }
            .onChange(of: model.spout) { updateSpout() }
            .onChange(of: model.stem) {
                updateSaucer()   // 杯腳的大小改了，盤心坐的高度也可能改
                updateStem()
            }
            .onChange(of: model.saucer) { updateSaucer() }
            .onChange(of: model.lidBands.isEmpty) { scene.setLid(model.lid, spec: model.spec, decorated: !model.lidBands.isEmpty) }
            .onChange(of: handleAlignKey) { scene.setHandleEditing(alignDirection) }
            .onChange(of: model.lidOpen) { scene.setLidPose(open: model.lidOpen, editing: isEditingLid) }
            .onChange(of: isEditingLid) { scene.setLidPose(open: model.lidOpen, editing: isEditingLid) }
            .onChange(of: model.editTarget) { selectedAnchor = nil }
    }

    private func updateHandle() {
        scene.setHandle(model.handle, curve: model.handleCurve, spec: model.spec)
    }

    private func updateSpout() {
        scene.setSpout(model.spout, curve: model.spoutCurve, spec: model.spec, holes: model.finish != .glass)
    }

    private func updateStem() {
        scene.setStem(model.stemCurve, spec: model.spec, refocus: curveGrab == nil)
    }

    private func updateSaucer() {
        scene.setSaucer(model.saucer, cupRadius: model.saucerContactRadius, wall: model.wallThickness,
                        sides: model.spec.sides, seat: model.saucerSeat)
    }

    /// 拉把手、壺嘴的曲線時，轉盤要轉到它的方向停住；換了把手種類（方向不同）也要重轉
    private var handleAlignKey: String {
        if isEditingHandle { return model.handle?.kind.rawValue ?? "" }
        if isEditingCurve && model.isEditingSpout { return "spout" }
        return ""
    }

    private var alignDirection: SIMD3<Float>? {
        if isEditingHandle { return model.handle?.direction }
        if isEditingCurve && model.isEditingSpout { return Spout.direction }
        return nil
    }

    /// 花紋、照片、釉色、質感、拉坯紋改變時，更新材質
    private func withMaterialObservers<V: View>(_ view: V) -> some View {
        view
            .onChange(of: model.pattern) { scene.setPattern(model.pattern) }
            .onChange(of: model.photo) { Task { await scene.setPhoto(model.photo) } }
            .onChange(of: pickedItem) { loadPickedPhoto() }
            .onChange(of: model.glaze) { scene.setGlaze(model.glaze) }
            .onChange(of: model.finish) { scene.setFinish(model.finish) }
            .onChange(of: model.glass) { scene.setGlass(model.glass) }
            .onChange(of: model.decoration) { scene.setDecoration(model.decoration) }
            .onChange(of: model.lidDecoration) { scene.setLidDecoration(model.lidDecoration) }
    }

    private func withRidgeObservers<V: View>(_ view: V) -> some View {
        view
            .onChange(of: model.ridges) { scene.setRidges(model.ridges) }
            .onChange(of: model.ridgeSeed) { Task { await scene.setRidgeSeed(model.ridgeSeed) } }
            .onChange(of: model.nextRidgeSeed) { Task { await scene.prepareRidgeSeed(model.nextRidgeSeed) } }
    }

    private func withLayoutObservers<V: View>(_ view: V) -> some View {
        view
            // 選單收合／展開的動畫結束後，再重算一次陶器的位置，避免動畫途中量到的高度留下來
            .onChange(of: menuSectionName) {
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    updateInsets()
                }
            }
            .onGeometryChange(for: CGSize.self, of: { (proxy: GeometryProxy) in proxy.size }, action: { (size: CGSize) in
                scene.setViewport(size)
                viewHeight = size.height
                updateInsets()
            })
    }

    private var headerView: some View {
        VStack(spacing: 4) {
            Text("製陶大師")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
            Text(hint)
                .font(.system(.title3, design: .rounded, weight: .medium))
            if model.fileName != nil || model.isDirty {
                Text(fileTitle)
                    .font(.system(.callout, design: .rounded, weight: .medium))
                    .opacity(0.75)
            }
        }
        .foregroundStyle(Self.brown)
        .allowsHitTesting(false)
        .onGeometryChange(for: CGRect.self, of: { (proxy: GeometryProxy) in proxy.frame(in: .global) }, action: { (frame: CGRect) in
            headerFrame = frame
            updateInsets()
        })
    }

    /// 標題下面的檔名；有改動還沒存就在後面加「•」
    private var fileTitle: String {
        let name: String = model.fileName ?? "未命名"
        return model.isDirty ? name + " •" : name
    }

    /// 退回、重做很常用：放大，放在模型的左右兩側，拇指好按
    private var undoRedoView: some View {
        HStack {
            FloatingButton(title: "退回", symbol: "arrow.uturn.backward", isEnabled: model.canUndo) {
                model.undo()
            }
            Spacer()
            FloatingButton(title: "重做", symbol: "arrow.uturn.forward", isEnabled: model.canRedo) {
                model.redo()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var overlayView: some View {
        VStack {
            headerView
            undoRedoView
            if model.mode == .sculpt {
                sculptToolRow
            }
            controls
                .onGeometryChange(for: CGRect.self, of: { (proxy: GeometryProxy) in proxy.frame(in: .global) }, action: { (frame: CGRect) in
                    controlsFrame = frame
                    updateInsets()
                })
        }
        .padding()
        .overlay(alignment: .topTrailing) { fileMenu.padding() }
    }

    /// 開 App 時問要不要接續上次的作品，並定時自動暫存
    private func withLifecycle<V: View>(_ view: V) -> some View {
        view
            .task {
                restoreRecord = Autosave.read()
                // 隔一段時間暫存一次，App 當掉或被系統收掉也不會全部丟失
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    autosave()
                }
            }
            .onChange(of: scenePhase) { if scenePhase != .active { autosave() } }
    }

    private var exportFilename: String {
        if model.fileURL != nil, let name = model.fileName { return name }
        // 從範例開始做的：預設檔名用範例的名字加日期
        if let name = model.fileName { return name + " " + Date.now.formatted(.iso8601.year().month().day()) }
        return Self.defaultName
    }

    private var restoreBinding: Binding<Bool> {
        Binding<Bool>(get: { restoreRecord != nil }, set: { _ in })
    }

    private var messageBinding: Binding<Bool> {
        Binding<Bool>(get: { fileMessage != nil }, set: { if !$0 { fileMessage = nil } })
    }

    private func withDialogs<V: View>(_ view: V) -> some View {
        withMessageDialogs(withFileDialogs(view))
    }

    private func withFileDialogs<V: View>(_ view: V) -> some View {
        view
            .fileExporter(isPresented: $showExporter, document: exportFile, contentType: exportType,
                          defaultFilename: exportFilename) { (result: Result<URL, Error>) in
                switch result {
                case .success(let url):
                    if exportType == .pottery { didSave(to: url) }
                case .failure(let error):
                    afterSave = nil
                    if (error as? CocoaError)?.code != .userCancelled { fileMessage = "存檔失敗：\(error.localizedDescription)" }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pottery]) { (result: Result<URL, Error>) in
                openPottery(result)
            }
            // 開啟、存檔的視窗一打開就在「我的作品」
            .fileDialogDefaultDirectory(Workspace.folder)
    }

    private func withMessageDialogs<V: View>(_ view: V) -> some View {
        view
            .confirmationDialog("目前的作品還沒存檔", isPresented: $askUnsaved, titleVisibility: .visible) {
                Button("儲存") {
                    afterSave = pendingAction
                    save()
                }
                Button("不存檔", role: .destructive) {
                    if let action = pendingAction { perform(action) }
                }
                Button("取消", role: .cancel) { pendingAction = nil }
            } message: {
                Text("要先存起來嗎？")
            }
            .confirmationDialog(existingCopyTitle, isPresented: existingCopyBinding, titleVisibility: .visible) {
                if let example = existingCopy {
                    Button("打開我改過的") {
                        existingCopy = nil
                        if let url = Workspace.url(named: example.title) { openFile(url) }
                    }
                    Button("重新複製一份原版") {
                        existingCopy = nil
                        openExample(example)
                    }
                }
                Button("取消", role: .cancel) { existingCopy = nil }
            } message: {
                Text("經典範例打開時會複製一份到「我的作品」，按「儲存」就存在那一份，不會改到內建的範例。")
            }
            .alert("上次的作品還沒存檔", isPresented: restoreBinding) {
                Button("接續") {
                    if let record = restoreRecord {
                        model.load(record.document, name: record.name, saved: false)
                        restoreRecord = nil
                    }
                }
                Button("重新開始", role: .cancel) {
                    Autosave.remove()
                    restoreRecord = nil
                }
            } message: {
                Text("要接著做上次的陶器嗎？")
            }
            .alert("製陶大師", isPresented: messageBinding) {
                Button("好") {}
            } message: {
                Text(fileMessage ?? "")
            }
    }

    // MARK: 存檔／匯出

    private static var defaultName: String {
        "陶器 " + Date.now.formatted(.iso8601.year().month().day())
    }

    /// 右上角的「檔案」選單：存成 .pottery（可以再載入）、開啟、匯出 .glb（給 Blender 等軟體）
    private var fileMenu: some View {
        Menu {
            Button("新作品", systemImage: "plus") { request(.new) }
            Button("開啟作品…", systemImage: "folder") { request(.open) }
            Menu("經典範例", systemImage: "books.vertical") {
                ForEach(PotteryExample.Category.allCases) { category in
                    Section(category.title) {
                        ForEach(category.examples) { example in
                            Button(example.numberedTitle) { request(.example(example)) }
                        }
                    }
                }
            }
            Divider()
            Button("儲存", systemImage: "square.and.arrow.down") { save() }
            Button("另存新檔…", systemImage: "square.and.arrow.down.on.square") { saveAs() }
            Divider()
            Button("匯出 3D 模型（.glb）", systemImage: "cube") {
                let input = GLBExport.input(for: model)
                guard let data = GLBExport.make(input) else {
                    fileMessage = "匯出失敗。"
                    return
                }
                exportFile = PotteryFile(data: data)
                exportType = .glb
                presentExporter()
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(potteryAccent))
        }
        .accessibilityLabel("檔案")
    }

    /// 開啟、新作品：有沒存的改動就先問
    private func request(_ action: PendingAction) {
        if model.isDirty {
            pendingAction = action
            askUnsaved = true
        } else {
            perform(action)
        }
    }

    private func perform(_ action: PendingAction) {
        pendingAction = nil
        switch action {
        case .open: showImporter = true
        case .new:
            model.startNew()
            Autosave.remove()
            lastAutosave = nil
        case .example(let example):
            if Workspace.exists(named: example.title) {
                // 上一個對話框還在關，等它關好再問
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    existingCopy = example
                }
            } else {
                openExample(example)
            }
        }
    }

    private var existingCopyTitle: String {
        "「我的作品」裡已經有「\(existingCopy?.title ?? "")」"
    }

    private var existingCopyBinding: Binding<Bool> {
        Binding<Bool>(get: { existingCopy != nil }, set: { if !$0 { existingCopy = nil } })
    }

    /// 打開經典範例，並複製一份到「我的作品」（名字重複就加編號）。之後按「儲存」直接存在那一份
    private func openExample(_ example: PotteryExample) {
        let document: PotteryDocument
        do {
            document = try example.document()
        } catch {
            fileMessage = "範例開啟失敗：\(error.localizedDescription)"
            return
        }
        model.load(document, name: example.title)
        Autosave.remove()
        lastAutosave = nil
        guard let url = Workspace.freshURL(named: example.title) else { return }
        do {
            let data = try model.makeDocument().encoded()
            try data.write(to: url, options: .atomic)
            model.markSaved(name: url.deletingPathExtension().lastPathComponent, url: url)
        } catch {
            fileMessage = "範例複製到「我的作品」失敗：\(error.localizedDescription)"
        }
    }

    /// 儲存：已經有檔案位置就直接覆蓋，否則（或寫入失敗）問存哪裡
    private func save() {
        guard let url = model.fileURL, let data = try? model.makeDocument().encoded() else {
            saveAs()
            return
        }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            try data.write(to: url)
            didSave(to: url)
        } catch {
            saveAs()
        }
    }

    private func saveAs() {
        let data: Data
        do {
            data = try model.makeDocument().encoded()
        } catch {
            afterSave = nil
            fileMessage = "存檔失敗：\(error.localizedDescription)"
            return
        }
        exportFile = PotteryFile(data: data)
        exportType = .pottery
        presentExporter()
    }

    /// 打開「存到哪裡」的視窗。先關掉再打開（上次沒開成的話旗標還是 true，再設 true 不會有反應），
    /// 並等一下：從「還沒存檔」對話框按「儲存」時，那個對話框還在關，馬上開會開不出來
    private func presentExporter() {
        showExporter = false
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            showExporter = true
        }
    }

    private func didSave(to url: URL) {
        model.markSaved(name: url.deletingPathExtension().lastPathComponent, url: url)
        Autosave.remove()
        lastAutosave = nil
        if let action = afterSave {
            afterSave = nil
            perform(action)
        }
    }

    /// 有改動就暫存；回到沒改動（存檔或退回到存檔時的樣子）就清掉暫存。
    /// 還在問「要不要接續上次的作品」時不動，免得蓋掉
    private func autosave() {
        guard restoreRecord == nil else { return }
        if model.isDirty {
            let mark = model.mark
            guard mark != lastAutosave else { return }
            Autosave.write(name: model.fileName, document: model.makeDocument())
            lastAutosave = mark
        } else if lastAutosave != nil {
            Autosave.remove()
            lastAutosave = nil
        }
    }

    private func openPottery(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            // 從「檔案」App 選到的檔案在 App 外面，要先取得存取權
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let document = try PotteryDocument.decode(try Data(contentsOf: url))
            model.load(document, name: url.deletingPathExtension().lastPathComponent, url: url)
            Autosave.remove()
            lastAutosave = nil
        } catch {
            fileMessage = "開啟失敗：\(error.localizedDescription)"
        }
    }

    /// 打開「我的作品」裡的檔案（App 自己的資料夾，不用另外取得存取權）
    private func openFile(_ url: URL) {
        do {
            let document = try PotteryDocument.decode(try Data(contentsOf: url))
            model.load(document, name: url.deletingPathExtension().lastPathComponent, url: url)
            Autosave.remove()
            lastAutosave = nil
        } catch {
            fileMessage = "開啟失敗：\(error.localizedDescription)"
        }
    }

    /// 花紋選單（程式畫的花紋＋照片）
    private var patternPicker: some View {
        patternStrip(PotteryModel.Pattern.drawn, scroll: $patternScroll, name: "花紋")
    }

    /// 紋理選單（內建的 CC0 照片材質）
    private var texturePicker: some View {
        patternStrip(PotteryModel.Pattern.textures, scroll: $textureScroll, name: "紋理")
    }

    /// 一排小圖，選到的有咖啡色框。滑鼠沒有橫向滾輪，所以兩端加了箭頭，一次翻 4 個
    private func patternStrip(_ all: [PotteryModel.Pattern], scroll: Binding<PotteryModel.Pattern?>, name: String) -> some View {
        func page(_ delta: Int) {
            let current = all.firstIndex(of: scroll.wrappedValue ?? all[0]) ?? 0
            withAnimation { scroll.wrappedValue = all[min(max(current + delta, 0), all.count - 1)] }
        }
        return HStack(spacing: 4) {
            Button { page(-4) } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold)).frame(width: 28, height: 48)
            }
            .accessibilityLabel("上一頁" + name)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(all) { pattern in
                        PatternCell(pattern: pattern, isSelected: model.pattern == pattern) {
                            model.setPattern(pattern)
                        }
                        .id(pattern)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 2)
                .padding(.vertical, 3)
            }
            .scrollPosition(id: scroll, anchor: .leading)
            Button { page(4) } label: {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold)).frame(width: 28, height: 48)
            }
            .accessibilityLabel("下一頁" + name)
        }
        .foregroundStyle(Self.brown)
    }

    /// 標題底部到面板頂端之間才是看得到陶器的地方，把陶器移到那裡的正中央
    private func updateInsets() {
        guard viewHeight > 0, controlsFrame.height > 0 else { return }
        scene.setInsets(top: headerFrame.maxY, bottom: viewHeight - controlsFrame.minY)
    }

    /// 把選到的照片讀進來。先縮到最長邊 1024 以內，省記憶體；照片只留在這台裝置上
    private func loadPickedPhoto() {
        guard let item = pickedItem else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else { return }
            let longest = max(image.size.width, image.size.height)
            let scale = min(1, 1024 / max(longest, 1))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            model.setPhoto(resized)
            pickedItem = nil
        }
    }

    private var hint: String {
        switch model.mode {
        case .sculpt where model.camera.pitch > 1.2:
            "從上面看不能塑形，換個角度吧！"
        case .sculpt:
            model.isEditingStem ? "拖曳圓點改變杯柄和杯腳，最頂的點上下拉改變高度"
                : model.isEditingSpout ? "拖曳圓點改變壺嘴，嘴口拉到虛線就和口沿一樣高（三山齊）"
                : model.isEditingHandle ? "拖曳圓點改變把手的形狀，兩端的點沿著壺身滑動"
                : model.isEditingLid ? "拖曳圓點改變蓋子的形狀，點一下曲線加一個點"
                : model.tool == .curve ? "拖曳圓點改變輪廓，點一下曲線加一個點" : "用手指在轉盤上拖曳，推出你想要的形狀！"
        case .look:
            "拖曳轉動視角，兩指開合放大縮小"
        }
    }

    // MARK: 手勢

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                switch model.mode {
                case .sculpt where usesCurve:
                    curveDragChanged(value)
                case .sculpt:
                    // 有杯托、高足時壺身墊高了：手指的高度先扣掉它們，才是壺身上的高度
                    let base = model.bodyBase
                    guard !isFiring, !scene.isTooSteepToSculpt,
                          let roughPoint = scene.profilePoint(at: value.location) else { return }
                    let rough = roughPoint - SIMD3<Float>(0, base, 0)
                    guard rough.y >= 0, rough.y <= model.height else { return }
                    // 先用轉軸平面估出高度與目前的半徑，再把平面移到外緣切點的位置重算一次
                    let depth = scene.tangentDepth(radius: model.surfaceRadius(atHeight: rough.y))
                    guard let raised = scene.profilePoint(at: value.location, towardCamera: depth) else { return }
                    let p = raised - SIMD3<Float>(0, base, 0)
                    guard p.y >= 0, p.y <= model.height else { return }
                    // 剖面平面通過轉軸，所以離轉軸的水平距離就是半徑
                    let fingerRadius = hypot(p.x, p.z)
                    if !isSculpting {
                        // 剛碰到：只記下手指與陶壁的距離，不改形狀
                        model.beginStroke()
                        model.beginSculpt(atHeight: p.y, fingerRadius: fingerRadius)
                        isSculpting = true
                    } else {
                        model.sculpt(atHeight: p.y, fingerRadius: fingerRadius)
                    }
                case .look:
                    let previous = lastDragPoint ?? value.location
                    model.orbit(dx: value.location.x - previous.x, dy: value.location.y - previous.y)
                    lastDragPoint = value.location
                }
            }
            .onEnded { value in
                if model.mode == .sculpt && usesCurve { curveDragEnded(value) }
                lastDragPoint = nil
                isSculpting = false
                model.endStroke()
            }
    }

    // MARK: 拉曲線

    /// 正在用曲線塑形（要畫曲線、接手勢）
    private var isEditingCurve: Bool {
        model.mode == .sculpt && usesCurve && !isFiring && model.camera.pitch <= 1.2
    }

    /// 用曲線塑形：選了「拉曲線」，或正在改蓋子（蓋子只能拉曲線）
    private var usesCurve: Bool {
        model.tool == .curve || model.isEditingLid || model.isEditingHandle || model.isEditingSpout || model.isEditingStem
    }

    /// 把手、壺嘴的曲線畫在通過轉軸的平面上
    private var curvePlanar: Bool { model.isEditingHandle || model.isEditingSpout }

    /// 正在拉把手的曲線：轉盤停在把手的方向
    private var isEditingHandle: Bool { isEditingCurve && model.isEditingHandle }

    /// 曲線畫在哪一邊：側把只有右邊；提梁、雙耳左右對稱，兩邊都畫
    private var curveSides: [Float] {
        if model.isEditingSpout { return [1] }
        return model.isEditingHandle && model.handle?.kind == .side ? [1] : [-1, 1]
    }

    /// 正在拉蓋子的曲線：蓋子抬起來
    private var isEditingLid: Bool { isEditingCurve && model.isEditingLid }

    /// 曲線座標加上多少才是陶器座標（蓋子抬起來的高度）
    private var curveOffset: Float { (model.isEditingLid ? scene.lidCurveOffset : 0) + model.curveBase }

    /// 選到的錨點；退回之後錨點可能變少，超出範圍就當作沒選
    private var validSelection: Int? {
        guard let i = selectedAnchor, model.editingCurve.anchors.indices.contains(i) else { return nil }
        return i
    }

    /// 按下去時找有沒有碰到點；有就跟著手指拖。剛按下、還沒移動時不改形狀
    private func curveDragChanged(_ value: DragGesture.Value) {
        guard isEditingCurve, !scene.isTooSteepToSculpt else { return }
        let curve = model.editingCurve
        let offset = curveOffset
        if !curvePressChecked {
            curvePressChecked = true
            if let hit = CurveHitTest.target(at: value.startLocation, curve: curve, selected: validSelection, offset: offset,
                                             planar: curvePlanar, sides: curveSides, scene: scene) {
                curveGrab = CurveGrab(target: hit.target, side: hit.side,
                                      offset: CGSize(width: hit.screen.x - value.startLocation.x, height: hit.screen.y - value.startLocation.y))
                if case .anchor(let i) = hit.target { selectedAnchor = i }
                model.beginStroke()
            }
        }
        guard var grab = curveGrab else { return }
        // 移動不到幾點當作點一下，形狀不動
        if !grab.moved && hypot(value.translation.width, value.translation.height) < 4 { return }
        grab.moved = true
        curveGrab = grab
        let finger = CGPoint(x: value.location.x + grab.offset.width, y: value.location.y + grab.offset.height)
        switch grab.target {
        case .anchor(let i):
            guard curve.anchors.indices.contains(i),
                  let p = scene.profileCoordinates(at: finger, side: grab.side, depthRadius: curve.anchors[i].point.x,
                                                   planar: curvePlanar) else { return }
            model.moveAnchor(i, to: [p.x, p.y - offset])
        case .handle(let i, let outgoing):
            guard curve.anchors.indices.contains(i) else { return }
            let control = curve.controlPoints(i)
            let depth = (outgoing ? control.out : control.in)?.x ?? curve.anchors[i].point.x
            guard let p = scene.profileCoordinates(at: finger, side: grab.side, depthRadius: max(depth, 0),
                                                   planar: curvePlanar) else { return }
            model.moveHandle(i, outgoing: outgoing, to: [p.x, p.y - offset])
        }
    }

    /// 放開：沒抓到點又沒怎麼移動，就是「點一下」——點在曲線上加錨點，點在空白處取消選取
    private func curveDragEnded(_ value: DragGesture.Value) {
        defer {
            curveGrab = nil
            curvePressChecked = false
            scene.setFocusHeight(model.height)
        }
        guard isEditingCurve, curveGrab == nil,
              hypot(value.translation.width, value.translation.height) < 8 else { return }
        let curve = model.editingCurve
        if let hit = CurveHitTest.segment(at: value.location, curve: curve, offset: curveOffset,
                                          planar: curvePlanar, sides: curveSides, scene: scene),
           let index = model.insertAnchor(segment: hit.segment, t: hit.t) {
            selectedAnchor = index
        } else {
            selectedAnchor = nil
        }
    }

    private var toolBinding: Binding<PotteryModel.SculptTool> {
        Binding<PotteryModel.SculptTool>(get: { model.tool }, set: { model.tool = $0 })
    }

    private var editTargetBinding: Binding<PotteryModel.EditTarget> {
        Binding<PotteryModel.EditTarget>(get: { model.editTarget }, set: { model.editTarget = $0 })
    }

    /// 塑形時浮在控制面板上方的一列：有蓋子時先選「壺身／蓋子」；壺身可以切換「拉曲線／手捏」，
    /// 選到錨點時再加上圓滑、尖角、刪除
    private var sculptToolRow: some View {
        HStack(spacing: 8) {
            if partCount > 0 {
                Picker("要改哪裡", selection: editTargetBinding) {
                    Text("壺身").tag(PotteryModel.EditTarget.body)
                    if model.lid != nil { Text("蓋子").tag(PotteryModel.EditTarget.lid) }
                    if model.handle != nil { Text("把手").tag(PotteryModel.EditTarget.handle) }
                    if model.spout != nil { Text("壺嘴").tag(PotteryModel.EditTarget.spout) }
                    if model.stem != nil { Text("高足").tag(PotteryModel.EditTarget.stem) }
                }
                .pickerStyle(.segmented)
                .frame(width: CGFloat(60 + 50 * partCount))
            }
            if model.editTarget == .body {
                Picker("塑形工具", selection: toolBinding) {
                    Label("拉曲線", systemImage: "point.topleft.down.to.point.bottomright.curvepath").tag(PotteryModel.SculptTool.curve)
                    Label("手捏", systemImage: "hand.draw").tag(PotteryModel.SculptTool.hand)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            if usesCurve, let i = validSelection {
                anchorButtons(i)
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    /// 有幾個配件可以拉曲線（蓋子、把手、壺嘴、高足）
    private var partCount: Int {
        [model.lid != nil, model.handle != nil, model.spout != nil, model.stem != nil].filter { $0 }.count
    }

    private func anchorButtons(_ i: Int) -> some View {
        let curve = model.editingCurve
        let anchor = curve.anchors[i]
        let isEnd = i == 0 || i == curve.count - 1
        return HStack(spacing: 6) {
            CapsuleButton(title: "圓滑", symbol: "circle", isOn: !anchor.corner) { model.setAnchorCorner(i, false) }
            CapsuleButton(title: "尖角", symbol: "diamond", isOn: anchor.corner) { model.setAnchorCorner(i, true) }
            CapsuleButton(title: "刪除", symbol: "trash", isEnabled: !isEnd && curve.count > ProfileCurve.minAnchors) {
                model.removeAnchor(i)
                selectedAnchor = nil
            }
        }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard model.mode == .look else { return }
                let start = zoomStart ?? model.camera.distance
                zoomStart = start
                model.zoom(to: start / Float(value.magnification))
            }
            .onEnded { _ in zoomStart = nil }
    }

    // MARK: 控制列

    /// 「照片」花紋的設定：選照片、調整左右與上下各拼幾張（整數，貼滿陶器外面）
    private var photoControls: some View {
        VStack(spacing: 6) {
            PhotosPicker(selection: $pickedItem, matching: .images) {
                Label(model.photo == nil ? "選擇照片" : "換一張照片", systemImage: "photo.on.rectangle")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(Capsule().fill(potteryAccent))
            }
            if model.photo != nil {
                tileControls
            }
        }
    }

    /// 照片與內建紋理的拼貼張數：左右、上下各幾張；「自動」依形狀讓每一塊維持原圖的長寬比
    private var tileControls: some View {
        VStack(spacing: 6) {
                tileSlider("左右", value: model.tilesAround) { model.setTilesAround($0) }
                HStack(spacing: 8) {
                    tileSlider("上下", value: model.tilesUp) { model.setTilesUp($0) }
                    Button {
                        model.fitTiles()
                    } label: {
                        Label("自動", systemImage: "wand.and.stars")
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(potteryAccent))
                    }
                    .buttonStyle(.plain)
                }
        }
    }

    /// 張數滑桿：整數 1 到 12，一格一張
    private func tileSlider(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 10) {
            Text("\(title) \(value) 張")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Self.brown)
                .frame(width: 84, alignment: .leading)
            Slider(
                value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
                in: 1...Double(PotteryModel.maxTiles), step: 1
            ) { editing in
                if editing { model.beginStroke() } else { model.endStroke() }
            }
            .tint(Self.brown)
        }
    }

    // MARK: 選單的分類

    private var menuSection: MenuSection? { MenuSection(rawValue: menuSectionName) }
    private var menuPart: MenuPart { MenuPart(rawValue: menuPartName) ?? .lid }

    /// 四個分類的頁籤：點一下展開那一類，再點一次收起來
    private var sectionTabs: some View {
        HStack(spacing: 6) {
            ForEach(MenuSection.allCases) { section in
                SectionTab(title: section.title, symbol: section.symbol, isOn: menuSection == section) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        menuSectionName = menuSection == section ? "" : section.rawValue
                    }
                }
            }
        }
    }

    /// 展開的那一類。每一列各自一個屬性，編譯器一次只要推論一小段
    @ViewBuilder private var sectionContent: some View {
        switch menuSection {
        case .shape:
            VStack(spacing: 10) {
                presetRow
                baseShapePicker
                twistRow
                wallRow
            }
        case .parts:
            partsSection
        case .pattern:
            VStack(spacing: 10) {
                Picker("花紋", selection: patternPageBinding) {
                    ForEach(PatternPage.allCases) { page in
                        Text(page == .bands && !(model.bands.isEmpty && model.lidBands.isEmpty) ? page.title + " ✓" : page.title).tag(page)
                    }
                }
                .pickerStyle(.segmented)
                if patternPage == .bands {
                    bandSection
                } else {
                    allOverSection
                }
            }
        case .finish:
            VStack(spacing: 10) {
                finishRow
                if model.finish == .glass { glassRow }
                glazeRow
            }
        case nil:
            EmptyView()
        }
    }

    private var patternPage: PatternPage { PatternPage(rawValue: patternPageName) ?? .allOver }

    private var patternPageBinding: Binding<PatternPage> {
        Binding<PatternPage>(get: { patternPage }, set: { patternPageName = $0.rawValue })
    }

    /// 整面花紋：程式畫的花紋（含素面、照片）與內建紋理；有分段紋飾時，它是紋飾底下的底
    private var allOverSection: some View {
        VStack(spacing: 10) {
            patternPicker
            if model.pattern == .photo {
                photoControls
            }
            texturePicker
            if model.pattern.isTexture {
                tileControls
            }
        }
    }

    private var menuPartBinding: Binding<MenuPart> {
        Binding<MenuPart>(get: { menuPart }, set: { menuPartName = $0.rawValue })
    }

    private func hasPart(_ part: MenuPart) -> Bool {
        switch part {
        case .foot: model.foot != nil
        case .stem: model.stem != nil
        case .saucer: model.saucer != nil
        case .lid: model.lid != nil
        case .handle: model.handle != nil
        case .spout: model.spout != nil
        }
    }

    /// 配件：先選圈足／蓋子／把手／壺嘴（加上的打勾），下面只顯示那一個的設定
    private var partsSection: some View {
        VStack(spacing: 8) {
            Picker("配件", selection: menuPartBinding) {
                ForEach(MenuPart.allCases) { part in
                    Text(hasPart(part) ? part.title + " ✓" : part.title).tag(part)
                }
            }
            .pickerStyle(.segmented)
            switch menuPart {
            case .foot: footRow
            case .stem: stemRow
            case .saucer: saucerRows
            case .lid: lidRows
            case .handle: handleRows
            case .spout: spoutRows
            }
        }
    }

    private var presetRow: some View {
        HStack(spacing: 10) {
            ForEach(PotteryModel.Preset.allCases) { preset in
                ToolButton(title: preset.title, symbol: preset.symbol) {
                    model.apply(preset)
                }
            }
        }
    }

    private var baseShapeBinding: Binding<PotteryModel.BaseShape> {
        Binding<PotteryModel.BaseShape>(get: { model.baseShape }, set: { model.setBaseShape($0) })
    }

    private var baseShapePicker: some View {
        Picker("底面", selection: baseShapeBinding) {
            ForEach(PotteryModel.BaseShape.allCases) { shape in
                Text(shape.title).tag(shape)
            }
        }
        .pickerStyle(.segmented)
    }

    private var twistBinding: Binding<Float> {
        Binding<Float>(get: { model.twist }, set: { model.setTwist($0) })
    }

    private var twistDegrees: Int {
        Int((model.twist * 180 / Float.pi).rounded())
    }

    private var twistRow: some View {
        HStack(spacing: 10) {
            Text("扭轉 \(twistDegrees)°")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Self.brown)
                .frame(width: 88, alignment: .leading)
            twistSlider
            twistResetButton
        }
    }

    /// 杯壁厚度：2～10 mm，半公釐一格。小杯小碗用薄一點才像瓷器
    private var wallRow: some View {
        let mm = Double(model.wall * 1000)
        let range: ClosedRange<Float> = (PotteryModel.walls.lowerBound * 1000)...(PotteryModel.walls.upperBound * 1000)
        let step: Float = 0.5
        return HStack(spacing: 10) {
            Text(String(format: "杯壁 %.1f mm", mm))
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Self.brown)
                .frame(width: 104, alignment: .leading)
            Slider(value: Binding(get: { model.wall * 1000 }, set: { model.setWall($0 / 1000) }),
                   in: range, step: step) { (editing: Bool) in
                if editing { model.beginStroke() } else { model.endStroke() }
            }
            .tint(Self.brown)
        }
    }

    private var twistSlider: some View {
        let limit: Float = PotteryModel.maxTwist
        let range: ClosedRange<Float> = -limit...limit
        // 15° 一格，常用的 30°、45°、90°、180° 都落在格線上
        let step: Float = Float.pi / 12
        return Slider(value: twistBinding, in: range, step: step) { (editing: Bool) in
            if editing { model.beginStroke() } else { model.endStroke() }
        }
        .tint(Self.brown)
    }

    private var twistResetButton: some View {
        let isZero: Bool = model.twist == 0
        return Button {
            model.resetTwist()
        } label: {
            Label("歸零", systemImage: "arrow.counterclockwise")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(Capsule().fill(potteryAccent))
                .opacity(isZero ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isZero)
    }

    private var ridgesBinding: Binding<Bool> {
        Binding<Bool>(get: { model.ridges }, set: { model.setRidges($0) })
    }

    /// 質感：十種排成兩列（一列五個），選到的是橘色；拉坯紋另外一個開關
    private var finishRow: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(Finish.allCases) { finish in
                    FinishButton(title: finish.title, isOn: model.finish == finish) {
                        model.setFinish(finish)
                    }
                }
            }
            HStack {
                Spacer()
                Toggle("拉坯紋", isOn: ridgesBinding)
                    .toggleStyle(.button)
                    .tint(potteryAccent)
                    .fixedSize()
            }
        }
    }

    /// 玻璃才有的設定。畫面上顯示「透明度」（1 − 不透明度），小朋友比較好懂
    private var transparencyBinding: Binding<Float> {
        Binding<Float>(get: { 1 - model.glass.opacity }, set: { model.setGlassOpacity(1 - $0) })
    }

    private var frostedBinding: Binding<Bool> {
        Binding<Bool>(get: { model.glass.frosted }, set: { model.setFrosted($0) })
    }

    private var glassRow: some View {
        let transparency = 1 - model.glass.opacity
        return HStack(spacing: 8) {
            Text("透明度 \(Int((transparency * 100).rounded()))%")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .frame(width: 96, alignment: .leading)
            Slider(value: transparencyBinding, in: (1 - GlassStyle.maxOpacity)...(1 - GlassStyle.minOpacity)) { (editing: Bool) in
                if editing { model.beginStroke() } else { model.endStroke() }
            }
            .tint(Self.brown)
            Toggle("霧面", isOn: frostedBinding)
                .toggleStyle(.button)
                .tint(potteryAccent)
                .fixedSize()
        }
    }

    // MARK: 蓋子

    private var lidStyleBinding: Binding<Lid.Style> {
        Binding<Lid.Style>(get: { model.lid?.style ?? .overlay }, set: { model.setLidStyle($0) })
    }

    private var knobBinding: Binding<Lid.Knob> {
        Binding<Lid.Knob>(get: { model.lid?.knob ?? .ball }, set: { model.setKnob($0) })
    }

    /// 蓋子：加不加蓋子、壓蓋或嵌蓋、掀蓋；有蓋子時再選紐，紐的大小與高度
    private var lidRows: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // 實心的膠囊按鈕：沒加蓋子時是咖啡色，加了變橘色，在米色背景上都看得清楚
                CapsuleButton(title: "蓋子", symbol: model.lid == nil ? "plus.circle" : "checkmark.circle.fill",
                              isOn: model.lid != nil) {
                    model.setLidEnabled(model.lid == nil)
                }
                .fixedSize()
                if model.lid != nil {
                    Picker("合法", selection: lidStyleBinding) {
                        ForEach(Lid.Style.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    CapsuleButton(title: "掀蓋", symbol: "arrow.up.circle", isOn: model.lidOpen) {
                        model.lidOpen.toggle()
                    }
                    .fixedSize()
                }
            }
            if model.lid != nil {
                knobRows
            }
        }
    }

    private var knobRows: some View {
        let knob = model.lid?.knob ?? .none
        return VStack(spacing: 6) {
            Picker("紐", selection: knobBinding) {
                ForEach(Lid.Knob.allCases) { knob in
                    Text(knob.title).tag(knob)
                }
            }
            .pickerStyle(.segmented)
            if knob != .none {
                HStack(spacing: 12) {
                    knobSlider("大小", value: model.lid?.knobSize ?? 0.5) { model.setKnobSize($0) }
                    knobSlider("高度", value: model.lid?.knobHeight ?? 0.5) { model.setKnobHeight($0) }
                }
            }
        }
    }

    private func knobSlider(_ title: String, value: Float, set: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Self.brown)
                .fixedSize()
            Slider(value: Binding(get: { value }, set: { set($0) }), in: 0...1) { (editing: Bool) in
                if editing { model.beginStroke() } else { model.endStroke() }
            }
            .tint(Self.brown)
        }
    }

    // MARK: 杯托

    /// 滑桿 0…1 和實際範圍之間換算
    private static func fraction(_ value: Float, in range: ClosedRange<Float>) -> Float {
        (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    private static func value(_ fraction: Float, in range: ClosedRange<Float>) -> Float {
        range.lowerBound + fraction * (range.upperBound - range.lowerBound)
    }

    /// 杯托：加不加；加了再調直徑、深度、托圈（0 是沒有托圈）
    private var saucerRows: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                CapsuleButton(title: "杯托", symbol: model.saucer == nil ? "plus.circle" : "checkmark.circle.fill",
                              isOn: model.saucer != nil) {
                    model.setSaucerEnabled(model.saucer == nil)
                }
                .fixedSize()
                if let saucer = model.saucer {
                    Text(String(format: "直徑 %.1f cm", Double(saucer.radius * 200)))
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Self.brown)
                        .fixedSize()
                    Slider(value: Binding(get: { Self.fraction(saucer.radius, in: Saucer.radii) },
                                          set: { model.setSaucerRadius(Self.value($0, in: Saucer.radii)) }), in: 0...1) { (editing: Bool) in
                        if editing { model.beginStroke() } else { model.endStroke() }
                    }
                    .tint(Self.brown)
                } else {
                    Text("墊在杯子底下的淺盤，端熱茶不燙手")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(Self.brown)
                    Spacer()
                }
            }
            if let saucer = model.saucer {
                HStack(spacing: 12) {
                    knobSlider("深度", value: Self.fraction(saucer.depth, in: Saucer.depths)) {
                        model.setSaucerDepth(Self.value($0, in: Saucer.depths))
                    }
                    knobSlider("托圈", value: saucer.ring) { model.setSaucerRing($0) }
                }
            }
        }
    }

    // MARK: 圈足

    private var footStyleBinding: Binding<Foot.Style> {
        Binding<Foot.Style>(get: { model.foot?.style ?? .ring }, set: { model.setFootStyle($0) })
    }

    /// 圈足：加不加、挖足或外加的圈足；加了再調高度、圈的寬度（外加的圈足還有外撇）
    private var footRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                CapsuleButton(title: "圈足", symbol: model.foot == nil ? "plus.circle" : "checkmark.circle.fill",
                              isOn: model.foot != nil) {
                    model.setFootEnabled(model.foot == nil)
                }
                .fixedSize()
                if model.foot != nil {
                    Picker("樣式", selection: footStyleBinding) {
                        ForEach(Foot.Style.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                } else {
                    Spacer()
                }
            }
            if let foot = model.foot {
                HStack(spacing: 10) {
                    knobSlider("高度", value: foot.height) { model.setFootHeight($0) }
                    knobSlider("寬度", value: foot.width) { model.setFootWidth($0) }
                    if foot.style == .ring {
                        knobSlider("外撇", value: foot.flare) { model.setFootFlare($0) }
                    }
                }
            }
        }
    }

    // MARK: 分段紋飾

    /// 選到的那一段（退回之後可能不見了）
    private var selectedBandValue: Band? {
        guard let id = selectedBand else { return nil }
        return model.editingBands.first { $0.id == id }
    }

    /// 分段紋飾：上面一排是每一段（口沿的在左邊），加一段、套用一組；選到一段時，下面改它的紋樣、顏色、位置
    private var bandSection: some View {
        VStack(spacing: 8) {
            if model.lid != nil {
                Picker("部位", selection: bandPartBinding) {
                    Text(model.bands.isEmpty ? "壺身" : "壺身 ✓").tag(PotteryModel.BandPart.body)
                    Text(model.lidBands.isEmpty ? "蓋子" : "蓋子 ✓").tag(PotteryModel.BandPart.lid)
                }
                .pickerStyle(.segmented)
            }
            bandListRow
            if let band = selectedBandValue {
                bandEditor(band)
            } else {
                Text(bandHint)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Self.brown)
            }
        }
    }

    private var editingLidBands: Bool { model.bandPart == .lid && model.lid != nil }

    private var bandHint: String {
        if !model.editingBands.isEmpty { return "點上面的一段來修改" }
        return editingLidBands ? "按「＋」在蓋子上加一段紋飾（0% 是蓋緣，100% 是蓋頂）" : "按「＋」加一段紋飾，或從「套用」選一組"
    }

    private var bandPartBinding: Binding<PotteryModel.BandPart> {
        Binding<PotteryModel.BandPart>(get: { model.bandPart }, set: {
            model.bandPart = $0
            selectedBand = nil
        })
    }

    private var bandListRow: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // 由上（口沿）往下（足部）排，和陶器上看到的順序一樣
                    ForEach(model.editingBands.sorted { $0.end > $1.end }) { band in
                        BandChip(band: band, isSelected: band.id == selectedBand) {
                            selectedBand = band.id == selectedBand ? nil : band.id
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            CapsuleButton(title: "", symbol: "plus", isEnabled: model.editingBands.count < Band.maxCount) {
                selectedBand = model.addBand()
            }
            .fixedSize()
            .accessibilityLabel("加一段紋飾")
            Menu {
                if !editingLidBands {
                    Button("青花瓷：足部蓮瓣、肩部如意、口沿回紋") {
                        model.applyBands(Band.blueAndWhite)
                        selectedBand = nil
                    }
                    Button("琺瑯彩：描金、纏枝花、蕉葉") {
                        model.applyBands(Band.enamel)
                        selectedBand = nil
                    }
                } else {
                    Button("青花蓋：蓋緣雙線、蓋面蓮瓣") {
                        model.applyBands(Band.blueAndWhiteLid)
                        selectedBand = nil
                    }
                }
                if !model.editingBands.isEmpty {
                    Divider()
                    Button("全部清除", role: .destructive) {
                        model.clearBands()
                        selectedBand = nil
                    }
                }
            } label: {
                Label("套用", systemImage: "wand.and.stars")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(Capsule().fill(potteryAccent))
            }
            .fixedSize()
        }
    }

    private func bandEditor(_ band: Band) -> some View {
        let id = band.id
        return VStack(spacing: 8) {
            ornamentStrip(band)
            inkRow(band)
            HStack(spacing: 12) {
                bandSlider("上緣", value: band.end) { model.setBandEnd(id, $0) }
                bandSlider("下緣", value: band.start) { model.setBandStart(id, $0) }
            }
            HStack(spacing: 8) {
                CapsuleButton(title: "翻轉", symbol: "arrow.up.arrow.down", isOn: band.flipped) {
                    model.updateBand(id) { $0.flipped.toggle() }
                }
                .fixedSize()
                knobSlider("疏密", value: (band.density + 1) / 2) { model.setBandDensity(id, $0 * 2 - 1) }
                CapsuleButton(title: "刪除", symbol: "trash") {
                    model.removeBand(id)
                    selectedBand = nil
                }
                .fixedSize()
            }
        }
    }

    /// 紋樣選單：二方連續在前、線條在後。和花紋選單一樣兩端有箭頭，一次翻 4 個
    private func ornamentStrip(_ band: Band) -> some View {
        let all = Ornament.allCases
        func page(_ delta: Int) {
            let current = all.firstIndex(of: ornamentScroll ?? all[0]) ?? 0
            withAnimation { ornamentScroll = all[min(max(current + delta, 0), all.count - 1)] }
        }
        return HStack(spacing: 4) {
            Button { page(-4) } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold)).frame(width: 28, height: 48)
            }
            .accessibilityLabel("上一頁紋樣")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(all) { ornament in
                        OrnamentCell(ornament: ornament, isSelected: band.ornament == ornament) {
                            model.updateBand(band.id) { $0.ornament = ornament }
                        }
                        .id(ornament)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 2)
                .padding(.vertical, 3)
            }
            .scrollPosition(id: $ornamentScroll, anchor: .leading)
            Button { page(4) } label: {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold)).frame(width: 28, height: 48)
            }
            .accessibilityLabel("下一頁紋樣")
        }
        .foregroundStyle(Self.brown)
    }

    /// 顏色：一排圓鈕，後面寫出選到的顏色名稱
    private func inkRow(_ band: Band) -> some View {
        HStack(spacing: 6) {
            ForEach(InkColor.allCases) { ink in
                InkButton(ink: ink, glaze: model.glaze.color, isSelected: band.ink == ink) {
                    model.updateBand(band.id) { $0.ink = ink }
                }
            }
            Text(band.ink.title)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Self.brown)
                .fixedSize()
        }
    }

    /// 位置滑桿：0% 是杯腳（或底部），100% 是口沿
    private func bandSlider(_ title: String, value: Float, set: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 6) {
            Text("\(title) \(Int((value * 100).rounded()))%")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Self.brown)
                .frame(width: 78, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { set($0) }), in: 0...1) { (editing: Bool) in
                if editing { model.beginStroke() } else { model.endStroke() }
            }
            .tint(Self.brown)
        }
    }

    // MARK: 高足

    private var stemKindBinding: Binding<Stem.Kind> {
        Binding<Stem.Kind>(get: { model.stem?.kind ?? .knop }, set: { model.setStemKind($0) })
    }

    /// 高足（杯柄＋杯腳）：加不加、哪一種起始形狀（直柄／球節／喇叭）；形狀用「塑形」裡的曲線拉。
    /// 和圈足只能選一個
    private var stemRow: some View {
        HStack(spacing: 8) {
            CapsuleButton(title: "高足", symbol: model.stem == nil ? "plus.circle" : "checkmark.circle.fill",
                          isOn: model.stem != nil) {
                model.setStemKind(model.stem == nil ? .knop : nil)
            }
            .fixedSize()
            if model.stem != nil {
                Picker("高足", selection: stemKindBinding) {
                    ForEach(Stem.Kind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Text("杯柄＋杯腳，像高腳杯")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Self.brown)
                Spacer()
            }
        }
    }

    // MARK: 把手

    private var handleKindBinding: Binding<Handle.Kind> {
        Binding<Handle.Kind>(get: { model.handle?.kind ?? .side }, set: { model.setHandleKind($0) })
    }

    private var handleSectionBinding: Binding<Handle.Section> {
        Binding<Handle.Section>(get: { model.handle?.section ?? .round }, set: { model.setHandleSection($0) })
    }

    /// 把手：加不加、哪一種（側把／提梁／雙耳）；有把手時再選截面（圓／扁）、粗細與寬度
    private var handleRows: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                CapsuleButton(title: "把手", symbol: model.handle == nil ? "plus.circle" : "checkmark.circle.fill",
                              isOn: model.handle != nil) {
                    model.setHandleKind(model.handle == nil ? .side : nil)
                }
                .fixedSize()
                if model.handle != nil {
                    Picker("把手", selection: handleKindBinding) {
                        ForEach(Handle.Kind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            if let handle = model.handle {
                HStack(spacing: 10) {
                    Picker("截面", selection: handleSectionBinding) {
                        ForEach(Handle.Section.allCases) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 90)
                    knobSlider("粗細", value: handle.thickness) { model.setHandleThickness($0) }
                    if handle.section == .flat {
                        knobSlider("寬度", value: handle.width) { model.setHandleWidth($0) }
                    }
                }
            }
        }
    }

    // MARK: 壺嘴

    private var spoutKindBinding: Binding<Spout.Kind> {
        Binding<Spout.Kind>(get: { model.spout?.kind ?? .curved }, set: { model.setSpoutKind($0) })
    }

    private var spoutHolesBinding: Binding<Spout.Holes> {
        Binding<Spout.Holes>(get: { model.spout?.holes ?? .mesh }, set: { model.setSpoutHoles($0) })
    }

    /// 壺嘴：加不加、哪一種（直嘴／一彎嘴／二彎嘴）；有壺嘴時再選出水孔、粗細與嘴口大小
    private var spoutRows: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                CapsuleButton(title: "壺嘴", symbol: model.spout == nil ? "plus.circle" : "checkmark.circle.fill",
                              isOn: model.spout != nil) {
                    model.setSpoutKind(model.spout == nil ? .curved : nil)
                }
                .fixedSize()
                if model.spout != nil {
                    Picker("壺嘴", selection: spoutKindBinding) {
                        ForEach(Spout.Kind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            if let spout = model.spout {
                HStack(spacing: 10) {
                    // 玻璃看得穿，不畫出水孔
                    if model.finish != .glass {
                        Picker("出水孔", selection: spoutHolesBinding) {
                            ForEach(Spout.Holes.allCases) { holes in
                                Text(holes.title).tag(holes)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 110)
                    }
                    knobSlider("粗細", value: spout.thickness) { model.setSpoutThickness($0) }
                    knobSlider("嘴口", value: spout.tip) { model.setSpoutTip($0) }
                }
            }
        }
    }

    private var glazeRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(PotteryModel.Glaze.allCases) { glaze in
                    GlazeButton(glaze: glaze, isSelected: model.glaze == glaze) {
                        model.setGlaze(glaze)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ToolButton(title: "塑形", symbol: "hand.draw.fill", isOn: model.mode == .sculpt) {
                    model.mode = .sculpt
                }
                ToolButton(title: "檢視", symbol: "rotate.3d", isOn: model.mode == .look) {
                    model.mode = .look
                }
                Divider().frame(height: 40)
                ToolButton(title: "網格", symbol: "grid", isOn: model.showWireframe) {
                    model.showWireframe.toggle()
                }
                ToolButton(title: "入窯", symbol: "flame.fill", isEnabled: !isFiring) {
                    isFiring = true
                    scene.fire {
                        isFiring = false
                        // 燒好的陶器上了釉：原本是啞光（生坯）就換成亮釉；使用者已選別的質感就不動
                        if model.finish == .matte { model.setFinish(.glossy) }
                    }
                }
            }

            sectionTabs
            if menuSection != nil {
                sectionContent
                    .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: 480)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
    }
}

/// 模型兩側的大圓鈕（退回／重做）
private struct FloatingButton: View {
    let title: String
    let symbol: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .bold))
                Text(title)
                    .font(.system(.footnote, design: .rounded, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(width: 76, height: 76)
            .background(Circle().fill(potteryAccent))
            .shadow(radius: 3)
            .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// 選單的四個分類
private enum MenuSection: String, CaseIterable, Identifiable {
    case shape, parts, pattern, finish

    var id: Self { self }

    var title: String {
        switch self {
        case .shape: "形狀"
        case .parts: "配件"
        case .pattern: "花紋"
        case .finish: "質感"
        }
    }

    var symbol: String {
        switch self {
        case .shape: "cylinder.split.1x2"
        case .parts: "puzzlepiece.extension"
        case .pattern: "paintpalette"
        case .finish: "sparkles"
        }
    }
}

/// 質感的按鈕：平分格子的寬度，字太長（拉絲金屬）時自動縮小
private struct FinishButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(isOn ? Color.orange : potteryAccent))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 花紋頁的兩種：整面花紋、分段紋飾
private enum PatternPage: String, CaseIterable, Identifiable {
    case allOver, bands

    var id: Self { self }

    var title: String {
        switch self {
        case .allOver: "整面花紋"
        case .bands: "分段紋飾"
        }
    }
}

/// 分段紋飾的一段：小圖加名字，選到的是橘色
private struct BandChip: View {
    let band: Band
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(band.ink.color(glaze: .gray)))
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                Text(band.ornament.title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(Capsule().fill(isSelected ? Color.orange : potteryAccent))
        }
        .buttonStyle(.plain)
    }
}

/// 紋樣選單的一格：小圖加名字
private struct OrnamentCell: View {
    let ornament: Ornament
    let isSelected: Bool
    let action: () -> Void

    private static let brown = Color(red: 0.45, green: 0.25, blue: 0.12)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Group {
                    if let thumb = DecorationRenderer.thumbnail(ornament) {
                        Image(uiImage: thumb).resizable().interpolation(.medium)
                    } else {
                        Color.white
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Self.brown : Color.gray.opacity(0.4), lineWidth: isSelected ? 3 : 1))
                Text(ornament.title)
                    .font(.system(size: 12, weight: isSelected ? .bold : .regular, design: .rounded))
                    .foregroundStyle(isSelected ? Self.brown : Color.secondary)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ornament.title)
    }
}

/// 紋飾顏色的圓鈕：描金畫成漸層，看得出是金屬
private struct InkButton: View {
    let ink: InkColor
    let glaze: UIColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(ink.isMetal
                      ? AnyShapeStyle(LinearGradient(colors: [Color(red: 1, green: 0.9, blue: 0.55), Color(ink.color(glaze: glaze)),
                                                              Color(red: 0.55, green: 0.4, blue: 0.12)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                      : AnyShapeStyle(Color(ink.color(glaze: glaze))))
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(Color.white, lineWidth: isSelected ? 4 : 0))
                .shadow(radius: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ink.title)
    }
}

/// 「配件」裡的六種配件
private enum MenuPart: String, CaseIterable, Identifiable {
    case foot, stem, saucer, lid, handle, spout

    var id: Self { self }

    var title: String {
        switch self {
        case .foot: "圈足"
        case .stem: "高足"
        case .saucer: "杯托"
        case .lid: "蓋子"
        case .handle: "把手"
        case .spout: "壺嘴"
        }
    }
}

/// 分類頁籤：圖示和文字排成一列，平分整列的寬度；展開的那一類是橘色，旁邊有向下的箭頭
private struct SectionTab: View {
    let title: String
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title)
                Image(systemName: isOn ? "chevron.down" : "chevron.up")
                    .font(.system(size: 10, weight: .bold))
            }
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 12).fill(isOn ? Color.orange : potteryAccent))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 塑形工具列上的小膠囊按鈕（圓滑、尖角、刪除）
private struct CapsuleButton: View {
    let title: String
    let symbol: String
    var isOn = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(Capsule().fill(isOn ? Color.orange : potteryAccent))
                .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// 圖示在上、文字在下的大按鈕（小朋友的手指比較粗，至少 56 點高）
private struct ToolButton: View {
    let title: String
    let symbol: String
    var isOn = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.title2)
                Text(title)
                    .font(.system(.footnote, design: .rounded, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(minWidth: 52, minHeight: 52)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isOn ? Color.orange : potteryAccent)
            )
            .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// 釉色圓鈕
private struct GlazeButton: View {
    let glaze: PotteryModel.Glaze
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(glaze.color))
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(Color.white, lineWidth: isSelected ? 5 : 0))
                .shadow(radius: 3)
        }
        .accessibilityLabel("釉色：\(glaze.title)")
    }
}

/// 花紋列的一格：縮圖加名字，選到的有咖啡色框
private struct PatternCell: View {
    let pattern: PotteryModel.Pattern
    let isSelected: Bool
    let action: () -> Void

    private static let brown = Color(red: 0.45, green: 0.25, blue: 0.12)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                thumbnail
                    .frame(width: 48, height: 48)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(border)
                Text(pattern.title)
                    .font(.system(size: 12, weight: isSelected ? .bold : .regular, design: .rounded))
                    .foregroundStyle(isSelected ? Self.brown : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pattern.title)
    }

    @ViewBuilder private var thumbnail: some View {
        if let thumb = PotteryScene.patternThumbnail(pattern) {
            Image(uiImage: thumb).resizable().interpolation(.medium)
        } else {
            Image(systemName: "photo").resizable().scaledToFit().padding(12).foregroundStyle(Self.brown)
        }
    }

    private var border: some View {
        RoundedRectangle(cornerRadius: 8)
            .stroke(isSelected ? Self.brown : Color.gray.opacity(0.4), lineWidth: isSelected ? 3 : 1)
    }
}
