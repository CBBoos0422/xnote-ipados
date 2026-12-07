import Foundation

public struct NoteLink: Codable, Sendable, Hashable {
    public let source: String
    public let target: String
    public init(source: String, target: String) { self.source = source; self.target = target }
    public var valid: Bool {
        guard let a = UUID(uuidString: source), let b = UUID(uuidString: target) else { return false }
        return a != b
    }
}

public struct NetworkPoint: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public var valid: Bool { x.isFinite && y.isFinite && abs(x) <= 100_000 && abs(y) <= 100_000 }
}

/// 关系图只投影本地目录，不打开笔记文件。固定节点沿用用户位置，其余布局有界、确定且可取消。
public enum NoteNetworkLayout {
    public static let limit = 100
    public static func positions(ids: [String], links: [NoteLink], fixed: [String: NetworkPoint]) throws -> [String: NetworkPoint] {
        let ordered = ids.sorted()
        guard Set(ordered).count == ordered.count, ordered.count <= limit, fixed.values.allSatisfy(\.valid) else { throw CatalogError.invalidIdentity }
        guard !ordered.isEmpty else { return [:] }
        let indices = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1, $0) })
        let edges = links.compactMap { link -> (Int, Int)? in
            guard let source = indices[link.source], let target = indices[link.target], source != target else { return nil }
            return (source, target)
        }
        let radius = max(120.0, sqrt(Double(ordered.count)) * 65)
        var points = ordered.enumerated().map { index, id in
            fixed[id] ?? NetworkPoint(x: cos(Double(index) * 2 * .pi / Double(ordered.count)) * radius,
                                      y: sin(Double(index) * 2 * .pi / Double(ordered.count)) * radius)
        }
        for iteration in 0..<70 {
            try Task.checkCancellation()
            var forces = [NetworkPoint](repeating: NetworkPoint(x: 0, y: 0), count: points.count)
            for a in points.indices {
                for b in (a + 1)..<points.count {
                    let dx = points[a].x - points[b].x, dy = points[a].y - points[b].y
                    let distance = max(1, hypot(dx, dy)), force = 13_000 / (distance * distance)
                    let fx = distance == 1 && dx == 0 ? force : dx / distance * force
                    let fy = dy / distance * force
                    forces[a].x += fx; forces[a].y += fy; forces[b].x -= fx; forces[b].y -= fy
                }
            }
            for (a, b) in edges {
                let dx = points[b].x - points[a].x, dy = points[b].y - points[a].y
                let distance = max(1, hypot(dx, dy)), force = (distance - 150) * 0.035
                let fx = dx / distance * force, fy = dy / distance * force
                forces[a].x += fx; forces[a].y += fy; forces[b].x -= fx; forces[b].y -= fy
            }
            let step = 7 * (1 - Double(iteration) / 90)
            for i in points.indices where fixed[ordered[i]] == nil {
                let fx = forces[i].x - points[i].x * 0.001, fy = forces[i].y - points[i].y * 0.001
                let length = max(1, hypot(fx, fy))
                points[i].x += fx / length * min(step, length)
                points[i].y += fy / length * min(step, length)
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(ordered, points))
    }
}
