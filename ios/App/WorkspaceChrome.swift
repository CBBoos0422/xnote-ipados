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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius, style: .continuous))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.35)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.975 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: configuration.isPressed ? 0.08 : 0.16), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)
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

/// 仅拖动把手移动面板，按钮点击和纸面手势不参与拖动。
/// 持久化的是可用空间内的比例；旋转、窄窗口和工具布局变化后重新夹紧。
struct FloatingWorkspacePanel<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            .background {
                let shape = RoundedRectangle(cornerRadius: WorkspaceMetrics.radius, style: .continuous)
                if opaque { shape.fill(palette.paper).overlay(shape.stroke(palette.line)) }
                else if #available(iOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: shape)
                } else { shape.fill(.regularMaterial).overlay(shape.stroke(palette.line)) }
            }
            .fixedSize()
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { measured = proxy.size }
                    .onChange(of: proxy.size) { measured = $0 }
            })
            // 以面板左上角定位，测量只用于计算可拖动范围。
            // 避免 Group 的位置/偏好传播把面板尺寸退回零而允许拖出窗口。
            .offset(x: origin.x, y: origin.y)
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
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                        x = snap(x, value.translation.width, span.width)
                        y = snap(y, value.translation.height, span.height)
                    }
                })
    }
    private func snap(_ start: Double, _ delta: CGFloat, _ length: CGFloat) -> Double {
        guard length > 0 else { return start }
        let point = clamp(CGFloat(start) * length + delta, to: length)
        let margin = min(Space.s24, length / 4)
        if point <= margin { return 0 }
        if length - point <= margin { return 1 }
        return Double(point / length)
    }
    private func reset() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.9)) {
            x = defaultX; y = defaultY
        }
    }
}
