import simd

public enum InkHitTest {
    /// 套索选择完整笔画：检查内部点与边界相交，长线段不会从顶点间穿过而漏选。
    public static func lasso(ribbon: [Float], polygon: [SIMD2<Float>]) -> Bool {
        guard polygon.count >= 3, polygon.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              ribbon.count >= 3, ribbon.count % 3 == 0, ribbon.allSatisfy(\.isFinite) else { return false }
        for edge in polygon.indices {
            if swept(ribbon: ribbon, from: polygon[edge], to: polygon[(edge + 1) % polygon.count], radius: 0) { return true }
        }
        let x = Double(ribbon[0]), y = Double(ribbon[1])
        var inside = false
        for edge in polygon.indices {
            let a = polygon[edge], b = polygon[(edge + 1) % polygon.count]
            if (Double(a.y) > y) != (Double(b.y) > y),
               x < (Double(b.x) - Double(a.x)) * (y - Double(a.y)) / (Double(b.y) - Double(a.y)) + Double(a.x) { inside.toggle() }
        }
        return inside
    }
    /// 连续圆形橡皮扫过变宽笔迹。检查整个移动线段，避免快速移动时从两次采样之间漏过笔画。
    public static func swept(ribbon: [Float], from start: SIMD2<Float>, to end: SIMD2<Float>, radius: Float) -> Bool {
        guard ribbon.count >= 3, ribbon.count % 3 == 0, ribbon.allSatisfy(\.isFinite),
              stride(from: 2, to: ribbon.count, by: 3).allSatisfy({ ribbon[$0] >= 0 }), radius.isFinite, radius >= 0,
              start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return false }
        let a = SIMD2<Double>(Double(start.x), Double(start.y))
        let b = SIMD2<Double>(Double(end.x), Double(end.y)), direction = b - a
        let length = simd_length_squared(direction)
        for index in stride(from: 0, to: ribbon.count, by: 3) {
            let previous = max(0, index - 3)
            let p = SIMD2<Double>(Double(ribbon[previous]), Double(ribbon[previous + 1]))
            let q = SIMD2<Double>(Double(ribbon[index]), Double(ribbon[index + 1]))
            let r0 = Double(ribbon[previous + 2]) + Double(radius)
            let dr = Double(ribbon[index + 2] - ribbon[previous + 2])
            let delta = q - p
            let u0 = length > 0 ? simd_dot(p - a, direction) / length : 0
            let du = length > 0 ? simd_dot(delta, direction) / length : 0
            var divisions = [0.0, 1.0]
            if du != 0 {
                for boundary in [0.0, 1.0] {
                    let t = (boundary - u0) / du
                    if t > 0 && t < 1 { divisions.append(t) }
                }
            }
            divisions.sort()
            for interval in 1..<divisions.count {
                let low = divisions[interval - 1], high = divisions[interval]
                let projection = u0 + du * (low + high) / 2
                let origin: SIMD2<Double>, slope: SIMD2<Double>
                if projection <= 0 { origin = p - a; slope = delta }
                else if projection >= 1 { origin = p - b; slope = delta }
                else { origin = p - a - direction * u0; slope = delta - direction * du }
                // 在线段投影的每个区间内，距离平方减半径平方是二次函数；检查端点及内部极小值。
                let aa = simd_dot(slope, slope) - dr * dr
                let bb = 2 * (simd_dot(origin, slope) - r0 * dr)
                let cc = simd_dot(origin, origin) - r0 * r0
                func value(_ t: Double) -> Double { (aa * t + bb) * t + cc }
                if value(low) <= 0 || value(high) <= 0 { return true }
                if aa > 0 {
                    let t = -bb / (2 * aa)
                    if t > low && t < high && value(t) <= 0 { return true }
                }
            }
        }
        return false
    }
}
