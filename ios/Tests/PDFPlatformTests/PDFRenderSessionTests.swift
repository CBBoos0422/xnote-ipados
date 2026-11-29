import XCTest
import PDFKit
import CoreGraphics
import LocalStorage
@testable import PDFPlatform

@MainActor
final class PDFRenderSessionTests: XCTestCase {
    private func fixture(rotation: Int = 0) throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.pdf")
        var media = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &media, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 40, y: 60, width: 50, height: 70))
            context.endPDFPage()
        }
        context.closePDF()
        let pdf = try XCTUnwrap(PDFDocument(url: source))
        for index in 0..<2 {
            let page = try XCTUnwrap(pdf.page(at: index))
            page.setBounds(CGRect(x: 20, y: 30, width: 200, height: 300), for: .cropBox)
            page.rotation = rotation
            let annotation = PDFAnnotation(bounds: CGRect(x: 150, y: 180, width: 40, height: 40), forType: .square, withProperties: nil)
            annotation.color = .red; annotation.interiorColor = .red
            page.addAnnotation(annotation)
        }
        XCTAssertTrue(pdf.write(to: source))
        return (root, source)
    }

    func testBackgroundPreviewRetainsSourceAnnotationsAndRotationCoordinates() async throws {
        for rotation in [0, 90, 180, 270] {
            let (root, source) = try fixture(rotation: rotation)
            defer { try? FileManager.default.removeItem(at: root) }
            let original = try Data(contentsOf: source)
            let store = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
            let id = try await store.admit(source: source)
            let session = try await PDFRenderSession.open(store: store, id: id)
            let raster = try await session.preview(page: 0, width: 300, height: 300)
            let expected: CGPoint
            switch rotation {
            case 90: expected = CGPoint(x: 70, y: 40)
            case 180: expected = CGPoint(x: 160, y: 70)
            case 270: expected = CGPoint(x: 230, y: 160)
            default: expected = CGPoint(x: 40, y: 230)
            }
            let point = CGPoint(x: 60, y: 100).applying(raster.geometry.pageToDisplay)
            XCTAssertEqual(point.x, expected.x, accuracy: 0.001)
            XCTAssertEqual(point.y, expected.y, accuracy: 0.001)
            let back = point.applying(raster.geometry.displayToPage)
            XCTAssertEqual(back.x, 60, accuracy: 0.001); XCTAssertEqual(back.y, 100, accuracy: 0.001)
            let onMain = await session.lastRenderOnMainThread
            XCTAssertFalse(onMain)
            let pixels = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            pixels.draw(raster.image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
            let values = UnsafeBufferPointer(start: pixels.data!.assumingMemoryBound(to: UInt8.self), count: 128 * 128 * 4)
            let red = stride(from: 0, to: values.count, by: 4).filter { values[$0] > 200 && values[$0 + 1] < 80 && values[$0 + 2] < 80 }
            XCTAssertGreaterThan(red.count, 10, "Source PDF annotation was not rendered")
            try await session.close()
            XCTAssertEqual(try Data(contentsOf: source), original)
            let removed = try await store.collect()
            XCTAssertEqual(removed, 1)
        }
    }

    func testCacheBudgetEvictionCancellationAndClose() async throws {
        let (root, source) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
        let id = try await store.admit(source: source)
        let measuring = try await PDFRenderSession.open(store: store, id: id, maximumCachedBytes: 0)
        let sample = try await measuring.preview(page: 0, width: 64, height: 64)
        let budget = sample.image.bytesPerRow * sample.image.height
        let session = try await PDFRenderSession.open(store: store, id: id, maximumCachedBytes: budget)
        try await measuring.close()
        _ = try await session.preview(page: 0, width: 64, height: 64)
        _ = try await session.preview(page: 0, width: 64, height: 64)
        let once = await session.renderCount; XCTAssertEqual(once, 1)
        _ = try await session.preview(page: 1, width: 64, height: 64)
        _ = try await session.preview(page: 0, width: 64, height: 64)
        let count = await session.renderCount; XCTAssertEqual(count, 3)
        let bytes = await session.cachedBytes; XCTAssertLessThanOrEqual(bytes, budget)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.preview(page: 1, width: 128, height: 128)
        }
        do { _ = try await cancelled.value; XCTFail("cancelled request rendered") }
        catch is CancellationError { }
        let afterCancel = await session.renderCount; XCTAssertEqual(afterCancel, count)
        do { _ = try await session.preview(page: 0, width: Int.max, height: 2); XCTFail("oversized raster accepted") }
        catch { }
        try await session.close()
        let empty = await session.cachedBytes; XCTAssertEqual(empty, 0)
        do { _ = try await session.preview(page: 0, width: 64, height: 64); XCTFail("closed renderer accepted request") }
        catch { }
        let removed = try await store.collect(); XCTAssertEqual(removed, 1)
    }
}
