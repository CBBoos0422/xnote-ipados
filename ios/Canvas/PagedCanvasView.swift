import SwiftUI
import MetalKit
import InkRenderer
import DocumentStore

/// 管线只包含不可变 GPU 状态，由主线程上的各画布分别编码。
/// 在首页出现时异步准备一次，避免每次打开/替换文档都重新编译着色器。
@MainActor
final class CanvasRenderingResources {
    static let shared = CanvasRenderingResources()
    let device: MTLDevice?
    let sampleCount: Int
    let renderer: Task<MetalInkRenderer, Error>?

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        let samples = device?.supportsTextureSampleCount(4) == true ? 4 : 1
        sampleCount = samples
        renderer = device.map { device in
            Task.detached(priority: .userInitiated) {
                #if XNOTES_UI_TESTING
                let started = Date()
                NSLog("Canvas shared renderer preparation started")
                #endif
                let result = try MetalInkRenderer(device: device, sampleCount: samples)
                #if XNOTES_UI_TESTING
                NSLog("Canvas shared renderer ready after %.3fs", Date().timeIntervalSince(started))
                #endif
                return result
            }
        }
    }
}

private actor CanvasFrameBuilder {
    private var previous: (DocumentCanvasSnapshot, CanvasFrame)?
    func build(_ snapshot: DocumentCanvasSnapshot) throws -> CanvasFrame {
        try Task.checkCancellation()
        let frame = try snapshot.build(dark: false, previous: previous)
        try Task.checkCancellation()
        previous = (snapshot,frame)
        return frame
    }
}

struct PagedCanvas: UIViewRepresentable {
    @ObservedObject var editor: EditingDocument
    var detail = false
    func makeUIView(context: Context) -> PagedCanvasView {
        let canvas = PagedCanvasView()
        canvas.detail = detail
        if detail { canvas.accessibilityIdentifier = "lens.canvas" }
        return canvas
    }
    func updateUIView(_ view: PagedCanvasView, context: Context) {
        view.isUserInteractionEnabled = context.environment.isEnabled
        view.setWorkspaceAppearance(dark: context.environment.colorScheme == .dark)
        view.bind(editor)
        if view.needsSnapshot(editor) {
            do { try view.show(editor.canvasSnapshot()) } catch { view.showFailure() }
        }
    }
}

