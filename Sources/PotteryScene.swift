import SwiftUI
import RealityKit
import ImageIO

/// 3D 場景：轉盤、陶器、相機與燈光
@MainActor
final class PotteryScene {
    let root = Entity()
    private let turntable = Entity()
    /// 陶器分成三層：內底、內壁、外側，各是一個子物件。
    /// 玻璃是半透明的，RealityKit 以「物件」為單位決定先畫誰，三層放在同一個網格裡時，後面的杯壁有時會蓋到前面。
    /// 拆開後用 ModelSortGroup 固定順序：內底 → 內壁 → 外側（越後面畫的越在上層）
    private let pot = Entity()
    private let potFloor = ModelEntity()
    private let potInner = ModelEntity()
    private let potOuter = ModelEntity()
    private var potLayers: [ModelEntity] { [potOuter, potInner, potFloor] }   // 順序同 faceMaterials：0 外側、1 內壁、2 內底
    /// 蓋子：外面（上釉）與底下（不上釉）兩層，放在陶器底下，跟著轉盤一起轉
    private let lid = Entity()
    private let lidOuter = ModelEntity()
    private let lidUnder = ModelEntity()
    private var lidFit: LidFit?
    /// 蓋子最高點離坐落處多高（含紐）
    private var lidTop: Float = 0
    /// 蓋子往上抬多高、往後傾斜幾度（弧度）：拉蓋子的曲線時抬起來，掀蓋時抬更高再斜放。慢慢移過去
    private var lidLift: Float = 0
    private var lidTargetLift: Float = 0
    private var lidTilt: Float = 0
    private var lidTargetTilt: Float = 0
    /// 把手（側把、提梁、雙耳），上釉的那一層材質
    private let handleEntity = ModelEntity()
    /// 把手最高點的高度（提梁會比壺高很多，相機要看得到）
    private var handleTop: Float = 0
    /// 轉盤目前轉到的角度（弧度）。拉把手的曲線時，轉盤轉到把手在畫面右側後停住（handleAlign 是把手的方向）
    private var turntableAngle: Float = 0
    private var handleAlign: SIMD3<Float>?
    /// 壺嘴：外面（上釉）、管子裡面（同壺的內側）、深色（出水孔與管子深處）三層
    private let spoutOuter = ModelEntity()
    private let spoutInner = ModelEntity()
    private let spoutDark = ModelEntity()
    private var spoutTop: Float = 0
    /// 高足（杯柄＋杯腳）：放在轉盤上，壺身（pot，連同蓋子、把手、壺嘴）往上墊高 stemHeight
    private let stemEntity = ModelEntity()
    private var stemHeight: Float = 0
    /// 杯托：放在轉盤上，高足（或壺身）坐在杯托的盤心上（往上墊高 saucerSeat）
    private let saucerEntity = ModelEntity()
    private var saucerSeat: Float = 0
    private var darkMaterial = UnlitMaterial(color: UIColor(white: 0.08, alpha: 1))
    /// 最近一次要求的相機高度（陶器高度）；蓋子抬起來時要看得到蓋子
    private var focusHeight: Float = PotteryModel.defaultHeight
    private let disc = ModelEntity()
    private let camera = PerspectiveCamera()
    /// 永遠面向相機的背景（iOS 的 RealityView 不能直接設背景色）
    private let backdrop = ModelEntity(
        mesh: .generatePlane(width: 12, height: 12),
        materials: [UnlitMaterial(color: UIColor(red: 0.98, green: 0.92, blue: 0.80, alpha: 1))]
    )

    private var glaze = PotteryModel.Glaze.clay
    private var pattern = PotteryModel.Pattern.stripes
    private var wireframe = false
    private var finish = Finish.matte
    private var glass = GlassStyle()
    /// 彩繪玻璃的不透明度貼圖（以花紋與不透明度為鍵）
    private var opacityMasks: [String: TextureResource] = [:]
    private var ridges = true
    private var ridgeNormalMap: TextureResource?
    /// 拉坯紋貼圖用的種子；載入貼圖前由畫面設定
    var ridgeSeed: UInt32 = 0
    private var floorMaterial: any RealityKit.Material = PotteryMaterial.make(color: .darkGray, finish: .matte, wireframe: false, texture: nil)
    private var interiorMaterial: any RealityKit.Material = PotteryMaterial.make(color: .darkGray, finish: .matte, wireframe: false, texture: nil)
    private var material: any RealityKit.Material = PotteryMaterial.make(color: .brown, finish: .matte, wireframe: false, texture: nil)
    /// 蓋子、把手、壺嘴的外面：整面花紋（不畫分段紋飾，紋飾是照壺身與高足的表面排的）。沒有紋飾時和 material 相同
    private var partMaterial: any RealityKit.Material = PotteryMaterial.make(color: .brown, finish: .matte, wireframe: false, texture: nil)
    /// 分段紋飾：目前的資料、畫好的貼圖；generation 用來丟掉過時的結果（拖滑桿時一直在改）
    private var decoration: DecorationSpec?
    private var decoratedTextures: DecoratedTextures?
    private var decorationGeneration = 0
    /// 蓋子的分段紋飾：自己一張貼圖（v = 0 在蓋緣、1 在蓋頂），外面的材質另外做
    private var lidDecoration: DecorationSpec?
    private var lidDecoratedTextures: DecoratedTextures?
    private var lidDecorationGeneration = 0
    private var lidMaterial: any RealityKit.Material = PotteryMaterial.make(color: .brown, finish: .matte, wireframe: false, texture: nil)
    private var decorationBases: [PotteryModel.Pattern: CGImage] = [:]

    private struct DecoratedTextures {
        var color: TextureResource
        var metallic: TextureResource? = nil
        var roughness: TextureResource? = nil
        var opacity: TextureResource? = nil
    }
    /// 環境光（IBL）的來源：只有真機與 Mac 版會用到（Intel 模擬器的光照材質會當機）
    private let lightSource = Entity()
    private var textures: [PotteryModel.Pattern: TextureResource] = [:]
    private var photo: UIImage?
    private var photoTexture: TextureResource?
    private var spin: EventSubscription?
    /// 轉盤轉速（弧度／秒）：塑形時轉，檢視時停下來方便看細節；變速時慢慢加減速
    private var spinTarget: Float = 1.2
    private var spinSpeed: Float = 1.2
    private var mode = PotteryModel.Mode.sculpt
    /// 入窯燒製：fireTime 是已經燒了幾秒（nil 代表沒在燒），heat 是目前的溫度 0…1
    private var fireTime: Float?
    private var heat: Float = 0
    private var onFireEnd: (() -> Void)?
    private static let fireDuration: Float = 6
    private static let cream = UIColor(red: 0.98, green: 0.92, blue: 0.80, alpha: 1)
    private var content: RealityViewCameraContent?

    /// 目前畫面上的相機姿態會慢慢追上目標姿態，轉視角時有滑順的動畫
    private var currentPose = CameraPose.start
    private var targetPose = CameraPose.start

    /// 垂直視角（弧度）、畫面高度，以及標題與控制面板各蓋住的高度，用來把陶器移到可視區域的正中央
    private var verticalFov: Float = 44 * .pi / 180
    private var viewHeight: Float = 0
    private var topInset: Float = 0
    private var bottomInset: Float = 0
    private var targetTopInset: Float = 0
    private var targetBottomInset: Float = 0
    private var hasInsets = false

    /// 口沿圓弧（半圓）分幾段
    private static let rimSegments = 8

    /// 相機看的點：陶器高度的 4 成（預設 0.3 公尺高的陶器是 0.12）。高度改變時慢慢移過去
    private var lookAt: SIMD3<Float> = [0, 0.12, 0]
    private var targetLookAt: SIMD3<Float> = [0, 0.12, 0]

    /// 只在模擬器使用（見 rebuild）
    private let cavity = ModelEntity()
    private var cavityMaterial = UnlitMaterial(color: UIColor.black)

    init() {
        root.addChild(backdrop)

        // 轉盤：自己組網格；先用純灰色，放射狀線條的貼圖在 loadTextures() 載入後才貼上
        let plainGray = PotteryMaterial.make(color: UIColor(white: 0.72, alpha: 1), finish: .matte, wireframe: false, texture: nil)
        if let mesh = Self.makeTurntableMesh(radius: PotteryModel.turntableRadius, thickness: 0.03) {
            disc.model = ModelComponent(mesh: mesh, materials: [plainGray])
        } else {
            disc.model = ModelComponent(mesh: .generateCylinder(height: 0.03, radius: PotteryModel.turntableRadius), materials: [plainGray])
            disc.position.y = -0.015
        }
        turntable.addChild(disc)

        turntable.addChild(pot)
        let sortGroup = ModelSortGroup(depthPass: nil)
        // 玻璃從裡畫到外：內底 → 內壁 → 蓋子底下 → 外側 → 蓋子外面
        let order = [saucerEntity, potFloor, potInner, spoutDark, lidUnder, spoutInner, stemEntity, potOuter, spoutOuter, handleEntity, lidOuter]
        for (index, layer) in order.enumerated() {
            layer.components.set(ModelSortGroupComponent(group: sortGroup, order: Int32(index)))
        }
        for layer in [potFloor, potInner, potOuter, handleEntity, spoutOuter, spoutInner, spoutDark] { pot.addChild(layer) }
        lid.addChild(lidOuter)
        lid.addChild(lidUnder)
        lid.isEnabled = false
        pot.addChild(lid)
        turntable.addChild(stemEntity)
        turntable.addChild(saucerEntity)
        root.addChild(turntable)
        root.addChild(lightSource)

        root.addChild(camera)
        applyCamera()

        #if targetEnvironment(simulator)
        pot.addChild(cavity)
        #else
        // 主光：從右上前方打來，產生柔和的陰影
        let sun = DirectionalLight()
        sun.light.intensity = 1500
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 2, depthBias: 2)
        sun.look(at: [0, 0.1, 0], from: [0.6, 1.2, 0.8], relativeTo: nil)
        root.addChild(sun)

