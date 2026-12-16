import UIKit
import InkRenderer
import PencilInput
import XNotesCore
import DocumentStore
import simd

typealias DrawingTool = PencilTool

private struct InkStyle: Sendable {
    let width: Double
    let highlighter: Bool
    let scale: Double
    let argb: Int32
    let kind: String
    let opacity: Double
    let zoom: Double
    func brush() throws -> InkBrush { try InkBrush(kind: kind, opacity: opacity).atZoom(zoom: zoom) }
    func mesh(_ ribbon: [Float]) throws -> InkMesh {
        let bits = UInt32(bitPattern: argb)
        let color = SIMD4<Float>(Float((bits >> 16) & 255) / 255, Float((bits >> 8) & 255) / 255,
            Float(bits & 255) / 255, highlighter ? Float(opacity) : Float(bits >> 24) / 255)
        if kind == "dashed" {
            return try StudioInk.dashed(ribbon, length: Float(width * 4), gap: Float(width * 2.5), color: color)
        }
        return try InkMesh(ribbon: ribbon, color: color, blend: highlighter ? .multiply : .sourceOver)
    }
}

private struct LiveRequest: Sendable {
    let id: UUID
    let style: InkStyle
    var reset: Bool
    var actual: [Data]
    var predicted: Data
    var count: Int32
}

/// 一个 actor 独占可变 WetRibbon；UI 合并等待中的批次，不为每个采样点创建任务。
private actor LiveInkBuilder {
    private var identity: UUID?
    private var ink: AppleLiveInk?
    private var lastPoint = Data()
    func build(_ request: LiveRequest) throws -> (actual: InkMesh, preview: InkMesh, anchor: [Float]) {
        if identity != request.id || request.reset {
            identity = request.id
            ink = try AppleLiveInk(width: request.style.width, brush: request.style.brush(), smoothScale: request.style.scale)
            lastPoint = Data()
        }
        guard let ink else { throw InkRenderError.unavailable }
        for data in request.actual where !data.isEmpty {
            // 长笔画修正可超过单次桥接批次上限，分批重放，不截断原输入。
            for offset in stride(from: 0, to: data.count, by: 65_536 * 32) {
                try ink.append(data: data.subdata(in: offset..<min(data.count, offset + 65_536 * 32)))
            }
            lastPoint = Data(data.suffix(32))
        }
        var ribbon = DocumentCanvasSnapshot.floats(ink.geometry())
        let actualCount = ribbon.count
        let anchor = Array(ribbon.suffix(3))
        if !request.predicted.isEmpty, !lastPoint.isEmpty {
            let bridge = AppleInkBuffer()
            let samples = try bridge.samples(data: lastPoint + request.predicted)
            let brush = try request.style.brush()
            let tail = DocumentCanvasSnapshot.floats(try bridge.configuredGeometry(samples: samples,
                width: request.style.width, pressureEnabled: brush.pressureEnabled, minimumFactor: brush.minimumFactor,
                directionStrength: brush.directionStrength, straight: false, smoothScale: request.style.scale,
                holdEnds: brush.holdEnds, finished: false, speedStrength: brush.speedStrength, speedScale: brush.speedScale,
                taperEnabled: false, taperMinimum: 0))
            ribbon.append(contentsOf: tail.dropFirst(3))
        }
        let actual = try request.style.mesh(Array(ribbon.prefix(actualCount)))
        guard actualCount >= 3, actualCount < ribbon.count else { return (actual, actual, anchor) }
        if request.style.kind == "dashed" { return (actual, try request.style.mesh(ribbon), anchor) }
        return (actual, try actual.extending(with: Array(ribbon[(actualCount - 3)...])), anchor)
    }
}

