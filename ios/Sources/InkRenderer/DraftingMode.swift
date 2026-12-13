import Foundation
import CoreGraphics

public enum DraftingMode: String, CaseIterable, Sendable {
    case free, ruler, arrow, rectangle, ellipse, circle, triangle, axes, dashed, dotted

    /// 返回独立的折线，刻度与箭头不通过多余的连接线相连。
    public func paths(from a: CGPoint, to b: CGPoint, spacing: CGFloat, snap: Bool) -> [[CGPoint]] {
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        guard length.isFinite, length > 0, spacing.isFinite, spacing > 0 else { return [] }
        let increment = CGFloat.pi / 12
        let angle = atan2(dy,dx)
        let theta = snap ? (angle/increment).rounded()*increment : angle
        func along(_ distance: CGFloat, _ normal: CGFloat = 0) -> CGPoint {
            CGPoint(x: a.x + distance*cos(theta) - normal*sin(theta), y: a.y + distance*sin(theta) + normal*cos(theta))
        }
        let end = along(length)
        switch self {
        case .free: return []
        case .ruler: return [[a,end]]
        case .arrow:
            let size = min(length/3, spacing/2)
            return [[a,end], [along(length-size,size/2), end, along(length-size,-size/2)]]
        case .rectangle: return [[a,CGPoint(x:b.x,y:a.y),b,CGPoint(x:a.x,y:b.y),a]]
        case .triangle: return [[a,CGPoint(x:a.x,y:b.y),b,a]]
        case .circle, .ellipse:
            let center = self == .circle ? a : CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2)
            let rx = self == .circle ? length : abs(dx)/2
            let ry = self == .circle ? length : abs(dy)/2
            return [(0...96).map { index in
                let t = CGFloat(index) * .pi / 48
                return CGPoint(x: center.x + rx*cos(t), y: center.y + ry*sin(t))
            }]
        case .dashed, .dotted:
            let pitch = max(length/256, spacing / (self == .dashed ? 2 : 4))
            return (0..<min(256,Int(ceil(length/pitch)))).map { i in
                let d = CGFloat(i)*pitch
                return self == .dotted ? [along(d)] : [along(d), along(min(length, d + pitch*0.6))]
            }
        case .axes:
            let radius = max(abs(dx),abs(dy))
            let step = max(spacing,radius/32), tick = min(radius/12, step/8)
            var paths = [[CGPoint(x:a.x-radius,y:a.y),CGPoint(x:a.x+radius,y:a.y)],
                         [CGPoint(x:a.x,y:a.y+radius),CGPoint(x:a.x,y:a.y-radius)]]
            let n = min(32, Int(radius/step))
            for i in -n...n where i != 0 {
                let d = CGFloat(i)*step
                paths.append([CGPoint(x:a.x+d,y:a.y-tick),CGPoint(x:a.x+d,y:a.y+tick)])
                paths.append([CGPoint(x:a.x-tick,y:a.y+d),CGPoint(x:a.x+tick,y:a.y+d)])
            }
            return paths
        }
    }
}
