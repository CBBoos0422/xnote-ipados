import XCTest
import InkRenderer

final class StudioInkTests: XCTestCase {
    func testRecognitionRasterIsBoundedAndKeepsMathSigns() throws {
        let image = try InkRecognition.raster([[.zero, CGPoint(x:1_000_000,y:300)],[CGPoint(x:1,y:2)]])
        XCTAssertLessThanOrEqual(image.width, 2000)
        XCTAssertLessThanOrEqual(image.height, 1280)
        XCTAssertThrowsError(try InkRecognition.raster([]))
        XCTAssertEqual(InkRecognition.normalizeMath("（x²−2）÷3＝4"), "(x^2-2)/3=4")
    }
    func testLensMapsPageCoordinatesAndStopsAtPageBottom() throws {
        let page = CGSize(width: 1000, height: 1200)
        let view = CGSize(width: 600, height: 200)
        var lens = WritingLens(page: page, line: 50, anchor: CGPoint(x: 50, y: 100))
        var viewport = try CanvasViewport(page: page, view: view)
        try viewport.focus(lens.rect(view: view), in: view)
        XCTAssertEqual(viewport.pagePoint(.zero), CGPoint(x: 50, y: 50))
        lens.advance(after: CGPoint(x: 349, y: 80), view: view)
        XCTAssertGreaterThan(lens.origin.x, 50)
        for _ in 0..<5 where lens.origin.y == 50 {
            lens.advance(after: CGPoint(x: lens.rect(view: view).maxX, y: 80), view: view)
        }
        XCTAssertEqual(lens.origin, CGPoint(x: 50, y: 100))
        lens.place(CGPoint(x: 50, y: 1199))
        lens.newline()
        XCTAssertTrue(lens.atBottom)
        XCTAssertEqual(lens.rect(view: view).maxY, page.height)
    }
    func testConnectorAndFill() throws {
        let last = CGPoint(x: 120, y: 90)
        let path = try XCTUnwrap(DraftingMode.connector.paths(from: .zero, to: last, spacing: 10, snap: false).first)
        XCTAssertTrue(path.contains(last))
        XCTAssertEqual(path[1], CGPoint(x: 60, y: 0))
        let tape = try XCTUnwrap(DraftingMode.tape.paths(from: .zero, to: last, spacing: 10, snap: false).first)
        let ribbon: [Float] = tape.flatMap { [Float($0.x),Float($0.y),1] }
        let solid = try StudioInk.filled(ribbon, color: .one)
        XCTAssertTrue(StudioInk.encloses(ribbon, point: CGPoint(x: 40, y: 40)))
        XCTAssertFalse(StudioInk.encloses([0,0,1,0,100,1,100,100,1,0,0,1],point: CGPoint(x:90,y:5)))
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
