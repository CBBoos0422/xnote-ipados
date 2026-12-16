import Foundation
import SwiftUI
import InkRenderer
import UIKit
import NoteArchive
import DocumentStore
import LocalStorage
import XNotesCore
import PDFPlatform
import PencilInput

struct MissingPDF: Error, Identifiable {
    let documentID: String
    let resourceID: String
    let reason: PDFStoreError
    var id: String { documentID }
}

/// 仅包装 KMP 不可变快照；可变 DocumentSession 始终留在主线程。
/// 编码在后台执行，后续编辑只生成新快照，不修改这里的对象图。
private final class FrozenCoreSnapshot: @unchecked Sendable {
    let value: DocumentSnapshot
    init(_ value: DocumentSnapshot) { self.value = value }
    func bytes() throws -> (Data, Data) {
        guard let identity = value.document.identityJSON() else { throw DocumentStoreError.invalidIdentity }
        return (Data(try value.document.manifestJSON().utf8), Data(identity.utf8))
    }
}
private final class LoadedCoreNote: @unchecked Sendable {
    let value: NoteManifest
    let pageResourcesSupported: Bool
    init(_ value: NoteManifest, pageResourcesSupported: Bool) { self.value = value; self.pageResourcesSupported = pageResourcesSupported }
}

/// 系统只提供有限后台时间；到期后结束租约，未完成发布仍由事务恢复保护。
@MainActor
private final class BackgroundSaveLease {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Save notes") { [weak self] in
            Task { @MainActor in self?.end() }
        }
    }
    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

