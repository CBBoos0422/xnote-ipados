import Foundation
import XNotesCore

@main
struct SharedCoreInterop {
    static func main() throws {
        if CommandLine.arguments.count == 3 {
            try rewrite(input: URL(fileURLWithPath: CommandLine.arguments[1]), output: URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        let codec = NoteCodec()
        let pdfSizes = KotlinDoubleArray(size: 4)
        for (index, value) in [200.0, 300.0, 300.0, 200.0].enumerated() { pdfSizes.set(index: Int32(index), value: value) }
        let pdfResource = String(repeating: "a", count: 64)
        let pdf = try codec.createPDF(documentId: "8a5894d4-5696-40ab-bbf7-b0dd458b4265", resourceId: pdfResource, pageDimensions: pdfSizes, dpi: 300)
        let pdfPage = try pdf.page(index: 1)
        precondition(pdf.pageCount == 2 && pdfPage.pdfPage?.intValue == 1 && pdfPage.width == 1250)
        let portablePDF = try pdf.withPDFStorage(resourceId: pdfResource, external: false)
        let referencedPDF = try portablePDF.withPDFStorage(resourceId: pdfResource, external: true)
        let unchangedPDF = try referencedPDF.manifestJSON()
        let originalPDF = try pdf.manifestJSON()
        precondition(!portablePDF.externalPDF && referencedPDF.externalPDF && unchangedPDF == originalPDF)
        var resourceConflict = false
        do { _ = try pdf.withPDFStorage(resourceId: String(repeating: "b", count: 64), external: false) }
        catch { resourceConflict = true }
        precondition(resourceConflict)
        print("PASS: PDF page units, portable/reference identity conversion and declared resource-conflict errors")
        let note = try codec.create(documentId: "8a5894d4-5696-40ab-bbf7-b0dd458b4265", width: 800, height: 1000, dpi: 300)
        let values = KotlinDoubleArray(size: 8)
        for (index, value) in [12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0].enumerated() {
            values.set(index: Int32(index), value: value)
        }
        let samples = try SampleBatch(packed: values)
        let bridge = AppleInkBuffer()
        var nativeValues = [12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0]
        let packedData = nativeValues.withUnsafeBytes { Data($0) }
        let bridged = try bridge.samples(data: packedData)
        precondition(bridge.packed(samples: bridged) == packedData)
        nativeValues[0] = -999 // Swift 后续改动不得修改 Kotlin 所持样本。
        let geometry = try bridge.finishedGeometry(samples: bridged, width: 3, highlighter: false, smoothScale: 1)
        precondition(geometry.count == 2 * 3 * MemoryLayout<Float>.size)
        var coordinates = [Float](repeating: 0, count: 6)
        _ = coordinates.withUnsafeMutableBytes { target in geometry.copyBytes(to: target) }
        precondition(abs(coordinates[0] - 12.345) < 0.0001 && coordinates[2] > 0)
        var malformedRejected = false
        do { _ = try bridge.samples(data: Data([0])) } catch { malformedRejected = true }
        precondition(malformedRejected)
        let empty = try bridge.samples(data: Data())
        let emptyGeometry = try bridge.finishedGeometry(samples: empty, width: 3, highlighter: false, smoothScale: 1)
        precondition(emptyGeometry.isEmpty)
        let live = try AppleLiveInk(width: 3, brush: InkBrush(kind: "pressure", opacity: 0.9), smoothScale: 1)
        try live.append(data: packedData)
        precondition(live.geometry() == geometry)
        let straight = try bridge.configuredGeometry(samples: bridged, width: 3, pressureEnabled: false, minimumFactor: 1, directionStrength: 0, straight: true, smoothScale: 1, holdEnds: true, finished: true, speedStrength: 0, speedScale: 1, taperEnabled: false, taperMinimum: 0)
        _ = coordinates.withUnsafeMutableBytes { straight.copyBytes(to: $0) }
        precondition(coordinates[3] == 55 && coordinates[2] == 1.5 && coordinates[5] == 1.5)
        print("PASS: copied Apple sample buffers, invalid batch errors and incremental pen geometry")
        for kind in ["uniform", "calligraphy", "highlighter", "dashed", "speed", "taper", "pencil"] {
            let brush = try InkBrush(kind: kind, opacity: 0.25)
            let styled = try codec.styledStrokeJSONAtScale(samples: bridged, width: 6, brush: brush, layerId: "default", argb: -16777216, smoothScale: 1)
            let item = try note.appendItem(pageIndex: 0, itemJSON: styled).page(index: 0).item(index: 0)
            let restored = try bridge.documentSamples(item: item)
            let dry = try bridge.configuredGeometry(samples: restored, width: 6, pressureEnabled: brush.pressureEnabled,
                minimumFactor: brush.minimumFactor, directionStrength: brush.directionStrength, straight: false,
                smoothScale: 1, holdEnds: brush.holdEnds, finished: true, speedStrength: brush.speedStrength,
                speedScale: brush.speedScale, taperEnabled: brush.taperEnabled, taperMinimum: brush.taperMinimum)
            let wet = try AppleLiveInk(width: 6, brush: brush, smoothScale: 1)
            try wet.append(data: bridge.packed(samples: restored))
            precondition(!dry.isEmpty && wet.geometry().count == dry.count)
            if kind != "calligraphy" { precondition(wet.geometry() == dry) }
            let object = try JSONSerialization.jsonObject(with: Data(item.json.utf8)) as! [String: Any]
            let config = object["config"] as! [String: Any]
            precondition(object["tool"] as? String == brush.tool)
            precondition(config["pressure_enabled"] as? Bool == brush.pressureEnabled)
            if kind == "highlighter" { precondition(config["highlighter_alpha"] as? Double == 0.25) }
        }
        print("PASS: uniform/calligraphy/highlighter Swift bridge, live geometry and persisted settings")
        let ink = try codec.strokeJSON(samples: samples, width: 3, highlighter: false, layerId: "default", argb: -16718218)
        let scaled = try codec.strokeJSONAtScale(samples: samples, width: 3, highlighter: false, layerId: "default", argb: -16718218, smoothScale: 0.5)
        let scaledNote = try note.appendItem(pageIndex: 0, itemJSON: scaled)
        let scaleValue = try scaledNote.page(index: 0).item(index: 0).propertyJSON(name: "smooth_scale")
        precondition(scaleValue == "0.5")
        let longStroke = "{\"kind\":\"stroke\",\"samples\":[" + Array(repeating: "[1,2,0.5]", count: 65_537).joined(separator: ",") + "]}"
        let longPage = try note.appendItem(pageIndex: 0, itemJSON: longStroke).page(index: 0)
        let longSamples = try bridge.documentSamples(item: longPage.item(index: 0))
        precondition(longSamples.count == 65_537)
        let edited = try note.appendItem(pageIndex: 0, itemJSON: ink)
        let before = try note.page(index: 0)
        let after = try edited.page(index: 0)
        precondition(before.itemCount == 0 && after.itemCount == 1)
        let encoded = try edited.manifestJSON()
        let reopened = try codec.open(manifestJSON: encoded, identityJSON: edited.identityJSON())
        precondition(reopened.documentId == note.documentId)
        let item = try reopened.page(index: 0).item(index: 0)
        precondition(item.propertyJSON(name: "samples") == "[[12.35,20,0.556],[55,80,0.75]]")
        var rejected = false
        do { _ = try codec.open(manifestJSON: "{}", identityJSON: nil) } catch { rejected = true }
        precondition(rejected)
        let session = try DocumentSession(document: note, sessionId: "swift-session", initiallySaved: true, historyLimit: 100)
        let token = try session.append(page: 0, itemJSON: ink, acceptsCorrections: true)
        let saving = session.snapshot
        _ = try session.append(page: 0, itemJSON: ink, acceptsCorrections: false)
        try session.markSaved(saved: saving)
        precondition(session.isDirty && session.revision == 2)
        _ = try session.correct(token: token, itemJSON: ink)
        precondition(session.revision == 3)
        _ = try session.undo()
        let frozenPage = try saving.document.page(index: 0)
        let latestPage = try session.snapshot.document.page(index: 0)
        precondition(frozenPage.itemCount == 1 && latestPage.itemCount == 1)
        let canvas = try codec.createCanvas(documentId: "8a5894d4-5696-40ab-bbf7-b0dd458b4265", dpi: 300)
        let canvasSession = try DocumentSession(document: canvas, sessionId: "swift-canvas", initiallySaved: true, historyLimit: 100)
        let canvasToken = try canvasSession.append(page: 0, itemJSON: ink, acceptsCorrections: false)
        try canvasSession.addLayer(page: 0, id: "top", name: "上层")
        try canvasSession.selectLayer(page: 0, id: "default")
        try canvasSession.moveToLayer(page: 0, tokens: [canvasToken], layer: "top")
        try canvasSession.translateStrokes(tokens: [canvasToken], dx: 100, dy: -200)
        try canvasSession.transformStrokes(tokens: [canvasToken], centerX: 0, centerY: 0, scale: 2, radians: .pi / 2)
        try canvasSession.reorderLayer(page: 0, id: "top", index: 0)
        try canvasSession.updateLayer(page: 0, id: "top", name: "隐藏层", visible: false, locked: true)
        let savedCanvas = canvasSession.snapshot.document
        let reopenedCanvas = try codec.open(manifestJSON: savedCanvas.manifestJSON(), identityJSON: savedCanvas.identityJSON())
        let canvasPage = try reopenedCanvas.page(index: 0)
        precondition(reopenedCanvas.format == "xcanvas" && canvasPage.layerCount == 2)
        let canvasItem = try canvasPage.item(index: 0), canvasLayer = try canvasPage.layer(index: 0)
        precondition(canvasItem.layerId == "top" && canvasLayer.locked)
        canvasSession.close()
        let pages = try DocumentSession(document: note, sessionId: "swift-pages", initiallySaved: true, historyLimit: 100)
        _ = try pages.appendBlankPage(width: 100, height: 200)
        try pages.reorderPage(from: 0, to: 1)
        try pages.removePage(page: 0)
        precondition(pages.snapshot.document.pageCount == 1)
        pages.close()
        session.close()
        let ignored = try session.correct(token: token, itemJSON: ink)
        precondition(!ignored)
        print("PASS: formal shared note creation, immutable edit, format reopening and Swift error boundary")
        print("PASS: document session save ordering, bounded history and correction invalidation")
    }

    static func rewrite(input: URL, output: URL) throws {
        let archive = try NoteArchive(source: input)
        let manifest = try archive.data(named: "manifest.json")
        let identity = archive.entries.contains { $0.name == "xnotes-identity.json" }
            ? try archive.data(named: "xnotes-identity.json", maximum: 4096) : nil
        guard let json = String(data: manifest, encoding: .utf8) else { throw ArchiveError.malformed }
        let identityJSON = identity.flatMap { String(data: $0, encoding: .utf8) }
        guard identity == nil || identityJSON != nil else { throw ArchiveError.malformed }
        let codec = NoteCodec()
        let note = try codec.open(manifestJSON: json, identityJSON: identityJSON)
        var edited = note
        if note.format == "xnote" {
            let values = KotlinDoubleArray(size: 8)
            for (i, n) in [12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0].enumerated() { values.set(index: Int32(i), value: n) }
            let ink = try codec.strokeJSON(samples: SampleBatch(packed: values), width: 3, highlighter: false,
                layerId: note.page(index: 0).activeLayerId, argb: -16718218)
            edited = try note.appendItem(pageIndex: 0, itemJSON: ink)
        }
        try archive.rewrite(to: output, replacements: ["manifest.json": Data(try edited.manifestJSON().utf8)])
        let reopened = try NoteArchive(source: output)
        precondition(reopened.entries.map(\.name) == archive.entries.map(\.name))
        for entry in archive.entries where entry.name != "manifest.json" {
            // 小型黄金样本逐字节比较；生产容器实现始终流式处理资源。
            let before = try archive.data(named: entry.name)
            let after = try reopened.data(named: entry.name)
            precondition(before == after)
        }
        print("PASS: iOS-compatible archive rewrite preserves identity and all resource payloads: \(input.lastPathComponent)")
    }
}
