import XCTest
import simd
@testable import InkRenderer

final class LassoTests: XCTestCase {
    private let polygon: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(100, 0), SIMD2(100, 100), SIMD2(0, 100)]
    func testInsideCrossingAndOutsideStrokes() {
        XCTAssertTrue(InkHitTest.lasso(ribbon: [10, 20, 2, 30, 40, 3], polygon: polygon))
        XCTAssertTrue(InkHitTest.lasso(ribbon: [-200, 50, 2, 200, 50, 2], polygon: polygon))
        XCTAssertFalse(InkHitTest.lasso(ribbon: [-200, -50, 2, 200, -50, 2], polygon: polygon))
        XCTAssertTrue(InkHitTest.lasso(ribbon: [-1, 50, 2], polygon: polygon))
    }
    func testInvalidAndNegativeCoordinateSelection() {
        XCTAssertFalse(InkHitTest.lasso(ribbon: [0, 0, 2], polygon: [.zero, SIMD2(20, 20)]))
        XCTAssertFalse(InkHitTest.lasso(ribbon: [Float.nan, 0, 2], polygon: polygon))
        let offset = SIMD2<Float>(-100000, 200000)
        XCTAssertTrue(InkHitTest.lasso(ribbon: [-99990, 200020, 2], polygon: polygon.map { $0 + offset }))
    }
}
