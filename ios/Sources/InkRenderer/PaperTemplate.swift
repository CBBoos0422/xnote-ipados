import Foundation
import CoreGraphics

/// 页和无限画布共用内容坐标，缩放时保持格线原点不变。
public struct PaperTemplate: Sendable, Equatable {
    public var pattern: String
    public var spacing: Double
    public var layout: Int
    public init(pattern: String, spacing: Double, layout: Int = 0) {
        self.pattern = pattern; self.spacing = spacing; self.layout = layout
    }
    public init(json: String?) {
        let fields = json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let extra = (fields?["params"] as? [String: Any])?["xnotes_layout_v1"] as? NSNumber
        self.init(pattern: fields?["pattern"] as? String ?? "none", spacing: (fields?["spacing"] as? NSNumber)?.doubleValue ?? 60, layout: extra?.intValue ?? 0)
    }
    public func mesh(in region: CGRect) -> InkMesh? {
        guard pattern != "none" || layout != 0, spacing.isFinite, spacing >= 1,
              region.width > 0, region.height > 0, !region.isInfinite, !region.isNull else { return nil }
        let x = region.minX, y = region.minY, w = region.width, h = region.height
        let right = region.maxX, bottom = region.maxY
        var step = CGFloat(spacing)
        let maxLines: CGFloat = pattern == "dots" ? 140 : 400
        while max(w,h) / step > maxLines { step *= 2 }
        let thickness = max(0.6, step / 42)
        var triangles = [SIMD2<Float>]()
        func rect(_ a: CGFloat, _ b: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
            let p = SIMD2(Float(a),Float(b)), q = SIMD2(Float(a+dx),Float(b))
            let u = SIMD2(Float(a),Float(b+dy)), v = SIMD2(Float(a+dx),Float(b+dy))
            triangles += [p,q,u,u,q,v]
        }
        func vertical(_ a: CGFloat, _ weight: CGFloat = 1) { rect(a, y, thickness*weight, h) }
        func horizontal(_ b: CGFloat, _ weight: CGFloat = 1) { rect(x, b, w, thickness*weight) }
        let firstX = ceil(x / step) * step, firstY = ceil(y / step) * step
        let columns = 0...Int(ceil(w / step)), rows = 0...Int(ceil(h / step))
        if pattern == "grid" {
            for i in columns { vertical(firstX + CGFloat(i)*step) }
        }
        for j in rows {
            let b = firstY + CGFloat(j)*step
            if b > bottom { break }
            if pattern == "dots" {
                let d = thickness * 3
                for i in columns { rect(firstX + CGFloat(i)*step - d/2, b - d/2, d, d) }
            } else if pattern == "grid" || pattern == "lines" {
                if layout == 2 {
                    if b > y+h*0.1 && b < y+h*0.82 { rect(x+w*0.28,b,w*0.72,thickness) }
                } else if layout == 7 || layout == 8 {
                    let lines = layout == 7 ? 4 : 5
                    if j % (lines + 2) < lines { horizontal(b) }
                } else { horizontal(b) }
            }
        }
        switch layout {
        case 1: vertical(region.midX, 4); horizontal(region.midY, 4)
        case 2:
            horizontal(y+h*0.1,2); horizontal(y+h*0.82,2)
            rect(x+w*0.28,y+h*0.1,thickness*2,h*0.72)
        case 3: vertical(region.midX, 2)
        case 4: vertical(x+w/3,2); vertical(right-w/3,2)
        case 5:
            for cut: CGFloat in [0.1, 0.37, 0.75, 0.9] { horizontal(y+h*cut, 2) }
            rect(region.midX,y+h*0.37,thickness*2,h*0.38)
        case 6:
            for i in 1..<7 { vertical(x+w*CGFloat(i)/7, 2) }
            for i in 1..<9 { horizontal(y+h*CGFloat(i)/9, 2) }
        default: break
        }
        guard !triangles.isEmpty else { return nil }
        return InkMesh(vertices: triangles, color: SIMD4(0.78,0.78,0.78,1), blend: .sourceOver)
    }
}
