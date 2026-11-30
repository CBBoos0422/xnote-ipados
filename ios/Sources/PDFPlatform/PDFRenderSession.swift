import Foundation
import CoreGraphics
import PDFKit
import LocalStorage
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// PDFDocument/PDFPage 永不越过 actor 边界。UI 只取得不可变几何与图片。
/// 缓存上限只约束本类持有的光栅图片，不代表 PDFKit 内部或整个进程的内存上限。
public actor PDFRenderSession {
    public struct Geometry: Sendable {
        public let cropBox: CGRect
        public let rotation: Int
        public let displaySize: CGSize
        public let pageToDisplay: CGAffineTransform
        public var displayToPage: CGAffineTransform { pageToDisplay.inverted() }
    }
    /// CGImage 是只读快照；不向外暴露 PDFKit 的可变对象。
    public struct Raster: @unchecked Sendable {
        public let image: CGImage
        public let geometry: Geometry
    }
    private struct Key: Hashable { let page: Int; let width: Int; let height: Int }
    private struct Cached { let value: Raster; let bytes: Int }
    public static let maximumPreviewPixels = 4_194_304
    private let store: PDFObjectStore
    private var lease: PDFObjectStore.Lease?
    private var document: PDFDocument?
    private var closed = false
    private let maximumCachedBytes: Int
    private var cache: [Key: Cached] = [:]
    private var order: [Key] = []
    private(set) var cachedBytes = 0
    private(set) var renderCount = 0
    private(set) var lastRenderOnMainThread = false

    private init(store: PDFObjectStore, lease: PDFObjectStore.Lease, maximumCachedBytes: Int) {
        self.store = store; self.lease = lease; self.maximumCachedBytes = maximumCachedBytes
    }
    public static func open(store: PDFObjectStore, id: String, maximumCachedBytes: Int = 32 * 1024 * 1024) async throws -> PDFRenderSession {
        guard maximumCachedBytes >= 0 else { throw PDFReadError.invalidSize }
        let lease = try await store.acquire(id)
        let session = PDFRenderSession(store: store, lease: lease, maximumCachedBytes: maximumCachedBytes)
        do { try await session.load(); return session }
        catch { try? await session.close(); throw error }
    }
    private func load() throws {
        try Task.checkCancellation()
        guard !closed, let lease else { throw PDFReadError.closed }
        guard let loaded = PDFDocument(url: lease.url) else { throw PDFReadError.invalidDocument }
        guard !loaded.isLocked else { throw PDFReadError.lockedDocument }
        guard loaded.pageCount > 0 else { throw PDFReadError.invalidDocument }
        try Task.checkCancellation()
        document = loaded
    }
    deinit {
        if let lease {
            let store = store
            Task { try? await store.release(lease) }
        }
    }
    public func close() async throws {
        closed = true; document = nil; cache.removeAll(); order.removeAll(); cachedBytes = 0
        if let lease { try await store.release(lease); self.lease = nil }
    }
    public var pageCount: Int { get throws {
        guard !closed, let document else { throw PDFReadError.closed }
        return document.pageCount
    } }
    private func page(_ index: Int) throws -> PDFPage {
        try Task.checkCancellation()
        guard !closed, let document else { throw PDFReadError.closed }
        guard index >= 0, index < document.pageCount, let page = document.page(at: index) else { throw PDFReadError.invalidPage }
        return page
    }
    public func geometry(page index: Int) throws -> Geometry {
        let page = try page(index)
        guard let reference = page.pageRef else { throw PDFReadError.invalidPage }
        // Quartz 的绘制变换使用 CropBox 与 MediaBox 的交集，显示尺寸也必须使用同一矩形。
        let crop = page.bounds(for: .cropBox).intersection(page.bounds(for: .mediaBox))
        guard !crop.isNull, crop.width.isFinite, crop.height.isFinite, crop.width > 0, crop.height > 0 else { throw PDFReadError.invalidSize }
        let rotation = ((page.rotation % 360) + 360) % 360
        guard rotation % 90 == 0 else { throw PDFReadError.invalidDocument }
        let size = rotation % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
        let draw = reference.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
        return Geometry(cropBox: crop, rotation: rotation, displaySize: size,
            pageToDisplay: draw.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)))
    }

    /// 串行执行且没有中途 await；同一文档不会并行调用 PDFKit 渲染。
    /// 调用者取消过时请求；取消的排队请求不绘制，正在执行的同步绘制完成后也不会入缓存。
    public func preview(page index: Int, width: Int, height: Int) throws -> Raster {
        let page = try page(index)
        guard width > 0, height > 0, width <= Self.maximumPreviewPixels / height else { throw PDFReadError.invalidSize }
        let key = Key(page: index, width: width, height: height)
        if let cached = cache[key] {
            order.removeAll { $0 == key }; order.append(key)
            return cached.value
        }
        let geometry = try geometry(page: index)
        lastRenderOnMainThread = Thread.isMainThread
        // 使用 PDFKit 完整页面预览，保留源 PDF 的注释；本接口不是高倍缩放的分块渲染器。
        let thumbnail = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
        let image: CGImage?
        #if canImport(UIKit)
        image = thumbnail.cgImage
        #else
        image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        try Task.checkCancellation()
        guard let image, image.width > 0, image.height > 0,
              image.width <= Self.maximumPreviewPixels / image.height,
              image.bytesPerRow > 0, image.bytesPerRow <= Int.max / image.height else { throw PDFReadError.renderFailed }
        let value = Raster(image: image, geometry: geometry)
        renderCount += 1
        let cost = image.bytesPerRow * image.height
        if cost <= maximumCachedBytes {
            while let oldest = order.first, cachedBytes > maximumCachedBytes - cost || order.count >= 8 {
                order.removeFirst()
                if let removed = cache.removeValue(forKey: oldest) { cachedBytes -= removed.bytes }
            }
            cache[key] = Cached(value: value, bytes: cost); order.append(key); cachedBytes += cost
        }
        return value
    }
}
