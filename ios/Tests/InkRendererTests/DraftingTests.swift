import XCTest
import InkRenderer

final class DraftingTests: XCTestCase {
    func testSnapAndBounds() throws {
        let end = CGPoint(x: 100, y: 2)
        let line = DraftingMode.ruler.paths(from: .zero, to: end, spacing: 10, snap: true)
        XCTAssertEqual(line.first?.last?.y, 0)
        let axes = DraftingMode.axes.paths(from: .zero, to: end, spacing: 10, snap: false)
        XCTAssertEqual(axes.count, 42)
        for tool in DraftingMode.allCases {
            XCTAssertTrue(tool.paths(from: .zero, to: .zero, spacing: 10, snap: false).isEmpty)
            XCTAssertLessThanOrEqual(tool.paths(from: .zero, to: end, spacing: 0.001, snap: false).count, 256)
        }
    }
}