/// Metal 只接收后台生成的不可变帧；文档/几何处理不占用 UI 绘制回调。
@MainActor
final class PagedCanvasView: UIView, @preconcurrency MTKViewDelegate {
    private let metal = MTKView()
    var detail = false
    private var lens: WritingLens?
    private let lensGuide = CAShapeLayer()
    private let failure = UILabel()
    private let warning = UILabel()
    private var renderer: MetalInkRenderer?
    private var commands: MTLCommandQueue?
    private var frameData: CanvasFrame?
    private var pdfTexture: MTLTexture?
    private var formulaTextures = [Int32: MTLTexture]()
    private var pdfTexturePage: Int32?
    private var pageSize = CGSize(width: 1, height: 1)
    private var viewport: CanvasViewport?
    private var lastViewSize = CGSize.zero
    private var loading: Task<Void, Never>?
    private var requested: (Int64, Int32, String)?
    private var lastSnapshot: DocumentCanvasSnapshot?
    private var serial = 0
    private let builder = CanvasFrameBuilder()
    private let capture = PencilCaptureView()
    private let input = InkInputController()
    private let selectionUnderlay = CAShapeLayer()
    private let selectionOutline = CAShapeLayer()
    private let laser = CAShapeLayer()
    private let measurement = UILabel()
    private var selectionPreview: [CGPoint]?
    private var construction: [[CGPoint]] = []
    private var inputEpoch = -1
    private var wet: InkMesh?
    private var presentation = InkPresentationState()
    private var rulingCache: (PaperTemplate, CGRect, InkMesh?)?
    private var erased = Set<String>()
    private var inFlight = 0
    private var drawDeferred = false
    private var infinite = false
    private var workspaceDark = false
    #if XNOTES_UI_TESTING
    private var replaySerial = 0
    private var cancelSerial = 0
    private var pencilPhase = 0
    private var replayPencilID: UUID?
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true; accessibilityIdentifier = "document.page"
        accessibilityLabel = NSLocalizedString("document.page", comment: "")
        accessibilityValue = "loading"
        let resources = CanvasRenderingResources.shared
        metal.device = resources.device
        metal.isPaused = true; metal.enableSetNeedsDisplay = true
        metal.colorPixelFormat = .bgra8Unorm; metal.depthStencilPixelFormat = .depth32Float_stencil8
        metal.clearColor = MTLClearColorMake(0.88, 0.88, 0.88, 1)
        metal.delegate = self; addSubview(metal)
        capture.backgroundColor = .clear; capture.isOpaque = false; addSubview(capture)
        capture.receive = { [weak self] event in self?.receive(event) }
        capture.preferredAction = { [weak self] action in self?.input.editor?.pencilAction(action) }
        input.display = { [weak self] mesh, erased in
            self?.wet = mesh; self?.erased = erased; self?.metal.setNeedsDisplay()
        }
        input.committed = { [weak self] mesh, token, revision, layer in
            self?.presentation.commit(mesh, token: token, revision: revision, layer: layer)
        }
        input.failed = { [weak self] in self?.deactivate(); self?.showFailure() }
        input.retire = { [weak self] id in self?.capture.forgetEstimates(for: id) }
        for outline in [selectionUnderlay, selectionOutline] {
            outline.fillColor = UIColor.clear.cgColor; outline.lineDashPattern = [6, 4]
            layer.addSublayer(outline)
        }
        selectionUnderlay.strokeColor = UIColor.white.cgColor; selectionUnderlay.lineWidth = 3
        selectionOutline.strokeColor = UIColor.black.cgColor; selectionOutline.lineWidth = 1
        laser.fillColor = nil
        laser.strokeColor = UIColor.systemRed.cgColor
        laser.lineWidth = 4
        laser.lineCap = .round
        laser.lineJoin = .round
        layer.addSublayer(laser)
        measurement.font = .monospacedDigitSystemFont(ofSize: TextSize.body, weight: .medium)
        measurement.textColor = .white
        measurement.backgroundColor = .black
        measurement.layer.cornerRadius = Space.s8
        measurement.clipsToBounds = true
        measurement.isHidden = true
        addSubview(measurement)
        input.measurement = { [weak self] start, end in
            guard let self, let viewport = self.viewport, let dpi = self.input.editor?.dpi else { return }
            let dx = end.x-start.x, dy = start.y-end.y
            let tip = viewport.viewPoint(end)
            let label = self.measurement
            label.text = String(format: "  %.1f°   %.1f mm  ", atan2(dy,dx)*180 / .pi, hypot(dx,dy)*25.4 / dpi)
            label.sizeToFit()
            label.frame.origin = CGPoint(x: max(0,min(self.bounds.width-label.bounds.width,tip.x-label.bounds.width/2)),
                                         y: max(0,min(self.bounds.height-label.bounds.height,tip.y-minTouchTarget)))
            label.isHidden = false
        }
        input.laserPreview = { [weak self] trace, ended in
            guard let self else { return }
            let laser = self.laser
            CATransaction.begin(); CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            laser.removeAllAnimations()
            guard let viewport = self.viewport, let first = trace.first else { laser.path = nil; return }
            let path = UIBezierPath()
            path.move(to: viewport.viewPoint(first))
            for point in trace { path.addLine(to: viewport.viewPoint(point)) }
            laser.path = path.cgPath
            laser.opacity = ended ? 0 : 1
            if ended && !UIAccessibility.isReduceMotionEnabled {
                let fade = CABasicAnimation(keyPath:"opacity")
                fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.65
                laser.add(fade, forKey:"fade")
            }
        }
        input.selectionPreview = { [weak self] points in
            self?.measurement.isHidden = true
            self?.construction = []; self?.selectionPreview = points; self?.updateSelection()
        }
        input.draftingPreview = { [weak self] paths in self?.construction = paths; self?.updateSelection() }
        NotificationCenter.default.addObserver(self, selector: #selector(deactivate), name: UIApplication.willResignActiveNotification, object: nil)
        failure.text = NSLocalizedString("document.renderFailed", comment: "")
        failure.textColor = .black; failure.backgroundColor = .white
        failure.numberOfLines = 0; failure.isHidden = true; addSubview(failure)
        warning.text = NSLocalizedString("document.partialRendering", comment: "")
        warning.font = .systemFont(ofSize: TextSize.body); warning.textColor = .black
        warning.backgroundColor = .white; warning.numberOfLines = 0; warning.isHidden = true; addSubview(warning)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panPage(_:)))
        pan.minimumNumberOfTouches = 1; pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoomPage(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)
        let edit = UITapGestureRecognizer(target:self,action:#selector(editFormula(_:)))
        edit.numberOfTapsRequired = 2
        edit.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(edit)
        let reveal = UITapGestureRecognizer(target:self,action:#selector(toggleTape(_:)))
        reveal.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(reveal)
        lensGuide.fillColor = UIColor.clear.cgColor
        lensGuide.strokeColor = UIColor.black.cgColor
        lensGuide.lineWidth = 2
        lensGuide.lineDashPattern = [6,4]
        layer.addSublayer(lensGuide)
        guard let device = metal.device, let rendererTask = resources.renderer else { showFailure(); return }
        commands = device.makeCommandQueue()
        metal.sampleCount = resources.sampleCount
        Task {
            do {
                renderer = try await rendererTask.value
                #if XNOTES_UI_TESTING
                NSLog("Canvas renderer attached: view=%@ window=%d", String(describing: ObjectIdentifier(self)), window != nil)
                #endif
                metal.setNeedsDisplay()
            } catch {
                #if XNOTES_UI_TESTING
                NSLog("Canvas renderer preparation error: %@", error.localizedDescription)
                #endif
                showFailure()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func setWorkspaceAppearance(dark: Bool) {
        workspaceDark = dark
        let grey = infinite ? 1.0 : dark ? 0.10 : 0.96
        guard metal.clearColor.red != grey else { return }
        metal.clearColor = MTLClearColorMake(grey, grey, grey, 1)
        metal.setNeedsDisplay()
        updateSelection()
    }
    override func layoutSubviews() {
        super.layoutSubviews(); metal.frame = bounds; capture.frame = bounds
        // 分屏/台前调度会经过零尺寸中间态，不能用它覆盖最后一次有效视口。
        guard bounds.width > 0, bounds.height > 0 else { return }
        if lastViewSize != bounds.size || viewport == nil {
            deactivate()
            // 专注模式、键盘和旋转只改变显示区域，保留用户正在看的纸面位置与相对缩放。
            let previous = viewport.flatMap { view -> (CGPoint, Double)? in
                guard lastViewSize.width > 0, lastViewSize.height > 0 else { return nil }
                return (view.pagePoint(CGPoint(x: lastViewSize.width / 2, y: lastViewSize.height / 2)), view.scale / view.fitScale)
            }
            if let viewport, lastViewSize.width > 0 { remember(viewport, size: lastViewSize) }
            lastViewSize = bounds.size
            if bounds.width > 0, bounds.height > 0 {
                viewport = try? CanvasViewport(page: pageSize, view: bounds.size, infinite: infinite)
                if let previous {
                    try? viewport?.restore(center: previous.0, zoom: min(8, max(0.25, previous.1)), view: bounds.size)
                } else if infinite, let saved = input.editor?.readingPosition {
                    try? viewport?.restore(center: CGPoint(x: saved.x, y: saved.y), zoom: saved.zoom, view: bounds.size)
                }
            }
        }
        updateLens()
        updateSelection()
        failure.frame = bounds.insetBy(dx: Space.s16, dy: Space.s16)
        warning.frame = CGRect(x: Space.s16, y: max(0, bounds.height - minTouchTarget - Space.s16), width: max(0, bounds.width - 2 * Space.s16), height: minTouchTarget)
        metal.setNeedsDisplay()
    }
    private func updateLens() {
        guard let lens, !bounds.isEmpty, let current = viewport else { lensGuide.path = nil; return }
        if detail {
            try? viewport?.focus(lens.rect(view: bounds.size), in: bounds.size)
        } else {
            let a = current.viewPoint(lens.origin)
            let b = current.viewPoint(CGPoint(x: lens.page.width, y: lens.origin.y + lens.height))
            lensGuide.path = UIBezierPath(rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)).cgPath
        }
        metal.setNeedsDisplay()
    }
    func bind(_ editor: EditingDocument) {
        if input.editor !== editor || inputEpoch != editor.inputEpoch {
            deactivate()
            input.editor = editor; inputEpoch = editor.inputEpoch
        }
        updateSelection()
        if lens != editor.lens { lens = editor.lens; updateLens() }
        if playingCue != editor.playingCue {
            playingCue = editor.playingCue
            metal.setNeedsDisplay()
        }
        if reviewing != editor.reviewing || revealed != editor.revealed {
            reviewing = editor.reviewing
            revealed = editor.revealed
            metal.setNeedsDisplay()
        }
        #if XNOTES_UI_TESTING
        if detail { return }
        if editor.testInkReplay != replaySerial {
            replaySerial = editor.testInkReplay
            replayInput()
            if ProcessInfo.processInfo.arguments.contains("--rapid-ink-ui-testing") { replayInput() }
        }
        if editor.testInkCancel != cancelSerial {
            cancelSerial = editor.testInkCancel
            replayInput(cancelled: true)
        }
        if editor.testPencilPhase != pencilPhase {
            pencilPhase = editor.testPencilPhase
            replayPencilContact(phase: pencilPhase)
        }
        #endif
    }
    private func receive(_ event: PencilCaptureView.Event) {
        // 接触即隔离手指，包括锁定层/纸外落笔；禁用也清空已有手势的累计位移。
        if case let .began(id, _) = event {
            input.editor?.pencilBegan(id)
            setFingerGestures(enabled: false)
        }
        defer {
            switch event {
            case let .ended(id, _): input.editor?.pencilEnded(id, cancelled: false)
            case let .cancelled(id): input.editor?.pencilEnded(id, cancelled: true)
            default: break
            }
            setFingerGestures(enabled: input.editor?.pencil.allowsFingerGestures ?? true)
        }
        guard let viewport, let frameData else { return }
        if case .began = event, frameData.activeLayer != input.editor?.activeLayer { return }
        // 书写提交不依赖旧帧的几何；后台重建期间也必须接收下一笔。
        // 橡皮命中依赖帧中的对象/位置，仍需等待当前 revision 的几何。
        if case .began = event, (input.editor?.tool == .eraser || input.editor?.tool == .lasso),
           frameData.revision != input.editor?.revision { return }
        if !reviewing {
            let previous = input.editor?.revision
            input.receive(event, viewport: viewport, frame: frameData)
            if detail, case let .ended(_, samples) = event, let sample = samples.last,
               let editor = input.editor, editor.revision != previous, editor.tool == .pen {
                editor.lens?.advance(after: viewport.pagePoint(sample.location), view: bounds.size)
            }
        }
    }
    private func setFingerGestures(enabled: Bool) {
        for gesture in gestureRecognizers ?? [] where gesture is UIPanGestureRecognizer || gesture is UIPinchGestureRecognizer {
            if gesture.isEnabled != enabled { gesture.isEnabled = enabled }
        }
    }
    @objc private func deactivate() {
        capture.invalidate(); input.invalidate(); input.editor?.invalidatePencil(); setFingerGestures(enabled: true)
    }
    private func updateSelection() {
        let bounds = input.editor?.selectionBounds
        let points = selectionPreview ?? (input.editor?.tool == .lasso ? bounds.map(InkInputController.corners) : nil)
        let path = UIBezierPath()
        if !construction.isEmpty, let viewport {
            for line in construction {
                guard let first = line.first else { continue }
                let p = viewport.viewPoint(first)
                if line.count == 1 {
                    path.append(UIBezierPath(ovalIn: CGRect(x: p.x-1, y: p.y-1, width: 2, height: 2)))
                } else {
                    path.move(to: p)
                    for point in line.dropFirst() { path.addLine(to: viewport.viewPoint(point)) }
                }
            }
        } else if let points, let viewport, let first = points.first {
            path.move(to: viewport.viewPoint(first))
            for point in points.dropFirst() { path.addLine(to: viewport.viewPoint(point)) }
            if points.count > 2 { path.close() }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        selectionUnderlay.lineDashPattern = construction.isEmpty ? [6,4] : nil
        selectionOutline.lineDashPattern = selectionUnderlay.lineDashPattern
        selectionUnderlay.path = path.cgPath; selectionOutline.path = path.cgPath
        CATransaction.commit()
    }
    func needsSnapshot(_ editor: EditingDocument) -> Bool {
        requested?.0 != editor.revision || requested?.1 != editor.pageIndex || lastSnapshot?.sessionID != editor.sessionIdentity
    }
    func show(_ snapshot: DocumentCanvasSnapshot) throws {
        guard requested?.0 != snapshot.revision || requested?.1 != snapshot.index || requested?.2 != snapshot.sessionID else { return }
        let newPage = requested?.1 != snapshot.index || requested?.2 != snapshot.sessionID
        requested = (snapshot.revision, snapshot.index, snapshot.sessionID); lastSnapshot = snapshot
        serial += 1; let ticket = serial
        #if XNOTES_UI_TESTING
        NSLog("Canvas frame requested: view=%@ ticket=%d revision=%lld page=%d window=%d", String(describing: ObjectIdentifier(self)), ticket, snapshot.revision, snapshot.index, window != nil)
        #endif
        infinite = snapshot.infinite; setWorkspaceAppearance(dark: workspaceDark)
        pageSize = CGSize(width: snapshot.page.width, height: snapshot.page.height)
        if newPage { viewport = nil; setNeedsLayout() }
        accessibilityValue = "loading"
        if newPage {
            presentation = InkPresentationState()
            frameData = nil; pdfTexture = nil; pdfTexturePage = nil
        }
        presentation.request(tokens: Set(snapshot.tokens), revision: snapshot.revision)
        loading?.cancel()
        loading = Task {
            do {
                #if XNOTES_UI_TESTING
                NSLog("Canvas frame task started: view=%@ ticket=%d", String(describing: ObjectIdentifier(self)), ticket)
                #endif
                // 第一版纸张保留白底及原色；应用外壳仍遵循黑白主题。夜间纸张反色另做一致性验证。
                let prepared = try await builder.build(snapshot)
                #if XNOTES_UI_TESTING
                NSLog("Canvas frame prepared: view=%@ ticket=%d current=%d cancelled=%d items=%d", String(describing: ObjectIdentifier(self)), ticket, serial, Task.isCancelled, prepared.totalItems)
                #endif
                if let page = snapshot.page.pdfPage, pdfTexturePage != page.int32Value,
                   let pdf = input.editor?.pdfRenderer, let device = metal.device {
                    let geometry = try await pdf.geometry(page: page.intValue)
                    let factor = min(2048 / geometry.displaySize.width, 2048 / geometry.displaySize.height)
                    let raster = try await pdf.preview(page: page.intValue,
                        width: max(1, Int(geometry.displaySize.width * factor)), height: max(1, Int(geometry.displaySize.height * factor)))
                    let texture = try await Task.detached(priority: .userInitiated) {
                        try MTKTextureLoader(device: device).newTexture(cgImage: raster.image, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft.rawValue])
                    }.value
                    guard !Task.isCancelled, ticket == serial else { return }
                    pdfTexture = texture; pdfTexturePage = page.int32Value
                }
                guard !Task.isCancelled, ticket == serial else { return }
                if !prepared.formulas.isEmpty, let device = metal.device {
                    let prior = formulaTextures
                    let old = frameData?.formulas ?? []
                    let textures = try await Task.detached(priority:.userInitiated) {
                        var values = [Int32: MTLTexture]()
                        let loader = MTKTextureLoader(device:device)
                        for formula in prepared.formulas {
                            try Task.checkCancellation()
                            if let texture = prior[formula.index],
                               old.contains(where: { $0.index == formula.index && $0.image === formula.image }) {
                                values[formula.index] = texture
                                continue
                            }
                            values[formula.index] = try loader.newTexture(cgImage:formula.image, options:[.SRGB:false,.origin:MTKTextureLoader.Origin.topLeft.rawValue])
                        }
                        return values
                    }.value
                    guard !Task.isCancelled, ticket == serial else { return }
                    formulaTextures = textures
                } else { formulaTextures.removeAll() }
                frameData = prepared
                presentation.publish(revision: prepared.revision)
                failure.isHidden = true
                #if XNOTES_UI_TESTING
                NSLog("Canvas frame published: view=%@ ticket=%d window=%d", String(describing: ObjectIdentifier(self)), ticket, window != nil)
                #endif
                warning.isHidden = prepared.unsupported == 0 && (snapshot.page.pdfPage == nil || pdfTexture != nil)
                metal.setNeedsDisplay()
            } catch {
                #if XNOTES_UI_TESTING
                let failure = error as NSError
                NSLog("Canvas preparation error: %@ (%ld): %@", failure.domain, failure.code, failure.localizedDescription)
                #endif
                if ticket == serial { showFailure() }
            }
        }
    }
    func showFailure() { failure.isHidden = false; accessibilityValue = "error" }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }
    private var drawableRetries = 0
    private var retryScheduled = false
    func draw(in view: MTKView) {
        if inFlight >= 3 { drawDeferred = true; return }
        guard let frameData, let renderer, let commands, let viewport, bounds.width > 0, bounds.height > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = commands.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            #if XNOTES_UI_TESTING
            NSLog("Canvas draw deferred: frame=%d renderer=%d queue=%d viewport=%d window=%d size=%@", frameData != nil, renderer != nil, commands != nil, viewport != nil, window != nil, String(describing: bounds.size))
            #endif
            if window != nil, frameData != nil, viewport != nil, !bounds.isEmpty, !retryScheduled, drawableRetries < 6 {
                drawableRetries += 1
                retryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                    guard let self else { return }
                    self.retryScheduled = false
                    if self.window != nil && self.drawableRetries > 0 { self.metal.setNeedsDisplay() }
                }
            }
            return
        }
        drawableRetries = 0
        let scale = viewport.scale, offset = viewport.offset
        let transform = SIMD4<Float>(Float(2 * scale / bounds.width), Float(-2 * scale / bounds.height), Float(2 * offset.x / bounds.width - 1), Float(1 - 2 * offset.y / bounds.height))
        do {
            let visible = infinite ? bounds : CGRect(origin: offset, size: CGSize(width: pageSize.width * scale, height: pageSize.height * scale)).intersection(bounds)
            if let clip = CanvasViewport.pixelClip(visible, view: bounds.size, drawable: CGSize(width: drawable.texture.width, height: drawable.texture.height)) {
                encoder.setScissorRect(MTLScissorRect(x: Int(clip.minX), y: Int(clip.minY), width: Int(clip.width), height: Int(clip.height)))
                if !infinite {
                    let paper = try InkMesh.paper(width: Float(pageSize.width), height: Float(pageSize.height), dark: false)
                    try renderer.encode(meshes: [paper], transform: transform, into: encoder)
                }
                if let pdfTexture {
                    try renderer.encodePage(texture: pdfTexture, width: Float(pageSize.width), height: Float(pageSize.height), transform: transform, into: encoder)
                }
                let topLeft = viewport.pagePoint(bounds.origin), bottomRight = viewport.pagePoint(CGPoint(x: bounds.maxX, y: bounds.maxY))
                let world = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
                if !detail { input.editor?.visibleWorld = world }
                var meshes: [InkMesh] = []
                if infinite {
                    if rulingCache?.0 != frameData.paper || rulingCache?.1 != world {
                        rulingCache = (frameData.paper, world, frameData.paper.mesh(in: world))
                    }
                    if let ruling = rulingCache?.2 { meshes.append(ruling) }
                } else if let ruling = frameData.ruling { meshes.append(ruling) }
                for layer in frameData.layerOrder {
                    var formulas = frameData.formulas.filter { $0.draft.layer == layer && $0.bounds.intersects(world) }[...]
                    func encodeFormulas(before index: Int32) throws {
                        while let formula = formulas.first, formula.index < index {
                            try renderer.encode(meshes:meshes,transform:transform,into:encoder)
                            meshes.removeAll(keepingCapacity:true)
                            guard let texture = formulaTextures[formula.index] else { throw InkRenderError.unavailable }
                            let rect = formula.bounds
                            var t = transform
                            t.z += Float(rect.minX)*t.x; t.w += Float(rect.minY)*t.y
                            try renderer.encodePage(texture:texture,width:Float(rect.width),height:Float(rect.height),
                                                    transform:t,transparent:true,into:encoder)
                            formulas = formulas.dropFirst()
                        }
                    }
                    for stroke in frameData.strokes where stroke.layer == layer && !erased.contains(stroke.token) && stroke.bounds.intersects(world) {
                        if stroke.tape && (reviewing && revealed.contains(stroke.token)) { continue }
                        try encodeFormulas(before:stroke.index)
                        if !stroke.tape {
                            if let playingCue, stroke.cue == playingCue {
                                let b = stroke.bounds.insetBy(dx: -4 / scale, dy: -4 / scale)
                                var loop = InkInputController.corners(b)
                                loop.append(loop[0])
                                let path: [Float] = loop.flatMap { [Float($0.x), Float($0.y), Float(1 / scale)] }
                                meshes.append(try InkMesh(ribbon:path,color:SIMD4(0,0,0,1)))
                            }
                            meshes.append(stroke.mesh)
                        }
                    }
                    try encodeFormulas(before:.max)
                    // 湿墨只在当前层的位置合成，不能越过更高图层。
                    meshes += presentation.meshes(in: layer)
                    if layer == frameData.activeLayer, let wet { meshes.append(wet) }
                }
                for stroke in frameData.strokes where stroke.tape && !erased.contains(stroke.token) && stroke.bounds.intersects(world) {
                    if !reviewing || !revealed.contains(stroke.token) { meshes.append(stroke.mesh) }
                }
                try renderer.encode(meshes: meshes, transform: transform, into: encoder)
            }
            encoder.endEncoding()
            let ticket = serial
            inFlight += 1
            command.addCompletedHandler { [weak self] completed in
                let failed = completed.status == .error
                #if XNOTES_UI_TESTING
                if let error = completed.error { NSLog("Canvas GPU error: %@", error.localizedDescription) }
                #endif
                Task { @MainActor in
                    guard let self else { return }
                    self.inFlight -= 1
                    if self.drawDeferred { self.drawDeferred = false; self.metal.setNeedsDisplay() }
                    guard ticket == self.serial else { return }
                    #if XNOTES_UI_TESTING
                    NSLog("Canvas GPU completed: view=%@ ticket=%d failed=%d items=%d", String(describing: ObjectIdentifier(self)), ticket, failed, frameData.totalItems)
                    #endif
                    if failed { self.showFailure() }
                    else {
                        self.accessibilityValue = "\(frameData.totalItems)"
                        #if XNOTES_UI_TESTING
                        self.accessibilityLabel = "Page;zoom:\(Int(viewport.scale / viewport.fitScale * 100));x:\(Int(viewport.offset.x));y:\(Int(viewport.offset.y));pdf:\(self.pdfTexture != nil);visible:\(frameData.strokes.count);canvas:\(self.infinite);math:\(frameData.formulas.count);layer:\(frameData.activeLayer)"
                        self.accessibilityHint = "rendered:\(frameData.strokes.count);unsupported:\(frameData.unsupported);zoom:\(Int(viewport.scale / viewport.fitScale * 100));pdf:\(self.pdfTexture != nil)"
                        #else
                        self.accessibilityHint = NSLocalizedString("document.canvasHint", comment: "")
                        #endif
                    }
                }
            }
            command.present(drawable); command.commit()
        } catch { encoder.endEncoding(); showFailure() }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if XNOTES_UI_TESTING
        NSLog("Canvas window changed: view=%@ ticket=%d window=%d", String(describing: ObjectIdentifier(self)), serial, window != nil)
        #endif
        if window == nil { deactivate(); loading?.cancel(); requested = nil; serial += 1 }
        else {
            // 离屏时取消的准备任务必须重新启动；已有旧帧不能代表新 revision 已准备完成。
            if requested == nil, let lastSnapshot { try? show(lastSnapshot) }
            metal.setNeedsDisplay()
        }
    }
    private var reviewing = false
    private var playingCue: LessonCue?
    private var revealed = Set<String>()
    @objc private func toggleTape(_ gesture: UITapGestureRecognizer) {
        if !detail, !reviewing, let editor = input.editor, let viewport, let frameData, editor.lessons.activeClip != nil {
            let point = viewport.pagePoint(gesture.location(in: self))
            let reach = 12 / viewport.scale
            if let stroke = frameData.strokes.last(where: {
                $0.cue != nil && $0.cue?.id == editor.lessons.activeClip?.id && $0.bounds.insetBy(dx: -reach, dy: -reach).contains(point)
            }), let cue = stroke.cue { editor.lessons.seek(cue.time); return }
        }
        if !detail, lens != nil, let viewport, !input.isActive {
            input.editor?.lens?.place(viewport.pagePoint(gesture.location(in: self)))
            return
        }
        guard reviewing, let editor = input.editor, let viewport, let frameData, frameData.revision == editor.revision else { return }
        let point = viewport.pagePoint(gesture.location(in: self))
        let masks = frameData.strokes.filter { $0.tape && $0.bounds.contains(point) && StudioInk.encloses($0.ribbon,point:point) }
        guard let mask = masks.last(where: { !revealed.contains($0.token) }) ?? masks.last else { return }
        if !editor.revealed.insert(mask.token).inserted { editor.revealed.remove(mask.token) }
    }
    @objc private func editFormula(_ gesture: UITapGestureRecognizer) {
        guard !reviewing && lens == nil else { return }
        guard let editor = input.editor, let viewport, let frameData, frameData.revision == editor.revision,
              editor.pencil.allowsFingerGestures, !input.isActive else { return }
        let p = viewport.pagePoint(gesture.location(in:self))
        guard let formula = frameData.formulas.last(where:{ $0.editable && $0.bounds.contains(p) }) else {
            let tolerance = 12 / viewport.scale
            if let line = frameData.strokes.last(where: {
                $0.isAxes && !$0.locked && $0.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
            }) { editor.openAxes(at: line.index) }
            return
        }
        var draft = formula.draft
        if infinite { draft.area = editor.visibleWorld.union(formula.bounds) }
        editor.suspendInput()
        editor.formulaDraft = draft
    }
    @objc private func panPage(_ gesture: UIPanGestureRecognizer) {
        guard !detail else { return }
        defer { updateLens() }
        if gesture.state == .ended { persistReading(); return }
        guard gesture.state == .changed, !input.isActive else { return }
        do { try viewport?.pan(by: gesture.translation(in: self)); gesture.setTranslation(.zero, in: self); metal.setNeedsDisplay(); updateSelection(); if let viewport { remember(viewport, size: bounds.size) } }
        catch { showFailure() }
    }
    @objc private func zoomPage(_ gesture: UIPinchGestureRecognizer) {
        guard !detail else { return }
        defer { updateLens() }
        if gesture.state == .ended { persistReading(); return }
        guard gesture.state == .changed, !input.isActive else { return }
        do { try viewport?.zoom(by: gesture.scale, at: gesture.location(in: self)); gesture.scale = 1; metal.setNeedsDisplay(); updateSelection(); if let viewport { remember(viewport, size: bounds.size) } }
        catch { showFailure() }
    }
    private func remember(_ viewport: CanvasViewport, size: CGSize) {
        guard infinite else { return }
        let center = viewport.pagePoint(CGPoint(x: size.width / 2, y: size.height / 2))
        input.editor?.recordReadingPosition(ReadingPosition(page: 0, x: center.x, y: center.y, zoom: viewport.scale / viewport.fitScale))
    }
    private func persistReading() {
        guard let editor = input.editor else { return }
        Task { do { try await editor.saveReadingPosition() } catch { editor.reportReadingFailure() } }
    }
    #if XNOTES_UI_TESTING
    /// 接触回放走正式事件入口；测试按钮模拟系统动作，不冒充硬件双击。
    private func replayPencilContact(phase: Int) {
        guard ProcessInfo.processInfo.arguments.contains("--pencil-ui-testing"), let viewport else { return }
        func sample(_ x: Double, _ t: Double) -> PencilCaptureView.Sample {
            PencilCaptureView.Sample(timestamp: t, location: viewport.viewPoint(CGPoint(x: x, y: 500)),
                force: 1, maximumForce: 2, altitude: .pi / 3, azimuth: 0.5, roll: nil,
                estimationIndex: nil, estimated: [], awaitingUpdate: [])
        }
        if phase == 1 {
            let id = UUID(); replayPencilID = id
            receive(.began(id, sample(300, 1)))
            receive(.moved(id, actual: [sample(400, 1.01), sample(600, 1.02), sample(601, 1.02), sample(450, 1.015)],
                           predicted: [sample(3000, 1.03)]))
        } else if let id = replayPencilID {
            if phase == 2 { receive(.ended(id, [sample(800, 1.03)])) }
            else { receive(.cancelled(id)) }
            replayPencilID = nil
        }
    }
    /// 只在测试构建出现，经过正式输入处理器；仍不等同于真实 Pencil 硬件事件。
    private func replayInput(cancelled: Bool = false) {
        guard ProcessInfo.processInfo.arguments.contains("--ink-ui-testing"), let viewport else { return }
        let id = UUID()
        func sample(_ x: Double, _ y: Double, _ t: Double, estimate: Int? = nil, pending: Bool = false, pressure: CGFloat = 0.7) -> PencilCaptureView.Sample {
            PencilCaptureView.Sample(timestamp: t, location: viewport.viewPoint(CGPoint(x: x, y: y)), force: pressure,
                maximumForce: 1, altitude: .pi / 2, azimuth: 0, roll: nil, estimationIndex: estimate,
                estimated: pending ? [.force, .location] : [], awaitingUpdate: pending ? [.force, .location] : [])
        }
        if input.editor?.tool == .lasso {
            let moving = input.editor?.selectedTokens.isEmpty == false
            receive(.began(id, moving ? sample(500, 500, 1) : sample(250, 350, 1)))
            receive(.moved(id, actual: moving ? [sample(600, 550, 1.01)] : [sample(950, 350, 1.01), sample(950, 650, 1.02), sample(250, 650, 1.03)], predicted: []))
            if cancelled { receive(.cancelled(id)) }
            else { receive(.ended(id, moving ? [sample(600, 550, 1.04)] : [sample(250, 350, 1.04)])) }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--math-ink-ui-testing") {
            // 只回放四笔的坐标。识别、计算、选择与保存仍走正式入口。
            for (ax,ay,bx,by) in [(355.0,410.0,360.0,590.0),(510,500,661,495),
                                  (590,425,587,570),(817,407,812,595)] {
                let stroke = UUID()
                receive(.began(stroke,sample(ax,ay,1)))
                receive(.moved(stroke,actual:[sample((ax+bx)/2,(ay+by)/2,1.01)],predicted:[]))
                if cancelled { receive(.cancelled(stroke)) }
                else { receive(.ended(stroke,[sample(bx,by,1.02)])) }
            }
            return
        }
        receive(.began(id, sample(300, 400, 1, estimate: 42, pending: true)))
        receive(.moved(id, actual: [sample(500, 600, 1.01), sample(700, 400, 1.02)],
                       predicted: [sample(2000, 3000, 1.03)]))
        if cancelled { receive(.cancelled(id)) }
        else {
            receive(.ended(id, [sample(900, 600, 1.03)]))
            receive(.corrected(id, [sample(320, 400, 1, estimate: 42, pressure: 1)]))
        }
    }
    #endif
}
