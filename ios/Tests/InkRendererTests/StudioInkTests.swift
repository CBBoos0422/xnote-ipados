import XCTest
import InkRenderer

final class StudioInkTests: XCTestCase {
    func testConnectorAndFill() throws {
        let last = CGPoint(x: 120, y: 90)
        let path = try XCTUnwrap(DraftingMode.connector.paths(from: .zero, to: last, spacing: 10, snap: false).first)
        XCTAssertTrue(path.contains(last))
        XCTAssertEqual(path[1], CGPoint(x: 60, y: 0))
        let tape = try XCTUnwrap(DraftingMode.tape.paths(from: .zero, to: last, spacing: 10, snap: false).first)
        let ribbon: [Float] = tape.flatMap { [Float($0.x),Float($0.y),1] }
        let solid = try StudioInk.filled(ribbon, color: .one)
        XCTAssertEqual(solid.vertices.count, try InkMesh(ribbon: ribbon, color: .one).vertices.count + 6)
    }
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
