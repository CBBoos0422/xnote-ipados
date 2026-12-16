import Foundation
import CoreGraphics

/// 页面坐标与视图坐标的唯一变换；显示、Pencil 输入和橡皮命中共用它。
public struct CanvasViewport: Sendable {
    public let fitScale: Double
    public private(set) var scale: Double
    public private(set) var offset: CGPoint
    public init(page: CGSize, view: CGSize, infinite: Bool = false) throws {
        guard page.width.isFinite, page.height.isFinite, view.width.isFinite, view.height.isFinite,
              page.width > 0, page.height > 0, view.width > 0, view.height > 0 else { throw InkRenderError.invalidGeometry }
        let fit = infinite ? 1 : min(view.width / page.width, view.height / page.height)
        guard fit.isFinite, fit > 0 else { throw InkRenderError.invalidGeometry }
        fitScale = fit; scale = fit
        offset = infinite ? CGPoint(x: view.width / 2, y: view.height / 2) : CGPoint(x: (view.width - page.width * scale) / 2, y: (view.height - page.height * scale) / 2)
    }
    public func pagePoint(_ view: CGPoint) -> CGPoint { CGPoint(x: (view.x - offset.x) / scale, y: (view.y - offset.y) / scale) }
    public func viewPoint(_ page: CGPoint) -> CGPoint { CGPoint(x: page.x * scale + offset.x, y: page.y * scale + offset.y) }
    /// 旋转期间 UIKit bounds 和 Metal drawable 可能不同步，分别换算两轴并裁到实际纹理。
    public static func pixelClip(_ rect: CGRect, view: CGSize, drawable: CGSize) -> CGRect? {
        guard view.width.isFinite, view.height.isFinite, drawable.width.isFinite, drawable.height.isFinite,
              view.width > 0, view.height > 0, drawable.width >= 1, drawable.height >= 1,
              !rect.isNull, !rect.isInfinite else { return nil }
        let clipped = rect.intersection(CGRect(origin: .zero, size: view))
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        let x = max(0, floor(clipped.minX / view.width * drawable.width))
        let y = max(0, floor(clipped.minY / view.height * drawable.height))
        let right = min(floor(drawable.width), ceil(clipped.maxX / view.width * drawable.width))
        let bottom = min(floor(drawable.height), ceil(clipped.maxY / view.height * drawable.height))
        guard x.isFinite, y.isFinite, right.isFinite, bottom.isFinite, right > x, bottom > y else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }
    public mutating func restore(center: CGPoint, zoom: Double, view: CGSize) throws {
        guard center.x.isFinite, center.y.isFinite, zoom.isFinite, (0.25...8).contains(zoom), view.width > 0, view.height > 0 else { throw InkRenderError.invalidGeometry }
        let next = fitScale * zoom
        let translation = CGPoint(x: view.width / 2 - center.x * next, y: view.height / 2 - center.y * next)
        guard next.isFinite, translation.x.isFinite, translation.y.isFinite else { throw InkRenderError.invalidGeometry }
        scale = next; offset = translation
    }
    public mutating func pan(by delta: CGPoint) throws {
        guard delta.x.isFinite, delta.y.isFinite else { throw InkRenderError.invalidGeometry }
        let next = CGPoint(x: offset.x + delta.x, y: offset.y + delta.y)
        guard next.x.isFinite, next.y.isFinite else { throw InkRenderError.invalidGeometry }
        offset = next
    }
    public mutating func focus(_ rect: CGRect, in size: CGSize) throws {
        guard rect.width > 0, rect.height > 0, size.width > 0, size.height > 0,
              !rect.isInfinite, !rect.isNull else { throw InkRenderError.invalidGeometry }
        let next = min(size.width / rect.width, size.height / rect.height)
        guard next.isFinite, next > 0 else { throw InkRenderError.invalidGeometry }
        scale = next
        offset = CGPoint(x: -rect.minX * scale, y: -rect.minY * scale)
    }
    public mutating func zoom(by factor: Double, at anchor: CGPoint) throws {
        guard factor.isFinite, factor > 0, anchor.x.isFinite, anchor.y.isFinite else { throw InkRenderError.invalidGeometry }
        let point = pagePoint(anchor)
        let next = min(fitScale * 8, max(fitScale / 4, scale * factor))
        let nextOffset = CGPoint(x: anchor.x - point.x * next, y: anchor.y - point.y * next)
        guard next.isFinite, next > 0, nextOffset.x.isFinite, nextOffset.y.isFinite else { throw InkRenderError.invalidGeometry }
        offset = nextOffset
        scale = next
    }
}
