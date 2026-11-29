import SwiftUI
import MetalKit
import InkRenderer

struct PagedCanvas: UIViewRepresentable {
    @ObservedObject var editor: EditingDocument
    func makeUIView(context: Context) -> PagedCanvasView { PagedCanvasView() }
    func updateUIView(_ view: PagedCanvasView, context: Context) {
        do { try view.show(editor.canvasSnapshot()) } catch { view.showFailure() }
    }
}

/// Metal 只接收后台生成的不可变帧；文档/几何处理不占用 UI 绘制回调。
@MainActor
final class PagedCanvasView: UIView, @preconcurrency MTKViewDelegate {
    private let metal = MTKView()
    private let failure = UILabel()
    private let warning = UILabel()
    private var renderer: MetalInkRenderer?
    private var commands: MTLCommandQueue?
    private var frameData: CanvasFrame?
    private var pageSize = CGSize(width: 1, height: 1)
    private var loading: Task<Void, Never>?
    private var requested: (Int64, Int32, String)?
    private var lastSnapshot: DocumentCanvasSnapshot?
    private var serial = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true; accessibilityIdentifier = "document.page"
        accessibilityLabel = NSLocalizedString("document.page", comment: "")
        accessibilityValue = "loading"
        metal.device = MTLCreateSystemDefaultDevice()
        metal.isPaused = true; metal.enableSetNeedsDisplay = true
        metal.colorPixelFormat = .bgra8Unorm; metal.depthStencilPixelFormat = .depth32Float_stencil8
        metal.clearColor = MTLClearColorMake(0.88, 0.88, 0.88, 1)
        metal.delegate = self; addSubview(metal)
        failure.text = NSLocalizedString("document.renderFailed", comment: "")
        failure.textColor = .black; failure.backgroundColor = .white
        failure.numberOfLines = 0; failure.isHidden = true; addSubview(failure)
        warning.text = NSLocalizedString("document.partialRendering", comment: "")
        warning.font = .systemFont(ofSize: TextSize.body); warning.textColor = .black
        warning.backgroundColor = .white; warning.numberOfLines = 0; warning.isHidden = true; addSubview(warning)
        guard let device = metal.device else { showFailure(); return }
        commands = device.makeCommandQueue()
        let sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        metal.sampleCount = sampleCount
        Task {
            do {
                renderer = try await Task.detached(priority: .userInitiated) { try MetalInkRenderer(device: device, sampleCount: sampleCount) }.value
                metal.setNeedsDisplay()
            } catch { showFailure() }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layoutSubviews() {
        super.layoutSubviews(); metal.frame = bounds
        failure.frame = bounds.insetBy(dx: Space.s16, dy: Space.s16)
        warning.frame = CGRect(x: Space.s16, y: max(0, bounds.height - minTouchTarget - Space.s16), width: max(0, bounds.width - 2 * Space.s16), height: minTouchTarget)
        metal.setNeedsDisplay()
    }
    func show(_ snapshot: DocumentCanvasSnapshot) throws {
        guard requested?.0 != snapshot.revision || requested?.1 != snapshot.index || requested?.2 != snapshot.sessionID else { return }
        requested = (snapshot.revision, snapshot.index, snapshot.sessionID); lastSnapshot = snapshot
        serial += 1; let ticket = serial
        pageSize = CGSize(width: snapshot.page.width, height: snapshot.page.height)
        accessibilityValue = "loading"; frameData = nil
        loading?.cancel()
        loading = Task {
            do {
                // 第一版纸张保留白底及原色；应用外壳仍遵循黑白主题。夜间纸张反色另做一致性验证。
                let prepared = try await Task.detached(priority: .userInitiated) { try snapshot.build(dark: false) }.value
                guard !Task.isCancelled, ticket == serial else { return }
                frameData = prepared; failure.isHidden = true
                warning.isHidden = prepared.unsupported == 0 && snapshot.page.pdfPage == nil
                metal.setNeedsDisplay()
            } catch { if ticket == serial { showFailure() } }
        }
    }
    func showFailure() { failure.isHidden = false; accessibilityValue = "error" }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { }
    func draw(in view: MTKView) {
        guard let frameData, let renderer, let commands, bounds.width > 0, bounds.height > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = commands.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = min(bounds.width / pageSize.width, bounds.height / pageSize.height)
        let offset = CGPoint(x: (bounds.width - pageSize.width * scale) / 2, y: (bounds.height - pageSize.height * scale) / 2)
        let transform = SIMD4<Float>(Float(2 * scale / bounds.width), Float(-2 * scale / bounds.height), Float(2 * offset.x / bounds.width - 1), Float(1 - 2 * offset.y / bounds.height))
        do {
            let pixelScale = view.drawableSize.width / bounds.width
            let x = max(0, Int(floor(offset.x * pixelScale))), y = max(0, Int(floor(offset.y * pixelScale)))
            let width = min(Int(view.drawableSize.width) - x, Int(ceil(pageSize.width * scale * pixelScale)))
            let height = min(Int(view.drawableSize.height) - y, Int(ceil(pageSize.height * scale * pixelScale)))
            guard width > 0, height > 0 else { encoder.endEncoding(); return }
            encoder.setScissorRect(MTLScissorRect(x: x, y: y, width: width, height: height))
            let paper = try InkMesh.paper(width: Float(pageSize.width), height: Float(pageSize.height), dark: false)
            try renderer.encode(meshes: [paper] + frameData.strokes.map(\.mesh), transform: transform, into: encoder)
            encoder.endEncoding()
            let ticket = serial
            command.addCompletedHandler { [weak self] completed in
                let failed = completed.status == .error
                Task { @MainActor in
                    guard let self, ticket == self.serial else { return }
                    if failed { self.showFailure() }
                    else {
                        self.accessibilityValue = "\(frameData.totalItems)"
                        self.accessibilityHint = "rendered:\(frameData.strokes.count);unsupported:\(frameData.unsupported)"
                    }
                }
            }
            command.present(drawable); command.commit()
        } catch { encoder.endEncoding(); showFailure() }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { loading?.cancel(); requested = nil }
        else if frameData == nil, let lastSnapshot { try? show(lastSnapshot) }
    }
}
