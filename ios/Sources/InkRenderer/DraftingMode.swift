import Foundation
import CoreGraphics

public enum DraftingMode: String, CaseIterable, Sendable {
    case free, shape, ruler, protractor, arrow, rectangle, ellipse, circle, triangle, axes, dashed, dotted, laser, connector, tape

    /// 只在显式选用形状吸附时调用。多次折返或轮廓不明确时，保留原来的自由笔迹。
    public static func snapped(_ points: [CGPoint], minimum: CGFloat, snapAngle: Bool) -> [[CGPoint]]? {
        guard points.count >= 3, points.count <= 4096, let a = points.first, let b = points.last,
              minimum.isFinite, minimum > 0 else { return nil }
        var left = a.x, right = a.x, top = a.y, bottom = a.y, length: CGFloat = 0
        var prev = a
        for p in points {
            left = min(p.x,left); right = max(p.x,right); top = min(p.y,top); bottom = max(p.y,bottom)
            length += hypot(p.x-prev.x,p.y-prev.y)
            prev = p
        }
        let width = right-left, height = bottom-top, dx = b.x-a.x, dy = b.y-a.y
        let distance = hypot(dx,dy)
        guard length.isFinite, max(width,height) >= minimum else { return nil }
        if distance >= minimum, length <= distance * 1.15,
           points.allSatisfy({ abs(($0.x-a.x)*dy - ($0.y-a.y)*dx) <= 0.055 * distance * distance }) {
            return ruler.paths(from:a,to:b,spacing:minimum,snap:snapAngle)
        }
        guard points.count >= 8, min(width,height) >= minimum, distance <= 0.2 * max(width,height),
              length >= (width+height)*1.3, length <= (width+height)*2.3 else { return nil }
        let low = CGPoint(x:left,y:top), high = CGPoint(x:right,y:bottom)
        let normalized = points.map { CGPoint(x: 2*($0.x-left)/width-1, y: 2*($0.y-top)/height-1) }
        let corners = Set(normalized.compactMap { p -> Int? in
            guard abs(p.x) > 0.8 && abs(p.y) > 0.8 else { return nil }
            return (p.x > 0 ? 2 : 0) + (p.y > 0 ? 1 : 0)
        })
        if corners.count == 4 && normalized.allSatisfy({ max(abs($0.x),abs($0.y)) > 0.80 }) {
            return rectangle.paths(from:low,to:high,spacing:minimum,snap:false)
        }
        guard normalized.allSatisfy({ abs(hypot($0.x,$0.y)-1) < 0.18 }) else { return nil }
        let sectors = Set(normalized.map { Int(floor((atan2($0.y,$0.x) + .pi) * 4 / .pi)) % 8 })
        guard sectors.count == 8 else { return nil }
        if abs(width-height) < max(width,height)*0.1 {
            let c = CGPoint(x:left+width/2,y:top+height/2)
            return circle.paths(from:c,to:CGPoint(x:c.x+(width+height)/4,y:c.y),spacing:minimum,snap:false)
        }
        return ellipse.paths(from:low,to:high,spacing:minimum,snap:false)
    }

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
        case .free, .shape, .laser: return []
        case .protractor:
            let arcRadius = min(length * 0.8, spacing*2)
            let arc = (0...48).map { index -> CGPoint in
                let t = theta * CGFloat(index) / 48
                return CGPoint(x:a.x+arcRadius*cos(t),y:a.y+arcRadius*sin(t))
            }
            return [[a,end], [a,CGPoint(x:a.x+length,y:a.y)], arc]
        case .ruler: return [[a,end]]
        case .arrow:
            let size = min(length/3, spacing/2)
            return [[a,end], [along(length-size,size/2), end, along(length-size,-size/2)]]
        case .connector:
            let mid = (a.x + b.x) / 2
            let tip = abs(dx) < spacing/4 ? CGPoint(x:b.x,y:a.y) : CGPoint(x:mid,y:b.y)
            let start = abs(dx) < spacing/4 ? [a,tip] : [a,CGPoint(x:mid,y:a.y),tip]
            guard let head = DraftingMode.arrow.paths(from:tip,to:b,spacing:spacing,snap:false).last else { return [[a,b]] }
            return [start + [b, head[0], b, head[2]]]
        case .tape, .rectangle: return [[a,CGPoint(x:b.x,y:a.y),b,CGPoint(x:a.x,y:b.y),a]]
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
