import Foundation
import simd

public enum StudioInk {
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
