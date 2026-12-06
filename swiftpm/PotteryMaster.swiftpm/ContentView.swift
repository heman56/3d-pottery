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
    private enum PendingAction { case open, new }
    @State private var pendingAction: PendingAction?
    @State private var askUnsaved = false
    /// 先存檔、存好再做的動作
    @State private var afterSave: PendingAction?
    /// 上次沒存的作品（自動暫存）；有值時問使用者要不要接續
    @State private var restoreRecord: Autosave.Record?
    @State private var lastAutosave: PotteryModel.Mark?
    @State private var patternScroll: PotteryModel.Pattern?
    @State private var textureScroll: PotteryModel.Pattern?
    @State private var viewHeight: CGFloat = 0
    @State private var headerFrame = CGRect.zero
    @State private var controlsFrame = CGRect.zero
    @State private var pickedItem: PhotosPickerItem?
    /// 選單收起來時，3D 畫面可以用更大的空間；塑形／檢視兩個模式的按鈕仍然留著。記住使用者的選擇
    @AppStorage("menuCollapsed") private var menuCollapsed = false

    private static let brown = Color(red: 0.45, green: 0.25, blue: 0.12)

    // body 拆成幾段、每段各自指定回傳型別：一個 body 疊了十幾個修飾詞，編譯器要花幾十秒推論型別，
    // 在 Swift Playgrounds（iPad）上會直接放棄（"unable to type-check this expression in reasonable time"）
    var body: some View {
        let content = ZStack {
            sceneView
            if isEditingCurve {
                CurveOverlay(curve: model.editingCurve, selected: validSelection, scene: scene, isLid: model.isEditingLid,
                             planar: model.isEditingHandle, sides: curveSides)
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
            scene.setLid(model.lid, spec: model.spec)
            scene.setHandle(model.handle, curve: model.handleCurve, spec: model.spec)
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
                scene.setLid(model.lid, spec: model.spec)
                updateHandle()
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
                scene.setLid(model.lid, spec: model.spec)
                updateHandle()   // 提梁要高過蓋子
            }
            .onChange(of: model.handle) { updateHandle() }
            .onChange(of: handleAlignKey) { scene.setHandleEditing(isEditingHandle ? model.handle?.direction : nil) }
            .onChange(of: model.lidOpen) { scene.setLidPose(open: model.lidOpen, editing: isEditingLid) }
            .onChange(of: isEditingLid) { scene.setLidPose(open: model.lidOpen, editing: isEditingLid) }
            .onChange(of: model.editTarget) { selectedAnchor = nil }
    }

    private func updateHandle() {
        scene.setHandle(model.handle, curve: model.handleCurve, spec: model.spec)
    }

    /// 拉把手的曲線時，轉盤要轉到把手的方向停住；換了把手種類（方向不同）也要重轉
    private var handleAlignKey: String {
        isEditingHandle ? (model.handle?.kind.rawValue ?? "") : ""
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
            .onChange(of: menuCollapsed) {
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
            Divider()
            Button("儲存", systemImage: "square.and.arrow.down") { save() }
            Button("另存新檔…", systemImage: "square.and.arrow.down.on.square") { saveAs() }
            Divider()
            Button("匯出 3D 模型（.glb）", systemImage: "cube") {
                let input = GLBExport.Input(spec: model.spec, glaze: model.glaze, pattern: model.pattern,
                                            finish: model.finish, glass: model.glass, lid: model.lid,
                                            handle: model.handle, handleCurve: model.handleCurve, ridges: model.ridges, ridgeSeed: model.ridgeSeed, photo: model.photo)
                guard let data = GLBExport.make(input) else {
                    fileMessage = "匯出失敗。"
                    return
                }
                exportFile = PotteryFile(data: data)
                exportType = .glb
                showExporter = true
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
        guard let data = try? model.makeDocument().encoded() else { return }
        exportFile = PotteryFile(data: data)
        exportType = .pottery
        showExporter = true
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
            model.isEditingHandle ? "拖曳圓點改變把手的形狀，兩端的點沿著壺身滑動"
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
                    guard !isFiring, !scene.isTooSteepToSculpt,
                          let rough = scene.profilePoint(at: value.location),
                          rough.y >= 0, rough.y <= model.height else { return }
                    // 先用轉軸平面估出高度與目前的半徑，再把平面移到外緣切點的位置重算一次
                    let depth = scene.tangentDepth(radius: model.surfaceRadius(atHeight: rough.y))
                    guard let p = scene.profilePoint(at: value.location, towardCamera: depth),
                          p.y >= 0, p.y <= model.height else { return }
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
    private var usesCurve: Bool { model.tool == .curve || model.isEditingLid || model.isEditingHandle }

    /// 正在拉把手的曲線：轉盤停在把手的方向
    private var isEditingHandle: Bool { isEditingCurve && model.isEditingHandle }

    /// 曲線畫在哪一邊：側把只有右邊；提梁、雙耳左右對稱，兩邊都畫
    private var curveSides: [Float] {
        model.isEditingHandle && model.handle?.kind == .side ? [1] : [-1, 1]
    }

    /// 正在拉蓋子的曲線：蓋子抬起來
    private var isEditingLid: Bool { isEditingCurve && model.isEditingLid }

    /// 曲線座標加上多少才是陶器座標（蓋子抬起來的高度）
    private var curveOffset: Float { model.isEditingLid ? scene.lidCurveOffset : 0 }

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
                                             planar: model.isEditingHandle, sides: curveSides, scene: scene) {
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
                                                   planar: model.isEditingHandle) else { return }
            model.moveAnchor(i, to: [p.x, p.y - offset])
        case .handle(let i, let outgoing):
            guard curve.anchors.indices.contains(i) else { return }
            let control = curve.controlPoints(i)
            let depth = (outgoing ? control.out : control.in)?.x ?? curve.anchors[i].point.x
            guard let p = scene.profileCoordinates(at: finger, side: grab.side, depthRadius: max(depth, 0),
                                                   planar: model.isEditingHandle) else { return }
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
                                          planar: model.isEditingHandle, sides: curveSides, scene: scene),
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
            if model.lid != nil || model.handle != nil {
                Picker("要改哪裡", selection: editTargetBinding) {
                    Text("壺身").tag(PotteryModel.EditTarget.body)
                    if model.lid != nil { Text("蓋子").tag(PotteryModel.EditTarget.lid) }
                    if model.handle != nil { Text("把手").tag(PotteryModel.EditTarget.handle) }
                }
                .pickerStyle(.segmented)
                .frame(width: model.lid != nil && model.handle != nil ? 160 : 110)
            }
            if !model.isEditingLid && !model.isEditingHandle {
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

    /// 形狀、底面、扭轉、花紋、釉色：可以整個收起來。
    /// 每一列各自一個屬性，編譯器一次只要推論一小段
    private var menuBody: some View {
        VStack(spacing: 10) {
            presetRow
            baseShapePicker
            twistRow
            lidRows
            handleRows
            patternPicker
            if model.pattern == .photo {
                photoControls
            }
            texturePicker
            if model.pattern.isTexture {
                tileControls
            }
            finishRow
            if model.finish == .glass { glassRow }
            glazeRow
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

    private var finishBinding: Binding<Finish> {
        Binding<Finish>(get: { model.finish }, set: { model.setFinish($0) })
    }

    private var ridgesBinding: Binding<Bool> {
        Binding<Bool>(get: { model.ridges }, set: { model.setRidges($0) })
    }

    private var finishRow: some View {
        HStack(spacing: 8) {
            Picker("質感", selection: finishBinding) {
                ForEach(Finish.allCases) { finish in
                    Text(finish.title).tag(finish)
                }
            }
            .pickerStyle(.segmented)

            Toggle("拉坯紋", isOn: ridgesBinding)
                .toggleStyle(.button)
                .tint(potteryAccent)
                .fixedSize()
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

    private var glazeRow: some View {
        HStack(spacing: 12) {
            ForEach(PotteryModel.Glaze.allCases) { glaze in
                GlazeButton(glaze: glaze, isSelected: model.glaze == glaze) {
                    model.setGlaze(glaze)
                }
            }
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
                ToolButton(title: menuCollapsed ? "展開" : "收合", symbol: menuCollapsed ? "chevron.up" : "chevron.down") {
                    withAnimation(.easeInOut(duration: 0.25)) { menuCollapsed.toggle() }
                }
                // 切換時整顆重新建立，不在動畫中原地改圖示與文字（模擬器上偶爾在更新圖示排版時當掉）
                .id(menuCollapsed)
            }

            if !menuCollapsed {
                menuBody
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
        .accessibilityLabel("釉色")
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
