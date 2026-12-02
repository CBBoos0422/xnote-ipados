import XCTest
@testable import PencilInput

final class PencilInputTests: XCTestCase {
    func testSystemToolActionsAndManualSelectionHistory() {
        var state = PencilInteractionState()
        XCTAssertEqual(state.request(.switchPrevious), [])
        state.select(.highlighter)
        XCTAssertEqual(state.request(.switchEraser), [.tool(.eraser)])
        XCTAssertEqual(state.request(.switchEraser), [.tool(.highlighter)])
        XCTAssertEqual(state.request(.switchPrevious), [.tool(.eraser)])
        XCTAssertEqual(state.request(.ignore), [])
        XCTAssertEqual(state.tool, .eraser)
    }
    func testDoubleTapWaitsForLiftAndPreservesTwoToggleOrder() {
        var state = PencilInteractionState(); let id = UUID()
        state.begin(id)
        XCTAssertFalse(state.allowsFingerGestures)
        XCTAssertEqual(state.request(.switchEraser), [])
        XCTAssertEqual(state.request(.switchEraser), [])
        XCTAssertEqual(state.tool, .pen)
        XCTAssertEqual(state.finish(UUID(), cancelled: false), [])
        XCTAssertFalse(state.allowsFingerGestures)
        XCTAssertEqual(state.finish(id, cancelled: false), [.tool(.eraser), .tool(.pen)])
        XCTAssertTrue(state.allowsFingerGestures)
        XCTAssertEqual(state.finish(id, cancelled: false), [])
    }
    func testCancellationAndInvalidationDiscardPendingPaletteAndToolActions() {
        var state = PencilInteractionState(); let id = UUID()
        state.begin(id)
        _ = state.request(.showPalette(.colors)); _ = state.request(.switchEraser)
        XCTAssertEqual(state.finish(id, cancelled: true), [])
        XCTAssertEqual(state.tool, .pen)
        state.begin(id); _ = state.request(.switchPrevious); state.invalidate()
        XCTAssertTrue(state.allowsFingerGestures)
        XCTAssertEqual(state.finish(id, cancelled: false), [])
    }
    func testExplicitSelectionSupersedesDeferredAction() {
        var state = PencilInteractionState(); let id = UUID()
        state.begin(id); _ = state.request(.switchEraser)
        state.select(.lasso)
        XCTAssertEqual(state.finish(id, cancelled: false), [])
        XCTAssertEqual(state.tool, .lasso)
    }
    func testPaletteOnlyOnRequestOrNormalLift() {
        var state = PencilInteractionState(); let id = UUID()
        XCTAssertEqual(state.request(.showPalette(.colors)), [.togglePalette(.colors)])
        state.begin(id); _ = state.request(.showPalette(.attributes))
        XCTAssertEqual(state.finish(id, cancelled: false), [.togglePalette(.attributes)])
    }
    func testFreshSamplesRejectDuplicatesOutOfOrderAndNonfiniteTimes() {
        XCTAssertEqual(PencilSamples.freshIndices([1, 2, 2, 1.5, .nan, .infinity, 3], after: 1), [1, 6])
        XCTAssertEqual(PencilSamples.freshIndices([1, 2], after: -.infinity), [0, 1])
    }
    func testPredictionsDoNotAdvanceActualCursor() {
        let actual = [1.0, 2.0]
        XCTAssertEqual(PencilSamples.freshIndices([3, 4], after: actual.last!), [0, 1])
        XCTAssertEqual(PencilSamples.freshIndices([2, 2.5, 3], after: actual.last!), [1, 2])
    }
    func testPressureNormalizationDoesNotPublishNonfiniteValues() {
        XCTAssertEqual(PencilSamples.pressure(force: 2, maximum: 4), 0.5)
        XCTAssertEqual(PencilSamples.pressure(force: -1, maximum: 4), 0)
        XCTAssertEqual(PencilSamples.pressure(force: 9, maximum: 4), 1)
        for maximum in [0.0, -1, .nan, .infinity] {
            XCTAssertEqual(PencilSamples.pressure(force: 1, maximum: maximum), 0.5)
        }
        XCTAssertEqual(PencilSamples.pressure(force: .nan, maximum: 4), 0.5)
    }
}
