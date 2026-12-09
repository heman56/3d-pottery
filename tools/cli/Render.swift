// pottery render：用 App 的 3D 場景（PotteryScene）離屏渲染預覽圖，看起來和 App 裡一樣（轉盤、米色背景、燈光、環境光）
import Foundation
import RealityKit
import Metal
import ImageIO
import UniformTypeIdentifiers

enum PreviewView: String, CaseIterable {
    case standard, front, side, top, solid

    /// 相機的角度（距離之後依陶器大小重算）。standard 是 App 剛開啟時的角度
    var pose: CameraPose {
        switch self {
        case .standard: .start
        case .front: CameraPose.Preset.front.pose
        case .side: CameraPose.Preset.side.pose
        case .top: CameraPose.Preset.top.pose
        case .solid: CameraPose.Preset.solid.pose
        }
    }
}

/// 把作品渲染成 PNG。size 是正方形的邊長（像素）
@MainActor func renderPreview(_ model: PotteryModel, to url: URL, view: PreviewView, size: Int) async throws {
    // 和 ContentView 開啟作品時相同的順序把作品交給場景
    let scene = PotteryScene()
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
    scene.setSaucer(model.saucer, cupRadius: model.saucerContactRadius, wall: model.wallThickness,
                    sides: model.spec.sides, seat: model.saucerSeat)
    scene.setStem(model.stemCurve, spec: model.spec)
    scene.setDecoration(model.decoration)
    scene.setLidDecoration(model.lidDecoration)
    if model.photo != nil { await scene.setPhoto(model.photo) }
    await scene.loadTextures()

    // 相機：看陶器範圍的中心，距離剛好裝得下整件（外接球）再留一點邊
    let fov: Float = 30
    let bounds = scene.vesselBounds
    let radius = max(simd_length(bounds.extents) / 2, 0.02)
    var pose = view.pose
    pose.distance = radius / sin(fov / 2 * .pi / 180) * 1.02
    scene.freeze(turntable: 0, camera: pose, lookAt: bounds.center, fov: fov)

    let renderer = try RealityRenderer()
    renderer.entities.append(scene.root)
    renderer.activeCamera = scene.renderCamera
    // 輸出貼圖和 tools/render-test 一樣用 bgra8Unorm（App 的燈光強度是用它調的），背景色寫進去時會被當成線性色彩，
    // 所以先換算過：這個值輸出後約是 (211, 200, 178)，和 iPad 上 App 的背景相同
    renderer.cameraSettings.colorBackground = .color(CGColor(red: 0.918, green: 0.896, blue: 0.851, alpha: 1))

    guard let device = MTLCreateSystemDefaultDevice() else { throw CLIError("這台 Mac 沒有 Metal，不能渲染") }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .private
    guard let target = device.makeTexture(descriptor: descriptor) else { throw CLIError("建立輸出貼圖失敗") }
    let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: target))

    // 材質、環境光、紋飾的貼圖是非同步做的：一直渲染到背景工作都做完，再多渲染幾張才拍
    var settled = 0
    for _ in 0..<400 {
        try renderer.updateAndRender(deltaTime: 0.05, cameraOutput: output)
        try await Task.sleep(for: .milliseconds(30))
        settled = scene.pendingTasks == 0 ? settled + 1 : 0
        if settled >= 20 { break }
    }

    // private 貼圖要先用 blit 拷到 CPU 讀得到的 buffer
    let bytesPerRow = size * 4
    guard let buffer = device.makeBuffer(length: bytesPerRow * size, options: .storageModeShared),
          let queue = device.makeCommandQueue(),
          let commands = queue.makeCommandBuffer(),
          let blit = commands.makeBlitCommandEncoder() else { throw CLIError("建立 Metal 指令失敗") }
    blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: size, height: size, depth: 1),
              to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * size)
    blit.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()

    guard let context = CGContext(data: buffer.contents(), width: size, height: size, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
          let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CLIError("存成 PNG 失敗")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CLIError("存成 PNG 失敗") }
}