        // 補光：從左側照亮暗部，避免陰影太黑
        let fill = DirectionalLight()
        fill.light.intensity = 300
        fill.look(at: [0, 0.1, 0], from: [-0.8, 0.5, 0.6], relativeTo: nil)
        root.addChild(fill)
        #endif
    }

    // MARK: 相機

    func setCamera(_ pose: CameraPose) {
        targetPose = pose
    }

    /// 陶器高度改變後，讓相機看向新的中段。拖曳最頂的錨點時先不要移（畫面一動，手指底下的點就跑掉了），
    /// 放開手指再移；immediately 為 true 時直接就位（App 剛開啟時）
    func setFocusHeight(_ height: Float, immediately: Bool = false) {
        focusHeight = height
        // 蓋子抬起來時，整個蓋子也要在畫面裡
        let lidHighest = lidFit.map { $0.seat + lidTargetLift + lidTop } ?? 0
        targetLookAt = [0, (saucerSeat + stemHeight + max(height, lidHighest, handleTop, spoutTop)) * 0.4, 0]
        if immediately {
            lookAt = targetLookAt
            applyCamera()
        }
    }

    /// 以螢幕的短邊為準固定視角（44°），直立的 iPhone 與橫放的 iPad 看到的陶器大小才差不多。
    /// 一律用「垂直」視角，由長寬比換算：unproject（手指位置轉成 3D 座標）只認垂直視角，
    /// 若改用水平視角，畫面和手勢會對不上，手指點到的半徑會偏小
    func setViewport(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let shortSide: Float = 44 * .pi / 180
        let aspect = Float(size.height / size.width)   // 直立時 > 1
        let vertical = size.width < size.height ? 2 * atan(tan(shortSide / 2) * aspect) : shortSide
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = vertical * 180 / .pi
        verticalFov = vertical
        viewHeight = Float(size.height)
    }

    /// 畫面上方（標題）與下方（控制面板）各蓋住多少點。面板比標題高時，陶器要往上移
    func setInsets(top: CGFloat, bottom: CGFloat) {
        targetTopInset = Float(top)
        targetBottomInset = Float(bottom)
        if !hasInsets {   // 第一次直接就位，不要在啟動時滑動
            topInset = targetTopInset
            bottomInset = targetBottomInset
            hasInsets = true
        }
    }

    /// 手指位置 → 陶器剖面上的 x、y、z 座標（公尺）。
    /// 剖面是通過轉軸、面向相機的垂直平面，所以從任何水平角度都能塑形。
    /// towardCamera：把平面往相機方向平移的距離。畫面上看到的陶器外緣是圓柱的切點，
    /// 位在轉軸平面前方約 r²/D 處，相機俯視時不修正，高度會差約一公分
    func profilePoint(at point: CGPoint, towardCamera offset: Float = 0) -> SIMD3<Float>? {
        // unproject 的平面是變換後的 X-Z 平面：先轉 90° 變成 X-Y 平面，再依相機水平角轉向相機
        let facing = simd_quatf(angle: currentPose.yaw, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        let toward = SIMD3<Float>(sin(currentPose.yaw), 0, cos(currentPose.yaw)) * offset
        return content?.unproject(point, from: .local, to: .scene, ontoPlane: Transform(rotation: facing, translation: toward).matrix)
    }

    /// 相機看一根半徑 r 的圓柱時，外緣切點在轉軸平面前方多遠
    func tangentDepth(radius r: Float) -> Float {
        let horizontalDistance = max(currentPose.distance * cos(currentPose.pitch), r * 1.01)
        return r * r / horizontalDistance
    }

    /// 畫面右方在 3D 空間裡的方向（水平、垂直於視線）
    private var screenRight: SIMD3<Float> {
        SIMD3<Float>(cos(currentPose.yaw), 0, -sin(currentPose.yaw))
    }

    /// 輪廓上的一點（半徑、高度）→ 螢幕座標。side = 1 畫在陶器右邊，-1 畫在左邊（鏡像）。
    /// 和 profilePoint 一樣把點往相機移到外緣切點的位置，曲線才會貼著畫面上陶器的邊
    /// planar：點就在通過轉軸、面向相機的平面上（把手），不用往外緣切點移
    func screenPoint(_ p: SIMD2<Float>, side: Float, planar: Bool = false) -> CGPoint? {
        let toward = SIMD3<Float>(sin(currentPose.yaw), 0, cos(currentPose.yaw)) * (planar ? 0 : tangentDepth(radius: abs(p.x)))
        let world = screenRight * (p.x * side) + SIMD3<Float>(0, p.y, 0) + toward
        return content?.project(point: world, to: .local)
    }

    /// 螢幕座標 → 輪廓上的（半徑、高度）。depthRadius：用哪個半徑估外緣切點的深度
    func profileCoordinates(at point: CGPoint, side: Float, depthRadius: Float, planar: Bool = false) -> SIMD2<Float>? {
        guard let p = profilePoint(at: point, towardCamera: planar ? 0 : tangentDepth(radius: depthRadius)) else { return nil }
        return [simd_dot(p, screenRight) * side, p.y]
    }

    /// 目前的相機是不是太陡（從正上方看），陡到無法塑形
    var isTooSteepToSculpt: Bool { currentPose.pitch > 1.2 }

    private func applyCamera() {
        let pose = currentPose
        let direction = SIMD3<Float>(sin(pose.yaw) * cos(pose.pitch), sin(pose.pitch), cos(pose.yaw) * cos(pose.pitch))
        var target = lookAt
        let position = lookAt + direction * pose.distance

        // 相機位置不動，只讓視線往下傾斜：畫面上的陶器整個往上移，而看陶器的角度（杯口的橢圓）不變。
        // 如果連相機一起平移，面板很高的 iPhone 上相機會降到杯口的高度，只看得到杯口的邊
        // 相機的「上」要用傾斜前的視線算出來並明確指定：「上視」時視線幾乎垂直向下，
        // 傾斜後視線會越過正下方，look(at:) 預設的上方向會翻轉 180°，陶器就會掉到面板下面
        let forward = simd_normalize(target - position)
        var upVector = SIMD3<Float>(0, 1, 0)
        let right = simd_cross(forward, [0, 1, 0])
        if simd_length(right) > 1e-4 {
            upVector = simd_cross(simd_normalize(right), forward)
            if viewHeight > 0 {
                let fraction = (bottomInset - topInset) / (2 * viewHeight)
                target -= upVector * (fraction * 2 * pose.distance * tan(verticalFov / 2))
            }
        }
        camera.look(at: target, from: position, upVector: upVector, relativeTo: nil)

        let backdropPosition = lookAt - direction * 1.8
        backdrop.look(at: backdropPosition - direction, from: backdropPosition, relativeTo: nil)
    }

    private func tick(_ dt: Float) {
        spinSpeed += (spinTarget - spinSpeed) * min(1, dt * 6)
        if let d = handleAlign {
            // 把把手的方向轉到畫面右方：水平方向的角度 β（v = (cos β, 0, -sin β)）繞 Y 軸轉 α 會變成 β + α
            let target = currentPose.yaw - atan2(-d.z, d.x)
            var difference = (target - turntableAngle).truncatingRemainder(dividingBy: 2 * .pi)
            if difference > .pi { difference -= 2 * .pi } else if difference < -.pi { difference += 2 * .pi }
            turntableAngle += difference * min(1, dt * 6)
        } else {
            turntableAngle = (turntableAngle + dt * spinSpeed).truncatingRemainder(dividingBy: 2 * .pi)
        }
        turntable.orientation = simd_quatf(angle: turntableAngle, axis: [0, 1, 0])
        tickFire(dt)

        let k = min(1, dt * 10)
        currentPose.yaw += (targetPose.yaw - currentPose.yaw) * k
        currentPose.pitch += (targetPose.pitch - currentPose.pitch) * k
        currentPose.distance += (targetPose.distance - currentPose.distance) * k
        lookAt += (targetLookAt - lookAt) * k
        if abs(lidTargetLift - lidLift) > 1e-5 || abs(lidTargetTilt - lidTilt) > 1e-5 {
            lidLift += (lidTargetLift - lidLift) * min(1, dt * 8)
            lidTilt += (lidTargetTilt - lidTilt) * min(1, dt * 8)
            updateLidTransform()
        }
        // 選單收合／展開時，陶器順著面板的高度變化慢慢滑到新的中央
        topInset += (targetTopInset - topInset) * k
        bottomInset += (targetBottomInset - bottomInset) * k
        applyCamera()
    }

    /// 檢視模式轉盤停下來；入窯時一律轉，整件陶器才看得到各面的火光
    func setMode(_ mode: PotteryModel.Mode) {
        self.mode = mode
        updateSpinTarget()
    }

    private func updateSpinTarget() {
        spinTarget = (handleAlign == nil && (mode == .sculpt || fireTime != nil)) ? 1.2 : 0
    }

    /// 拉把手的曲線時：轉盤轉到把手在畫面右側後停住（direction 是把手的方向）；nil 恢復轉動
    func setHandleEditing(_ direction: SIMD3<Float>?) {
        handleAlign = direction
        if direction != nil { spinSpeed = 0 }
        updateSpinTarget()
    }

    /// 重新產生把手（把手改了，或壺身、蓋子改了）。nil 就拿掉把手
    func setHandle(_ handle: Handle?, curve: ProfileCurve?, spec: VesselSpec) {
        guard let handle, let curve else {
            handleEntity.model = nil
            handleTop = 0
            setFocusHeight(focusHeight)
            return
        }
        let geometry = Self.makeHandleGeometry(handle, curve: curve, spec: spec)
        handleEntity.model = Self.meshes(from: geometry, layers: 1, name: "handle")[0].map { ModelComponent(mesh: $0, materials: [partMaterial]) }
        handleTop = geometry.positions.map(\.y).max() ?? 0
        setFocusHeight(focusHeight)
    }

    /// 重新產生壺嘴（壺嘴改了，或壺身、質感改了）。nil 就拿掉壺嘴。玻璃看得穿，不畫出水孔
    func setSpout(_ spout: Spout?, curve: ProfileCurve?, spec: VesselSpec, holes: Bool) {
        guard let spout, let curve else {
            for entity in [spoutOuter, spoutInner, spoutDark] { entity.model = nil }
            spoutTop = 0
            setFocusHeight(focusHeight)
            return
        }
        let geometry = Self.makeSpoutGeometry(spout, curve: curve, spec: spec, holes: holes)
        let meshes = Self.meshes(from: geometry, layers: 3, name: "spout")
        spoutOuter.model = meshes[0].map { ModelComponent(mesh: $0, materials: []) }
        spoutInner.model = meshes[1].map { ModelComponent(mesh: $0, materials: []) }
        spoutDark.model = meshes[2].map { ModelComponent(mesh: $0, materials: []) }
        spoutTop = geometry.positions.map(\.y).max() ?? 0
        applyLayerMaterials()
        setFocusHeight(focusHeight)
    }

    /// 重新產生高足（高足改了，或壺身底部改了）。nil 就拿掉高足，壺身放回轉盤上
    /// refocus：拖曳錨點時先不要移相機（和壺身的高度一樣，放開手指再移）
    func setStem(_ curve: ProfileCurve?, spec: VesselSpec, refocus: Bool = true) {
        guard let curve else {
            stemEntity.model = nil
            stemHeight = 0
            pot.position.y = saucerSeat
            setFocusHeight(focusHeight)
            return
        }
        let geometry = Self.makeStemGeometry(curve, spec: spec)
        stemEntity.model = Self.meshes(from: geometry, layers: 1, name: "stem")[0].map { ModelComponent(mesh: $0, materials: [material]) }
        stemHeight = curve.height
        pot.position.y = saucerSeat + stemHeight
        if refocus { setFocusHeight(focusHeight) }
    }

    /// 重新產生杯托（杯托改了，或杯底、杯壁改了）。nil 就拿掉杯托。
    /// seat：盤心的高度（由 PotteryModel 算好），高足和壺身往上墊高這麼多
    func setSaucer(_ saucer: Saucer?, cupRadius: Float, wall: Float, sides: Int, seat: Float) {
        if let saucer {
            let geometry = Self.makeSaucerGeometry(saucer, cupRadius: cupRadius, wall: wall, sides: sides)
            saucerEntity.model = Self.meshes(from: geometry, layers: 1, name: "saucer")[0].map { ModelComponent(mesh: $0, materials: [partMaterial]) }
            saucerSeat = seat
        } else {
            saucerEntity.model = nil
            saucerSeat = 0
        }
        stemEntity.position.y = saucerSeat
        pot.position.y = saucerSeat + stemHeight
        setFocusHeight(focusHeight)
    }

    /// 入窯燒製：約 6 秒。升溫（1.5 秒）→ 高溫火光閃動 → 慢慢降溫。背景跟著變暗，像在窯裡
    func fire(onEnd: @escaping () -> Void) {
        guard fireTime == nil else { return }
        fireTime = 0
        onFireEnd = onEnd
        updateSpinTarget()
    }

    private func tickFire(_ dt: Float) {
        guard let time = fireTime else { return }
        let t = time + dt
        if t >= Self.fireDuration {
            fireTime = nil
            heat = 0
            backdrop.model?.materials = [UnlitMaterial(color: Self.cream)]
            refreshMaterials()
            updateSpinTarget()
            onFireEnd?()
            onFireEnd = nil
            return
        }
        fireTime = t
        let rise: Float = 1.5, hold: Float = 1.5
        if t < rise {
            let x = t / rise
            heat = x * x * (3 - 2 * x)
        } else if t < rise + hold {
            heat = 0.92 + 0.08 * sin(t * 18) * sin(t * 7.3)   // 火光微微閃動
        } else {
            let x = (t - rise - hold) / (Self.fireDuration - rise - hold)
            heat = pow(1 - x, 1.6)
        }
        backdrop.model?.materials = [UnlitMaterial(color: Self.cream.mixed(with: UIColor(red: 0.10, green: 0.04, blue: 0.03, alpha: 1), by: CGFloat(heat) * 0.85))]
        refreshMaterials()
    }

    // MARK: 離屏渲染（命令列工具的預覽圖，見 tools/cli）

    /// 還在背景畫的貼圖（紋飾、彩繪玻璃）有幾張。離屏渲染要等到 0 才拍
    private(set) var pendingTasks = 0

    /// 拍預覽圖用的相機（離屏渲染時交給 RealityRenderer）
    var renderCamera: PerspectiveCamera { camera }

    /// 陶器本身（含配件、高足、杯托，不含轉盤）的範圍
    var vesselBounds: BoundingBox {
        [pot, stemEntity, saucerEntity].map { $0.visualBounds(relativeTo: nil) }.reduce(BoundingBox.empty) { $0.union($1) }
    }

    /// 轉盤停在 angle、相機直接就位（沒有動畫）。lookAt 是相機看的點，fov 是垂直視角（度）
    func freeze(turntable angle: Float, camera pose: CameraPose, lookAt target: SIMD3<Float>, fov: Float) {
        spinTarget = 0
        spinSpeed = 0
        turntableAngle = angle
        turntable.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        targetPose = pose
        currentPose = pose
        targetLookAt = target
        lookAt = target
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = fov
        verticalFov = fov * .pi / 180
        viewHeight = 0
        applyCamera()
        // 背景板是不受光的米色，離屏渲染時顏色會被算暗；改用 RealityRenderer 的背景色
        backdrop.isEnabled = false
    }

    func start(in content: RealityViewCameraContent) {
        self.content = content
        spin = content.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            MainActor.assumeIsolated { self?.tick(Float(event.deltaTime)) }
        }
    }

    // MARK: 外觀

    func setGlaze(_ glaze: PotteryModel.Glaze) {
        self.glaze = glaze
        refreshMaterials()
    }

    /// 載入所有程式畫出的貼圖（花紋、轉盤）。TextureResource(image:withName:options:) 是 async，
    /// 所以放在這裡，而不是 init
    func loadTextures() async {
        // 內建紋理（照片材質）比較大，等選到時才載入；開啟時正在用的那一個也一起載入
        for pattern in PotteryModel.Pattern.allCases where !pattern.isTexture || pattern == self.pattern {
            await loadPatternTexture(pattern)
        }
        if let image = Self.turntableImage(),
           let texture = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .color)) {
            disc.model?.materials = [PotteryMaterial.make(color: .white, finish: .matte, wireframe: false, texture: texture)]
        }
        await setRidgeSeed(ridgeSeed, refresh: false)
        await loadEnvironment()
        refreshMaterials()
    }

    /// 載入環境光，讓陶器和轉盤接收：亮釉、金屬、玻璃的反光都靠它。
    /// 強度指數 2.3 是用離屏渲染測試（tools/render-test）調出來的：HDRI 本身偏暗，每加 1 亮度乘 2
    private func loadEnvironment() async {
        #if !targetEnvironment(simulator)
        guard let environment = await StudioLighting.load() else { return }
        lightSource.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 2.3))
        for entity in potLayers + [lidOuter, lidUnder, handleEntity, spoutOuter, spoutInner, stemEntity, disc] {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lightSource))
        }
        #endif
    }

    /// 做好的拉坯紋貼圖（以種子為鍵）。只留目前用的與預備給下一次的兩張
    private var ridgeCache: [UInt32: TextureResource] = [:]
    private var preparedNextSeed: UInt32?

    /// 先把這個種子的貼圖在背景算好放進快取，之後換上時不用等。
    /// 圖是在背景執行緒畫的（CPU 運算比較久），畫好才回到主執行緒建立貼圖
    func prepareRidgeSeed(_ seed: UInt32) async {
        preparedNextSeed = seed
        await loadRidgeTexture(seed)
        ridgeCache = ridgeCache.filter { $0.key == ridgeSeed || $0.key == preparedNextSeed }
    }

    private func loadRidgeTexture(_ seed: UInt32) async {
        guard ridgeCache[seed] == nil else { return }
        let image = await Task.detached(priority: .utility) { PotteryMaterial.ridgeNormalImage(seed: seed) }.value
        guard let image, ridgeCache[seed] == nil,
              let texture = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .normal)) else { return }
        ridgeCache[seed] = texture
    }

    /// 換上這個種子的拉坯紋貼圖（種子不同，紋路就不同）。已經預先算好的會馬上換上
    func setRidgeSeed(_ seed: UInt32, refresh: Bool = true) async {
        ridgeSeed = seed
        await loadRidgeTexture(seed)
        guard seed == ridgeSeed, let texture = ridgeCache[seed] else { return }   // 等待期間又換了種子就放棄
        ridgeNormalMap = texture
        if refresh { refreshMaterials() }
    }

    func setRidges(_ on: Bool) {
        ridges = on
        refreshMaterials()
    }

    func setFinish(_ finish: Finish) {
        let glassChanged = (finish == .glass) != (self.finish == .glass)
        self.finish = finish
        refreshMaterials()
        // 彩繪玻璃的不透明度貼圖畫在紋飾的貼圖裡：換成或換掉玻璃要重畫
        if glassChanged { renderDecorations() }
    }

    func setGlass(_ style: GlassStyle) {
        glass = style
        refreshMaterials()
        if finish == .glass { renderDecorations() }
    }

    // MARK: 分段紋飾

    /// 換上分段紋飾（nil 就是沒有）。貼圖在背景畫，畫好才換上
    func setDecoration(_ spec: DecorationSpec?) {
        guard spec != decoration else { return }
        decoration = spec
        renderDecoration(lid: false)
    }

    /// 換上蓋子的分段紋飾（nil 就是素面的蓋子）
    func setLidDecoration(_ spec: DecorationSpec?) {
        guard spec != lidDecoration else { return }
        lidDecoration = spec
        renderDecoration(lid: true)
    }

    /// 壺身與蓋子的紋飾都重畫（有的才畫）
    private func renderDecorations() {
        if decoration != nil { renderDecoration(lid: false) }
        if lidDecoration != nil { renderDecoration(lid: true) }
    }

    private func isCurrentDecoration(_ generation: Int, lid: Bool) -> Bool {
        generation == (lid ? lidDecorationGeneration : decorationGeneration)
    }

    /// 整面花紋的圖（紋飾的底）。照片每次重做；程式畫的花紋與內建紋理留著再用
    private func decorationBase(_ pattern: PotteryModel.Pattern) -> CGImage? {
        if pattern == .plain { return nil }
        if pattern == .photo { return photo.flatMap(Self.photoImage) }
        if let cached = decorationBases[pattern] { return cached }
        let image = Self.patternImage(pattern)
        decorationBases[pattern] = image
        return image
    }

    private func renderDecoration(lid isLid: Bool) {
        if isLid { lidDecorationGeneration += 1 } else { decorationGeneration += 1 }
        let generation = isLid ? lidDecorationGeneration : decorationGeneration
        guard let spec = isLid ? lidDecoration : decoration else {
            if isLid { lidDecoratedTextures = nil } else { decoratedTextures = nil }
            refreshMaterials()
            return
        }
        let usePhoto = spec.pattern == .photo && photo != nil
        let tiled = usePhoto || spec.pattern.isTexture
        let base = (spec.pattern == .photo && !usePhoto) ? nil : decorationBase(spec.pattern)
        let glassOpacity: Float? = finish == .glass ? glass.opacity : nil
        pendingTasks += 1
        Task {
            defer { pendingTasks -= 1 }
            // 拖滑桿時會一直改：先等一下，沒有更新的要求才開始畫
            try? await Task.sleep(for: .milliseconds(40))
            guard isCurrentDecoration(generation, lid: isLid) else { return }
            let images = await Task.detached(priority: .userInitiated) {
                DecorationRenderer.render(spec, base: base, baseTiled: tiled, glassOpacity: glassOpacity)
            }.value
            guard isCurrentDecoration(generation, lid: isLid), let images,
                  let color = try? await TextureResource(image: images.color, withName: nil, options: .init(semantic: .color)) else { return }
            var textures = DecoratedTextures(color: color)
            if let image = images.metallic {
                textures.metallic = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .raw))
            }
            if let image = images.roughness {
                textures.roughness = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .raw))
            }
            if let image = images.opacity {
                textures.opacity = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .raw))
            }
            guard isCurrentDecoration(generation, lid: isLid) else { return }
            if isLid { lidDecoratedTextures = textures } else { decoratedTextures = textures }
            refreshMaterials()
        }
    }

    private static func maskKey(_ pattern: PotteryModel.Pattern, _ opacity: Float) -> String {
        "\(pattern.rawValue)-\(Int((opacity * 100).rounded()))"
    }

    /// 現在的花紋與不透明度的彩繪玻璃貼圖；還沒做好就在背景做，做好再重新套用材質
    private func currentOpacityMask() -> TextureResource? {
        let pattern = self.pattern, opacity = glass.opacity
        let key = Self.maskKey(pattern, opacity)
        if let mask = opacityMasks[key] { return mask }
        pendingTasks += 1
        Task {
            defer { pendingTasks -= 1 }
            guard opacityMasks[key] == nil, let image = Self.stainedGlassMask(pattern, opacity: opacity),
                  let texture = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .raw)) else { return }
            if opacityMasks.count > 24 { opacityMasks.removeAll() }   // 拖滑桿會產生很多張，不要一直累積
            opacityMasks[key] = texture
            if self.pattern == pattern && glass.opacity == opacity { refreshMaterials() }
        }
        return nil
    }

    /// 彩繪玻璃：程式畫的花紋是白底灰圖。底（白）的不透明度 = 玻璃的不透明度；圖案（灰）接近不透明，像畫在玻璃上的釉彩。
    /// 回傳灰階圖，亮度就是不透明度。貼圖比花紋小一半，夠用又省記憶體
    static func stainedGlassMask(_ pattern: PotteryModel.Pattern, opacity: Float) -> CGImage? {
        guard !pattern.isTexture, pattern != .photo, let source = patternImage(pattern) else { return nil }
        let width = source.width / 2, height = source.height / 2
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height)
        let ink: Float = 0.66, inkOpacity: Float = 0.95   // 花紋的灰色亮度（見 patternImage）、圖案的不透明度
        for i in 0..<(width * height) {
            let lightness = Float(pixels[i]) / 255
            let amount = min(max((1 - lightness) / (1 - ink), 0), 1)   // 0 = 底，1 = 圖案
            pixels[i] = UInt8((opacity + (inkOpacity - opacity) * amount) * 255)
        }
        return context.makeImage()
    }

    func setPhoto(_ image: UIImage?) async {
        photo = image
        if let image, let cgImage = Self.photoImage(image) {
            photoTexture = try? await TextureResource(image: cgImage, withName: nil, options: .init(semantic: .color))
        } else {
            photoTexture = nil
        }
        refreshMaterials()
        if decoration?.pattern == .photo { renderDecoration(lid: false) }
        if lidDecoration?.pattern == .photo { renderDecoration(lid: true) }
    }

    /// 照片整張當作一塊「拼磚」。先重畫一次，把照片的方向（EXIF）轉正；縮到最長邊 1024 以內。
    /// 之後網格的 UV 會讓這塊磚重複拼貼，張數由陶器的 UV 決定，改張數不用重畫貼圖
    static func photoImage(_ photo: UIImage) -> CGImage? {
        let scale = min(1, 1024 / max(max(photo.size.width, photo.size.height), 1))
        let size = CGSize(width: max(photo.size.width * scale, 1), height: max(photo.size.height * scale, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: size))
        }
        return image.cgImage
    }

    func setPattern(_ pattern: PotteryModel.Pattern) {
        self.pattern = pattern
        refreshMaterials()
        if pattern.isTexture && textures[pattern] == nil {
            Task {
                await loadPatternTexture(pattern)
                if self.pattern == pattern { refreshMaterials() }
            }
        }
    }

    private func loadPatternTexture(_ pattern: PotteryModel.Pattern) async {
        guard textures[pattern] == nil, let image = Self.patternImage(pattern),
              let texture = try? await TextureResource(image: image, withName: nil, options: .init(semantic: .color)) else { return }
        textures[pattern] = texture
    }

    func setWireframe(_ on: Bool) {
        wireframe = on
        refreshMaterials()
    }

    private func refreshMaterials() {
        // 線框用較深的顏色，才不會和米色背景混在一起
        // 照片與內建紋理本身就有顏色，色調用白色，才不會被釉色染色
        let usePhoto = pattern == .photo && photoTexture != nil
        let ownColors = usePhoto || pattern.isTexture
        let color = wireframe ? glaze.color.shaded(by: 0.55) : (ownColors ? UIColor.white : glaze.color)
        let texture = wireframe ? nil : (usePhoto ? photoTexture : textures[pattern])
        let isGlass = finish == .glass && !wireframe
        // 彩繪玻璃：程式畫的花紋用不透明度貼圖；照片與內建紋理整面同一個不透明度
        let mask = isGlass && !ownColors && heat == 0 ? currentOpacityMask() : nil
        material = PotteryMaterial.make(color: color, finish: finish, wireframe: wireframe, texture: texture,
                                          normalMap: ridges && !wireframe ? ridgeNormalMap : nil, heat: heat,
                                          glass: glass, opacityMask: mask)
        partMaterial = material
        lidMaterial = material
        if let decorated = decoratedTextures, decoration != nil, !wireframe {
            // 壺身與高足：紋飾的貼圖本身就有顏色（釉色已經畫進去），色調用白色
            material = PotteryMaterial.make(color: .white, finish: finish, wireframe: false, texture: decorated.color,
                                            normalMap: ridges ? ridgeNormalMap : nil, heat: heat, glass: glass,
                                            opacityMask: isGlass && heat == 0 ? decorated.opacity : nil,
                                            metallicMap: decorated.metallic, roughnessMap: decorated.roughness)
        }
        if let decorated = lidDecoratedTextures, lidDecoration != nil, !wireframe {
            // 蓋子外面：蓋子自己的紋飾貼圖
            lidMaterial = PotteryMaterial.make(color: .white, finish: finish, wireframe: false, texture: decorated.color,
                                               normalMap: ridges ? ridgeNormalMap : nil, heat: heat, glass: glass,
                                               opacityMask: isGlass && heat == 0 ? decorated.opacity : nil,
                                               metallicMap: decorated.metallic, roughnessMap: decorated.roughness)
        }
        if isGlass {
            // 玻璃：內壁和內底也是同一種玻璃（不畫花紋），才看得穿整件器物
            let glassColor = ownColors ? UIColor.white : glaze.color
            interiorMaterial = PotteryMaterial.make(color: glassColor, finish: .glass, wireframe: false, texture: nil, heat: heat, glass: glass)
            floorMaterial = interiorMaterial
        } else {
            // 內側：同釉色的深色素面，不上釉（不受質感與花紋影響）
            let interiorColor = wireframe ? color : glaze.color.shaded(by: 0.5)
            interiorMaterial = PotteryMaterial.make(color: interiorColor, finish: .matte, wireframe: wireframe, texture: nil,
                                                    normalMap: ridges && !wireframe ? ridgeNormalMap : nil, heat: heat)
            // 內底：平的，拉坯紋的貼圖在這裡會變成一條條直線，所以不加法線貼圖
            floorMaterial = PotteryMaterial.make(color: interiorColor, finish: .matte, wireframe: wireframe, texture: nil, heat: heat)
        }
        applyLayerMaterials()

        darkMaterial = UnlitMaterial(color: glaze.color.shaded(by: 0.12))
        cavityMaterial = UnlitMaterial(color: glaze.color.shaded(by: 0.45))
        cavity.model?.materials = [cavityMaterial]
        cavity.isEnabled = !wireframe && !isGlass   // 模擬器的開口陰影：玻璃看得穿，不需要
    }

    private func applyLayerMaterials() {
        potOuter.model?.materials = [material]
        potInner.model?.materials = [interiorMaterial]
        potFloor.model?.materials = [floorMaterial]
        // 蓋子和壺身是成套的：外面同釉色、花紋、質感，底下和壺的內側一樣
        lidOuter.model?.materials = [lidMaterial]
        lidUnder.model?.materials = [interiorMaterial]
        handleEntity.model?.materials = [partMaterial]
        stemEntity.model?.materials = [material]
        saucerEntity.model?.materials = [partMaterial]
        spoutOuter.model?.materials = [partMaterial]
        spoutInner.model?.materials = [interiorMaterial]
        spoutDark.model?.materials = [darkMaterial]
    }

    // MARK: 蓋子

    /// 重新產生蓋子（蓋子改了，或壺身改了）。nil 就拿掉蓋子
    /// decorated：蓋子有自己的分段紋飾（UV 改成從蓋緣量到蓋頂，不用照片拼貼的 UV）
    func setLid(_ newLid: Lid?, spec: VesselSpec, decorated: Bool = false) {
        guard let newLid else {
            lid.isEnabled = false
            lidFit = nil
            setFocusHeight(focusHeight)
            return
        }
        let made = Self.makeLidGeometry(newLid, spec: spec, decorated: decorated)
        let meshes = Self.meshes(from: made.geometry, layers: 2, name: "lid")
        lidOuter.model = meshes[0].map { ModelComponent(mesh: $0, materials: []) }
        lidUnder.model = meshes[1].map { ModelComponent(mesh: $0, materials: []) }
        lidFit = made.fit
        lidTop = made.top
        lid.isEnabled = true
        applyLayerMaterials()
        updateLidTransform()
        setFocusHeight(focusHeight)
    }

    /// 蓋子的位置：拉蓋子的曲線時直直抬起來（曲線才畫得準），掀蓋時抬更高再往後斜放
    func setLidPose(open: Bool, editing: Bool) {
        let depth = lidFit?.flangeDepth ?? 0
        if editing {
            lidTargetLift = depth + 0.05
            lidTargetTilt = 0
        } else if open {
            lidTargetLift = depth + 0.06 + (lidFit?.edge ?? 0) * 0.4
            lidTargetTilt = 0.35
        } else {
            lidTargetLift = 0
            lidTargetTilt = 0
        }
        setFocusHeight(focusHeight)
    }

    private func updateLidTransform() {
        lid.position = [0, (lidFit?.seat ?? 0) + lidLift, 0]
        lid.orientation = simd_quatf(angle: lidTilt, axis: [1, 0, 0])
    }

    /// 蓋子頂面曲線的原點（蓋緣頂端）在壺身座標裡的高度：畫曲線、拉曲線時加上這個高度（有高足時再加上高足的高度）
    var lidCurveOffset: Float {
        guard let fit = lidFit else { return 0 }
        return fit.seat + fit.band + lidLift
    }

    /// 重新產生陶器網格。連續拖曳時只保留最新的一份，避免排隊
    func rebuild(_ spec: VesselSpec) {
        let meshes = Self.makeVesselLayers(spec)
        guard meshes.count == 3 else { return }
        for (layer, mesh) in zip(potLayers, meshes) {
            if let mesh { layer.model = ModelComponent(mesh: mesh, materials: []) } else { layer.model = nil }
        }
        applyLayerMaterials()

        #if targetEnvironment(simulator)
        // 模擬器沒有光影，用一片深色的同形狀薄片假裝容器開口的陰暗內側
        if let cap = Self.makeCap(spec) {
            cavity.model = ModelComponent(mesh: cap, materials: [cavityMaterial])
        }
        #endif
    }

    // MARK: 幾何

    /// 第 k 個頂點的角度。圓（sides = 0）取 count 個點；
    /// 多邊形讓底邊朝下、三角形尖角朝上，四方形的邊與座標軸平行
    nonisolated private static func vertexAngle(_ k: Int, sides: Int, count: Int) -> Double {
        let n = Double(count)
        if sides == 0 { return 2 * .pi * Double(k) / n }
        return 2 * .pi * Double(k) / n + .pi / n - .pi / 2
    }

    /// 底面輪廓上的「欄」：每欄是一條從底到口的頂點線，相鄰的欄之間成一片牆。
    /// 欄的位置用沿周長的比例 t 表示：t = 0 與 1 在陶器背面（接縫，頂點重複），t = 0.5 在貼紙正中央。
    /// 多邊形的輪廓是「直線 + 圓弧倒角」交替；直線與圓弧各自成「段」，段與段之間頂點重複，
    /// 法線各算各的，所以平面保持平、轉角圓滑；兩段交界處的切線相同，看不出接縫。
    /// 花紋與照片的 u 沿整圈連續（t），不再每個面重來
    struct Column {
        var unit: SIMD2<Float>   // 外接圓半徑為 1 時，輪廓上的位置（局部座標）
        var t: Float
        var patternU: Float      // 花紋貼圖的 u
        var segment: Int
    }

    nonisolated private static let columnsAround = 96     // 繞一圈約幾欄

    nonisolated static func makeColumns(sides: Int) -> [Column] {
        if sides == 0 {
            return (0...columnsAround).map { k in
                let t = Float(k) / Float(columnsAround)
                let a = 2 * Float.pi * (t - 0.5)   // 貼紙中心（t = 0.5）在角度 0，接縫在 ±π
                return Column(unit: [cos(a), sin(a)], t: t, patternU: t, segment: 0)
            }
        }
        let n = sides
        let nf = Float(n)
        let corner = 2 * Float.pi / nf                  // 每個轉角圓弧的張角
        let edge = 2 * sin(Float.pi / nf)
        let d = PotteryModel.cornerRounding * edge      // 倒角從頂點往兩邊退的長度
        let rho = d / tan(Float.pi / nf)                // 圓弧半徑
        let straight = edge - 2 * d                     // 每邊剩下的直線長度
        let arc = rho * corner
        let perimeter = PotteryModel.outlinePerimeter(sides: n)

        func vertexAngle(_ k: Int) -> Float { Float(PotteryScene.vertexAngle(k % n, sides: n, count: n)) }
        func vertex(_ k: Int) -> SIMD2<Float> { [cos(vertexAngle(k)), sin(vertexAngle(k))] }
        /// 第 k 面（頂點 k 到 k + 1）直線部分上的位置，λ = 0…1
        func straightPoint(_ k: Int, _ lambda: Float) -> SIMD2<Float> {
            let dir = (vertex(k + 1) - vertex(k)) / edge
            return vertex(k) + dir * (d + straight * lambda)
        }
        /// 頂點 j 的圓弧上的位置，λ = 0…1（逆時針）
        func arcPoint(_ j: Int, _ lambda: Float) -> SIMD2<Float> {
            let phi = vertexAngle(j)
            let center = vertex(j) * (1 - rho / cos(Float.pi / nf))
            let psi = phi - Float.pi / nf + corner * lambda
            return center + rho * SIMD2<Float>(cos(psi), sin(psi))
        }

        // 從第 0 面的正中央出發，逆時針走一圈；s 是走過的路程
        struct Piece { var start: Float; var length: Float; var point: (Float) -> SIMD2<Float> }
        var pieces: [Piece] = []
        var s: Float = 0
        pieces.append(Piece(start: s, length: straight / 2, point: { straightPoint(0, 0.5 + 0.5 * $0) }))
        s += straight / 2
        for k in 1...n {
            let j = k
            pieces.append(Piece(start: s, length: arc, point: { arcPoint(j, $0) }))
            s += arc
            if k < n {
                pieces.append(Piece(start: s, length: straight, point: { straightPoint(j, $0) }))
                s += straight
            } else {
                pieces.append(Piece(start: s, length: straight / 2, point: { straightPoint(0, 0.5 * $0) }))
                s += straight / 2
            }
        }

        // s → t：第 0 面中央對到 t = 0.5，跨過 t = 1 的那一段切成兩段，接縫在背面
        struct Run { var t0: Float; var t1: Float; var u0: Float; var u1: Float; var piece: Int }
        var runs: [Run] = []
        for (index, piece) in pieces.enumerated() {
            let t0 = piece.start / perimeter + 0.5
            let t1 = (piece.start + piece.length) / perimeter + 0.5
            if t0 >= 1 {
                runs.append(Run(t0: t0 - 1, t1: t1 - 1, u0: 0, u1: 1, piece: index))
            } else if t1 > 1 {
                let mid = (1 - t0) / (t1 - t0)
                runs.append(Run(t0: t0, t1: 1, u0: 0, u1: mid, piece: index))
                runs.append(Run(t0: 0, t1: t1 - 1, u0: mid, u1: 1, piece: index))
            } else {
                runs.append(Run(t0: t0, t1: t1, u0: 0, u1: 1, piece: index))
            }
        }
        runs.sort { $0.t0 < $1.t0 }

        var columns: [Column] = []
        for (segment, run) in runs.enumerated() where run.t1 - run.t0 > 1e-6 {
            let isArc = run.piece % 2 == 1   // pieces 依序是 直線、圓弧、直線、…，圓弧都在奇數位
            let minimum = isArc ? 6 : 2
            let count = max(minimum, Int((Float(columnsAround) * (run.t1 - run.t0)).rounded(.up)))
            for j in 0...count {
                let f = Float(j) / Float(count)
                let t = run.t0 + (run.t1 - run.t0) * f
                let unit = pieces[run.piece].point(run.u0 + (run.u1 - run.u0) * f)
                columns.append(Column(unit: unit, t: t, patternU: t, segment: segment))
            }
        }
        return columns
    }

    /// 用 MeshDescriptor 自己組出整件陶器：外壁、內壁、口沿、外底面、內底面。
    /// 頂點、法線、UV 三個陣列必須一一對應（多一筆或少一筆，整個網格就會消失）。
    /// 座標：Y 軸朝上，高度 0 在轉盤上；半徑是外接圓半徑；每層依扭轉角度繞 Y 軸轉。
    /// UV：一般花紋用「繞一圈 × 從底到口」；照片貼紙用實際的弧長（公尺）換算，
    /// 所以不論陶器多粗，照片的比例都不會被拉長或壓扁
    /// 三層的網格：0 外側、1 內壁、2 內底（某一層沒有三角形就是 nil）
    private static func makeVesselLayers(_ spec: VesselSpec) -> [MeshResource?] {
        meshes(from: makeGeometry(spec), layers: 3, name: "pot")
    }

    /// 依每個三角形的材質把網格拆成幾個 MeshResource（某一層沒有三角形就是 nil）
    static func meshes(from geometry: VesselGeometry, layers: Int, name: String) -> [MeshResource?] {
        (0..<layers).map { layer in
            var indices: [UInt32] = []
            for face in 0..<geometry.faceMaterials.count where geometry.faceMaterials[face] == UInt32(layer) {
                indices += geometry.indices[(3 * face)..<(3 * face + 3)]
            }
            guard !indices.isEmpty else { return nil }
            var descriptor = MeshDescriptor(name: "\(name)\(layer)")
            descriptor.positions = MeshBuffer(geometry.positions)
            descriptor.normals = MeshBuffer(geometry.normals)
            descriptor.tangents = MeshBuffer(geometry.tangents)
            descriptor.bitangents = MeshBuffer(geometry.bitangents)
            descriptor.textureCoordinates = MeshBuffer(geometry.uvs)
            descriptor.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [descriptor])
        }
    }

    /// 陶器的網格資料（頂點、法線、UV、三角形與每個三角形的材質）。畫面上的 MeshResource 和匯出的 .glb 共用
    static func makeGeometry(_ spec: VesselSpec) -> VesselGeometry {
        let layers = spec.radii.count
        let height = spec.height
        let columns = makeColumns(sides: spec.sides)
        let strips = (0..<(columns.count - 1)).filter { columns[$0].segment == columns[$0 + 1].segment }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        // 每個三角形用哪個材質：0 是外側（上釉、有花紋），1 是內壁、2 是內底（深色素面，不上釉）
        var tangents: [SIMD3<Float>] = []
        var bitangents: [SIMD3<Float>] = []
        var faceMaterials: [UInt32] = []
        var currentMaterial: UInt32 = 0

        let inner = spec.innerScales

        /// scale：1 是外壁；inner 傳負數，代表用這一層的內壁比例
        func point(_ column: Int, _ layer: Int, scale: Float) -> SIMD3<Float> {
            let scale = scale < 0 ? inner[layer] : scale
            let t = Float(layer) / Float(layers - 1)
            let theta = spec.twist * t
            let unit = columns[column].unit
            let x = unit.x * cos(theta) - unit.y * sin(theta)
            let y = unit.x * sin(theta) + unit.y * cos(theta)
            let r = spec.radii[layer] * scale
            // 與先前的擠出做法相同：局部的 (x, y) 對應世界的 (x, -z)
            return [r * x, t * height, -r * y]
        }

        // 照片拼貼用的量：沿陶壁從底往上量的長度（占全長的比例決定 v）
        var profileLength = [Float](repeating: 0, count: layers)
        for i in 1..<layers {
            let dr = spec.radii[i] - spec.radii[i - 1]
            let dy = height / Float(layers - 1)
            profileLength[i] = profileLength[i - 1] + (dr * dr + dy * dy).squareRoot()
        }
        let totalLength = max(profileLength[layers - 1], 1e-6)

        func uv(_ column: Int, _ layer: Int) -> SIMD2<Float> {
            guard let tiles = spec.tiles else {
                // v 從杯腳（或底部）沿著表面量到口沿：斜的地方（像外撇的杯腳）花紋才不會被拉長；
                // 有高足時，壺身接在高足的後面
                let arc = spec.stemLength + profileLength[layer]
                return [columns[column].patternU + spec.patternShift, arc / max(spec.stemLength + totalLength, 1e-6)]
            }
            // 整數拼貼：u 繞一圈剛好 around 張（t 在接縫是 0 與 1，所以頭尾剛好接上），
            // v 從底到口剛好 up 張。v 往上增加：RealityKit 的 v = 0 在貼圖下緣
            return [(columns[column].t + spec.patternShift) * Float(tiles.around), profileLength[layer] / totalLength * Float(tiles.up)]
        }

        /// 三角形的順序依「想朝向的方向」自動決定（逆時針為正面）
        func addTriangle(_ a: Int, _ b: Int, _ c: Int, facing n: SIMD3<Float>) {
            let g = cross(positions[b] - positions[a], positions[c] - positions[a])
            if dot(g, n) >= 0 {
                indices += [UInt32(a), UInt32(b), UInt32(c)]
            } else {
                indices += [UInt32(a), UInt32(c), UInt32(b)]
            }
            faceMaterials.append(currentMaterial)
        }

        /// 一面牆（外壁或內壁）：每個頂點的法線由相鄰頂點的差分算出，朝外壁的外側或內壁的軸心側
        func addWall(scale: Float, facingOutward: Bool) {
            let first = positions.count
            func index(_ column: Int, _ layer: Int) -> Int { first + column * layers + layer }

            for c in columns.indices {
                let previous = c > 0 && columns[c - 1].segment == columns[c].segment ? c - 1 : c
                let next = c < columns.count - 1 && columns[c + 1].segment == columns[c].segment ? c + 1 : c
                for i in 0..<layers {
                    let p = point(c, i, scale: scale)
                    let along = point(c, min(i + 1, layers - 1), scale: scale) - point(c, max(i - 1, 0), scale: scale)
                    let around = point(next, i, scale: scale) - point(previous, i, scale: scale)
                    var n = cross(around, along)
                    let length = simd_length(n)
                    n = length > 1e-9 ? n / length : [0, 0, 1]
                    let radial = SIMD3<Float>(p.x, 0, p.z)
                    if (dot(n, radial) >= 0) != facingOutward { n = -n }
                    positions.append(p)
                    normals.append(n)
                    uvs.append(uv(c, i))
                    // 法線貼圖要用：u 方向是繞一圈（around），v 方向是往口沿（along）
                    tangents.append(simd_length(around) > 1e-9 ? simd_normalize(around) : [1, 0, 0])
                    bitangents.append(simd_length(along) > 1e-9 ? simd_normalize(along) : [0, 1, 0])
                }
            }
            for c0 in strips {
                let c1 = c0 + 1
                for i in 0..<(layers - 1) {
                    let a = index(c0, i), b = index(c1, i), c = index(c1, i + 1), d = index(c0, i + 1)
                    addTriangle(a, b, c, facing: normals[a])
                    addTriangle(a, c, d, facing: normals[a])
                }
            }
        }

        addWall(scale: 1, facingOutward: true)
        currentMaterial = 1
        addWall(scale: -1, facingOutward: false)
        currentMaterial = 0

        // 口沿：頂層外壁和內壁之間接一個半圓（圓弧倒角），像真的杯口一樣圓圓的，不是切平的。
        // 每一欄在「外壁頂點—內壁頂點」的直立平面上畫半圓，半徑是杯壁厚度的一半
        do {
            let top = layers - 1
            let first = positions.count
            let ring = rimSegments + 1
            for c in columns.indices {
                let outer = point(c, top, scale: 1), innerPoint = point(c, top, scale: -1)
                let center = (outer + innerPoint) / 2
                let half = (outer - innerPoint) / 2
                let radius = simd_length(half)
                let previous = c > 0 && columns[c - 1].segment == columns[c].segment ? c - 1 : c
                let next = c < columns.count - 1 && columns[c + 1].segment == columns[c].segment ? c + 1 : c
                let aroundVector = point(next, top, scale: 1) - point(previous, top, scale: 1)
                let around = simd_length(aroundVector) > 1e-9 ? simd_normalize(aroundVector) : SIMD3<Float>(1, 0, 0)
                for k in 0..<ring {
                    let phi = Float.pi * Float(k) / Float(rimSegments)
                    let direction = half * cos(phi) + SIMD3<Float>(0, radius, 0) * sin(phi)
                    positions.append(center + direction)
                    let n = simd_length(direction) > 1e-9 ? simd_normalize(direction) : SIMD3<Float>(0, 1, 0)
                    normals.append(n)
                    tangents.append(around)
                    bitangents.append(simd_normalize(cross(n, around)))
                    uvs.append([columns[c].patternU + spec.patternShift, 1])
                }
            }
            for c0 in strips {
                let c1 = c0 + 1
                for k in 0..<rimSegments {
                    let a = first + c0 * ring + k, b = first + c1 * ring + k
                    let facing = normals[a] + normals[a + 1]
                    addTriangle(a, b, b + 1, facing: facing)
                    addTriangle(a, b + 1, a + 1, facing: facing)
                }
            }
        }

        /// 平面的一圈（外底面朝下、內底面朝上）：以中心點為扇形的頂點，UV 用俯視的位置
        func addDisc(scale: Float, y: Float, facing: SIMD3<Float>) {
            let first = positions.count
            let extent = max(spec.radii[0] * scale, 0.001)
            positions.append([0, y, 0])
            normals.append(facing)
            tangents.append([1, 0, 0])
            bitangents.append([0, 0, 1])
            uvs.append([0.5, 0.5])
            for c in columns.indices {
                var p = point(c, 0, scale: scale)
                p.y = y
                positions.append(p)
                normals.append(facing)
                tangents.append([1, 0, 0])
                bitangents.append([0, 0, 1])
                uvs.append([0.5 + 0.5 * p.x / extent, 0.5 + 0.5 * p.z / extent])
            }
            for c0 in strips {
                addTriangle(first, first + 1 + c0, first + 2 + c0, facing: facing)
            }
        }

        // 外底面：平的一片；有圈足時改成一圈著地的環，中間往上挖空（在下面接上）
        if spec.foot == nil { addDisc(scale: 1, y: 0, facing: [0, -1, 0]) }
        currentMaterial = 2
        // 內底：半徑用內底那個高度的內壁半徑（碗往外開時，才不會和內壁之間露出縫）
        let floorY = spec.floorHeight
        addDisc(scale: spec.innerRadius(at: floorY) / max(spec.radii[0], 1e-6) * 0.999, y: floorY, facing: [0, 1, 0])

        var geometry = VesselGeometry(positions: positions, normals: normals, tangents: tangents, bitangents: bitangents,
                                      uvs: uvs, indices: indices, faceMaterials: faceMaterials)
        if let foot = spec.foot { geometry.append(makeFoot(spec, foot: foot)) }
        // 嵌蓋：壺口內加一圈承口（屬於內壁）
        if spec.ledge, let ledge = makeLedge(spec) { geometry.append(ledge) }
        return geometry
    }

    /// 圈足：著地的一圈（朝下）→ 圈足內側的牆（朝軸心）→ 挖空的底面（朝下）。都屬於外側（上釉）
    private static func makeFoot(_ spec: VesselSpec, foot: FootSpec) -> VesselGeometry {
        let outer = spec.radii[0]
        let inner = max(outer - foot.width, outer * 0.5)
        let h = foot.height
        var mesh = MeshBuilder()
        revolve([[[inner, 0], [outer, 0]], [[inner, h], [inner, 0]], [[0, h], [inner, h]]],
                columns: makeColumns(sides: spec.sides), twist: 0, tiles: nil, into: &mesh)
        return mesh.geometry
    }

    /// 模擬器專用：蓋在開口上的深色薄片（世界座標，已含頂層的扭轉角度）
    private static func makeCap(_ spec: VesselSpec) -> MeshResource? {
        // 輪廓與陶壁相同（含圓弧倒角）；欄是頭尾重複的一圈，扇形的三角形就沿著它排
        let outline = makeColumns(sides: spec.sides).map(\.unit)
        let radius = spec.radii[spec.radii.count - 1] * (spec.innerScales.last ?? 0.9) * 0.98
        let y = spec.height - 0.002
        let cosTwist = cos(spec.twist), sinTwist = sin(spec.twist)
        var positions: [SIMD3<Float>] = [[0, y, 0]]
        var indices: [UInt32] = []
        for (k, unit) in outline.enumerated() {
            let x = unit.x * cosTwist - unit.y * sinTwist
            let z = unit.x * sinTwist + unit.y * cosTwist
            positions.append([radius * x, y, -radius * z])
            if k > 0 { indices += [0, UInt32(k), UInt32(k + 1)] }
        }
        var descriptor = MeshDescriptor(name: "cap")
        descriptor.positions = MeshBuffer(positions)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    // MARK: 轉盤

    /// 轉盤：頂面（y = 0）是一圈扇形，側面是一圈牆。頂面的 UV 用俯視的位置，
    /// 側面的 UV 固定指到貼圖角落那一點（純灰色）
    private static func makeTurntableMesh(radius: Float, thickness: Float, segments: Int = 96) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        func addTriangle(_ a: Int, _ b: Int, _ c: Int, facing n: SIMD3<Float>) {
            let g = cross(positions[b] - positions[a], positions[c] - positions[a])
            if dot(g, n) >= 0 {
                indices += [UInt32(a), UInt32(b), UInt32(c)]
            } else {
                indices += [UInt32(a), UInt32(c), UInt32(b)]
            }
        }

        // 頂面
        positions.append([0, 0, 0])
        normals.append([0, 1, 0])
        uvs.append([0.5, 0.5])
        for k in 0..<segments {
            let a = 2 * Float.pi * Float(k) / Float(segments)
            positions.append([radius * cos(a), 0, radius * sin(a)])
            normals.append([0, 1, 0])
            uvs.append([0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a)])
        }
        for k in 0..<segments {
            addTriangle(0, 1 + k, 1 + (k + 1) % segments, facing: [0, 1, 0])
        }

        // 側面
        let wall = positions.count
        let plain: SIMD2<Float> = [0.01, 0.01]
        for k in 0..<segments {
            let a = 2 * Float.pi * Float(k) / Float(segments)
            let outward: SIMD3<Float> = [cos(a), 0, sin(a)]
            positions.append([radius * cos(a), 0, radius * sin(a)])
            positions.append([radius * cos(a), -thickness, radius * sin(a)])
            normals.append(outward)
            normals.append(outward)
            uvs.append(plain)
            uvs.append(plain)
        }
        for k in 0..<segments {
            let next = (k + 1) % segments
            let topA = wall + 2 * k, bottomA = topA + 1
            let topB = wall + 2 * next, bottomB = topB + 1
            let outward = normals[topA]
            addTriangle(topA, topB, bottomB, facing: outward)
            addTriangle(topA, bottomB, bottomA, facing: outward)
        }

        var descriptor = MeshDescriptor(name: "turntable")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.textureCoordinates = MeshBuffer(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// 轉盤的貼圖：灰底，交錯的扇形（每 10° 一塊）、放射狀的線（每 30° 加粗）、幾圈同心圓。
    /// 圓以外（含角落）是純灰色，轉盤側面就取這個顏色
    private static func turntableImage() -> CGImage? {
        let side: CGFloat = 1024
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let cg = context.cgContext
            UIColor(white: 0.70, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: side, height: side))

            // 交錯的扇形：深淺相間，轉動時一眼就看得出來
            let wedges = 36
            for i in 0..<wedges where i % 2 == 0 {
                let start = 2 * CGFloat.pi * CGFloat(i) / CGFloat(wedges)
                let end = 2 * CGFloat.pi * CGFloat(i + 1) / CGFloat(wedges)
                cg.move(to: center)
                cg.addArc(center: center, radius: radius * 0.99, startAngle: start, endAngle: end, clockwise: false)
                cg.closePath()
                UIColor(white: 0.60, alpha: 1).setFill()
                cg.fillPath()
            }

            // 放射狀的線
            UIColor(white: 0.36, alpha: 1).setStroke()
            for i in 0..<wedges {
                let angle = 2 * CGFloat.pi * CGFloat(i) / CGFloat(wedges)
                cg.setLineWidth(i % 3 == 0 ? 7 : 3)
                cg.move(to: CGPoint(x: center.x + radius * 0.10 * cos(angle), y: center.y + radius * 0.10 * sin(angle)))
                cg.addLine(to: CGPoint(x: center.x + radius * 0.99 * cos(angle), y: center.y + radius * 0.99 * sin(angle)))
                cg.strokePath()
            }

            // 同心圓與外緣
            for fraction in [0.30, 0.55, 0.80, 0.99] as [CGFloat] {
                cg.setLineWidth(fraction > 0.95 ? 10 : 4)
                cg.strokeEllipse(in: CGRect(x: center.x - radius * fraction, y: center.y - radius * fraction,
                                            width: radius * fraction * 2, height: radius * fraction * 2))
            }
        }
        return image.cgImage
    }

    // MARK: 花紋貼圖

    /// 程式畫出的貼圖：白底、灰色圖案，之後乘上釉色。
    /// 貼圖橫向對應繞陶器一圈（u），縱向對應從底到口（v）；2:1 的長寬約等於一圈的長度與高度比
    static func patternImage(_ pattern: PotteryModel.Pattern) -> CGImage? {
        if let file = pattern.textureFile { return bundledTexture(file) }
        let width: CGFloat = 1024, height: CGFloat = 512
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let ink = UIColor(white: 0.66, alpha: 1)
            ink.setFill()
            ink.setStroke()
            let cell: CGFloat = 64   // 16 × 8 格，橫向剛好接得起來
            switch pattern {
            case .plain, .photo, .iceCrackle, .jadeCrackle, .crackle, .dryMud, .deepBlue, .blueAgate, .redAgate,
                 .flambe, .blackMarble, .greenStone, .starTerrazzo, .speckled:
                break   // 素面沒有花紋；照片和內建紋理不是畫出來的
            case .stripes:
                drawStripes(context, width: width, height: height, cell: cell, ink: ink)
            case .checker:
                drawChecker(context, width: width, height: height, cell: cell, ink: ink)
            case .dots:
                drawDots(context, width: width, height: height, cell: cell, ink: ink)
            case .waves:
                drawWaves(context, width: width, height: height, cell: cell, ink: ink)
            case .bands:
                drawBands(context, width: width, height: height, cell: cell, ink: ink)
            case .diagonal:
                drawDiagonal(context, width: width, height: height, cell: cell, ink: ink)
            case .diamonds:
                drawDiamonds(context, width: width, height: height, cell: cell, ink: ink)
            case .zigzag:
                drawZigzag(context, width: width, height: height, cell: cell, ink: ink)
            case .scales:
                drawScales(context, width: width, height: height, cell: cell, ink: ink)
            case .hearts:
                drawHearts(context, width: width, height: height, cell: cell, ink: ink)
            case .stars:
                drawStars(context, width: width, height: height, cell: cell, ink: ink)
            case .flowers:
                drawFlowers(context, width: width, height: height, cell: cell, ink: ink)
            case .key:
                drawKey(context, width: width, height: height, cell: cell, ink: ink)
            case .rings:
                drawRings(context, width: width, height: height, cell: cell, ink: ink)
            case .plaid:
                drawPlaid(context, width: width, height: height, cell: cell, ink: ink)
            case .leaves:
                drawLeaves(context, width: width, height: height, cell: cell, ink: ink)
            }
        }
        return image.cgImage
    }

    private static func drawStripes(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for column in stride(from: 0, to: 16, by: 2) {
            context.fill(CGRect(x: CGFloat(column) * cell, y: 0, width: cell, height: height))
        }
    }

    private static func drawChecker(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 where (row + column) % 2 == 0 {
                context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
            }
        }
    }

    private static func drawDots(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 {
                context.cgContext.fillEllipse(in: CGRect(x: CGFloat(column) * cell + 12, y: CGFloat(row) * cell + 12, width: cell - 24, height: cell - 24))
            }
        }
    }

    private static func drawWaves(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        let path = UIBezierPath()
        path.lineWidth = 14
        for row in 0..<8 {
            let baseline = CGFloat(row) * cell + cell / 2
            path.move(to: CGPoint(x: 0, y: baseline))
            for x in stride(from: CGFloat(4), through: width, by: 4) {
                // 整圈剛好 8 個波，頭尾接得起來
                path.addLine(to: CGPoint(x: x, y: baseline + 14 * sin(x / width * 2 * .pi * 8)))
            }
        }
        path.stroke()
    }

    private static func drawBands(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in stride(from: 0, to: 8, by: 2) {
            context.fill(CGRect(x: 0, y: CGFloat(row) * cell, width: width, height: cell))
        }
    }

    private static func drawDiagonal(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        // 水平週期 128，高 512 剛好位移 4 個週期，左右接得起來
        for x0 in stride(from: CGFloat(-512), to: width, by: 128) {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: x0, y: 0))
            p.addLine(to: CGPoint(x: x0 + 64, y: 0))
            p.addLine(to: CGPoint(x: x0 + 64 + height, y: height))
            p.addLine(to: CGPoint(x: x0 + height, y: height))
            p.close()
            p.fill()
        }
    }

    private static func drawDiamonds(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 {
                let r = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell).insetBy(dx: 5, dy: 5)
                let p = UIBezierPath()
                p.move(to: CGPoint(x: r.midX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX, y: r.midY))
                p.close()
                if (row + column) % 2 == 0 {
                    p.fill()
                } else {
                    p.lineWidth = 6
                    p.stroke()
                }
            }
        }
    }

    private static func drawZigzag(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        let path = UIBezierPath()
        path.lineWidth = 14
        path.lineJoinStyle = .miter
        for row in 0..<8 {
            let baseline = CGFloat(row) * cell + cell / 2
            path.move(to: CGPoint(x: 0, y: baseline + 16))
            for k in 0..<32 {
                path.addLine(to: CGPoint(x: CGFloat(k + 1) * 32, y: baseline + (k % 2 == 0 ? -16 : 16)))
            }
        }
        path.stroke()
    }

    private static func drawScales(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        // 半圓一排一排疊起來，奇數排錯開半格
        let cg = context.cgContext
        cg.setLineWidth(7)
        for r in 0..<17 {
            for c in -1..<17 {
                let center = CGPoint(x: CGFloat(c) * cell + CGFloat(r % 2) * 32, y: CGFloat(r) * 32 + 16)
                let rect = CGRect(x: center.x - 32, y: center.y - 32, width: 64, height: 64)
                UIColor.white.setFill()
                cg.fillEllipse(in: rect)
                cg.strokeEllipse(in: rect.insetBy(dx: 3.5, dy: 3.5))
            }
        }
    }

    private static func drawHearts(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 {
                Self.heart(in: CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell).insetBy(dx: 8, dy: 8)).fill()
            }
        }
    }

    private static func drawStars(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 {
                let center = CGPoint(x: CGFloat(column) * cell + cell / 2, y: CGFloat(row) * cell + cell / 2)
                let p = UIBezierPath()
                for i in 0..<10 {
                    let radius: CGFloat = i % 2 == 0 ? 27 : 11
                    let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                    let point = CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))
                    if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
                p.close()
                p.fill()
            }
        }
    }

    private static func drawFlowers(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        let cg = context.cgContext
        for row in 0..<8 {
            for column in 0..<16 {
                let center = CGPoint(x: CGFloat(column) * cell + cell / 2, y: CGFloat(row) * cell + cell / 2)
                for i in 0..<5 {
                    let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / 5
                    cg.fillEllipse(in: CGRect(x: center.x + 15 * cos(a) - 11, y: center.y + 15 * sin(a) - 11, width: 22, height: 22))
                }
                UIColor.white.setFill()
                cg.fillEllipse(in: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                ink.setFill()
            }
        }
    }

    private static func drawKey(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        // 回紋：方形的螺旋，一格一個
        let unit = cell / 8
        let spiral: [(CGFloat, CGFloat)] = [(1, 7), (1, 1), (7, 1), (7, 6), (3, 6), (3, 3), (5, 3), (5, 4)]
        let p = UIBezierPath()
        p.lineWidth = 6
        p.lineJoinStyle = .miter
        p.lineCapStyle = .square
        for row in 0..<8 {
            for column in 0..<16 {
                let origin = CGPoint(x: CGFloat(column) * cell, y: CGFloat(row) * cell)
                for (i, point) in spiral.enumerated() {
                    let q = CGPoint(x: origin.x + point.0 * unit, y: origin.y + point.1 * unit)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
        }
        p.stroke()
    }

    private static func drawRings(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        let cg = context.cgContext
        cg.setLineWidth(6)
        for row in 0..<8 {
            for column in 0..<16 {
                let center = CGPoint(x: CGFloat(column) * cell + cell / 2, y: CGFloat(row) * cell + cell / 2)
                for radius in [CGFloat(26), 15] {
                    cg.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                }
                cg.fillEllipse(in: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
            }
        }
    }

    private static func drawPlaid(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        // 直條與橫條半透明疊在一起，交叉的地方比較深
        UIColor(white: 0.66, alpha: 0.5).setFill()
        for x in stride(from: CGFloat(0), to: width, by: 128) {
            context.fill(CGRect(x: x, y: 0, width: 40, height: height))
        }
        for y in stride(from: CGFloat(0), to: height, by: 128) {
            context.fill(CGRect(x: 0, y: y, width: width, height: 40))
        }
        UIColor(white: 0.66, alpha: 1).setFill()
        for x in stride(from: CGFloat(80), to: width, by: 128) {
            context.fill(CGRect(x: x, y: 0, width: 6, height: height))
        }
        for y in stride(from: CGFloat(80), to: height, by: 128) {
            context.fill(CGRect(x: 0, y: y, width: width, height: 6))
        }
    }

    private static func drawLeaves(_ context: UIGraphicsImageRendererContext, width: CGFloat, height: CGFloat, cell: CGFloat, ink: UIColor) {
        for row in 0..<8 {
            for column in 0..<16 {
                let center = CGPoint(x: CGFloat(column) * cell + cell / 2, y: CGFloat(row) * cell + cell / 2)
                let a = CGPoint(x: center.x - 20, y: center.y + 20), b = CGPoint(x: center.x + 20, y: center.y - 20)
                let p = UIBezierPath()
                p.move(to: a)
                p.addQuadCurve(to: b, controlPoint: CGPoint(x: center.x - 26, y: center.y - 26))
                p.addQuadCurve(to: a, controlPoint: CGPoint(x: center.x + 26, y: center.y + 26))
                p.fill()
                UIColor.white.setStroke()
                let vein = UIBezierPath()
                vein.move(to: CGPoint(x: center.x - 15, y: center.y + 15))
                vein.addLine(to: CGPoint(x: center.x + 12, y: center.y - 12))
                vein.lineWidth = 3
                vein.stroke()
                ink.setStroke()
            }
        }
    }

    /// 愛心的外框（尖端朝下）
    private static func heart(in r: CGRect) -> UIBezierPath {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let p = UIBezierPath()
        p.move(to: point(0.5, 1))
        p.addCurve(to: point(0, 0.35), controlPoint1: point(0.25, 0.8), controlPoint2: point(0, 0.6))
        p.addCurve(to: point(0.5, 0.22), controlPoint1: point(0, 0.05), controlPoint2: point(0.4, 0.0))
        p.addCurve(to: point(1, 0.35), controlPoint1: point(0.6, 0.0), controlPoint2: point(1, 0.05))
        p.addCurve(to: point(0.5, 1), controlPoint1: point(1, 0.6), controlPoint2: point(0.75, 0.8))
        p.close()
        return p
    }

    private static var thumbnails: [PotteryModel.Pattern: UIImage] = [:]

    /// 花紋選單的小圖：取貼圖左上 4×4 格
    /// 讀 Resources/Textures 裡的內建紋理。Xcode 與 Swift Playgrounds 打包時可能把子資料夾攤平，兩種位置都找
    static func bundledTexture(_ name: String) -> CGImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Textures")
            ?? Bundle.main.url(forResource: name, withExtension: "jpg")
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func patternThumbnail(_ pattern: PotteryModel.Pattern) -> UIImage? {
        if pattern == .photo { return nil }
        if let cached = thumbnails[pattern] { return cached }
        guard let full = patternImage(pattern) else { return nil }
        let image: UIImage
        if pattern.isTexture {
            // 紋理整張縮小，看得到全貌
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { _ in
                UIImage(cgImage: full).draw(in: CGRect(x: 0, y: 0, width: 128, height: 128))
            }
        } else {
            guard let crop = full.cropping(to: CGRect(x: 0, y: 0, width: 256, height: 256)) else { return nil }
            image = UIImage(cgImage: crop)
        }
        thumbnails[pattern] = image
        return image
    }
}

/// 陶器網格的原始資料。faceMaterials 每個三角形一筆：0 外側、1 內壁、2 內底
struct VesselGeometry {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var tangents: [SIMD3<Float>]
    var bitangents: [SIMD3<Float>]
    var uvs: [SIMD2<Float>]
    var indices: [UInt32]
    var faceMaterials: [UInt32]

    static let empty = VesselGeometry(positions: [], normals: [], tangents: [], bitangents: [], uvs: [], indices: [], faceMaterials: [])

    /// 把另一份網格接在後面（三角形的頂點編號往後移）
    mutating func append(_ other: VesselGeometry) {
        let offset = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        tangents += other.tangents
        bitangents += other.bitangents
        uvs += other.uvs
        indices += other.indices.map { $0 + offset }
        faceMaterials += other.faceMaterials
    }
}
