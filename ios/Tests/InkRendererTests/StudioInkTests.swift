import XCTest
import InkRenderer

final class StudioInkTests: XCTestCase {
    func testGraphiteAndDashes() throws {
        let nib = StudioInk.pencil(altitude: .pi / 2)
        let side = StudioInk.pencil(altitude: .pi / 12)
        XCTAssertGreaterThan(side.width, nib.width)
        XCTAssertLessThan(side.alpha, nib.alpha)
        let mesh = try StudioInk.dashed([0,0,1, 3,0,1, 21,0,1], length: 5, gap: 5, color: .one)
        XCTAssertFalse(mesh.vertices.isEmpty)
        XCTAssertFalse(mesh.vertices.contains { $0.x > 6 && $0.x < 9 })
        XCTAssertTrue(mesh.vertices.contains { $0.x > 20 })
        XCTAssertThrowsError(try StudioInk.dashed([0,0,2], length: 0, gap: 1, color: .one))
    }
}
