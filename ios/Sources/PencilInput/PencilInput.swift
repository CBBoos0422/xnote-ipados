import Foundation

public enum PencilTool: String, CaseIterable, Sendable { case pen, highlighter, eraser, lasso }
public enum PencilPalette: Equatable, Sendable { case colors, attributes }
public enum PencilAction: Sendable { case ignore, switchEraser, switchPrevious, showPalette(PencilPalette) }
public enum PencilEffect: Equatable, Sendable { case tool(PencilTool), togglePalette(PencilPalette) }

/// 正式 UIKit 输入共用的工具状态。笔画内动作延后，取消不执行；不自定义系统映射。
public struct PencilInteractionState: Sendable {
    public private(set) var tool: PencilTool = .pen
    public private(set) var previous: PencilTool = .pen
    public private(set) var contact: UUID?
    public var allowsFingerGestures: Bool { contact == nil }
    private var pending: [PencilAction] = []
    public init() {}

    public mutating func select(_ value: PencilTool) {
        pending.removeAll()
        if tool != value { previous = tool; tool = value }
    }
    public mutating func begin(_ id: UUID) {
        pending.removeAll(); contact = id
    }
    public mutating func finish(_ id: UUID, cancelled: Bool) -> [PencilEffect] {
        guard contact == id else { return [] }
        contact = nil
        let actions = pending; pending.removeAll()
        return cancelled ? [] : actions.compactMap { apply($0) }
    }
    public mutating func invalidate() { contact = nil; pending.removeAll() }
    public mutating func request(_ action: PencilAction) -> [PencilEffect] {
        if case .ignore = action { return [] }
        if contact != nil { pending.append(action); return [] }
        return apply(action).map { [$0] } ?? []
    }
    private mutating func apply(_ action: PencilAction) -> PencilEffect? {
        switch action {
        case .ignore: return nil
        case let .showPalette(kind): return .togglePalette(kind)
        case .switchEraser:
            let next: PencilTool = tool == .eraser ? previous : .eraser
            if next == tool { return nil }
            previous = tool; tool = next
            return .tool(next)
        case .switchPrevious:
            guard previous != tool else { return nil }
            let next = previous; previous = tool; tool = next
            return .tool(next)
        }
    }
}

/// 采样去重在批次内也递增时间游标；预测使用单独游标，不推进正式采样时间。
public enum PencilSamples {
    public static func freshIndices(_ timestamps: [Double], after: Double) -> [Int] {
        var last = after
        return timestamps.indices.filter { index in
            let time = timestamps[index]
            guard time.isFinite, time > last else { return false }
            last = time; return true
        }
    }
    public static func pressure(force: Double, maximum: Double) -> Double {
        guard force.isFinite, maximum.isFinite, maximum > 0 else { return 0.5 }
        return min(1, max(0, force / maximum))
    }
}