@MainActor
final class EditingDocument: ObservableObject {
    struct Layer: Identifiable { let id: String; let name: String; let visible: Bool; let locked: Bool }
    let id: String
    @Published private(set) var title: String
    let isCanvas: Bool
    let canManagePages: Bool
    @Published private(set) var layers: [Layer] = []
    @Published private(set) var activeLayer = "default"
    @Published private(set) var saveKey = "document.saved"
    @Published private(set) var itemCount: Int32 = 0
    @Published private(set) var pageCount: Int32 = 0
    @Published private(set) var pageIndex: Int32 = 0 {
        didSet { if pageIndex != oldValue { lens = nil; revealed.removeAll() } }
    }
    @Published private(set) var revision: Int64 = 0
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var failed = false
    @Published var tool: DrawingTool = .pen {
        didSet { if pencil.tool != tool { pencil.select(tool) } }
    }
    private(set) var pencil = PencilInteractionState()
    @Published private(set) var pencilPaletteRequest = 0
    private(set) var pencilPalette: PencilPalette = .attributes
    func pencilBegan(_ id: UUID) { pencil.begin(id) }
    func pencilEnded(_ id: UUID, cancelled: Bool) {
        let effects = pencil.finish(id, cancelled: cancelled)
        applyPencil(effects)
        if !cancelled, effects.isEmpty, tool == .eraser, returnAfterErasing { tool = pencil.previous }
    }
    func invalidatePencil() { pencil.invalidate() }
    func pencilAction(_ action: PencilAction) { applyPencil(pencil.request(action)) }
    private func applyPencil(_ effects: [PencilEffect]) {
        // 状态机已归约整个动作批次，只发布最终工具，避免 didSet 覆盖历史。
        if effects.contains(where: { if case .tool = $0 { return true }; return false }) { tool = pencil.tool }
        let palettes = effects.compactMap { effect -> PencilPalette? in
            if case let .togglePalette(kind) = effect { return kind }; return nil
        }
        if let last = palettes.last { pencilPalette = last }
        pencilPaletteRequest += palettes.count
    }
    @Published var penWidth: Double = UserDefaults.standard.double(forKey: "brush.penWidth").clampedBrush(fallback: 6)
    @Published var markerWidth: Double = UserDefaults.standard.double(forKey: "brush.markerWidth").clampedBrush(fallback: 24)
    @Published var eraserWidth: Double = UserDefaults.standard.double(forKey: "brush.eraserWidth").clampedBrush(fallback: 24)
    @Published var partialErase = UserDefaults.standard.bool(forKey: "eraser.partial") {
        didSet { UserDefaults.standard.set(partialErase, forKey: "eraser.partial") }
    }
    @Published var markerEraseOnly = false
    @Published var matchInkColor = false
    @Published var eraserColor = InkColor.black
    @Published var rectangularSelection = false
    @Published var drafting = DraftingMode.free
    @Published var fillShapes = false
    @Published var lens: WritingLens?
    func startLens() throws {
        let page = try currentPage()
        let visible = CGRect(x: 0, y: 0, width: page.width, height: page.height).intersection(visibleWorld)
        let line = min(18, max(5, tickSpacing)) * dpi / 25.4
        let anchor = visible.isNull ? CGPoint(x: line, y: line) :
            CGPoint(x: visible.minX + visible.width * 0.08, y: visible.minY + visible.height * 0.24)
        reviewing = false
        tool = .pen
        drafting = .free
        lens = WritingLens(page: CGSize(width: page.width, height: page.height), line: line, anchor: anchor)
    }
    @Published var reviewing = false {
        didSet { if reviewing { lens = nil }; revealed.removeAll(); suspendInput() }
    }
    @Published var revealed = Set<String>()
    @Published var formulaDraft: FormulaDraft?
    @Published var axesDraft: AxesDraft?
    func openAxes(at index: Int32) {
        guard let axes = try? session.graphAxes(page: pageIndex, index: index) else { return }
        suspendInput()
        axesDraft = AxesDraft(original: axes, page: pageIndex, revision: revision, x: axes.x, y: axes.y,
                              radius: axes.radius, pitch: axes.pitch, unit: dpi / 25.4)
    }
    func updateAxes(_ draft: AxesDraft) throws {
        guard pageIndex == draft.page else { throw DocumentStoreError.recoveryConflict }
        try session.putAxes(page: pageIndex, original: draft.original, style: nil, group: draft.original.group,
                            x: draft.x, y: draft.y, radius: draft.radius, pitch: draft.pitch, expectedRevision: draft.revision)
        try changed()
    }
    var visibleWorld = CGRect.null
    func newFormula(fromSelection: Bool = false, asText: Bool = false) throws {
        guard let layer = try writableLayer() else { throw DocumentStoreError.recoveryConflict }
        let page = try session.snapshot.document.page(index: pageIndex)
        let area = isCanvas && !visibleWorld.isNull ? visibleWorld : CGRect(x: 0, y: 0, width: page.width, height: page.height)
        let visible = area.intersection(visibleWorld)
        let zone = visible.isNull ? area : visible
        var position = CGPoint(x:zone.minX + zone.width*0.1, y:zone.midY)
        var ink: [String]?
        if fromSelection {
            guard let bounds = selectionBounds, !selectedTokens.isEmpty else { return }
            ink = selectedTokens.count <= 512 ? try session.selectionCopy(page:pageIndex,tokens:Array(selectedTokens)) : []
            let gap = dpi/25.4*3
            let below = bounds.maxY + gap
            position.x = min(max(bounds.minX,zone.minX),zone.midX)
            position.y = below+gap*4 < zone.maxY ? below : max(zone.minY,bounds.minY-gap*5)
        }
        suspendInput()
        formulaDraft = FormulaDraft(position:position,argb:penColor.argb, page:pageIndex, layer:layer,
            revision:revision, area:area, dpi:dpi, selectedInk:ink, asText:asText)
    }
    func saveFormula(_ draft: FormulaDraft, image: CGImage?) throws {
        guard revision == draft.revision, pageIndex == draft.page, try writableLayer() == draft.layer else {
            throw DocumentStoreError.recoveryConflict
        }
        if let image {
            var bounds = draft.bounds(image)
            if !isCanvas && draft.token == nil {
                bounds.origin.x = max(0,min(bounds.minX,draft.area.maxX-bounds.width))
                bounds.origin.y = max(0,min(bounds.minY,draft.area.maxY-bounds.height))
            }
            try session.putFormula(page:pageIndex, token:draft.token, source:draft.source, x:bounds.minX,
                                   y:bounds.minY, width:bounds.width, size:draft.size, argb:draft.argb)
            try changed()
        } else if let token = draft.token { try erase(token:token) }
    }
    @Published var angleSnap = true
    @Published var tickSpacing = 5.0
    @Published var returnAfterErasing = UserDefaults.standard.bool(forKey: "eraser.return") {
        didSet { UserDefaults.standard.set(returnAfterErasing, forKey: "eraser.return") }
    }
    @Published var penColor: InkColor = InkColor(rawValue: UserDefaults.standard.string(forKey: "brush.penColor") ?? "") ?? .black
    @Published var markerColor: InkColor = InkColor(rawValue: UserDefaults.standard.string(forKey: "brush.markerColor") ?? "") ?? .black
    @Published var stabilizer = min(2.0, max(0.0, UserDefaults.standard.object(forKey: "brush.stabilizer") as? Double ?? 1)) {
        didSet { UserDefaults.standard.set(stabilizer, forKey: "brush.stabilizer") }
    }
    @Published var penNib: PenNib = PenNib(rawValue: UserDefaults.standard.string(forKey: "brush.penNib") ?? "") ?? .pressure {
        didSet { UserDefaults.standard.set(penNib.rawValue, forKey: "brush.penNib") }
    }
    @Published var markerOpacity: Double = UserDefaults.standard.double(forKey: "brush.markerOpacity").clampedOpacity {
        didSet { UserDefaults.standard.set(markerOpacity.clampedOpacity, forKey: "brush.markerOpacity") }
    }
    @Published private(set) var selectedTokens = Set<String>()
    @Published private(set) var selectionBounds: CGRect?
    var brushWidth: Double {
        get { tool == .eraser ? eraserWidth : tool == .highlighter ? markerWidth : penWidth }
        set {
            let value = newValue.clampedBrush(fallback: 6)
            if tool == .eraser { eraserWidth = value; UserDefaults.standard.set(value, forKey: "brush.eraserWidth") }
            else if tool == .highlighter { markerWidth = value; UserDefaults.standard.set(value, forKey: "brush.markerWidth") }
            else { penWidth = value; UserDefaults.standard.set(value, forKey: "brush.penWidth") }
        }
    }
    var brushColor: InkColor {
        get { tool == .eraser ? eraserColor : tool == .highlighter ? markerColor : penColor }
        set {
            if tool == .eraser { eraserColor = newValue }
            else if tool == .highlighter { markerColor = newValue; UserDefaults.standard.set(newValue.rawValue, forKey: "brush.markerColor") }
            else { penColor = newValue; UserDefaults.standard.set(newValue.rawValue, forKey: "brush.penColor") }
        }
    }
    @Published private(set) var inputEpoch = 0
    private let session: DocumentSession
    var sessionIdentity: String { session.sessionId }
    private let repository: DocumentRepository
    private let catalog: DocumentCatalog?
    private(set) var readingPosition: ReadingPosition?
    private var savedReadingPosition: ReadingPosition?
    private var opened: OpenedDocument
    private var autosave: Task<Void, Never>?
    private var saving: Task<Void, Error>?
    lazy var lessons = LessonAudio(editor: self)
    @Published var playingCue: LessonCue?