/// 正式点与预测点各走独立通道；只有正常抬笔才能提交，取消和预览均不写文档。
@MainActor
final class InkInputController {
    private final class Stroke {
        let id: UUID
        let viewport: CanvasViewport
        let page: Int32
        let layer: String
        let tool: DrawingTool
        let style: InkStyle
        let origin: TimeInterval
        let capture = InkCapture()
        var lastTime = -Double.infinity
        var estimates: [Int: (index: Int32, timestamp: TimeInterval)] = [:]
        var erased = Set<String>()
        var eraserPosition: SIMD2<Float>?
        var partial = false
        var markersOnly = false
        var eraseRGB: SIMD3<Float>?
        var rectangular = false
        var eraserPath = [Double]()
        var drafting = DraftingMode.free
        var anchor = CGPoint.zero
        var paths = [[CGPoint]]()
        var trace = [CGPoint]()
        var snap = false
        var fill = false
        var spacing = 1.0
        var token: String?
        var cue: LessonCue?
        var actualMesh: InkMesh?
        var displayedCount: Int32 = 0
        var displayedEnd = [Float]()
        var polygon: [SIMD2<Float>] = []
        var moveBounds: CGRect?
        init(id: UUID, viewport: CanvasViewport, page: Int32, layer: String, tool: DrawingTool, origin: TimeInterval, width: Double, argb: Int32, kind: String, opacity: Double, altitude: Double, stabilizer: Double) {
            self.id = id; self.viewport = viewport; self.page = page; self.layer = layer; self.tool = tool; self.origin = origin
            let graphite = StudioInk.pencil(altitude: altitude)
            let pencil = kind == "pencil" && tool == .pen
            let color = pencil ? Int32(bitPattern: UInt32(graphite.alpha) << 24 | (UInt32(bitPattern: argb) & 0x00ffffff)) : argb
            style = InkStyle(width: pencil ? width * graphite.width : width, highlighter: tool == .highlighter,
                             scale: viewport.scale * max(0.001, tool == .pen ? stabilizer : 1), argb: color, kind: kind,
                             opacity: opacity, zoom: viewport.scale)
        }
    }
    weak var editor: EditingDocument?
    var display: ((InkMesh?, Set<String>) -> Void)?
    var committed: ((InkMesh, String, Int64, String) -> Void)?
    var failed: (() -> Void)?
    var retire: ((UUID) -> Void)?
    var selectionPreview: (([CGPoint]?) -> Void)?
    var draftingPreview: (([[CGPoint]]) -> Void)?
    var laserPreview: (([CGPoint], Bool) -> Void)?
    var measurement: ((CGPoint, CGPoint) -> Void)?
    private let bridge = AppleInkBuffer()
    private let builder = LiveInkBuilder()
    private var active: Stroke?
    private var completed: [UUID: Stroke] = [:]
    private var completedOrder: [UUID] = []
    private var pending: LiveRequest?
    private var drawing: Task<Void, Never>?
    private var selecting: Task<Void, Never>?
    var isActive: Bool { active != nil }

