import SwiftUI

extension Double {
    func clampedBrush(fallback: Double) -> Double { isFinite && (1...144).contains(self) ? self : fallback }
}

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
            if !colorsOnly && editor.tool != .lasso {
                Text(LocalizedStringKey(editor.tool == .eraser ? "brush.eraserSize" : "brush.width"))
                HStack(spacing: Space.none) {
                    ForEach(editor.tool == .pen ? [3.0, 6, 12, 24] : [12.0, 24, 48, 72], id: \.self) { width in
                        Button("\(Int(width))") { editor.brushWidth = width }
                            .buttonStyle(WorkspaceButtonStyle(selected: editor.brushWidth == width))
                            .accessibilityIdentifier("brush.width.\(Int(width))")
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
            .padding(Space.s16).background(palette.paper)
    }
}