    func lessonList() async throws -> [LessonClip] {
        try await repository.recordings(sessionID: opened.sessionID)
    }
    func extractLesson(_ clip: LessonClip, to url: URL) async throws -> [LessonMark] {
        try await repository.extractRecording(sessionID: opened.sessionID, clip: clip, to: url)
        let snapshot = FrozenCoreSnapshot(session.snapshot)
        return try await Task.detached(priority: .userInitiated) {
            let doc = snapshot.value.document
            var marks = [LessonMark]()
            let decoder = JSONDecoder()
            for index in 0..<doc.pageCount {
                let page = try doc.page(index: index)
                for i in 0..<page.itemCount {
                    try Task.checkCancellation()
                    guard let json = try page.item(index: i).propertyJSON(name: "xnotes_cue"), json.utf8.count < 256,
                          let cue = try? decoder.decode(LessonCue.self, from: Data(json.utf8)), cue.id == clip.id,
                          cue.time.isFinite, cue.time >= 0, cue.time <= clip.duration + 1 else { continue }
                    marks.append(LessonMark(page: index, cue: cue))
                }
            }
            return marks.sorted { $0.cue.time < $1.cue.time }
        }.value
    }
    func storeLesson(_ clip: LessonClip, adding url: URL?) async throws {
        try await save()
        while let saving { try await saving.value }
        guard !closed else { throw DocumentStoreError.staleSession }
        let task = Task {
            defer { self.saving = nil }
            let next = try await self.repository.changeRecording(sessionID: self.opened.sessionID, clip: clip, adding: url)
            let previous = self.opened
            self.opened = next
            await self.repository.release(previous.leaseID)
        }
        saving = task
        try await task.value
    }
    private var closed = false
    private let pdf: DocumentPDFLease?
    let pdfRenderer: PDFRenderSession?

    init(note: NoteManifest, opened: OpenedDocument, repository: DocumentRepository, pdf: DocumentPDFLease? = nil, renderer: PDFRenderSession? = nil, pageResourcesSupported: Bool = true, catalog: DocumentCatalog? = nil, reading: ReadingPosition? = nil) throws {
        self.catalog = catalog
        readingPosition = note.format == "xcanvas" ? reading : nil; savedReadingPosition = readingPosition
        self.pdf = pdf
        pdfRenderer = renderer
        self.opened = opened; self.repository = repository
        id = opened.record.id; title = opened.record.title
        isCanvas = note.format == "xcanvas"
        canManagePages = pageResourcesSupported && note.canRestructurePages
        session = try DocumentSession(document: note, sessionId: opened.sessionID, initiallySaved: true, historyLimit: 100)
        try refresh()
    }

