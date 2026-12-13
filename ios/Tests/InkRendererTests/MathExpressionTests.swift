import XCTest
import InkRenderer

final class MathExpressionTests: XCTestCase {
    func testKeyboardInsertsAtCaretAndWrapsSelection() throws {
        let wrapped = try XCTUnwrap(MathExpression.insert(#"\frac{}{}"#,into:"𝑥+1",selection:NSRange(location:0,length:2)))
        XCTAssertEqual(wrapped.source,#"\frac{𝑥}{}+1"#)
        let filled = try XCTUnwrap(MathExpression.insert("β",into:wrapped.source,selection:NSRange(location:wrapped.caret,length:0)))
        XCTAssertEqual(filled.source,#"\frac{𝑥}{β}+1"#)
        XCTAssertNil(MathExpression.insert("π",into:"𝑥",selection:NSRange(location:1,length:0)))
        XCTAssertNil(MathExpression.insert("π",into:"x",selection:NSRange(location:NSNotFound,length:0)))
        XCTAssertNil(MathExpression.insert("π",into:"x",selection:NSRange(location:0,length:Int.max)))
    }
    func testTypesetting() throws {
        let simple = try MathExpression.render("x")
        let fraction = try MathExpression.render(#"\frac{x^{2}}{\sqrt{y}}"#)
        XCTAssertGreaterThan(fraction.height, simple.height)
        let matrix = try MathExpression.render(#"\begin{bmatrix}a&b\\c&d\end{bmatrix}"#)
        XCTAssertGreaterThan(matrix.height, simple.height)
        for invalid in ["", "x}", "^", #"\frac{1}"#, #"\begin{bmatrix}a&b\\c\end{bmatrix}"#, #"\input{x}"#, String(repeating: "{", count: 80)] {
            XCTAssertThrowsError(try MathExpression.render(invalid))
        }
    }
}
