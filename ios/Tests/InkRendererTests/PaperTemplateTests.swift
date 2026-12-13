import XCTest
import InkRenderer

final class PaperTemplateTests: XCTestCase {
    func testRulingsAndBoundedDots() throws {
        let area = CGRect(x: -500, y: -300, width: 1000, height: 600)
        let plain = PaperTemplate(json: nil)
        XCTAssertNil(plain.mesh(in: area))
        let grid = PaperTemplate(json: #"{"pattern":"grid","spacing":25,"params":{"xnotes_layout_v1":1}}"#)
        XCTAssertEqual(grid.layout, 1)
        XCTAssertFalse(try XCTUnwrap(grid.mesh(in: area)).vertices.isEmpty)
        let dots = PaperTemplate(pattern: "dots", spacing: 1)
        let mesh = try XCTUnwrap(dots.mesh(in: CGRect(x: -1e7, y: -1e7, width: 2e7, height: 2e7)))
        XCTAssertLessThan(mesh.vertices.count, 150*150*6)
        XCTAssertNil(PaperTemplate(pattern: "grid", spacing: .nan).mesh(in: area))
        for layout in [1,2,3,4,5,6,9,10,11,12,13,14,15] {
            let paper = PaperTemplate(pattern:"none",spacing:60,layout:layout)
            let result = try XCTUnwrap(paper.mesh(in:area))
            XCTAssertFalse(result.vertices.isEmpty)
            XCTAssertEqual(result.vertices.count % 3,0)
        }
    }
}
