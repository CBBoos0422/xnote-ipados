import UIKit
import InkRenderer
import XNotesCore

enum DrawingTool: String, CaseIterable { case pen, highlighter, eraser }

private struct InkStyle: Sendable {
    let width: Double
    let highlighter: Bool
    let scale: Double
}

private struct LiveRequest: Sendable {
    let id: UUID
    let style: InkStyle
    var reset: Bool
    var actual: [Data]
    var predicted: Data
}

/// 一个 actor 独占可变 WetRibbon；UI 合并等待中的批次，不为每个采样点创建任务。
private actor LiveInkBuilder {
    private var identity: UUID?
    private var ink: AppleLiveInk?
    private var lastPoint = Data()
    func build(_ request: LiveRequest) throws -> InkMesh {
        if identity != request.id || request.reset {
            identity = request.id
            ink = try AppleLiveInk(width: request.style.width, highlighter: request.style.highlighter, smoothScale: request.style.scale)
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
        if !request.predicted.isEmpty, !lastPoint.isEmpty {
            let bridge = AppleInkBuffer()
            let samples = try bridge.samples(data: lastPoint + request.predicted)
            let tail = DocumentCanvasSnapshot.floats(try bridge.finishedGeometry(samples: samples,
                width: request.style.width, highlighter: request.style.highlighter, smoothScale: request.style.scale))
            ribbon.append(contentsOf: tail.dropFirst(3))
        }
        return try InkMesh(ribbon: ribbon, color: SIMD4(0, 0, 0, request.style.highlighter ? 0.9 : 1),
                           blend: request.style.highlighter ? .multiply : .sourceOver)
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
        var token: String?
        init(id: UUID, viewport: CanvasViewport, page: Int32, layer: String, tool: DrawingTool, origin: TimeInterval) {
            self.id = id; self.viewport = viewport; self.page = page; self.layer = layer; self.tool = tool; self.origin = origin
            style = InkStyle(width: tool == .highlighter ? 24 : 6, highlighter: tool == .highlighter, scale: viewport.scale)
        }
    }
    weak var editor: EditingDocument?
    var display: ((InkMesh?, Set<String>) -> Void)?
    var failed: (() -> Void)?
    var retire: ((UUID) -> Void)?
    private let bridge = AppleInkBuffer()
    private let builder = LiveInkBuilder()
    private var active: Stroke?
    private var completed: [UUID: Stroke] = [:]
    private var completedOrder: [UUID] = []
    private var pending: LiveRequest?
    private var drawing: Task<Void, Never>?
    var isActive: Bool { active != nil }

    func receive(_ event: PencilCaptureView.Event, viewport: CanvasViewport, frame: CanvasFrame) {
        guard let editor else { return }
        do {
            switch event {
            case let .began(id, sample):
                cancelActive()
                guard let layer = try editor.writableLayer() else { return }
                let point = viewport.pagePoint(sample.location)
                let page = try editor.canvasSnapshot().page
                guard editor.isCanvas || (point.x >= 0 && point.y >= 0 && point.x <= page.width && point.y <= page.height) else { return }
                let stroke = Stroke(id: id, viewport: viewport, page: editor.pageIndex, layer: layer,
                                    tool: editor.tool, origin: sample.timestamp)
                active = stroke
                try append([sample], to: stroke, frame: frame)
            case let .moved(id, actual, predicted):
                guard let stroke = active, stroke.id == id else { return }
                try append(actual, to: stroke, frame: frame, predicted: predicted)
            case let .ended(id, samples):
                guard let stroke = active, stroke.id == id else { return }
                try append(samples, to: stroke, frame: frame)
                if stroke.tool == .eraser {
                    try editor.erase(tokens: Array(stroke.erased))
                } else {
                    stroke.token = try editor.appendInk(samples: stroke.capture.finish(), width: stroke.style.width,
                        highlighter: stroke.style.highlighter, smoothScale: stroke.style.scale, page: stroke.page, layer: stroke.layer)
                    if stroke.estimates.isEmpty, let token = stroke.token { editor.finishCorrections(token: token) }
                    else { completed[id] = stroke; completedOrder.append(id); trimCompleted() }
                }
                active = nil; pending = nil; display?(nil, [])
            case let .cancelled(id):
                if active?.id == id { cancelActive() }
                discardCompleted(id)
            case let .corrected(id, samples):
                guard let stroke = active?.id == id ? active : completed[id], stroke.tool != .eraser else { return }
                for sample in samples {
                    guard let estimate = sample.estimationIndex, let target = stroke.estimates[estimate] else { continue }
                    let data = pack([sample], stroke: stroke, fixedTime: target.timestamp)
                    _ = try stroke.capture.correct(index: target.index, batch: bridge.samples(data: data))
                    if sample.awaitingUpdate.isEmpty { stroke.estimates.removeValue(forKey: estimate) }
                }
                if let token = stroke.token {
                    try editor.correctInk(token: token, samples: stroke.capture.completedSamples(), width: stroke.style.width,
                        highlighter: stroke.style.highlighter, smoothScale: stroke.style.scale, layer: stroke.layer)
                    if stroke.estimates.isEmpty { discardCompleted(id) }
                } else {
                    enqueue(stroke, data: bridge.packed(samples: stroke.capture.previewSamples()), predicted: Data(), reset: true)
                }
            }
        } catch { cancelActive(); failed?() }
    }

    private func append(_ samples: [PencilCaptureView.Sample], to stroke: Stroke, frame: CanvasFrame,
                        predicted: [PencilCaptureView.Sample] = []) throws {
        if stroke.tool == .eraser {
            // 整笔橡皮：只预览命中集合，抬笔时一次提交。锁定笔画不参与命中。
            for sample in samples {
                let p = stroke.viewport.pagePoint(sample.location)
                let point = SIMD2<Float>(Float(p.x), Float(p.y))
                let previous = stroke.eraserPosition ?? point
                for item in frame.strokes where !item.locked && InkHitTest.swept(ribbon: item.ribbon, from: previous,
                    to: point, radius: Float(12 / stroke.viewport.scale)) {
                    stroke.erased.insert(item.token)
                }
                stroke.eraserPosition = point
            }
            display?(nil, stroke.erased)
            return
        }
        let fresh = samples.filter { $0.timestamp > stroke.lastTime }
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
        let prediction = pack(predicted.filter { $0.timestamp >= stroke.lastTime }, stroke: stroke)
        try stroke.capture.replacePredictions(batch: bridge.samples(data: prediction))
        enqueue(stroke, data: data, predicted: prediction)
    }
    private func pack(_ samples: [PencilCaptureView.Sample], stroke: Stroke, fixedTime: TimeInterval? = nil) -> Data {
        var packed = [Double](); packed.reserveCapacity(samples.count * 4)
        for sample in samples {
            let p = stroke.viewport.pagePoint(sample.location)
            let pressure = sample.maximumForce > 0 ? min(1, max(0, sample.force / sample.maximumForce)) : 0.5
            packed += [p.x, p.y, pressure, max(0, ((fixedTime ?? sample.timestamp) - stroke.origin) * 1000)]
        }
        return packed.withUnsafeBytes { Data($0) }
    }
    private func enqueue(_ stroke: Stroke, data: Data, predicted: Data, reset: Bool = false) {
        if !reset, pending?.id == stroke.id {
            pending?.actual.append(data); pending?.predicted = predicted
        } else { pending = LiveRequest(id: stroke.id, style: stroke.style, reset: reset, actual: [data], predicted: predicted) }
        guard drawing == nil else { return }
        drawing = Task {
            defer { drawing = nil }
            while let request = pending {
                pending = nil
                do {
                    let mesh = try await builder.build(request)
                    guard active?.id == request.id else { continue }
                    // 更晚批次或修正已排队时，不显示旧预测结果。
                    if pending == nil { display?(mesh, []) }
                } catch { if active?.id == request.id { cancelActive(); failed?() } }
            }
        }
    }
    func cancelActive() {
        if let active { retire?(active.id) }
        active?.capture.cancel(); active = nil; pending = nil; display?(nil, [])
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
