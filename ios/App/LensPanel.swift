import SwiftUI
import InkRenderer

struct LensPanel: View {
    @ObservedObject var editor: EditingDocument
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let palette = WorkspacePalette(dark: scheme == .dark)
        VStack(spacing: Space.none) {
            HStack(spacing: Space.s4) {
                Text(LocalizedStringKey(editor.lens?.atBottom == true ? "lens.bottom" : "lens.hint"))
                    .font(.footnote).foregroundColor(palette.secondary).lineLimit(2)
                Spacer(minLength: 0)
                Button { editor.lens?.automatic.toggle() } label: {
                    WorkspaceIcon(key: "lens.auto", symbol: "arrow.right.to.line")
                }.buttonStyle(WorkspaceButtonStyle(selected: editor.lens?.automatic == true))
                Button { editor.lens?.newline() } label: { WorkspaceIcon(key: "lens.newline", symbol: "return") }
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("lens.newline")
                Button { editor.suspendInput(); editor.lens = nil } label: { WorkspaceIcon(key: "lens.close", symbol: "xmark") }
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("lens.close")
            }.padding(.horizontal, Space.s8)
            PagedCanvas(editor: editor, detail: true).clipped()
        }
        .background(palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
        .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
    }
}