    func receive(_ event: PencilCaptureView.Event, viewport: CanvasViewport, frame: CanvasFrame) {
        guard let editor else { return }
        do {
            switch event {
            case let .began(id, sample):
                cancelActive()
                guard let layer = try editor.writableLayer() else { return }
                let point = viewport.pagePoint(sample.location)
                let page = try editor.currentPage()
                guard editor.isCanvas || (point.x >= 0 && point.y >= 0 && point.x <= page.width && point.y <= page.height) else { return }
                let stroke = Stroke(id: id, viewport: viewport, page: editor.pageIndex, layer: layer,
                                    tool: editor.tool, origin: sample.timestamp, width: editor.brushWidth, argb: editor.brushColor.argb,
                                    kind: editor.tool == .highlighter ? "highlighter" : editor.penNib.rawValue, opacity: editor.markerOpacity,
                                    altitude: sample.altitude, stabilizer: editor.stabilizer)
                stroke.partial = editor.partialErase
                stroke.cue = editor.lessons.currentCue
                stroke.markersOnly = editor.markerEraseOnly
                stroke.rectangular = editor.rectangularSelection
                if editor.matchInkColor {
                    let c = UInt32(bitPattern:stroke.style.argb)
                    stroke.eraseRGB = SIMD3(Float((c>>16)&255)/255,Float((c>>8)&255)/255,Float(c&255)/255)
                }
                if stroke.tool == .pen {
                    stroke.drafting = editor.drafting
                    stroke.fill = editor.fillShapes
                    stroke.anchor = point
                    stroke.snap = editor.angleSnap && stroke.drafting != .protractor
                    stroke.spacing = editor.tickSpacing * editor.dpi / 25.4
                }
                if stroke.tool == .lasso, let bounds = editor.selectionBounds, bounds.insetBy(dx: -8 / viewport.scale, dy: -8 / viewport.scale).contains(point) {
                    stroke.moveBounds = bounds
                }
                active = stroke
                try append([sample], to: stroke, frame: frame)
            case let .moved(id, actual, predicted):
                guard let stroke = active, stroke.id == id else { return }
                try append(actual, to: stroke, frame: frame, predicted: predicted)
            case let .ended(id, samples):
                guard let stroke = active, stroke.id == id else { return }
                try append(samples, to: stroke, frame: frame)
                if stroke.drafting == .laser {
                    laserPreview?(stroke.trace, true)
                } else if stroke.drafting == .protractor {
                    selectionPreview?(nil)
                } else if stroke.drafting == .shape, let paths = DraftingMode.snapped(
                    stroke.trace, minimum: 18 / stroke.viewport.scale, snapAngle: stroke.snap) {
                    try editor.appendDrawing(paths, width: stroke.style.width, argb: stroke.style.argb, layer: stroke.layer,
                                             filled: stroke.fill && (paths.first?.count ?? 0) > 3)
                } else if stroke.drafting != .free && stroke.drafting != .shape {
                    let tape = stroke.drafting == .tape
                    let fill = stroke.fill && [DraftingMode.rectangle, .circle, .ellipse, .triangle].contains(stroke.drafting)
                    try editor.appendDrawing(stroke.paths, width: tape ? 2 : stroke.style.width, argb: tape ? -16777216 : stroke.style.argb,
                                             layer: stroke.layer, axisPitch: stroke.drafting == .axes ? stroke.spacing : nil,
                                             filled: fill, tape: tape)
                    selectionPreview?(nil)
                } else if stroke.tool == .lasso {
                    if stroke.moveBounds != nil, let first = stroke.polygon.first, let last = stroke.polygon.last {
                        try editor.translateSelection(dx: Double(last.x - first.x), dy: Double(last.y - first.y))
                    } else {
                        let polygon = stroke.polygon, revision = editor.revision, page = editor.pageIndex, epoch = editor.inputEpoch
                        let worker = Task.detached(priority: .userInitiated) { () throws -> [CanvasStroke] in
                            var selected: [CanvasStroke] = []
                            for item in frame.strokes where !item.locked {
                                try Task.checkCancellation()
                                if InkHitTest.lasso(ribbon: item.ribbon, polygon: polygon) { selected.append(item) }
                            }
                            let groups = Set(selected.compactMap(\.group))
                            guard !groups.isEmpty else { return selected }
                            let tokens = Set(selected.map(\.token))
                            return frame.strokes.filter { item in
                                !item.locked && (tokens.contains(item.token) || item.group.map(groups.contains) == true)
                            }
                        }
                        selecting = Task { [weak self, weak editor] in
                            do {
                                let selected = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                                guard !Task.isCancelled, let self, let editor, editor.revision == revision, editor.pageIndex == page,
                                      editor.inputEpoch == epoch, editor.tool == .lasso else { return }
                                let bounds = selected.reduce(CGRect.null) { $0.union($1.bounds) }
                                editor.select(tokens: Set(selected.map(\.token)), bounds: bounds.isNull ? nil : bounds)
                                self.selectionPreview?(nil)
                            } catch { /* 取消或过期选区不写入文档。 */ }
                        }
                    }
                    selectionPreview?(nil)
                } else if stroke.tool == .eraser {
                    if stroke.partial && !stroke.erased.isEmpty {
                        let data = stroke.eraserPath.withUnsafeBytes { Data($0) }
                        try editor.cut(tokens: Array(stroke.erased), path: bridge.samples(data: data),
                                       radius: stroke.style.width / 2 / stroke.viewport.scale)
                    } else { try editor.erase(tokens: Array(stroke.erased)) }
                    selectionPreview?(nil)
                } else {
                    let samples = try stroke.capture.finish()
                    stroke.token = try editor.appendInk(samples: samples, width: stroke.style.width,
                        brush: stroke.style.brush(), smoothScale: stroke.style.scale, page: stroke.page, layer: stroke.layer, argb: stroke.style.argb, cue: stroke.cue)
                    if let token = stroke.token, let mesh = (try? handoff(stroke, samples)) ?? stroke.actualMesh {
                        committed?(mesh, token, editor.revision, stroke.layer)
                    }
                    stroke.actualMesh = nil
                    if stroke.estimates.isEmpty, let token = stroke.token { editor.finishCorrections(token: token) }
                    else { completed[id] = stroke; completedOrder.append(id); trimCompleted() }
                }
                active = nil; pending = nil; display?(nil, [])
            case let .cancelled(id):
                if active?.id == id { cancelActive() }
                discardCompleted(id)
            case let .corrected(id, samples):
                guard let stroke = active?.id == id ? active : completed[id], stroke.tool != .eraser && stroke.tool != .lasso else { return }
                for sample in samples {
                    guard let estimate = sample.estimationIndex, let target = stroke.estimates[estimate] else { continue }
                    let data = pack([sample], stroke: stroke, fixedTime: target.timestamp)
                    _ = try stroke.capture.correct(index: target.index, batch: bridge.samples(data: data))
                    if sample.awaitingUpdate.isEmpty { stroke.estimates.removeValue(forKey: estimate) }
                }
                if let token = stroke.token {
                    try editor.correctInk(token: token, samples: stroke.capture.completedSamples(), width: stroke.style.width,
                        brush: stroke.style.brush(), smoothScale: stroke.style.scale, layer: stroke.layer, argb: stroke.style.argb, cue: stroke.cue)
                    if stroke.estimates.isEmpty { discardCompleted(id) }
                } else {
                    enqueue(stroke, data: bridge.packed(samples: stroke.capture.previewSamples()), predicted: Data(), reset: true)
                }
            }
        } catch { cancelActive(); failed?() }
    }

