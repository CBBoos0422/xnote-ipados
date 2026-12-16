import SwiftUI
import InkRenderer
import XNotesCore

struct AxesDraft: Identifiable {
    let id = UUID()
    let original: GraphAxes
    let page: Int32
    let revision: Int64
    var x, y, radius, pitch: Double
    let unit: Double
}

struct AxesEditor: View {
    @ObservedObject var editor: EditingDocument
    @State var draft: AxesDraft
    @State private var failure = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Canvas { context, size in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let radius = min(size.width,size.height) * 0.44
                        let end = CGPoint(x: center.x + radius, y: center.y)
                        let spacing = radius * draft.pitch / draft.radius
                        for points in DraftingMode.axes.paths(from: center, to: end, spacing: spacing, snap: false) {
                            var path = Path()
                            path.addLines(points)
                            context.stroke(path, with: .color(.primary), lineWidth: 1)
                        }
                    }.frame(height: WorkspaceMetrics.pagePreviewHeight)
                }
                Section {
                    control("draft.axisRadius", $draft.radius, positive: true)
                    control("draft.pitch", $draft.pitch, positive: true)
                    control("draft.originX", $draft.x)
                    control("draft.originY", $draft.y)
                    if draft.pitch < draft.radius / 32 { Text("draft.axisLimit") }
                    if failure { Text("document.preserved") }
                }
            }
            .navigationTitle("draft.axes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.ok") {
                        do { try editor.updateAxes(draft); dismiss() } catch { failure = true }
                    }.disabled(draft.pitch < draft.radius / 32).accessibilityIdentifier("axes.apply")
                }
            }
        }.navigationViewStyle(.stack).tint(.primary)
    }
    private func control(_ label: LocalizedStringKey, _ value: Binding<Double>, positive: Bool = false) -> some View {
        Stepper {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.1f mm", value.wrappedValue / draft.unit)).monospacedDigit()
            }
        } onIncrement: {
            value.wrappedValue += draft.unit
        } onDecrement: {
            if !positive || value.wrappedValue > draft.unit { value.wrappedValue -= draft.unit }
        }
    }
}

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
    var selectedInk: [String]? = nil
    func bounds(_ image: CGImage) -> CGRect {
        let scale = size * dpi / (72 * 60)
        return CGRect(origin: position, size: CGSize(width: Double(image.width)*scale, height: Double(image.height)*scale))
    }
}

@MainActor
private final class FormulaInput: NSObject, ObservableObject, UITextViewDelegate {
    weak var view: UITextView?
    var changed: ((String) -> Void)?
    func textViewDidChange(_ textView: UITextView) {
        if textView.markedTextRange == nil { changed?(textView.text) }
    }
    func insert(_ key: String) {
        guard let view, view.markedTextRange == nil, let update = MathExpression.insert(
            key, into: view.text, selection: view.selectedRange) else { return }
        view.text = update.source
        view.selectedRange = NSRange(location: update.caret, length: 0)
        view.scrollRangeToVisible(view.selectedRange)
        changed?(update.source)
    }
}

private struct FormulaSource: UIViewRepresentable {
    @Binding var source: String
    let input: FormulaInput
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: TextSize.body, weight: .regular)
        view.adjustsFontForContentSizeCategory = true
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "math.source"
        view.text = source
        view.selectedRange = NSRange(location: source.utf16.count, length: 0)
        input.view = view
        let binding = $source
        input.changed = { binding.wrappedValue = $0 }
        view.delegate = input
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.markedTextRange == nil && view.text != source {
            view.text = source
            view.selectedRange = NSRange(location:source.utf16.count,length:0)
        }
    }
}

struct FormulaEditor: View {
    @ObservedObject var editor: EditingDocument
    @State var draft: FormulaDraft
    @StateObject private var input = FormulaInput()
    @State private var failure = false
    @State private var preview: CGImage?
    @State private var renderedSource = ""
    @State private var renderedColor: Int32?
    @State private var reading: InkReading?
    @State private var readError = false
    @State private var calculation: FormulaCalculation?
    @State private var argument = "1"
    private var waiting: Bool { draft.selectedInk != nil && reading == nil && !readError }
    private var ready: Bool {
        preview != nil && renderedSource == draft.source && renderedColor == draft.argb && !waiting &&
            (reading == nil || !draft.source.contains("?"))
    }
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
                    if waiting { ProgressView("math.reading") }
                    if readError { Text("math.readError").foregroundColor(.secondary) }
                    if let reading {
                        OriginalInkPreview(reading:reading)
                        Text("math.review").font(.footnote).foregroundColor(.secondary)
                    }
                    Group {
                        if let preview, renderedSource == draft.source, renderedColor == draft.argb {
                            Image(decorative: preview, scale: 2).resizable().scaledToFit()
                        } else {
                            Text(LocalizedStringKey(draft.source.isEmpty ? "math.hint" : "math.invalid")).foregroundColor(.black)
                        }
                    }.frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.header,
                            maxHeight: draft.source.hasPrefix(#"\plot{"#) ? WorkspaceMetrics.sidebar : WorkspaceMetrics.pagePreviewHeight)
                        .padding(Space.s8).background(Color.white)
                    FormulaSource(source: $draft.source, input: input).frame(height: WorkspaceMetrics.header).disabled(waiting)
                    MathControls(source: $draft.source, argument: $argument, calculation: calculation)
                        .disabled(waiting)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minTouchTarget))],spacing: Space.s4) {
                        ForEach(keys.indices, id:\.self) { i in
                            Button(keys[i].0) { input.insert(keys[i].1) }.buttonStyle(WorkspaceButtonStyle())
                                .accessibilityIdentifier("math.key.\(i)")
                        }
                    }
                    .disabled(waiting)
                    Button("math.copy") { UIPasteboard.general.string = draft.source }.disabled(draft.source.isEmpty)
                    if !draft.source.hasPrefix(#"\plot{"#) {
                        CalculusControls(source: $draft.source).disabled(waiting)
                    }
                }
                Section {
                    Stepper("\(Int(draft.size)) pt", value: $draft.size, in: 6...144)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minTouchTarget), spacing: Space.none)]) {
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
                        guard ready, let preview else { return }
                        do { try editor.saveFormula(draft, image: preview); dismiss() } catch { failure = true }
                    }.disabled(!ready).accessibilityIdentifier("math.apply")
                }
            }
        }
        .navigationViewStyle(.stack).tint(.primary)
        .task {
            guard let ink = draft.selectedInk, waiting else { return }
            let task = Task.detached(priority:.userInitiated) { try OfflineMath.read(strokeJSON:ink) }
            do {
                let candidate = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                try Task.checkCancellation()
                reading = candidate
                if draft.source.isEmpty { draft.source = candidate.source }
            } catch { if !Task.isCancelled { readError = true } }
        }
        .task(id: [argument,draft.source]) {
            let source = draft.source, x = argument
            do { try await Task.sleep(nanoseconds:140_000_000) } catch { return }
            let value = await Task.detached(priority:.userInitiated) { FormulaCalculation.make(source, argument:x) }.value
            if !Task.isCancelled { calculation = value }
        }
        .task(id: "\(draft.argb):\(draft.source)") {
            let source = draft.source, argb = UInt32(bitPattern: draft.argb)
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            let image = await Task.detached(priority:.userInitiated) {
                try? MathExpression.render(source, argb: argb)
            }.value
            if !Task.isCancelled { preview = image; renderedSource = source; renderedColor = Int32(bitPattern:argb) }
        }
    }
}
