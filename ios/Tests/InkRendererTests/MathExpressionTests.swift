import XCTest
import InkRenderer

final class MathExpressionTests: XCTestCase {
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
