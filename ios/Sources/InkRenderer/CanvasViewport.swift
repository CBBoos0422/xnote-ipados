import Foundation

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