    func save() async throws {
        guard !closed else { throw DocumentStoreError.staleSession }
        if let saving {
            try await saving.value
        } else if session.isDirty {
            let snapshot = FrozenCoreSnapshot(session.snapshot)
            let task = Task { try await self.persist(snapshot) }
            saving = task
            try await task.value
        }
        if session.isDirty { try await save(); return }
        // 阅读位置属于库元数据，写入失败不得阻止笔记内容先落盘。
        do { try await saveReadingPosition() }
        catch { reportReadingFailure(); throw error }
    }
    func setDisplayTitle(_ title: String) { self.title = title }
    func recordReadingPosition(_ position: ReadingPosition) { if isCanvas && position.valid { readingPosition = position } }
    func saveReadingPosition() async throws {
        guard let catalog, let position = readingPosition, position != savedReadingPosition else { return }
        try await catalog.reading(id, position: position); savedReadingPosition = position
        if saveKey == "document.readingFailed" { failed = false; saveKey = session.isDirty ? "document.modified" : "document.saved" }
    }
    func reportReadingFailure() { failed = true; saveKey = "document.readingFailed" }
    private func persist(_ snapshot: FrozenCoreSnapshot) async throws {
        defer { saving = nil }
        saveKey = "document.saving"; failed = false
        do {
            let bytes = try await Task.detached(priority: .utility) { try snapshot.bytes() }.value
            let next = try await repository.save(sessionID: opened.sessionID, revision: snapshot.value.revision, manifest: bytes.0, identity: bytes.1)
            try session.markSaved(saved: snapshot.value)
            let previous = opened; opened = next
            await repository.release(previous.leaseID)
            saveKey = session.isDirty ? "document.modified" : "document.saved"
        } catch {
            failed = true; saveKey = "document.saveFailed"
            throw error
        }
    }
    func suspendInput() { inputEpoch += 1 }
    func close() async throws {
        inputEpoch += 1
        try await lessons.finishForExit()
        try await save()
        autosave?.cancel(); session.close(); closed = true
        await repository.release(opened.leaseID)
        await repository.close(sessionID: opened.sessionID)
        // 释放失败只延长资源保护，不能把已成功保存/关闭的文档伪装成保存失败。
        if let pdf { try? await pdf.close() }
        if let pdfRenderer { try? await pdfRenderer.close() }
    }
    private func refresh() throws {
        selectedTokens.removeAll(); selectionBounds = nil
        pageCount = session.snapshot.document.pageCount
        pageIndex = min(pageIndex, pageCount - 1)
        let page = try session.snapshot.document.page(index: pageIndex)
        itemCount = page.itemCount; activeLayer = page.activeLayerId
        layers = try (0..<page.layerCount).map { index in
            let layer = try page.layer(index: index)
            return Layer(id: layer.id, name: layer.name, visible: layer.visible, locked: layer.locked)
        }
        revision = session.revision; canUndo = session.canUndo; canRedo = session.canRedo
    }
    func canvasSnapshot() throws -> DocumentCanvasSnapshot {
        try canvasSnapshot(at: pageIndex)
    }
    func currentPage() throws -> NotePage { try session.snapshot.document.page(index: pageIndex) }
    func canvasSnapshot(at index: Int32) throws -> DocumentCanvasSnapshot {
        let page = try session.snapshot.document.page(index: index)
        let tokens = try session.pageTokens(page: index)
        return DocumentCanvasSnapshot(page: page, tokens: tokens, revision: session.revision, index: index, sessionID: session.sessionId, infinite: isCanvas, dpi: dpi)
    }
    func addLayer() throws {
        suspendInput()
        try session.addLayer(page: pageIndex, id: UUID().uuidString.lowercased(), name: String(format: NSLocalizedString("layers.numbered", comment: ""), layers.count + 1))
        try changed()
    }
    func selectLayer(_ id: String) throws { suspendInput(); try session.selectLayer(page: pageIndex, id: id); try changed() }
    func updateLayer(_ layer: Layer, name: String? = nil, visible: Bool? = nil, locked: Bool? = nil) throws {
        suspendInput()
        try session.updateLayer(page: pageIndex, id: layer.id, name: name ?? layer.name, visible: visible ?? layer.visible, locked: locked ?? layer.locked)
        try changed()
    }
    func reorderLayer(_ id: String, index: Int) throws {
        suspendInput(); try session.reorderLayer(page: pageIndex, id: id, index: Int32(index)); try changed()
    }
    func deleteLayer(_ id: String) throws { suspendInput(); try session.deleteLayer(page: pageIndex, id: id); try changed() }
    func moveLayerContents(to id: String) throws {
        suspendInput()
        let page = try session.snapshot.document.page(index: pageIndex)
        let tokens = try (0..<page.itemCount).filter { try page.item(index: $0).layerId == activeLayer }.map { try session.itemToken(page: pageIndex, item: $0) }
        try session.moveToLayer(page: pageIndex, tokens: tokens, layer: id); try changed()
    }
    func navigate(by offset: Int32) throws {
        inputEpoch += 1
        pageIndex = max(0, min(pageCount - 1, pageIndex + offset)); try refresh()
    }
    func navigate(to index: Int32) throws {
        guard index >= 0 && index < pageCount else { throw PDFReadError.invalidPage }
        try navigate(by: index - pageIndex)
    }
    func appendPage(sizeMM: CGSize? = nil) throws {
        inputEpoch += 1
        let page = try session.snapshot.document.page(index: pageIndex)
        let w = sizeMM.map { $0.width * dpi / 25.4 } ?? page.width
        let h = sizeMM.map { $0.height * dpi / 25.4 } ?? page.height
        pageIndex = try session.appendPaperPage(sourcePage: pageIndex, width: w, height: h)
        try changed()
    }
    var paper: PaperTemplate {
        let page = try? session.snapshot.document.page(index: pageIndex)
        return PaperTemplate(json: try? page?.propertyJSON(name: isCanvas ? "background" : "style"))
    }
    var dpi: Double { session.snapshot.document.dpi }
    func applyPaper(_ paper: PaperTemplate, all: Bool) throws {
        suspendInput()
        try session.setPaper(page: pageIndex, pattern: paper.pattern, spacing: paper.spacing,
                             layout: Int32(paper.layout), allPages: all)
        try changed()
    }
    func removePage() throws {
        guard canManagePages else { throw DocumentStoreError.recoveryConflict }
        suspendInput(); try session.removePage(page: pageIndex); try changed()
    }
    func movePage(by offset: Int32) throws {
        guard canManagePages else { throw DocumentStoreError.recoveryConflict }
        let target = pageIndex + offset
        guard target >= 0 && target < pageCount else { throw PDFReadError.invalidPage }
        suspendInput(); try session.reorderPage(from: pageIndex, to: target); pageIndex = target; try changed()
    }
    func undo() throws { inputEpoch += 1; if try session.undo() { try changed() } }
    func redo() throws { inputEpoch += 1; if try session.redo() { try changed() } }
    func erase(token: String) throws { if try session.erase(token: token) { try changed() } }
    func erase(tokens: [String]) throws { if try session.eraseMany(tokens: tokens) > 0 { try changed() } }
    func cut(tokens: [String], path: SampleBatch, radius: Double) throws {
        if try session.cutStrokes(page: pageIndex, tokens: tokens, path: path, radius: radius) { try changed() }
    }
    func appendDrawing(_ paths: [[CGPoint]], width: Double, argb: Int32, layer: String, axisPitch: Double? = nil, filled: Bool = false, tape: Bool = false) throws {
        guard !paths.isEmpty else { return }
        let bridge = AppleInkBuffer(), codec = NoteCodec()
        let brush = try InkBrush(kind: "uniform", opacity: 1)
        let items = try paths.prefix(axisPitch == nil ? paths.count : 1).map { points -> String in
            var values = [Double]()
            for (i, p) in points.enumerated() { values += [Double(p.x), Double(p.y), 1, Double(i)] }
            let data = values.withUnsafeBytes { Data($0) }
            let samples = try bridge.samples(data: data)
            let json = try codec.styledStrokeJSONAtScale(samples: samples, width: width, brush: brush,
                                                         layerId: layer, argb: argb, smoothScale: 1)
            guard var fields = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                throw DocumentStoreError.recoveryConflict
            }
            fields["straight"] = true
            if tape { fields["xnotes_tape"] = true }
            if filled && !tape { fields["xnotes_fill"] = true }
            return String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        }
        if let axisPitch, let line = paths.first, line.count == 2 {
            let radius = (line[1].x - line[0].x) / 2
            try session.putAxes(page: pageIndex, original: nil, style: items.first, group: UUID().uuidString,
                                x: line[0].x + radius, y: line[0].y, radius: radius,
                                pitch: max(axisPitch, radius / 32), expectedRevision: revision)
        } else {
            try session.appendDrawing(page: pageIndex, strokes: items)
        }
        try changed()
    }
    func writableLayer() throws -> String? {
        let page = try session.snapshot.document.page(index: pageIndex)
        for index in 0..<page.layerCount {
            let layer = try page.layer(index: index)
            if layer.id == page.activeLayerId { return layer.visible && !layer.locked ? layer.id : nil }
        }
        return nil
    }
    func select(tokens: Set<String>, bounds: CGRect?) { selectedTokens = tokens; selectionBounds = bounds }
    func deleteSelection() throws { try erase(tokens: Array(selectedTokens)) }
    func groupSelection(join: Bool) throws {
        let tokens = selectedTokens, bounds = selectionBounds
        try session.groupStrokes(page: pageIndex, tokens: Array(tokens), join: join)
        try changed()
        select(tokens: tokens, bounds: bounds)
    }
    func mirrorSelection(horizontal: Bool) throws {
        guard let bounds = selectionBounds else { return }
        try session.mirrorStrokes(page: pageIndex, tokens: Array(selectedTokens), horizontal: horizontal,
                                  center: horizontal ? bounds.midX : bounds.midY)
        try changed()
    }
    private static var clipboard: (strokes:[String], bounds:CGRect)?
    static func clearClipboard() { clipboard = nil }
    func copySelection(cut: Bool) throws {
        guard let bounds = selectionBounds else { return }
        let strokes = try session.selectionCopy(page:pageIndex,tokens:Array(selectedTokens))
        guard strokes.count <= 512 else { throw DocumentStoreError.recoveryConflict }
        Self.clipboard = (strokes,bounds)
        if cut { try deleteSelection() }
        else { objectWillChange.send() }
    }
    var hasCopiedInk: Bool { Self.clipboard != nil }
    func pasteInk() throws {
        guard let clip = Self.clipboard else { return }
        let p = try currentPage()
        let paper = CGRect(x:0,y:0,width:p.width,height:p.height)
        let visible = isCanvas ? visibleWorld : paper.intersection(visibleWorld)
        let target = visible.isNull ? paper : visible
        try session.pasteStrokes(page:pageIndex,strokes:clip.strokes,
            dx:target.midX-clip.bounds.midX,dy:target.midY-clip.bounds.midY)
        try changed()
    }
    func restyleSelection(_ color: InkColor?) throws {
        try session.restyle(page:pageIndex,tokens:Array(selectedTokens),argb:color?.argb ?? penColor.argb,
                            width:penWidth,changeColor:color != nil)
        try changed()
    }
    func translateSelection(dx: Double, dy: Double) throws {
        try session.translateStrokes(tokens: Array(selectedTokens), dx: dx, dy: dy); try changed()
    }
    func moveSelection(to layer: String) throws {
        suspendInput(); try session.moveToLayer(page: pageIndex, tokens: Array(selectedTokens), layer: layer); try changed()
    }
    func transformSelection(scale: Double, radians: Double) throws {
        guard let bounds = selectionBounds else { return }
        suspendInput()
        try session.transformStrokes(tokens: Array(selectedTokens), centerX: bounds.midX, centerY: bounds.midY, scale: scale, radians: radians)
        try changed()
    }
    func appendInk(samples: SampleBatch, width: Double, brush: InkBrush, smoothScale: Double, page: Int32, layer: String, argb: Int32 = -16777216, cue: LessonCue? = nil) throws -> String {
        let raw = try NoteCodec().styledStrokeJSONAtScale(samples: samples, width: width, brush: brush, layerId: layer, argb: argb, smoothScale: smoothScale)
        let json = try cue?.annotate(raw) ?? raw
        let token = try session.append(page: page, itemJSON: json, acceptsCorrections: true)
        try changed(); return token
    }
    func correctInk(token: String, samples: SampleBatch, width: Double, brush: InkBrush, smoothScale: Double, layer: String, argb: Int32 = -16777216, cue: LessonCue? = nil) throws {
        let raw = try NoteCodec().styledStrokeJSONAtScale(samples: samples, width: width, brush: brush, layerId: layer, argb: argb, smoothScale: smoothScale)
        let json = try cue?.annotate(raw) ?? raw
        if try session.correct(token: token, itemJSON: json) { try changed() }
    }
    func finishCorrections(token: String) { session.finishCorrections(token: token) }
    private func changed() throws {
        try refresh(); failed = false; saveKey = "document.modified"
        autosave?.cancel()
        #if XNOTES_UI_TESTING
        // 后台保存用例关闭定时入口，确保只能由真实 Scene 事件触发保存。
        if ProcessInfo.processInfo.arguments.contains("--disable-debounce-testing") { return }
        #endif
        autosave = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 700_000_000)
                try Task.checkCancellation()
                try await self?.save()
            } catch { /* 保存错误通过实际 saveKey 呈现，取消的延迟任务不启动写入。 */ }
        }
    }

    #if XNOTES_UI_TESTING
    @Published var testInkReplay = 0
    @Published var testInkCancel = 0
    @Published var testPencilPhase = 0
    func testFormulaSource() -> String {
        guard let page = try? currentPage() else { return "error" }
        for index in (0..<page.itemCount).reversed() {
            guard let item = try? page.item(index:index), item.propertyJSON(name:"xnotes_math") == "1",
                  let raw = item.propertyJSON(name:"text"),
                  let source = try? JSONDecoder().decode(String.self, from:Data(raw.utf8)) else { continue }
            return source
        }
        return "none"
    }
    func testInkEvidence() -> String {
        guard let page = try? session.snapshot.document.page(index: pageIndex) else { return "error" }
        var samples = 0, predictionPoints = 0, correctedPoints = 0
        for index in 0..<page.itemCount {
            guard let item = try? page.item(index: index), let json = item.propertyJSON(name: "samples"),
                  let points = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[NSNumber]] else { continue }
            samples += points.count
            predictionPoints += points.filter { $0.count >= 2 && $0[0].doubleValue == 2000 && $0[1].doubleValue == 3000 }.count
            correctedPoints += points.filter { $0.count >= 3 && $0[0].doubleValue == 320 && $0[2].doubleValue == 1 }.count
        }
        return "\(page.itemCount):\(samples):\(predictionPoints):\(correctedPoints)"
    }
    func testStyleEvidence() -> String {
        guard let page = try? session.snapshot.document.page(index: pageIndex), page.itemCount > 0,
              let item = try? page.item(index: page.itemCount - 1),
              let object = try? JSONSerialization.jsonObject(with: Data(item.json.utf8)) as? [String: Any],
              let config = object["config"] as? [String: Any], let width = config["base_width"] as? NSNumber,
              let color = config["rgba"] as? [NSNumber], let samples = object["samples"] as? [[NSNumber]], let first = samples.first else { return "empty" }
        return "\(width.intValue):\(color.map { $0.stringValue }.joined(separator: ",")):\(first[0].intValue)"
    }
    func testBrushEvidence() -> String {
        guard let page = try? session.snapshot.document.page(index: pageIndex) else { return "error" }
        return (0..<page.itemCount).compactMap { index -> String? in
            guard let item = try? page.item(index: index),
                  let object = try? JSONSerialization.jsonObject(with: Data(item.json.utf8)) as? [String: Any],
                  let tool = object["tool"] as? String, let config = object["config"] as? [String: Any],
                  let pressure = config["pressure_enabled"] as? Bool,
                  let direction = config["direction_strength"] as? NSNumber,
                  let width = config["base_width"] as? NSNumber else { return nil }
            let alpha = (config["highlighter_alpha"] as? NSNumber)?.doubleValue ?? 1
            return "\(tool):\(pressure ? 1 : 0):\(Int((direction.doubleValue * 100).rounded())):\(Int((alpha * 100).rounded())):\(width.intValue)"
        }.joined(separator: "|")
    }
    func replayStorageSample() throws {
        let points = KotlinDoubleArray(size: 8)
        for (index, value) in [40.0, 40.0, 0.5, 0.0, 180.0, 100.0, 0.7, 100.0].enumerated() {
            points.set(index: Int32(index), value: value)
        }
        guard let layer = try writableLayer() else { return }
        let ink = try NoteCodec().strokeJSON(samples: SampleBatch(packed: points), width: 3, highlighter: false, layerId: layer, argb: -16777216)
        _ = try session.append(page: pageIndex, itemJSON: ink, acceptsCorrections: false)
        try changed()
    }
    #endif
}

