import Foundation

/// 旧的 \plot{x} 不带范围时继续按 ±5 展示。
public struct PlotRange: Sendable {
    public let extent: Double
    public let expression: String
    public init(_ body: String) throws {
        if body.hasPrefix("@") {
            guard let split = body.firstIndex(of: ":"),
                  let value = Double(body[body.index(after: body.startIndex)..<split]),
                  (0.01...10000).contains(value) else { throw MathIssue.domain }
            extent = value
            expression = String(body[body.index(after: split)...])
        } else {
            extent = 5
            expression = body
        }
    }
}
