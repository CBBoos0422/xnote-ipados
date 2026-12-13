import XCTest
import InkRenderer

final class DraftingTests: XCTestCase {
    func testExplicitShapeSnapAndAmbiguousInk() throws {
        let box: [CGPoint] = [.zero,.init(x:50,y:1),.init(x:100,y:0),.init(x:99,y:50),
                              .init(x:100,y:100),.init(x:50,y:99),.init(x:0,y:100),.init(x:1,y:50),.zero]
        XCTAssertEqual(DraftingMode.snapped(box, minimum:12, snapAngle:true)?.first?.count, 5)
        let oval = DraftingMode.ellipse.paths(from:.zero,to:CGPoint(x:80,y:50),spacing:10,snap:false)[0]
        XCTAssertEqual(DraftingMode.snapped(oval, minimum:12, snapAngle:false)?.first?.count, 97)
        XCTAssertNil(DraftingMode.snapped(oval + oval, minimum:12, snapAngle:true))
        XCTAssertNil(DraftingMode.snapped(Array(box.prefix(5)), minimum:12, snapAngle:true))
        let line: [CGPoint] = [.zero, .init(x:40,y:1), .init(x:100,y:3)]
        XCTAssertEqual(DraftingMode.snapped(line, minimum:12, snapAngle:true)?.first?.last?.y, 0)
        XCTAssertEqual(DraftingMode.protractor.paths(from:.zero,to:line[2],spacing:10,snap:false).count, 3)
    }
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
