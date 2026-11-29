import Foundation
import CoreGraphics
import CoreText
import PDFKit
import PDFPlatform
import LocalStorage

@main
struct PDFMain {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xnotes-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.pdf")
        var media = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = CGContext(source as CFURL, mediaBox: &media, nil)!
        for _ in 0..<4 {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 40, y: 60, width: 50, height: 20))
            context.textPosition = CGPoint(x: 40, y: 120)
            let line = NSAttributedString(string: "XNotes PDF probe", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 16, nil)])
            CTLineDraw(CTLineCreateWithAttributedString(line), context)
            context.endPDFPage()
        }
        context.closePDF()
        let authoring = PDFDocument(url: source)!
        for index in 0..<4 {
            let page = authoring.page(at: index)!
            page.rotation = index * 90
            page.setBounds(CGRect(x: 20, y: 30, width: 200, height: 300), for: .cropBox)
            let annotation = PDFAnnotation(bounds: CGRect(x: 150, y: 180, width: 40, height: 40), forType: .square, withProperties: nil)
            annotation.color = .red; annotation.interiorColor = .red
            page.addAnnotation(annotation)
        }
        precondition(authoring.write(to: source))
        let original = try Data(contentsOf: source)
        let store = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
        let id = try await store.admit(source: source)
        let session = try await PDFReadSession.open(store: store, id: id)
        let renderer = try await PDFRenderSession.open(store: store, id: id, maximumCachedBytes: 128 * 1024)
        let count = try session.pageCount
        precondition(count == 4)
        for index in 0..<4 {
            let metadata = try session.info(page: index)
            precondition(metadata.rotation == index * 90)
            let p = CGPoint(x: 60, y: 100)
            let displayed = p.applying(try session.pageToDisplay(page: index))
            let back = displayed.applying(try session.displayToPage(page: index))
            precondition(abs(back.x - p.x) < 0.001 && abs(back.y - p.y) < 0.001)
            let text = try session.text(page: index)
            precondition(text.contains("XNotes PDF probe"))
            let bounds = try session.textBounds(page: index, userSpacePoint: CGPoint(x: 50, y: 125))
            precondition(bounds != nil && !bounds!.isEmpty)
            let image = try session.preview(page: index, width: 300, height: 300)
            precondition(image.width * image.height <= PDFReadSession.maximumPreviewPixels)
            // 正式后台预览也必须在 iOS 内执行，不能以 macOS 单元测试代替。
            let raster = try await renderer.preview(page: index, width: 300, height: 300)
            let actual = p.applying(raster.geometry.pageToDisplay)
            precondition(abs(actual.x - displayed.x) < 0.001 && abs(actual.y - displayed.y) < 0.001)
            precondition(raster.image.width * raster.image.height <= PDFRenderSession.maximumPreviewPixels)
            let pixels = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            pixels.draw(raster.image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
            let values = UnsafeBufferPointer(start: pixels.data!.assumingMemoryBound(to: UInt8.self), count: 128 * 128 * 4)
            let red = stride(from: 0, to: values.count, by: 4).filter { values[$0] > 200 && values[$0 + 1] < 80 && values[$0 + 2] < 80 }
            precondition(red.count > 10, "Background renderer lost source PDF annotation")
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await renderer.preview(page: 0, width: 64, height: 64)
        }
        do { _ = try await cancelled.value; preconditionFailure("Cancelled PDF request rendered") }
        catch is CancellationError { }
        let protected = try await store.collect()
        precondition(protected == 0)
        let lease = try await store.acquire(id)
        let retained = try Data(contentsOf: lease.url)
        precondition(retained == original)
        try await store.release(lease)
        try await session.close()
        let renderProtected = try await store.collect()
        precondition(renderProtected == 0, "Background renderer lost its resource lease")
        try await renderer.close()
        do { _ = try await renderer.preview(page: 0, width: 64, height: 64); preconditionFailure("Closed PDF renderer accepted work") }
        catch PDFReadError.closed { }
        let removed = try await store.collect()
        precondition(removed == 1)
        print("PASS: iOS PDFKit rotations, crop coordinates, text hit, background previews, source annotations, cancellation, bytes and leases")
    }
}
