import XCTest
import InkRenderer

final class OfflineMathTests: XCTestCase {
    func testCalculusCanBeInsertedAndRendered() throws {
        let cases: [(Calculus.Operation, String, String, String, Double)] = [
            (.roots, "2x+1=5", "-3", "3", 2),
            (.derivative, "x^2", "3", "", 6),
            (.integral, "sin(x)", "0", "π", 2)
        ]
        for (op, source, a, b, expected) in cases {
            let output = try XCTUnwrap(Calculus(source:source, operation:op, lower:a, upper:b).calculate())
            let number = try XCTUnwrap(output.components(separatedBy:" ≈ ").last.flatMap { Double($0) })
            XCTAssertEqual(number, expected, accuracy: 1e-7)
            _ = try MathExpression.render(output)
        }
        XCTAssertNil(try Calculus(source:"x^2+1", operation:.roots, lower:"-5", upper:"5").calculate())
        XCTAssertThrowsError(try Calculus(source:"abs(x)",operation:.derivative,lower:"0",upper:"1").calculate())
    }
    func testCorrectionSubstitutionAndResultInsertion() throws {
        let result = FormulaCalculation.make("1+1=",argument:"1")
        XCTAssertEqual(result.insert,"1+1 ≈ 2")
        XCTAssertNil(FormulaCalculation.make(try XCTUnwrap(result.insert),argument:"1").insert)
        let substituted = FormulaCalculation.make("2x+1",argument:"-12")
        XCTAssertTrue(substituted.variable)
        XCTAssertEqual(substituted.value,"-23")
        XCTAssertNotNil(try MathExpression.render(try XCTUnwrap(substituted.insert)))
        let determinant = FormulaCalculation.make(#"\begin{bmatrix}1&2\\3&4\end{bmatrix}"#,argument:"")
        XCTAssertEqual(determinant.value,"-2")
        XCTAssertNotNil(try MathExpression.render(try XCTUnwrap(determinant.insert)))
        XCTAssertNil(FormulaCalculation.make("2x",argument:"").insert)
        XCTAssertNil(FormulaCalculation.make("x",argument:"inf").insert)
        XCTAssertNil(FormulaCalculation.make("x=1",argument:"2").insert)
        XCTAssertNil(FormulaCalculation.make("1+?",argument:"1").insert)
    }
    func testLassoJSONAndTemplateRecognition() throws {
        let lines = [[355,410,360,590],[510,500,661,495],[590,425,587,570],[817,407,812,595]]
        let input = lines.map { p in
            #"{"kind":"stroke","samples":[[\#(p[0]),\#(p[1]),0.5],[\#(p[2]),\#(p[3]),0.7]]}"#
        }
        let reading = try OfflineMath.read(strokeJSON:input)
        XCTAssertEqual(reading.source,"1+1")
        XCTAssertEqual(try OfflineMath.evaluate(reading.source),2)
        XCTAssertEqual(reading.strokes.count,4)
        XCTAssertThrowsError(try OfflineMath.read(strokeJSON:[#"{"kind":"text","samples":[]}"#]))
        XCTAssertThrowsError(try OfflineMath.read(strokes:Array(repeating:[.zero],count:97)))
        XCTAssertThrowsError(try OfflineMath.read(strokes:[[CGPoint(x:Double.infinity,y:0)]]))
    }
    func testRealDomainAndPrecedence() throws {
        XCTAssertEqual(try OfflineMath.evaluate(#"\frac{2^3}{\sqrt{4}}+sin(π/2)="#),5,accuracy:1e-9)
        XCTAssertEqual(try OfflineMath.evaluate("-2^2+2x",x:3),2)
        XCTAssertEqual(OfflineMath.format(2),"2")
        XCTAssertThrowsError(try OfflineMath.evaluate("x+1")) { XCTAssertEqual($0 as? MathIssue,.variable) }
        XCTAssertThrowsError(try OfflineMath.evaluate("1/0")) { XCTAssertEqual($0 as? MathIssue,.domain) }
        for raw in ["5\u{0}+1","x=5",#"\input{123}"#,"(1","1.2.3",String(repeating:"-",count:120)+"2"] {
            XCTAssertThrowsError(try OfflineMath.evaluate(raw))
        }
    }
    func testPlotIsEditableSourceAndBreaksAtUndefinedPoints() throws {
        let data = try OfflineMath.graph("y=x^2;1/x",count:5)
        XCTAssertEqual(data[0],[25,6.25,0,6.25,25])
        XCTAssertTrue(data[1][2].isNaN)
        let graph = try MathExpression.render(#"\plot{x^2;sin(x);1/x}"#)
        XCTAssertGreaterThan(graph.height,700)
        XCTAssertGreaterThan(try MathExpression.render(#"\plot{@20:x;x^2;x^3;1;2;3}"#).height, 700)
        XCTAssertGreaterThan(try MathExpression.render("\\text{课堂 #1\nUnit_2}").height, 100)
        for bad in [#"\plot{}"#,#"\plot{1/0}"#,#"\plot{1;2;3;4;5;6;7}"#,#"\plot{@0:x}"#,#"\plot{\plot{x}}"#] {
            XCTAssertThrowsError(try MathExpression.render(bad))
        }
    }
    func testNumericMatrix() throws {
        XCTAssertEqual(try OfflineMath.determinant(#"\begin{bmatrix}0&2\\3&1\end{bmatrix}"#),-6)
        XCTAssertEqual(try OfflineMath.determinant(#"\begin{bmatrix}2&4\\1&2\end{bmatrix}"#),0)
        XCTAssertThrowsError(try OfflineMath.determinant(#"\begin{bmatrix}2&4\\1\end{bmatrix}"#))
        XCTAssertThrowsError(try OfflineMath.determinant(#"\begin{bmatrix}1/0\end{bmatrix}"#))
    }
}
