import SwiftUI

/// Matches Android ui/theme/Tokens.kt; document content has its own sizes.
enum TextSize {
    static let body: CGFloat = 13
    static let heading: CGFloat = 18
    static let noteTitle: CGFloat = 16
    static let title: CGFloat = 28
    static let icon: CGFloat = 19
}
enum Space {
    static let none: CGFloat = 0
    static let s8: CGFloat = 8
    static let s16: CGFloat = 16
    static let s4: CGFloat = 4
    static let s24: CGFloat = 24
}
let minTouchTarget: CGFloat = 48

/// 工作区统一尺寸；浮动面板使用边线区分层次，不给纸张添加装饰阴影。
enum WorkspaceMetrics {
    static let radius: CGFloat = 16
    static let controlRadius: CGFloat = 10
    static let sidebar: CGFloat = 264
    static let header: CGFloat = 56
    static let compactWidth: CGFloat = 520
    static let gripDot: CGFloat = 3
    static let thumbnailWidth: CGFloat = 72
    static let inkSwatch: CGFloat = 20
    static let pagePreviewHeight: CGFloat = 120
    static let librarySplitWidth: CGFloat = 760
    static let libraryRow: CGFloat = 72
    static let emptyArea: CGFloat = 200
    static let brushPanel: CGFloat = 360
    static let noteCardWidth: CGFloat = 220
    static let noteCardHeight: CGFloat = 144
    static let graphNodeWidth: CGFloat = 116
    static let graphNodeHeight: CGFloat = 96
    static let graphLabelOffset: CGFloat = 32
    static let graphDot: CGFloat = 12
}
