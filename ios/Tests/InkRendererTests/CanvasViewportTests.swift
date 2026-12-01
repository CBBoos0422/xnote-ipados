import XCTest
import CoreGraphics
@testable import InkRenderer

final class CanvasViewportTests: XCTestCase {
    func testPixelClipDuringRotationStaysInsideDrawable() throws {
        let view = CGSize(width: 1200, height: 800), drawable = CGSize(width: 1600, height: 2400)
        let clip = try XCTUnwrap(CanvasViewport.pixelClip(CGRect(x: 0, y: 600, width: 1200, height: 200), view: view, drawable: drawable))
        XCTAssertEqual(clip, CGRect(x: 0, y: 1800, width: 1600, height: 600))
        XCTAssertNil(CanvasViewport.pixelClip(CGRect(x: 1300, y: 0, width: 30, height: 30), view: view, drawable: drawable))
        XCTAssertNil(CanvasViewport.pixelClip(.zero, view: view, drawable: drawable))
        XCTAssertNil(CanvasViewport.pixelClip(.infinite, view: view, drawable: drawable))
        XCTAssertNil(CanvasViewport.pixelClip(CGRect(x: 0, y: 0, width: 100, height: 100), view: .zero, drawable: drawable))
    }
    func testRestoredInfiniteViewportUsesNewWindowCentreWithoutChangingWorldPosition() throws {
        var viewport = try CanvasViewport(page: CGSize(width: 1000, height: 1000), view: CGSize(width: 700, height: 1000), infinite: true)
        try viewport.restore(center: CGPoint(x: -100000, y: 200000), zoom: 2, view: CGSize(width: 1000, height: 700))
        XCTAssertEqual(viewport.pagePoint(CGPoint(x: 500, y: 350)), CGPoint(x: -100000, y: 200000))
        XCTAssertEqual(viewport.scale, 2)
        let before = viewport.offset
        XCTAssertThrowsError(try viewport.restore(center: .zero, zoom: .nan, view: CGSize(width: 1000, height: 700)))
        XCTAssertEqual(viewport.offset, before)
    }
    func testInfiniteCanvasAllowsNegativeAndLargeCoordinatesAcrossZoom() throws {
        var viewport = try CanvasViewport(page: CGSize(width: 1000, height: 1000), view: CGSize(width: 800, height: 600), infinite: true)
        XCTAssertEqual(viewport.pagePoint(CGPoint(x: 400, y: 300)), .zero)
        try viewport.pan(by: CGPoint(x: 100000, y: -200000))
        let anchor = CGPoint(x: 200, y: 300), before = viewport.pagePoint(CGPoint(x: 200, y: 300))
        try viewport.zoom(by: 4, at: anchor)
        XCTAssertEqual(viewport.pagePoint(anchor).x, before.x, accuracy: 1e-9)
        XCTAssertEqual(viewport.pagePoint(anchor).y, before.y, accuracy: 1e-9)
        let point = CGPoint(x: -100000, y: 200000)
        XCTAssertEqual(viewport.pagePoint(viewport.viewPoint(point)).x, point.x, accuracy: 1e-9)
        XCTAssertEqual(viewport.pagePoint(viewport.viewPoint(point)).y, point.y, accuracy: 1e-9)
    }
    func testPinchKeepsAnchorAndRoundTripAfterPan() throws {
        var viewport = try CanvasViewport(page: CGSize(width: 2480, height: 3508), view: CGSize(width: 1000, height: 700))
        let anchor = CGPoint(x: 123, y: 456), original = viewport.pagePoint(CGPoint(x: 123, y: 456))
        try viewport.zoom(by: 2, at: anchor)
        XCTAssertEqual(viewport.pagePoint(anchor).x, original.x, accuracy: 1e-9)
        XCTAssertEqual(viewport.pagePoint(anchor).y, original.y, accuracy: 1e-9)
        try viewport.pan(by: CGPoint(x: -90, y: 77))
        let page = CGPoint(x: 500, y: 600), roundTrip = viewport.pagePoint(viewport.viewPoint(CGPoint(x: 500, y: 600)))
        XCTAssertEqual(roundTrip.x, page.x, accuracy: 1e-9)
        XCTAssertEqual(roundTrip.y, page.y, accuracy: 1e-9)
    }
    func testZoomBoundsAndInvalidInputDoNotCorruptViewport() throws {
        var viewport = try CanvasViewport(page: CGSize(width: 800, height: 1000), view: CGSize(width: 800, height: 1000))
        try viewport.zoom(by: 1000, at: .zero); XCTAssertEqual(viewport.scale, 8)
        try viewport.zoom(by: 0.000001, at: .zero); XCTAssertEqual(viewport.scale, 0.25)
        let offset = viewport.offset
        XCTAssertThrowsError(try viewport.pan(by: CGPoint(x: Double.infinity, y: 0)))
        XCTAssertThrowsError(try viewport.zoom(by: .nan, at: .zero))
        XCTAssertEqual(viewport.offset, offset)
        XCTAssertEqual(viewport.scale, 0.25)
    }
}