@MainActor
final class DocumentLibraryModel: ObservableObject {
    static let shared = DocumentLibraryModel()
    @Published private(set) var documents: [DocumentRecord] = []
    @Published private(set) var catalogState = CatalogSnapshot()
    @Published private(set) var maintenance = false
    @Published private(set) var locationVersion = UUID()
    private var activeDirectory: URL?
    private let backup = LibraryBackup(validator: DocumentLibraryModel.validateArchive)
    nonisolated static let validateArchive: DocumentRepository.Validator = { manifest, identity in
        guard let text = String(data: manifest, encoding: .utf8), let metadata = String(data: identity, encoding: .utf8),
              let id = try NoteCodec().open(manifestJSON: text, identityJSON: metadata).documentId else { throw DocumentStoreError.invalidIdentity }
        return id
    }
    private var catalog: DocumentCatalog?
    private var repository: DocumentRepository?
    private var editors: [String: EditingDocument] = [:]
    private var opening: [String: Int] = [:]
    private var trashing = Set<String>()
    private var owners: [String: Set<UUID>] = [:]
    private var closing: [String: Task<Void, Error>] = [:]
    private var transfer: DocumentTransfer?
    private var recovery: Task<Void, Error>?

    private init() {
        do { try loadLocation() } catch { repository = nil }
    }
    private func loadLocation() throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = try LibraryLocation(support: support).directory()
        let nextCatalog = try DocumentCatalog(url: directory.appendingPathComponent("XNotesCatalog/catalog.json"))
        let nextRepository = try DocumentRepository(directory: directory.appendingPathComponent("XNotesDocuments"), validator: Self.validateArchive)
        catalog = nextCatalog; repository = nextRepository; activeDirectory = directory
        EditingDocument.clearClipboard()
        transfer = nil; recovery = nil; documents = []; catalogState = CatalogSnapshot(); locationVersion = UUID()
    }
    private func available() throws { guard !maintenance else { throw LibraryBackupError.libraryBusy } }
    private func beginMaintenance() throws {
        guard !maintenance, editors.isEmpty, opening.isEmpty, closing.isEmpty, trashing.isEmpty, operations == 0 else { throw LibraryBackupError.libraryBusy }
        maintenance = true
    }
    private var operations = 0
    private func location() throws -> LibraryLocation {
        LibraryLocation(support: try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
    }
    func hasPreviousLibrary() -> Bool { (try? location().hasPrevious()) ?? false }
    func exportLibrary() async throws -> URL {
        try beginMaintenance(); defer { maintenance = false }
        try await refresh(duringMaintenance: true)
        guard let repository, let catalog else { throw DocumentStoreError.missingDocument }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = folder.appendingPathComponent("XNotes.xnotebook")
        do {
            try await backup.export(repository: repository, catalog: catalog, pdfStore: AppServices.shared.pdfStore(), to: url)
            return url
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
    func stageLibrary(_ source: URL) async throws -> (URL, LibraryBackupSummary) {
        let url = try await Task.detached { try await CoordinatedFileImport.stage(source: source, directory: FileManager.default.temporaryDirectory.appendingPathComponent("LibraryImports")) }.value
        do { return (url, try await backup.inspect(url)) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
    }
    func restoreLibrary(_ source: URL) async throws {
        try beginMaintenance(); defer { maintenance = false }
        guard let activeDirectory else { throw DocumentStoreError.missingDocument }
        let location = try location(), candidate = try location.newCandidate()
        var published = false
        do {
            _ = try await backup.prepareRestore(source, into: candidate.directory)
            // 打开新库的索引在发布前完成；失败不能改变旧库指针。
            _ = try DocumentCatalog(url: candidate.directory.appendingPathComponent("XNotesCatalog/catalog.json"))
            try Task.checkCancellation()
            try location.activate(candidate.id, expectedDirectory: activeDirectory); published = true
            try loadLocation(); try await refresh(duringMaintenance: true)
        } catch {
            if !published { try? FileManager.default.removeItem(at: candidate.directory) }
            throw error
        }
    }
    func previousLibrary() async throws {
        try beginMaintenance(); defer { maintenance = false }
        guard let activeDirectory else { throw DocumentStoreError.missingDocument }
        try location().switchBack(expectedDirectory: activeDirectory)
        try loadLocation(); try await refresh(duringMaintenance: true)
    }
    func receiveFile(_ source: URL, title: String) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        _ = try await transfers().importFile(source, title: title)
        try await refresh()
    }
    func refresh(duringMaintenance: Bool = false) async throws {
        guard !maintenance || duringMaintenance else { throw LibraryBackupError.libraryBusy }
        operations += 1; defer { operations -= 1 }
        guard let repository, let catalog else { throw DocumentStoreError.missingDocument }
        if recovery == nil {
            let transfer = try transfers()
            recovery = Task { try await transfer.recover() }
        }
        do { try await recovery?.value } catch { recovery = nil; throw error }
        catalogState = await catalog.snapshot()
        documents = try await repository.list().map { record in record.displayTitle(catalogState.entries[record.id]?.title ?? record.title) }
    }
    func rename(_ id: String, title: String) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog else { throw CatalogError.corruptCatalog }
        try await catalog.rename(id, title: title); try await refresh()
        if let name = catalogState.entries[id]?.title { editors[id]?.setDisplayTitle(name) }
    }
    var activeDocuments: [DocumentRecord] { documents.filter { catalogState.entries[$0.id]?.trashedAt == nil } }
    var connectionCounts: [String: Int] {
        let ids = Set(activeDocuments.map(\.id))
        var adjacent: [String: Set<String>] = [:]
        for link in catalogState.links where ids.contains(link.source) && ids.contains(link.target) {
            adjacent[link.source, default: []].insert(link.target)
            adjacent[link.target, default: []].insert(link.source)
        }
        return adjacent.mapValues { $0.count }
    }
    func pin(_ id: String, pinned: Bool) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog, documents.contains(where: { $0.id == id }) else { throw CatalogError.invalidIdentity }
        try await catalog.pin(id, pinned: pinned); catalogState = await catalog.snapshot()
    }
    func connect(source: String, target: String) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        let ids = Set(activeDocuments.map(\.id))
        guard let catalog, ids.contains(source), ids.contains(target), !trashing.contains(source), !trashing.contains(target) else { throw CatalogError.invalidLink }
        try await catalog.connect(source: source, target: target); catalogState = await catalog.snapshot()
    }
    func disconnect(source: String, target: String) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog else { throw CatalogError.corruptCatalog }
        try await catalog.disconnect(source: source, target: target); catalogState = await catalog.snapshot()
    }
    func graphPosition(_ id: String, point: NetworkPoint?) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog, documents.contains(where: { $0.id == id }) else { throw CatalogError.invalidIdentity }
        try await catalog.position(id, at: point); catalogState = await catalog.snapshot()
    }
    func addFolder(name: String, parent: String?) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog else { throw CatalogError.corruptCatalog }
        try await catalog.addFolder(name: name, parent: parent); try await refresh()
    }
    func move(_ id: String, folder: String?) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog else { throw CatalogError.corruptCatalog }
        try await catalog.move(id, folder: folder); try await refresh()
    }
    func setTrashed(_ id: String, trashed: Bool) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        guard let catalog else { throw CatalogError.corruptCatalog }
        guard editors[id] == nil, opening[id, default: 0] == 0 else { throw CatalogError.documentInUse }
        guard trashing.insert(id).inserted else { throw CatalogError.documentInUse }
        defer { trashing.remove(id) }
        if trashed { try await catalog.trash(id) } else { try await catalog.restore(id) }
        try await refresh()
    }
    private func transfers() throws -> DocumentTransfer {
        if let transfer { return transfer }
        guard let repository else { throw DocumentStoreError.missingDocument }
        guard let activeDirectory else { throw DocumentStoreError.missingDocument }
        let created = try DocumentTransfer(repository: repository, store: AppServices.shared.pdfStore(), directory: activeDirectory)
        transfer = created; return created
    }
    func importFile(_ source: URL, owner: UUID) async throws -> EditingDocument {
        try available(); operations += 1; defer { operations -= 1 }
        let id = try await transfers().importFile(source, title: source.deletingPathExtension().lastPathComponent)
        try await refresh()
        return try await open(id, owner: owner)
    }
    func exportDocument(_ editor: EditingDocument) async throws -> URL {
        try available(); operations += 1; defer { operations -= 1 }
        try await editor.save()
        return try await transfers().exportDocument(editor.id)
    }
    func releaseExport(_ url: URL) async { try? await transfers().releaseExport(url) }
    func relink(_ request: MissingPDF, source: URL) async throws {
        try available(); operations += 1; defer { operations -= 1 }
        try await transfers().relink(documentID: request.documentID, resourceID: request.resourceID, source: source)
    }
    func create(owner: UUID, canvas: Bool = false) async throws -> EditingDocument {
        try available(); operations += 1; defer { operations -= 1 }
        guard let repository else { throw DocumentStoreError.missingDocument }
        let id = UUID().uuidString.lowercased()
        let note = try canvas ? NoteCodec().createCanvas(documentId: id, dpi: 300) : NoteCodec().create(documentId: id, width: 2480, height: 3508, dpi: 300)
        let title = String(format: NSLocalizedString(canvas ? "library.untitledCanvas" : "library.untitled", comment: ""), documents.count + 1)
        let opened = try await repository.create(title: title, manifest: Data(try note.manifestJSON().utf8), identity: Data(note.identityJSON()!.utf8))
        let editor = try EditingDocument(note: note, opened: opened, repository: repository, catalog: catalog)
        editors[editor.id] = editor; owners[editor.id] = [owner]
        try await refresh()
        return editor
    }
    private let thumbnails = NSCache<NSString, CGImage>()
    func thumbnail(_ record: DocumentRecord) async -> CGImage? {
        let version = locationVersion
        let key = "\(version)-\(record.generation)" as NSString
        if let cached = thumbnails.object(forKey:key) { return cached }
        guard let repository, !maintenance else { return nil }
        do {
            let bytes = try await repository.previewData(record)
            try Task.checkCancellation()
            let snapshot = try await Task.detached(priority:.utility) { () throws -> DocumentCanvasSnapshot? in
                let note = try NoteCodec().open(manifestJSON:String(decoding:bytes.0,as:UTF8.self),
                                                identityJSON:String(decoding:bytes.1,as:UTF8.self))
                guard note.documentId == record.id else { return nil }
                let p = try note.page(index:0)
                guard p.itemCount <= 2000, p.pdfPage == nil, note.format != "xcanvas",
                      bytes.0.count <= 512*1024 else { return nil }
                return DocumentCanvasSnapshot(page:p,tokens:(0..<p.itemCount).map { String($0) },revision:0,
                    index:0,sessionID:record.generation,infinite:note.format == "xcanvas",dpi:note.dpi)
            }.value
            guard let snapshot, version == locationVersion else { return nil }
            let task = Task.detached(priority:.utility) { try snapshot.pageThumbnail(background:nil) }
            let image = try await withTaskCancellationHandler(operation:{ try await task.value }, onCancel:{ task.cancel() })
            guard let image, !Task.isCancelled, version == locationVersion else { return nil }
            thumbnails.totalCostLimit = 8*1024*1024
            thumbnails.setObject(image, forKey:key, cost:image.bytesPerRow*image.height)
            return image
        } catch { return nil }
    }
    func open(_ id: String, owner: UUID) async throws -> EditingDocument {
        try available(); operations += 1; defer { operations -= 1 }
        guard !trashing.contains(id), catalogState.entries[id]?.trashedAt == nil else { throw DocumentStoreError.missingDocument }
        opening[id, default: 0] += 1
        defer { opening[id, default: 1] -= 1; if opening[id] == 0 { opening.removeValue(forKey: id) } }
        if let closing = closing[id] { try await closing.value }
        if let editor = editors[id] { owners[id, default: []].insert(owner); return editor }
        guard let repository else { throw DocumentStoreError.missingDocument }
        let opened = try await repository.open(id)
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                let archive = try NoteArchive(source: opened.archiveURL)
                let note = try NoteCodec().open(manifestJSON: String(decoding: archive.data(named: "manifest.json"), as: UTF8.self),
                    identityJSON: String(decoding: archive.data(named: "xnotes-identity.json"), as: UTF8.self))
                let safe = Set(["manifest.json", "xnotes-identity.json", "assets/source.pdf"])
                return LoadedCoreNote(note, pageResourcesSupported: archive.entries.allSatisfy { safe.contains($0.name) || LessonClip.isResource($0.name) })
            }.value
            // 两个窗口可能同时等待读取完成；只保留一个可变编辑会话。
            if let existing = editors[id] {
                await repository.release(opened.leaseID)
                owners[id, default: []].insert(owner)
                return existing
            }
            let pdf: DocumentPDFLease?
            if loaded.value.externalPDF, let resourceID = loaded.value.pdfResourceId {
                do { pdf = try await DocumentPDFLease.open(documentID: id, resourceID: resourceID, store: AppServices.shared.pdfStore()) }
                catch let reason as PDFStoreError where reason == .missingObject || reason == .hashMismatch {
                    throw MissingPDF(documentID: id, resourceID: resourceID, reason: reason)
                }
            } else { pdf = nil }
            // 资源检查也会挂起；仍以同一文档只能有一个编辑会话为准。
            if let existing = editors[id] {
                if let pdf { try? await pdf.close() }
                await repository.release(opened.leaseID)
                owners[id, default: []].insert(owner)
                return existing
            }
            let renderer: PDFRenderSession?
            do {
                if let pdf { renderer = try await PDFRenderSession.open(store: AppServices.shared.pdfStore(), id: pdf.resourceID) }
                else { renderer = nil }
            } catch { if let pdf { try? await pdf.close() }; throw error }
            if let existing = editors[id] {
                if let renderer { try? await renderer.close() }
                if let pdf { try? await pdf.close() }
                await repository.release(opened.leaseID)
                owners[id, default: []].insert(owner); return existing
            }
            let editor: EditingDocument
            do { editor = try EditingDocument(note: loaded.value, opened: opened, repository: repository, pdf: pdf, renderer: renderer, pageResourcesSupported: loaded.pageResourcesSupported, catalog: catalog, reading: catalogState.entries[id]?.reading) }
            catch { if let renderer { try? await renderer.close() }; if let pdf { try? await pdf.close() }; throw error }
            editor.setDisplayTitle(catalogState.entries[id]?.title ?? editor.title)
            editors[id] = editor; owners[id] = [owner]
            if let catalog { try? await catalog.opened(id) }
            return editor
        } catch { await repository.release(opened.leaseID); throw error }
    }
    func release(_ id: String, owner: UUID) async throws {
        guard let editor = editors[id] else { return }
        try await editor.save()
        owners[id]?.remove(owner)
        if owners[id]?.isEmpty == true {
            // 先移除缓存，避免新的窗口取得正在关闭的会话。
            editors.removeValue(forKey: id); owners.removeValue(forKey: id)
            let task = Task { try await editor.close() }
            closing[id] = task
            do { try await task.value; closing.removeValue(forKey: id) }
            catch { closing.removeValue(forKey: id); editors[id] = editor; owners[id] = [owner]; throw error }
        }
        // 会话已成功关闭后，列表刷新失败不能把 UI 留在已关闭的编辑器上。
        try? await refresh()
    }
    func saveAll() async {
        let lease = BackgroundSaveLease()
        defer { lease.end() }
        for editor in Array(editors.values) {
            try? await editor.lessons.finishForExit()
            try? await editor.save()
        }
    }
    #if XNOTES_UI_TESTING
    /// 故意绕过正式发布器模拟备份恢复后缺少私有原件；只进入测试构建。
    func createMissingPDFFixture() async throws -> String {
        guard let repository else { throw DocumentStoreError.missingDocument }
        let source = try EditorTestFixtures.missingPDFArchive()
        defer { try? FileManager.default.removeItem(at: source) }
        let opened = try await repository.importArchive(source: source, title: "Missing PDF \(UUID().uuidString.prefix(6))")
        await repository.release(opened.leaseID); await repository.close(sessionID: opened.sessionID)
        try await refresh(); return opened.record.id
    }
    #endif
}
