import Foundation
import simd
import InkRenderer
import XNotesCore

struct CanvasStroke: Sendable {
    let token: String
    let locked: Bool
    let ribbon: [Float]
    let mesh: InkMesh

    func hits(_ point: SIMD2<Float>, radius: Float) -> Bool {
        let count = ribbon.count / 3
        for i in 0..<count {
            let current = SIMD2(ribbon[i * 3], ribbon[i * 3 + 1])
            if simd_distance(point, current) <= radius + ribbon[i * 3 + 2] { return true }
            if i > 0 {
                let previous = SIMD2(ribbon[(i - 1) * 3], ribbon[(i - 1) * 3 + 1])
                let delta = current - previous
                let lengthSquared = simd_length_squared(delta)
                if lengthSquared > 0 {
                    let t = max(0, min(1, simd_dot(point - previous, delta) / lengthSquared))
                    let width = ribbon[(i - 1) * 3 + 2] * (1 - t) + ribbon[i * 3 + 2] * t
                    if simd_distance(point, previous + delta * t) <= radius + width { return true }
                }
            }
        }
        return false
    }
}

struct CanvasFrame: Sendable {
    let revision: Int64
    let pageIndex: Int32
    let strokes: [CanvasStroke]
    let unsupported: Int
    let totalItems: Int32
}

/// 只持有不可变 KMP 页面和会话 token 的副本，后台解码/重建，永不跨线程访问 DocumentSession。
final class DocumentCanvasSnapshot: @unchecked Sendable {
    let page: NotePage
    let tokens: [String]
    let revision: Int64
    let index: Int32
    let sessionID: String
    init(page: NotePage, tokens: [String], revision: Int64, index: Int32, sessionID: String) {
        self.page = page; self.tokens = tokens; self.revision = revision; self.index = index; self.sessionID = sessionID
    }
    func build(dark: Bool) throws -> CanvasFrame {
        var strokes = [CanvasStroke](), unsupported = 0
        let bridge = AppleInkBuffer()
        for layerIndex in 0..<page.layerCount {
            let layer = try page.layer(index: layerIndex)
            guard layer.visible else { continue }
            for i in 0..<page.itemCount {
                try Task.checkCancellation()
                let item = try page.item(index: i)
                guard item.layerId == layer.id else { continue }
                guard item.kind == "stroke",
                      let object = try JSONSerialization.jsonObject(with: Data(item.json.utf8)) as? [String: Any],
                      let tool = object["tool"] as? String, ["pen", "highlighter"].contains(tool),
                      let config = object["config"] as? [String: Any],
                      let samples = object["samples"] as? [[NSNumber]],
                      let rgba = config["rgba"] as? [NSNumber], rgba.count == 4,
                      (config["neon"] as? Bool) != true,
                      (config["taper_enabled"] as? Bool) != true,
                      ((config["speed_strength"] as? NSNumber)?.doubleValue ?? 0) == 0,
                      (object["cuts"] as? [Any])?.isEmpty ?? true else { unsupported += 1; continue }
                let highlighter = tool == "highlighter"
                let width = (config["base_width"] as? NSNumber)?.doubleValue ?? (highlighter ? 16 : 3)
                var packed = [Double]()
                for sample in samples {
                    guard sample.count >= 3 else { throw InkRenderError.invalidGeometry }
                    packed += [sample[0].doubleValue, sample[1].doubleValue, sample[2].doubleValue, sample.count > 3 ? sample[3].doubleValue : 0]
                }
                let batch = try bridge.samples(data: packed.withUnsafeBytes { Data($0) })
                let bytes = try bridge.configuredGeometry(samples: batch, width: width,
                    pressureEnabled: (config["pressure_enabled"] as? Bool) ?? !highlighter,
                    minimumFactor: (config["pressure_min_factor"] as? NSNumber)?.doubleValue ?? (highlighter ? 1 : 0.35),
                    directionStrength: (config["direction_strength"] as? NSNumber)?.doubleValue ?? 0,
                    straight: (object["straight"] as? Bool) ?? false,
                    smoothScale: (object["smooth_scale"] as? NSNumber)?.doubleValue ?? 1)
                let ribbon = Self.floats(bytes)
                var color = SIMD4<Float>(rgba[0].floatValue / 255, rgba[1].floatValue / 255, rgba[2].floatValue / 255, rgba[3].floatValue / 255)
                if dark && color.x == 0 && color.y == 0 && color.z == 0 { color.x = 1; color.y = 1; color.z = 1 }
                let inverse = (config["highlighter_inverse"] as? Bool) ?? false
                if highlighter { color.w *= (config["highlighter_alpha"] as? NSNumber)?.floatValue ?? 0.90 }
                let mesh = try InkMesh(ribbon: ribbon, color: color, blend: highlighter ? (inverse ? .screen : .multiply) : .sourceOver)
                strokes.append(CanvasStroke(token: tokens[Int(i)], locked: layer.locked || (object["locked"] as? Bool) == true, ribbon: ribbon, mesh: mesh))
            }
        }
        return CanvasFrame(revision: revision, pageIndex: index, strokes: strokes, unsupported: unsupported, totalItems: page.itemCount)
    }
    static func floats(_ data: Data) -> [Float] {
        var values = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return values
    }
}
