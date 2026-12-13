import XCTest
import InkRenderer

final class InkPresentationTests: XCTestCase {
    func testPredictionDoesNotMutateConfirmedRibbon() throws {
        let mesh = try InkMesh(ribbon:[1,2,3],color:SIMD4(1,1,0,0.5),blend:.multiply)
        let preview = try mesh.extending(with:[1,2,3,5,5,3])
        XCTAssertEqual(mesh.vertices.count,72)
        XCTAssertEqual(preview.blend,.multiply)
        XCTAssertEqual(Array(preview.vertices.prefix(72)),mesh.vertices)
        XCTAssertGreaterThan(preview.vertices.count,mesh.vertices.count)
    }
    func testContinuousInkThroughFrameHandoff() throws {
        var state = InkPresentationState()
        let mesh = try InkMesh(ribbon: [1, 2, 3], color: SIMD4(0, 0, 0, 1))
        state.commit(mesh, token: "a", revision: 1, layer: "front")
        state.commit(mesh, token: "b", revision: 2, layer: "front")
        state.request(tokens: ["a", "b"], revision: 2)
        for rendered in [0, 0, 1, 1, 2] {
            state.publish(revision: Int64(rendered))
            XCTAssertEqual(rendered + state.meshes(in: "front").count, 2)
            XCTAssertTrue(state.meshes(in: "back").isEmpty)
        }
        state.commit(mesh, token: "c", revision: 3, layer: "back")
        state.request(tokens: ["a", "b"], revision: 4)
        XCTAssertTrue(state.meshes(in: "back").isEmpty)
    }
}
