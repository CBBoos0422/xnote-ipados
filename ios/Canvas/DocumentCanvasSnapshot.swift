import Foundation
import simd
import InkRenderer
import XNotesCore
import DocumentStore
import CoreGraphics

struct CanvasStroke: Sendable {
    let index: Int32
    let token: String
    let locked: Bool
    let isAxes: Bool
    let group: Int?
    let cue: LessonCue?
    let tape: Bool
    let filled: Bool
    let ribbon: [Float]
    let mesh: InkMesh
    let layer: String
    let bounds: CGRect
}

struct CanvasFormula: Sendable {
    let index: Int32
    let draft: FormulaDraft
    let image: CGImage
    let editable: Bool
    var bounds: CGRect { draft.bounds(image) }
}

struct CanvasFrame: Sendable {
    let formulas: [CanvasFormula]
    let paper: PaperTemplate
    let ruling: InkMesh?
    let revision: Int64
    let pageIndex: Int32
    let strokes: [CanvasStroke]
    let unsupported: Int
    let totalItems: Int32
    let layerOrder: [String]
    let activeLayer: String
}

/// 只持有不可变 KMP 页面和会话 token 的副本，后台解码/重建，永不跨线程访问 DocumentSession。
final class DocumentCanvasSnapshot: @unchecked Sendable {
    let page: NotePage
    let tokens: [String]
    let revision: Int64
    let index: Int32
    let sessionID: String
    let infinite: Bool
    let dpi: Double
    init(page: NotePage, tokens: [String], revision: Int64, index: Int32, sessionID: String, infinite: Bool = false, dpi: Double = 300) {
        self.dpi = dpi
        self.page = page; self.tokens = tokens; self.revision = revision; self.index = index; self.sessionID = sessionID
        self.infinite = infinite
    }
    func build(dark: Bool, onlyLayer: String? = nil, previous: (DocumentCanvasSnapshot, CanvasFrame)? = nil) throws -> CanvasFrame {
        var strokes = [CanvasStroke](), unsupported = 0
        var layerOrder: [String] = []
        var formulas = [CanvasFormula]()
        var cache = [Int32: CanvasStroke]()
        if let (snapshot, frame) = previous, snapshot.sessionID == sessionID, snapshot.index == index,
           frame.activeLayer == page.activeLayerId, !dark, onlyLayer == nil {
            cache = Dictionary(uniqueKeysWithValues: frame.strokes.map { ($0.index, $0) })
        }
        let bridge = AppleInkBuffer()
        for layerIndex in 0..<page.layerCount {
            let layer = try page.layer(index: layerIndex)
            guard onlyLayer == nil ? layer.visible : layer.id == onlyLayer else { continue }
            layerOrder.append(layer.id)
            for i in 0..<page.itemCount {
                try Task.checkCancellation()
                let item = try page.item(index: i)
                guard item.layerId == layer.id else { continue }
                // 仅复用同一不可变对象，修正、变换和换层时重新计算。
                if let old = cache[i], old.token == tokens[Int(i)], let (snapshot, _) = previous,
                   try snapshot.page.item(index:i) === item,
                   old.locked == (layer.locked || layer.id != page.activeLayerId || item.propertyJSON(name:"locked") == "true") {
                    strokes.append(old)
                    continue
                }
                if item.kind == "text", item.propertyJSON(name:"xnotes_math") == "1",
                   let fields = try JSONSerialization.jsonObject(with: Data(item.json.utf8)) as? [String:Any],
                   let source = fields["text"] as? String, let point = fields["pos"] as? [Double], point.count == 2,
                   point.allSatisfy({ $0.isFinite && abs($0) < 1e12 }),
                   let size = fields["point_size"] as? Double, (6...144).contains(size),
                   let rgba = fields["rgba"] as? [NSNumber], rgba.count == 4 {
                    let rgb = UInt32(0xff000000) | (UInt32(rgba[0].uint8Value)<<16) | (UInt32(rgba[1].uint8Value)<<8) | UInt32(rgba[2].uint8Value)
                    // 同页公式未改动时复用排版与像素，更新 revision 后仍可安全编辑。
                    let cached: CGImage?
                    if let (snapshot, last) = previous, snapshot.sessionID == sessionID, snapshot.index == index,
                       let match = last.formulas.first(where: { $0.index == i && $0.draft.source == source &&
                           $0.draft.argb == Int32(bitPattern:rgb) }) { cached = match.image }
                    else { cached = nil }
                    guard let image = cached ?? (try? MathExpression.render(source, argb:rgb)) else { unsupported += 1; continue }
                    let draft = FormulaDraft(token: tokens[Int(i)], source:source, position:CGPoint(x:point[0],y:point[1]),
                        size:size, argb:Int32(bitPattern:rgb), page:index, layer:layer.id, revision:revision,
                        area:CGRect(x:0,y:0,width:page.width,height:page.height), dpi:dpi,
                        asText:source.hasPrefix(#"\text{"#) && source.hasSuffix("}"))
                    formulas.append(CanvasFormula(index:i,draft:draft,image:image,
                        editable: !layer.locked && layer.id == page.activeLayerId && fields["locked"] as? Bool != true))
                    continue
                }
                guard item.kind == "stroke",
                      let object = try JSONSerialization.jsonObject(with: Data(item.json.utf8)) as? [String: Any],
                      let tool = object["tool"] as? String, ["pen", "calligraphy", "highlighter", "speed", "taper", "dashed"].contains(tool),
                      let config = object["config"] as? [String: Any],
                      let rgba = config["rgba"] as? [NSNumber], rgba.count == 4,
                      (config["neon"] as? Bool) != true,
                      (object["cuts"] as? [Any])?.isEmpty ?? true else { unsupported += 1; continue }
                let highlighter = tool == "highlighter"
                let width = (config["base_width"] as? NSNumber)?.doubleValue ?? (highlighter ? 16 : tool == "calligraphy" ? 6 : 3)
                let batch = try bridge.documentSamples(item: item)
                let bytes = try bridge.configuredGeometry(samples: batch, width: width,
                    pressureEnabled: (config["pressure_enabled"] as? Bool) ?? !highlighter,
                    minimumFactor: (config["pressure_min_factor"] as? NSNumber)?.doubleValue ?? (highlighter ? 1 : tool == "calligraphy" ? 0.40 : 0.35),
                    directionStrength: (config["direction_strength"] as? NSNumber)?.doubleValue ?? (tool == "calligraphy" ? 0.60 : 0),
                    straight: (object["straight"] as? Bool) ?? false,
                    smoothScale: (object["smooth_scale"] as? NSNumber)?.doubleValue ?? 1,
                    holdEnds: tool != "calligraphy", finished: true,
                    speedStrength: config["speed_strength"] as? Double ?? 0, speedScale: object["speed_scale"] as? Double ?? 1,
                    taperEnabled: config["taper_enabled"] as? Bool ?? false, taperMinimum: config["taper_min_factor"] as? Double ?? 0)
                let ribbon = Self.floats(bytes)
                var color = SIMD4<Float>(rgba[0].floatValue / 255, rgba[1].floatValue / 255, rgba[2].floatValue / 255, rgba[3].floatValue / 255)
                if dark && color.x == 0 && color.y == 0 && color.z == 0 { color.x = 1; color.y = 1; color.z = 1 }
                let inverse = (config["highlighter_inverse"] as? Bool) ?? false
                if highlighter { color.w *= (config["highlighter_alpha"] as? NSNumber)?.floatValue ?? 0.90 }
                let mesh: InkMesh
                let tape = object["xnotes_tape"] as? Bool == true
                let filled = tape || object["xnotes_fill"] as? Bool == true
                if filled {
                    mesh = try StudioInk.filled(ribbon, color: color)
                } else if tool == "dashed" {
                    mesh = try StudioInk.dashed(ribbon, length: Float(config["dash_length"] as? Double ?? (width * 4)),
                        gap: Float(config["dash_gap"] as? Double ?? (width * 2.5)), color: color)
                } else {
                    mesh = try InkMesh(ribbon: ribbon, color: color, blend: highlighter ? (inverse ? .screen : .multiply) : .sourceOver)
                }
                var bounds = CGRect.null
                for point in stride(from: 0, to: ribbon.count, by: 3) {
                    let radius = CGFloat(ribbon[point + 2])
                    bounds = bounds.union(CGRect(x: CGFloat(ribbon[point]) - radius, y: CGFloat(ribbon[point + 1]) - radius, width: radius * 2, height: radius * 2))
                }
                var cue: LessonCue?
                if let raw = item.propertyJSON(name: "xnotes_cue"), raw.utf8.count < 256 {
                    cue = try? JSONDecoder().decode(LessonCue.self, from: Data(raw.utf8))
                }
                strokes.append(CanvasStroke(index:i, token: tokens[Int(i)], locked: layer.locked || layer.id != page.activeLayerId || (object["locked"] as? Bool) == true,
                    isAxes: object["xnotes_axes"] != nil, group: object["group"] as? Int, cue: cue, tape: tape, filled: filled,
                    ribbon: ribbon, mesh: mesh, layer: layer.id, bounds: bounds))
            }
        }
        let paper = PaperTemplate(json: try page.propertyJSON(name: infinite ? "background" : "style"))
        let ruling = infinite || page.pdfPage != nil || onlyLayer != nil ? nil : paper.mesh(in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
        return CanvasFrame(formulas: formulas, paper: paper, ruling: ruling, revision: revision, pageIndex: index, strokes: strokes, unsupported: unsupported, totalItems: page.itemCount, layerOrder: layerOrder, activeLayer: page.activeLayerId)
    }
    func thumbnail(layer: String, entirePage: Bool) throws -> CGImage? {
        let frame = try build(dark: false, onlyLayer: layer)
        let content = (frame.strokes.map(\.bounds) + frame.formulas.map(\.bounds)).reduce(CGRect.null) { $0.union($1) }
        let region = entirePage && !infinite ? CGRect(x: 0, y: 0, width: page.width, height: page.height) : content.insetBy(dx: -4, dy: -4)
        guard !region.isNull, region.width > 0, region.height > 0,
              let context = CGContext(data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = min(144 / region.width, 96 / region.height)
        context.translateBy(x: (144 - region.width * scale) / 2, y: 96 - (96 - region.height * scale) / 2)
        context.scaleBy(x: scale, y: -scale); context.translateBy(x: -region.minX, y: -region.minY)
        try Self.paint(frame, into: context)
        return context.makeImage()
    }
    /// 页面缩略图使用当前可见笔迹和原 PDF。固定像素上限，独立于缩放状态，不写入笔记。
    func pageThumbnail(background: CGImage?) throws -> CGImage? {
        let frame = try build(dark: false)
        let scale = min(240 / page.width, 300 / page.height)
        let width = max(1, Int(page.width * scale)), height = max(1, Int(page.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let background { context.draw(background, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: CGFloat(width) / page.width, y: -CGFloat(height) / page.height)
        if let ruling = frame.ruling { Self.paintMesh(ruling, into: context) }
        try Self.paint(frame, into: context)
        return context.makeImage()
    }
    private static func paint(_ frame: CanvasFrame, into context: CGContext) throws {
        for layer in frame.layerOrder {
            var formulas = frame.formulas.filter { $0.draft.layer == layer }[...]
            func paintFormulas(before index: Int32) {
                while let f = formulas.first, f.index < index {
                    context.saveGState()
                    context.setBlendMode(.normal)
                    context.translateBy(x:f.bounds.minX,y:f.bounds.maxY)
                    context.scaleBy(x:1,y:-1)
                    context.draw(f.image,in:CGRect(origin:.zero,size:f.bounds.size))
                    context.restoreGState()
                    formulas = formulas.dropFirst()
                }
            }
            for stroke in frame.strokes where stroke.layer == layer {
                try Task.checkCancellation()
                paintFormulas(before:stroke.index)
                paintMesh(stroke.mesh, into: context)
            }
            paintFormulas(before:.max)
        }
    }
    private static func paintMesh(_ mesh: InkMesh, into context: CGContext) {
            let path = CGMutablePath(), vertices = mesh.vertices
            for i in stride(from: 0, to: vertices.count, by: 3) {
                path.move(to: CGPoint(x: CGFloat(vertices[i].x), y: CGFloat(vertices[i].y)))
                path.addLine(to: CGPoint(x: CGFloat(vertices[i + 1].x), y: CGFloat(vertices[i + 1].y)))
                path.addLine(to: CGPoint(x: CGFloat(vertices[i + 2].x), y: CGFloat(vertices[i + 2].y))); path.closeSubpath()
            }
            let c = mesh.color
            context.setFillColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
            context.setBlendMode(mesh.blend == .multiply ? .multiply : mesh.blend == .screen ? .screen : .normal)
            context.addPath(path); context.fillPath()
    }
    static func floats(_ data: Data) -> [Float] {
        var values = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return values
    }
}
