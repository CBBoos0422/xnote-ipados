/// 只保留正式帧尚未接管的实采笔迹。多笔可在同一帧交接，顺序与提交顺序一致。
public struct InkPresentationState: Sendable {
    private struct Entry: Sendable {
        let token: String
        let revision: Int64
        let layer: String
        let mesh: InkMesh
    }
    private var waiting: [Entry] = []
    public init() {}

    public mutating func commit(_ mesh: InkMesh, token: String, revision: Int64, layer: String) {
        waiting.append(Entry(token: token, revision: revision, layer: layer, mesh: mesh))
    }

    public mutating func request(tokens: Set<String>, revision: Int64) {
        // 撤销或擦除可以先于后台生成的那一帧到达。
        waiting.removeAll { $0.revision <= revision && !tokens.contains($0.token) }
    }

    public mutating func publish(revision: Int64) {
        waiting.removeAll { $0.revision <= revision }
    }

    public func meshes(in layer: String) -> [InkMesh] {
        waiting.compactMap { $0.layer == layer ? $0.mesh : nil }
    }
}
