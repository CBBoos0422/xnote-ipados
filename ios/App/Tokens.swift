import SwiftUI

/// iPad 界面尺寸与笔迹、纸张、公式的文档坐标相互独立。
enum TextSize {
    static let body: CGFloat = 17
    static let heading: CGFloat = 21
    static let noteTitle: CGFloat = 19
    static let title: CGFloat = 34
    static let icon: CGFloat = 23
}
enum Space {
    static let none: CGFloat = 0
    static let s8: CGFloat = 8
    static let s16: CGFloat = 16
    static let s4: CGFloat = 4
    static let s24: CGFloat = 24
}
let minTouchTarget: CGFloat = 56

/// 工作区统一尺寸；浮动面板使用边线区分层次，不给纸张添加装饰阴影。
enum WorkspaceMetrics {
    static let radius: CGFloat = 20
    static let controlRadius: CGFloat = 14
    static let sidebar: CGFloat = 304
    static let header: CGFloat = 64
    static let compactWidth: CGFloat = 600
    static let gripDot: CGFloat = 4
    static let thumbnailWidth: CGFloat = 88
    static let inkSwatch: CGFloat = 28
    static let pagePreviewHeight: CGFloat = 144
    static let librarySplitWidth: CGFloat = 800
    static let libraryRow: CGFloat = 84
    static let emptyArea: CGFloat = 200
    static let brushPanel: CGFloat = 408
    static let noteCardWidth: CGFloat = 240
    static let noteCardHeight: CGFloat = 184
    static let guideWidth: CGFloat = 540
    static let guideHeight: CGFloat = 820
    static let guideArtHeight: CGFloat = 216
    static let graphNodeWidth: CGFloat = 116
    static let graphNodeHeight: CGFloat = 96
    static let graphLabelOffset: CGFloat = 32
    static let graphDot: CGFloat = 12
}
