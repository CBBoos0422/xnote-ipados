import Foundation
import ClassroomMath

/// 结果与原式、上下界一起保存为可编辑的公式文本。有限采样无法保证枚举全部实根。
public struct Calculus: Sendable, Equatable {
    public enum Operation: String, Sendable, CaseIterable { case roots, derivative, integral }
    public let source: String
    public let operation: Operation
    public let lower, upper: String

    public init(source: String, operation: Operation, lower: String, upper: String) {
        self.source = source
        self.operation = operation
        self.lower = lower
        self.upper = upper
    }
    public func calculate() throws -> String? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.utf8.contains(0), !text.contains("≈") else { throw MathIssue.syntax }
        let a = try OfflineMath.evaluate(lower)
        let b = operation == .derivative ? a : try OfflineMath.evaluate(upper)
        func verify(_ code: Int32) throws {
            switch code {
            case 0: break
            case 1: throw MathIssue.syntax
            case 2: throw MathIssue.domain
            default: throw MathIssue.limit
            }
        }
        var result = 0.0
        let left = OfflineMath.format(a), right = OfflineMath.format(b)
        switch operation {
        case .derivative:
            try verify(xn_derivative(text,a,&result))
            return "d/dx (" + text + ") | x=" + left + " ≈ " + OfflineMath.format(result)
        case .integral:
            try verify(xn_integral(text,a,b,&result))
            return "∫_{" + left + "}^{" + right + "} (" + text + ") dx ≈ " + OfflineMath.format(result)
        case .roots:
            guard a < b else { throw MathIssue.domain }
            var roots = [Double](repeating: 0, count: 32)
            var count = 0
            try verify(xn_roots(text,a,b,&roots,32,&count))
            guard count > 0 else { return nil }
            let equation = text.contains("=") ? text : text + "=0"
            return equation + "   x ≈ " + roots.prefix(count).map(OfflineMath.format).joined(separator:", ")
        }
    }
}
