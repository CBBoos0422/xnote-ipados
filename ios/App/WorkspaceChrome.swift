import SwiftUI

struct WorkspacePalette {
    let dark: Bool
    var paper: Color { dark ? .black : .white }
    var ink: Color { dark ? .white : .black }
    var surface: Color { Color(white: dark ? 0.10 : 0.96) }
    var line: Color { Color(white: dark ? 0.28 : 0.82) }
    var secondary: Color { Color(white: dark ? 0.68 : 0.40) }
}

struct WorkspaceButtonStyle: ButtonStyle {
    var selected = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let palette = WorkspacePalette(dark: scheme == .dark)
        configuration.label
            .font(.system(size: TextSize.body, weight: .medium))
            .frame(minWidth: minTouchTarget, minHeight: minTouchTarget)
            .foregroundColor(selected ? palette.paper : palette.ink)
            .background(selected ? palette.ink : configuration.isPressed ? palette.line : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
            .contentShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
            .opacity(enabled ? 1 : 0.35)
    }
}

struct WorkspaceIcon: View {
    let key: String
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: TextSize.icon, weight: .regular))
            .frame(width: minTouchTarget, height: minTouchTarget)
            .accessibilityLabel(Text(LocalizedStringKey(key)))
    }
}

private struct PanelSize: PreferenceKey {
    static var defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// 仅拖动把手移动面板，按钮点击和纸面手势不参与拖动。
/// 持久化的是可用空间内的比例；旋转、窄窗口和工具布局变化后重新夹紧。
struct FloatingWorkspacePanel<Content: View>: View {
    let name: String
    let vertical: Bool
    @AppStorage private var x: Double
    @AppStorage private var y: Double
    @GestureState private var translation = CGSize.zero
    @State private var measured = CGSize.zero
    @Environment(\.colorScheme) private var scheme
    private let defaultX: Double
    private let defaultY: Double
    let content: Content

    init(name: String, vertical: Bool = false, x: Double, y: Double, @ViewBuilder content: () -> Content) {
        self.name = name; self.vertical = vertical; defaultX = x; defaultY = y
        _x = AppStorage(wrappedValue: x, "workspace.\(name).x")
        _y = AppStorage(wrappedValue: y, "workspace.\(name).y")
        self.content = content()
    }
    var body: some View {
        GeometryReader { area in
            let span = CGSize(width: max(0, area.size.width - measured.width - Space.s16),
                              height: max(0, area.size.height - measured.height - Space.s16))
            let origin = CGPoint(x: Space.s8 + clamp(CGFloat(x) * span.width + translation.width, to: span.width),
                                 y: Space.s8 + clamp(CGFloat(y) * span.height + translation.height, to: span.height))
            let palette = WorkspacePalette(dark: scheme == .dark)
            Group {
                if vertical {
                    VStack(spacing: Space.none) { handle(span); content }
                } else {
                    HStack(spacing: Space.none) { handle(span); content }
                }
            }
            .padding(Space.s4)
            .background(palette.paper)
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
            .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
            .fixedSize()
            .background(GeometryReader { proxy in Color.clear.preference(key: PanelSize.self, value: proxy.size) })
            .onPreferenceChange(PanelSize.self) { measured = $0 }
            .position(x: origin.x + measured.width / 2, y: origin.y + measured.height / 2)
        }
    }
    private func clamp(_ value: CGFloat, to limit: CGFloat) -> CGFloat { max(0, min(limit, value)) }
    private func handle(_ span: CGSize) -> some View {
        HStack(spacing: Space.s4) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: Space.s4) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: WorkspaceMetrics.gripDot, height: WorkspaceMetrics.gripDot)
                    }
                }
            }
        }
            .foregroundColor(WorkspacePalette(dark: scheme == .dark).secondary)
            .frame(width: minTouchTarget, height: minTouchTarget)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("workspace.movePanel"))
            .accessibilityHint(Text("workspace.moveHint"))
            .accessibilityIdentifier("workspace.drag.\(name)")
            .accessibilityAction(named: Text("workspace.resetTools")) { reset() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: y = min(1, y + 0.15)
                case .decrement: y = max(0, y - 0.15)
                @unknown default: break
                }
            }
            .onTapGesture(count: 2) { reset() }
            .gesture(DragGesture(minimumDistance: Space.s4, coordinateSpace: .global)
                .updating($translation) { value, state, _ in state = value.translation }
                .onEnded { value in
                    if span.width > 0 { x = Double(clamp(CGFloat(x) * span.width + value.translation.width, to: span.width) / span.width) }
                    if span.height > 0 { y = Double(clamp(CGFloat(y) * span.height + value.translation.height, to: span.height) / span.height) }
                })
    }
    private func reset() { x = defaultX; y = defaultY }
}
