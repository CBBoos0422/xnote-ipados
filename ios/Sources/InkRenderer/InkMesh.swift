import Foundation
import simd

public enum InkRenderError: Error { case invalidGeometry, unavailable, compilation }
public enum InkBlend: Int, Sendable, CaseIterable { case sourceOver, multiply, screen }

/// 不可变渲染快照，后台根据 KMP 的 x/y/radius 批量输出生成；不引用可变编辑会话。
public struct InkMesh: Sendable {
    public let vertices: [SIMD2<Float>]
    public let color: SIMD4<Float>
    public let blend: InkBlend

    private init(vertices: [SIMD2<Float>], color: SIMD4<Float>, blend: InkBlend) {
        self.vertices = vertices; self.color = color; self.blend = blend
    }
    public static func paper(width: Float, height: Float, dark: Bool) throws -> InkMesh {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw InkRenderError.invalidGeometry }
        let a = SIMD2<Float>(0, 0), b = SIMD2<Float>(width, 0), c = SIMD2<Float>(0, height), d = SIMD2(width, height)
        return InkMesh(vertices: [a, b, c, c, b, d], color: dark ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 1), blend: .sourceOver)
    }

    public init(ribbon: [Float], color: SIMD4<Float>, blend: InkBlend = .sourceOver) throws {
        guard ribbon.count % 3 == 0, ribbon.allSatisfy(\.isFinite),
              (0..<4).allSatisfy({ color[$0].isFinite && (0...1).contains(color[$0]) }),
              stride(from: 2, to: ribbon.count, by: 3).allSatisfy({ ribbon[$0] >= 0 }) else { throw InkRenderError.invalidGeometry }
        var vertices = [SIMD2<Float>]()
        let count = ribbon.count / 3
        // 每点圆盘和相邻点间的变宽四边形组成同一笔画，重叠由 stencil 去重。
        for i in 0..<count {
            let p = SIMD2(ribbon[i * 3], ribbon[i * 3 + 1]), r = ribbon[i * 3 + 2]
            if r > 0 {
                let segments = 24
                for j in 0..<segments {
                    let a = Float(j) * 2 * .pi / Float(segments)
                    let b = Float(j + 1) * 2 * .pi / Float(segments)
                    vertices += [p, p + SIMD2(cos(a), sin(a)) * r, p + SIMD2(cos(b), sin(b)) * r]
                }
            }
            if i > 0 {
                let q = SIMD2(ribbon[(i - 1) * 3], ribbon[(i - 1) * 3 + 1])
                let previousRadius = ribbon[(i - 1) * 3 + 2]
                let delta = p - q, length = simd_length(delta)
                if length > 0 && length.isFinite {
                    let normal = SIMD2(-delta.y, delta.x) / length
                    let a = q + normal * previousRadius, b = q - normal * previousRadius
                    let c = p + normal * r, d = p - normal * r
                    vertices += [a, b, c, c, b, d]
                }
            }
        }
        guard vertices.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { throw InkRenderError.invalidGeometry }
        self.vertices = vertices; self.color = color; self.blend = blend
    }
}
