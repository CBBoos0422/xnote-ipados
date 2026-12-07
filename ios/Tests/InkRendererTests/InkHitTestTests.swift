import XCTest
import InkRenderer

final class InkHitTestTests: XCTestCase {
    func testFastSweepHitsBetweenInputSamples() {
        XCTAssertTrue(InkHitTest.swept(ribbon: [0, -5, 1, 0, 5, 1], from: SIMD2(-20, 0), to: SIMD2(20, 0), radius: 1))
        XCTAssertFalse(InkHitTest.swept(ribbon: [0, -5, 1, 0, 5, 1], from: SIMD2(-20, 8), to: SIMD2(20, 8), radius: 1))
    }
    func testPointContactAndVaryingWidthUseActualLocalRadius() {
        XCTAssertTrue(InkHitTest.swept(ribbon: [0, 0, 2], from: SIMD2(3, 0), to: SIMD2(3, 0), radius: 1))
        XCTAssertFalse(InkHitTest.swept(ribbon: [0, 0, 1, 10, 0, 10], from: SIMD2(1, 6), to: SIMD2(1, 6), radius: 0))
        XCTAssertTrue(InkHitTest.swept(ribbon: [0, 0, 1, 10, 0, 10], from: SIMD2(10, 9), to: SIMD2(10, 9), radius: 0))
    }
}
