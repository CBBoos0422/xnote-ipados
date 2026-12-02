import SwiftUI

extension Double {
    func clampedBrush(fallback: Double) -> Double { isFinite && (1...144).contains(self) ? self : fallback }
    var clampedOpacity: Double { isFinite && (0.1...1).contains(self) ? self : 0.9 }
}

enum PenNib: String, CaseIterable { case pressure, uniform, calligraphy }

enum InkColor: String, CaseIterable {
    case black, gray, red, blue, yellow
    var argb: Int32 {
        switch self {
        case .black: return Int32(bitPattern: 0xff000000)
        case .gray: return Int32(bitPattern: 0xff777777)
        case .red: return Int32(bitPattern: 0xffc62828)
        case .blue: return Int32(bitPattern: 0xff1565c0)
        case .yellow: return Int32(bitPattern: 0xffffd54f)
        }
    }
    var color: Color {
        let bits = UInt32(bitPattern: argb)
        return Color(red: Double((bits >> 16) & 255) / 255, green: Double((bits >> 8) & 255) / 255, blue: Double(bits & 255) / 255)
    }
}

struct BrushSettings: View {
    @ObservedObject var editor: EditingDocument
    var colorsOnly = false
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            Text(LocalizedStringKey(colorsOnly ? "brush.color" : "tool." + editor.tool.rawValue)).font(.system(size: TextSize.heading, weight: .semibold))
            if !colorsOnly && editor.tool == .lasso { Text("selection.hint") }
            if !colorsOnly && editor.tool == .pen {
                Text("brush.nib")
                HStack(spacing: Space.s8) {
                    ForEach(PenNib.allCases, id: \.rawValue) { nib in
                        Button { editor.penNib = nib } label: {
                            Text(LocalizedStringKey("brush.nib." + nib.rawValue))
                                .multilineTextAlignment(.center).padding(.horizontal, Space.s8)
                                .frame(maxWidth: .infinity, minHeight: minTouchTarget)
                        }
                            .buttonStyle(WorkspaceButtonStyle(selected: editor.penNib == nib))
                            .accessibilityAddTraits(editor.penNib == nib ? .isSelected : [])
                            .accessibilityIdentifier("brush.nib." + nib.rawValue)
                    }
                }
                Text(LocalizedStringKey("brush.nib." + editor.penNib.rawValue + ".hint"))
                    .foregroundColor(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !colorsOnly && editor.tool != .lasso {
                Text(LocalizedStringKey(editor.tool == .eraser ? "brush.eraserSize" : "brush.width"))
                HStack(spacing: Space.none) {
                    ForEach(editor.tool == .pen ? [3.0, 6, 12, 24] : [12.0, 24, 48, 72], id: \.self) { width in
                        Button("\(Int(width))") { editor.brushWidth = width }
                            .buttonStyle(WorkspaceButtonStyle(selected: editor.brushWidth == width))
                            .accessibilityIdentifier("brush.width.\(Int(width))")
                    }
                }
                HStack(spacing: Space.s8) {
                    Slider(value: $editor.brushWidth, in: 1...144, step: 1)
                        .tint(palette.ink)
                        .accessibilityLabel(Text("brush.width"))
                        .accessibilityIdentifier("brush.widthSlider")
                    Button { editor.brushWidth = max(1, editor.brushWidth - 1) } label: { Image(systemName: "minus") }
                        .buttonStyle(WorkspaceButtonStyle()).disabled(editor.brushWidth <= 1)
                        .accessibilityLabel(Text("brush.thinner")).accessibilityIdentifier("brush.thinner")
                    Text("\(Int(editor.brushWidth))").monospacedDigit().accessibilityIdentifier("brush.currentWidth")
                    Button { editor.brushWidth = min(144, editor.brushWidth + 1) } label: { Image(systemName: "plus") }
                        .buttonStyle(WorkspaceButtonStyle()).disabled(editor.brushWidth >= 144)
                        .accessibilityLabel(Text("brush.thicker")).accessibilityIdentifier("brush.thicker")
                }.frame(minHeight: minTouchTarget)
            }
            if !colorsOnly && editor.tool == .highlighter {
                Text("brush.opacity")
                HStack(spacing: Space.none) {
                    ForEach([0.25, 0.5, 0.75, 0.9], id: \.self) { opacity in
                        Button("\(Int((opacity * 100).rounded()))%") { editor.markerOpacity = opacity }
                            .buttonStyle(WorkspaceButtonStyle(selected: editor.markerOpacity == opacity))
                            .accessibilityIdentifier("brush.opacity.\(Int((opacity * 100).rounded()))")
                    }
                }
            }
            if colorsOnly || (editor.tool != .eraser && editor.tool != .lasso) {
                Text("brush.color")
                HStack(spacing: Space.none) {
                    ForEach(InkColor.allCases, id: \.rawValue) { color in
                        Button { editor.brushColor = color } label: {
                            Circle().fill(color.color).frame(width: WorkspaceMetrics.inkSwatch, height: WorkspaceMetrics.inkSwatch)
                                .overlay(Circle().stroke(editor.brushColor == color ? palette.paper : palette.ink, lineWidth: 1))
                        }.buttonStyle(WorkspaceButtonStyle(selected: editor.brushColor == color))
                            .accessibilityLabel(Text(LocalizedStringKey("color." + color.rawValue)))
                            .accessibilityIdentifier("brush.color." + color.rawValue)
                    }
                }
            }
        }.font(.system(size: TextSize.body)).foregroundColor(palette.ink)
            .padding(Space.s16).frame(maxWidth: WorkspaceMetrics.brushPanel).background(palette.paper)
    }
}
