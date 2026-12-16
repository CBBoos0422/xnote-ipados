import Foundation
import ClassroomMath

public enum MathIssue: Error, Sendable, Equatable { case syntax, domain, limit, variable }

public struct FormulaCalculation: Sendable {
    public let source: String
    public let argument: String
    public var value: String?
    public var insert: String?
    public var variable = false
    public var message: String?

    public static func make(_ source: String, argument: String) -> Self {
        var result = Self(source:source,argument:argument)
        var text = source.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix(#"\plot{"#) else { return result }
        if text.hasSuffix("=") { text.removeLast() }
        guard !text.contains("="), !text.contains("≈"), !text.contains(";") else { return result }
        let matrix = text.hasPrefix(#"\begin{bmatrix}"#)
        do {
            let answer: Double
            if matrix {
                answer = try OfflineMath.determinant(text)
                text = #"\det("# + text + ")"
            } else {
                do { answer = try OfflineMath.evaluate(text) }
                catch MathIssue.variable {
                    result.variable = true
                    guard let x = Double(argument), x.isFinite else { result.message = "math.badX"; return result }
                    answer = try OfflineMath.evaluate(text,x:x)
                    text += "  (x=" + argument + ")"
                }
            }
            let number = OfflineMath.format(answer)
            result.value = number
            result.insert = text + " ≈ " + number
        } catch MathIssue.domain { result.message = "math.domain" }
          catch MathIssue.limit { result.message = "math.limit" }
          catch { result.message = matrix ? "math.matrixHint" : "math.noValue" }
        return result
    }
}

public struct InkReading: Sendable {
    public let strokes: [[CGPoint]]
    public let source: String
}

/// 本地数学内核仅接收数值和有界字符串，不接触会话、文件或网络。
public enum OfflineMath {
    private static func check(_ status: Int32) throws {
        switch status {
        case 0: return
        case 2: throw MathIssue.domain
        case 3: throw MathIssue.limit
        case 4: throw MathIssue.variable
        default: throw MathIssue.syntax
        }
    }

    public static func read(strokes: [[CGPoint]]) throws -> InkReading {
        guard (1...96).contains(strokes.count) else { throw MathIssue.limit }
        var input = [XNInkPoint]()
        for stroke in strokes {
            guard !stroke.isEmpty, stroke.count <= 32768 - input.count else { throw MathIssue.limit }
            for (i,p) in stroke.enumerated() {
                input.append(XNInkPoint(x:Double(p.x), y:Double(p.y), start:i == 0 ? 1 : 0))
            }
        }
        var output = [CChar](repeating:0,count:2049)
        let count = input.count, capacity = output.count
        try check(xn_read_ink(input,count,&output,capacity))
        let source = output.withUnsafeBufferPointer { String(cString:$0.baseAddress!) }
        return InkReading(strokes:strokes,source:source)
    }

    public static func read(strokeJSON: [String]) throws -> InkReading {
        try read(strokes: decode(strokeJSON: strokeJSON))
    }

    public static func decode(strokeJSON: [String]) throws -> [[CGPoint]] {
        guard (1...512).contains(strokeJSON.count) else { throw MathIssue.limit }
        var strokes = [[CGPoint]](), remaining = 32768
        for raw in strokeJSON {
            try Task.checkCancellation()
            guard raw.utf8.count <= 4_194_304 else { throw MathIssue.limit }
            guard let item = try JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
                  item["kind"] as? String == "stroke", let samples = item["samples"] as? [[Any]],
                  !samples.isEmpty else { throw MathIssue.syntax }
            guard samples.count <= remaining else { throw MathIssue.limit }
            remaining -= samples.count
            let points = try samples.map { entry -> CGPoint in
                guard entry.count >= 2, let x = entry[0] as? Double, let y = entry[1] as? Double,
                      x.isFinite, y.isFinite else { throw MathIssue.syntax }
                return CGPoint(x:x,y:y)
            }
            strokes.append(points)
        }
        return strokes
    }

    public static func evaluate(_ source: String, x: Double? = nil) throws -> Double {
        guard !source.utf8.contains(0) else { throw MathIssue.syntax }
        var text = source.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.hasSuffix("=") { text.removeLast() }
        var answer = 0.0
        try check(xn_value(text,x ?? 0,x == nil ? 0 : 1,&answer))
        return answer
    }

    public static func format(_ number: Double) -> String {
        if number == 0 { return "0" }
        return String(format:"%.12g",locale:Locale(identifier:"en_US_POSIX"),number)
    }

    public static func graph(_ source: String, extent: Double = 5, count: Int = 641) throws -> [[Double]] {
        guard !source.utf8.contains(0), source.utf8.count <= 1024, (2...2049).contains(count),
              (0.01...10000).contains(extent) else { throw MathIssue.limit }
        let expressions = source.components(separatedBy:";")
        guard (1...6).contains(expressions.count) else { throw MathIssue.limit }
        return try expressions.map { part in
            var expression = part.trimmingCharacters(in:.whitespacesAndNewlines)
            if expression.hasPrefix("y=") { expression.removeFirst(2) }
            var samples = [Double](repeating:0,count:count)
            try check(xn_plot(expression,-extent,extent,count,&samples))
            return samples
        }
    }

    /// 方阵元素可以是标量表达式。部分选主元避免零主元造成误除。
    public static func determinant(_ source: String) throws -> Double {
        let start = #"\begin{bmatrix}"#, end = #"\end{bmatrix}"#
        guard source.hasPrefix(start), source.hasSuffix(end), source.utf8.count <= 2048 else { throw MathIssue.syntax }
        let rows = String(source.dropFirst(start.count).dropLast(end.count)).components(separatedBy:#"\\"#)
        guard (1...12).contains(rows.count) else { throw MathIssue.limit }
        var values = try rows.map { row -> [Double] in
            let cells = row.components(separatedBy:"&")
            guard cells.count == rows.count else { throw MathIssue.syntax }
            return try cells.map { cell in
                guard !cell.contains("=") else { throw MathIssue.syntax }
                return try evaluate(cell)
            }
        }
        var det = 1.0
        for i in values.indices {
            var pivot = i
            for j in i..<values.count where abs(values[j][i]) > abs(values[pivot][i]) { pivot = j }
            if values[pivot][i] == 0 { return 0 }
            if pivot != i { values.swapAt(i,pivot); det = -det }
            let row = values[i]
            det *= row[i]
            guard det.isFinite else { throw MathIssue.domain }
            for j in (i+1)..<values.count {
                let factor = values[j][i]/row[i]
                for k in (i+1)..<values.count {
                    values[j][k] -= row[k]*factor
                    guard values[j][k].isFinite else { throw MathIssue.domain }
                }
            }
        }
        return det
    }
}
