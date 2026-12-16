import Foundation
import simd

public enum StudioInk {
    /// 命中使用实际轮廓，避免三角形或旋转胶带的外接矩形误吞附近手势。
    public static func encloses(_ ribbon: [Float], point: CGPoint) -> Bool {
        guard ribbon.count >= 12, ribbon.count <= 768, ribbon.count % 3 == 0 else { return false }
        var inside = false
        let x = Float(point.x), y = Float(point.y)
        for i in stride(from: 3, to: ribbon.count, by: 3) {
            let a = ribbon[i-3], b = ribbon[i-2], c = ribbon[i], d = ribbon[i+1]
            if (b > y) != (d > y), x < a + (y-b)*(c-a)/(d-b) { inside.toggle() }
        }
        return inside
    }
    /// 仅用于作图工具产生的闭合凸多边形，填充和轮廓共享一个 stencil。
    public static func filled(_ ribbon: [Float], color: SIMD4<Float>) throws -> InkMesh {
        let outline = try InkMesh(ribbon: ribbon, color: color)
        guard ribbon.count >= 12, ribbon.count <= 3 * 256,
              abs(ribbon[0] - ribbon[ribbon.count - 3]) < 0.1,
              abs(ribbon[1] - ribbon[ribbon.count - 2]) < 0.1 else { return outline }
        var vertices = outline.vertices
        let a = SIMD2(ribbon[0], ribbon[1])
        for i in stride(from: 3, to: ribbon.count - 6, by: 3) {
            vertices += [a, SIMD2(ribbon[i], ribbon[i+1]), SIMD2(ribbon[i+3], ribbon[i+4])]
        }
        return InkMesh(vertices: vertices, color: color, blend: .sourceOver)
    }
    /// 落笔时冻结铅笔侧锋。压力仍逐点记录，倾角只改变这一笔的基准宽度和石墨浓度。
    public static func pencil(altitude: Double) -> (width: Double, alpha: UInt8) {
        let side = altitude.isFinite ? min(1, max(0, (1.15 - altitude) / 0.84)) : 0
        return (1 + 4 * side, UInt8((210 - 128 * side).rounded()))
    }

    /// 按路径弧长切分，跨采样点延续虚线相位。限制恶意文档中极短虚线产生的几何数量。
    public static func dashed(_ ribbon: [Float], length: Float, gap: Float, color: SIMD4<Float>) throws -> InkMesh {
        guard length.isFinite, gap.isFinite, length > 0, gap > 0,
              ribbon.count % 3 == 0, ribbon.allSatisfy(\.isFinite) else { throw InkRenderError.invalidGeometry }
        if ribbon.count <= 3 { return try InkMesh(ribbon: ribbon, color: color) }
        var vertices = [SIMD2<Float>]()
        var remaining = Double(length), ink = true
        var run = Array(ribbon.prefix(3))
        func flush() throws {
            guard !run.isEmpty else { return }
            vertices += try InkMesh(ribbon: run, color: color).vertices
            run.removeAll(keepingCapacity: true)
        }
        for i in stride(from: 3, to: ribbon.count, by: 3) {
            let dx = Double(ribbon[i]) - Double(ribbon[i-3])
            let dy = Double(ribbon[i+1]) - Double(ribbon[i-2])
            let distance = hypot(dx, dy)
            var position = 0.0
            while position < distance {
                let advance = min(remaining, distance - position)
                guard position + advance > position, vertices.count < 4_000_000 else { throw InkRenderError.invalidGeometry }
                position += advance
                remaining -= advance
                let t = Float(position / distance)
                if ink || remaining <= 0 && position < distance {
                    for k in i..<(i+3) { run.append(ribbon[k-3] * (1 - t) + ribbon[k] * t) }
                }
                if remaining <= 0 {
                    if ink { try flush() }
                    ink.toggle()
                    remaining = Double(ink ? length : gap)
                }
            }
        }
        try flush()
        return InkMesh(vertices: vertices, color: color, blend: .sourceOver)
    }
}