    private func append(_ samples: [PencilCaptureView.Sample], to stroke: Stroke, frame: CanvasFrame,
                        predicted: [PencilCaptureView.Sample] = []) throws {
        if stroke.drafting == .laser {
            stroke.trace.append(contentsOf: samples.map { stroke.viewport.pagePoint($0.location) })
            if stroke.trace.count > 256 { stroke.trace.removeFirst(stroke.trace.count - 256) }
            laserPreview?(stroke.trace, false)
            return
        }
        if stroke.drafting == .shape {
            for sample in samples where stroke.trace.count <= 4096 {
                stroke.trace.append(stroke.viewport.pagePoint(sample.location))
            }
        } else if stroke.drafting != .free {
            if let last = samples.last {
                let end = stroke.viewport.pagePoint(last.location)
                stroke.paths = stroke.drafting.paths(from: stroke.anchor, to: end, spacing: stroke.spacing, snap: stroke.snap)
                draftingPreview?(stroke.paths)
                if stroke.drafting == .ruler || stroke.drafting == .protractor, let tip = stroke.paths.first?.last {
                    measurement?(stroke.anchor,tip)
                }
            }
            return
        }
        if stroke.tool == .lasso {
            for sample in samples {
                let point = stroke.viewport.pagePoint(sample.location)
                let p = SIMD2<Float>(Float(point.x), Float(point.y))
                if stroke.rectangular && stroke.moveBounds == nil, let a = stroke.polygon.first {
                    stroke.polygon = [a,SIMD2(p.x,a.y),p,SIMD2(a.x,p.y)]
                    continue
                }
                if let last = stroke.polygon.last, simd_distance(last, p) < Float(2 / stroke.viewport.scale) { continue }
                if stroke.moveBounds != nil, stroke.polygon.count > 1 { stroke.polygon.removeLast() }
                stroke.polygon.append(p)
                if stroke.polygon.count > 4096 { stroke.polygon = stroke.polygon.enumerated().filter { $0.offset % 2 == 0 || $0.offset == 4096 }.map(\.element) }
            }
            if let bounds = stroke.moveBounds, let first = stroke.polygon.first, let last = stroke.polygon.last {
                selectionPreview?(Self.corners(bounds.offsetBy(dx: CGFloat(last.x - first.x), dy: CGFloat(last.y - first.y))))
            } else { selectionPreview?(stroke.polygon.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }) }
            return
        }
        if stroke.tool == .eraser {
            // 局部擦除只显示当前擦除范围，避免将整条尚未切割的笔迹闪隐藏。
            for sample in samples {
                let p = stroke.viewport.pagePoint(sample.location)
                let point = SIMD2<Float>(Float(p.x), Float(p.y))
                let previous = stroke.eraserPosition ?? point
                if stroke.partial && (stroke.eraserPosition == nil || previous != point) {
                    stroke.eraserPath += [Double(p.x), Double(p.y), 1, 0]
                }
                let radius = stroke.style.width / 2 / stroke.viewport.scale
                let region = CGRect(x:CGFloat(min(previous.x,point.x)), y:CGFloat(min(previous.y,point.y)),
                                    width:CGFloat(abs(previous.x-point.x)),height:CGFloat(abs(previous.y-point.y))).insetBy(dx:-radius,dy:-radius)
                for item in frame.strokes where !item.locked && !stroke.erased.contains(item.token) && region.intersects(item.bounds) {
                    if stroke.markersOnly && item.mesh.blend == .sourceOver { continue }
                    let c = item.mesh.color
                    if let rgb = stroke.eraseRGB, rgb != SIMD3(c.x,c.y,c.z) { continue }
                    if (item.filled && StudioInk.encloses(item.ribbon, point: p)) || InkHitTest.swept(ribbon:item.ribbon, from:previous,to:point,radius:Float(radius)) {
                        stroke.erased.insert(item.token)
                    }
                }
                stroke.eraserPosition = point
            }
            if stroke.partial, let center = stroke.eraserPosition {
                let r = stroke.style.width / 2 / stroke.viewport.scale
                let circle = (0..<32).map { i -> CGPoint in
                    let angle = Double(i) * Double.pi / 16
                    return CGPoint(x: Double(center.x) + r * cos(angle), y: Double(center.y) + r * sin(angle))
                }
                selectionPreview?(circle)
            } else { display?(nil, stroke.erased) }
            return
        }
        let fresh = PencilSamples.freshIndices(samples.map(\.timestamp), after: stroke.lastTime).map { samples[$0] }
        let initial = stroke.capture.actualCount
        let data = pack(fresh, stroke: stroke)
        if !fresh.isEmpty {
            try stroke.capture.append(batch: bridge.samples(data: data))
            for (offset, sample) in fresh.enumerated() {
                if let estimate = sample.estimationIndex, !sample.awaitingUpdate.isEmpty {
                    stroke.estimates[estimate] = (initial + Int32(offset), sample.timestamp)
                }
            }
            stroke.lastTime = fresh.last!.timestamp
        }
        let prediction = pack(PencilSamples.freshIndices(predicted.map(\.timestamp), after: stroke.lastTime).map { predicted[$0] }, stroke: stroke)
        try stroke.capture.replacePredictions(batch: bridge.samples(data: prediction))
        enqueue(stroke, data: data, predicted: prediction)
    }
    private func pack(_ samples: [PencilCaptureView.Sample], stroke: Stroke, fixedTime: TimeInterval? = nil) -> Data {
        var packed = [Double](); packed.reserveCapacity(samples.count * 4)
        for sample in samples {
            let p = stroke.viewport.pagePoint(sample.location)
            let pressure = PencilSamples.pressure(force: sample.force, maximum: sample.maximumForce)
            packed += [p.x, p.y, pressure, max(0, ((fixedTime ?? sample.timestamp) - stroke.origin) * 1000)]
        }
        return packed.withUnsafeBytes { Data($0) }
    }
    /// 后台还在处理抬笔批次时，只补未呈现的实采尾段。点按没有前帧也能立即留下笔迹。
    private func handoff(_ stroke: Stroke, _ samples: SampleBatch) throws -> InkMesh {
        if stroke.displayedCount == samples.count, let mesh = stroke.actualMesh { return mesh }
        let brush = try stroke.style.brush()
        let start = stroke.style.kind == "dashed" ? 0 : max(0, stroke.displayedCount - 1)
        let tail = try bridge.suffix(samples: samples, start: start)
        let ribbon = DocumentCanvasSnapshot.floats(try bridge.configuredGeometry(samples: tail, width: stroke.style.width,
            pressureEnabled: brush.pressureEnabled, minimumFactor: brush.minimumFactor,
            directionStrength: brush.directionStrength, straight: false, smoothScale: stroke.style.scale,
            holdEnds: brush.holdEnds, finished: true, speedStrength: brush.speedStrength, speedScale: brush.speedScale,
            taperEnabled: brush.taperEnabled, taperMinimum: brush.taperMinimum))
        if start > 0, let mesh = stroke.actualMesh {
            // 前一帧的低通末点可能偏离原采样点。用真实显示位置连接，避免高防抖下抬笔产生裂缝。
            return try mesh.extending(with: stroke.displayedEnd + Array(ribbon.dropFirst(3)))
        }
        return try stroke.style.mesh(ribbon)
    }
    private func enqueue(_ stroke: Stroke, data: Data, predicted: Data, reset: Bool = false) {
        if !reset, pending?.id == stroke.id {
            pending?.actual.append(data); pending?.predicted = predicted
            pending?.count = stroke.capture.actualCount
        } else { pending = LiveRequest(id: stroke.id, style: stroke.style, reset: reset, actual: [data], predicted: predicted, count: stroke.capture.actualCount) }
        guard drawing == nil else { return }
        drawing = Task {
            defer { drawing = nil }
            while let request = pending {
                pending = nil
                do {
                    let mesh = try await builder.build(request)
                    guard let stroke = active, stroke.id == request.id, pending?.reset != true else { continue }
                    // 连写时即使下一批已经到达，也先呈现已完成的实采部分，避免预览饥饿。
                    stroke.actualMesh = mesh.actual
                    stroke.displayedCount = request.count
                    stroke.displayedEnd = mesh.anchor
                    display?(pending == nil ? mesh.preview : mesh.actual, [])
                } catch { if active?.id == request.id { cancelActive(); failed?() } }
            }
        }
    }
    func cancelActive() {
        laserPreview?([],false)
        selecting?.cancel(); selecting = nil
        if let active { retire?(active.id) }
        active?.capture.cancel(); active = nil; pending = nil; display?(nil, []); selectionPreview?(nil)
    }
    static func corners(_ bounds: CGRect) -> [CGPoint] {
        [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: bounds.minX, y: bounds.maxY)]
    }
    func invalidate() {
        cancelActive()
        for id in Array(completed.keys) { discardCompleted(id) }
    }
    private func discardCompleted(_ id: UUID) {
        retire?(id)
        if let token = completed.removeValue(forKey: id)?.token { editor?.finishCorrections(token: token) }
        completedOrder.removeAll { $0 == id }
    }
    private func trimCompleted() {
        // 系统未回传完成通知时也有界保留；关闭/失焦立即释放全部许可。
        while completedOrder.count > 64 { discardCompleted(completedOrder[0]) }
    }
}
