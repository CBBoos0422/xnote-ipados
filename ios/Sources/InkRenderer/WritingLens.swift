import Foundation
import CoreGraphics

/// 放大窗只保存页坐标，不创建第二份笔记。按行高前进，翻页和文档替换时由编辑器关闭。
public struct WritingLens: Equatable, Sendable {
    public private(set) var origin: CGPoint
    public let page: CGSize
    public let line: CGFloat
    private var margin: CGFloat
    public private(set) var atBottom = false
    public var automatic = true
    public var height: CGFloat { min(page.height, line * 2) }

    public init(page: CGSize, line: CGFloat, anchor: CGPoint) {
        self.page = page
        self.line = min(page.height / 2, max(1, line))
        self.margin = 0
        self.origin = .zero
        place(anchor)
    }
    public mutating func place(_ point: CGPoint) {
        margin = min(max(0, point.x), max(0,page.width - line))
        origin = CGPoint(x: margin, y: max(0,min(point.y - line, page.height - height)))
        atBottom = false
    }
    public func rect(view: CGSize) -> CGRect {
        let width = height * max(1, view.width) / max(1, view.height)
        return CGRect(x: min(origin.x,max(0,page.width - width)), y: origin.y, width: width, height: height)
    }
    public mutating func newline() {
        guard origin.y + line <= page.height - height else { atBottom = true; return }
        origin = CGPoint(x: margin, y: origin.y + line)
        atBottom = false
    }
    public mutating func advance(after point: CGPoint, view: CGSize) {
        guard automatic else { return }
        let window = rect(view: view)
        let edge = min(page.width, window.maxX)
        guard point.x >= edge - min(line * 0.6,window.width * 0.15) else { return }
        if edge >= page.width - 0.1 { newline() }
        else { origin.x = min(page.width - window.width, window.minX + window.width * 0.75) }
    }
}
