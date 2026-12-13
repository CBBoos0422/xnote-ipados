import SwiftUI
import InkRenderer

struct FormulaDraft: Identifiable, Sendable {
    let id = UUID()
    var token: String?
    var source = ""
    var position: CGPoint
    var size = 18.0
    var argb: Int32 = -16777216
    var page: Int32
    var layer: String
    var revision: Int64
    var area: CGRect
    var dpi: Double
    func bounds(_ image: CGImage) -> CGRect {
        let scale = size * dpi / (72 * 60)
        return CGRect(origin: position, size: CGSize(width: Double(image.width)*scale, height: Double(image.height)*scale))
    }
}

struct FormulaEditor: View {
    @ObservedObject var editor: EditingDocument
    @State var draft: FormulaDraft
    @State private var failure = false
    @State private var preview: CGImage?
    @State private var renderedSource = ""
    @Environment(\.dismiss) private var dismiss
    private let keys = [
        ("a/b",#"\frac{}{}"#), ("√",#"\sqrt{}"#), ("x²","^{}"), ("xᵢ","_{}"),
        ("∫",#"\int_{}^{}"#), ("∑",#"\sum_{}^{}"#), ("lim",#"\lim_{}"#), ("[ ]",#"\begin{bmatrix}a&b\\c&d\end{bmatrix}"#),
        ("π","π"), ("θ","θ"), ("α","α"), ("β","β"), ("∂","∂"), ("∞","∞"), ("→","→"), ("∈","∈"),
        ("±","±"), ("×","×"), ("÷","÷"), ("≠","≠"), ("≤","≤"), ("≥","≥"), ("∇","∇"), ("Δ","Δ")
    ]
    var body: some View {
        NavigationView {
            Form {
                Section {
                    Group {
                        if let preview, renderedSource == draft.source {
                            Image(decorative: preview, scale: 2).resizable().scaledToFit()
                        } else {
                            Text(LocalizedStringKey(draft.source.isEmpty ? "math.hint" : "math.invalid")).foregroundColor(.black)
                        }
                    }.frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.header, maxHeight: WorkspaceMetrics.pagePreviewHeight)
                        .padding(Space.s8).background(Color.white)
                    TextEditor(text: $draft.source)
                        .font(.system(.body, design:.monospaced)).disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: WorkspaceMetrics.header)
                        .accessibilityIdentifier("math.source")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minTouchTarget))],spacing: Space.s4) {
                        ForEach(keys.indices, id:\.self) { i in
                            Button(keys[i].0) { draft.source += keys[i].1 }.buttonStyle(WorkspaceButtonStyle())
                                .accessibilityIdentifier("math.key.\(i)")
                        }
                    }
                    Button("math.copy") { UIPasteboard.general.string = draft.source }.disabled(draft.source.isEmpty)
                }
                Section {
                    Stepper("\(Int(draft.size)) pt", value: $draft.size, in: 6...144)
                    HStack {
                        ForEach(InkColor.allCases, id: \.rawValue) { color in
                            Button { draft.argb = color.argb } label: {
                                Circle().fill(color.color).frame(width: Space.s24,height: Space.s24)
                            }.buttonStyle(WorkspaceButtonStyle(selected: draft.argb == color.argb))
                            .accessibilityLabel(Text(LocalizedStringKey("color." + color.rawValue)))
                        }
                    }
                    HStack { Text("X"); Slider(value: $draft.position.x, in: draft.area.minX...draft.area.maxX) }
                    HStack { Text("Y"); Slider(value: $draft.position.y, in: draft.area.minY...draft.area.maxY) }
                    if draft.token != nil {
                        Button("selection.delete", role: .destructive) {
                            do { try editor.saveFormula(draft, image: nil); dismiss() } catch { failure = true }
                        }
                    }
                    if failure { Text("document.preserved") }
                }
            }
            .navigationTitle("math.title")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("common.ok") {
                        guard let preview else { return }
                        do { try editor.saveFormula(draft, image: preview); dismiss() } catch { failure = true }
                    }.disabled(preview == nil || renderedSource != draft.source).accessibilityIdentifier("math.apply")
                }
            }
        }
        .navigationViewStyle(.stack).tint(.primary)
        .task(id: "\(draft.argb):\(draft.source)") {
            let source = draft.source, argb = UInt32(bitPattern: draft.argb)
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            let image = await Task.detached(priority:.userInitiated) {
                try? MathExpression.render(source, argb: argb)
            }.value
            if !Task.isCancelled { preview = image; renderedSource = source }
        }
    }
}
