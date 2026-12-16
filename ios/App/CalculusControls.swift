import SwiftUI
import InkRenderer

struct CalculusControls: View {
    @Binding var source: String
    @State private var operation = Calculus.Operation.roots
    @State private var lower = "-5"
    @State private var upper = "5"
    @State private var pending: Calculus?
    @State private var output: String?
    @State private var message: String?
    private var request: Calculus { .init(source: source, operation: operation, lower: lower, upper: upper) }

    var body: some View {
        DisclosureGroup("analysis.title") {
            Picker("analysis.title", selection: $operation) {
                ForEach(Calculus.Operation.allCases, id: \.rawValue) { op in
                    Text(LocalizedStringKey("analysis." + op.rawValue)).tag(op)
                }
            }.pickerStyle(.segmented)
            Text(LocalizedStringKey("analysis." + operation.rawValue + ".hint")).font(.footnote)
            HStack {
                TextField(LocalizedStringKey(operation == .derivative ? "math.x" : "analysis.lower"), text: $lower)
                    .accessibilityIdentifier("analysis.lower")
                if operation != .derivative {
                    TextField("analysis.upper", text: $upper).accessibilityIdentifier("analysis.upper")
                }
            }.textFieldStyle(.roundedBorder).frame(minHeight: minTouchTarget)
            Button("analysis.calculate") { message = nil; output = nil; pending = request }
                .buttonStyle(WorkspaceButtonStyle()).disabled(source.isEmpty || pending != nil)
                .accessibilityIdentifier("analysis.calculate")
            if pending != nil { ProgressView() }
            if let message { Text(LocalizedStringKey(message)).font(.footnote) }
            if let output {
                Text(verbatim: output).textSelection(.enabled).accessibilityIdentifier("analysis.result")
                Button("math.append") { source = output }
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("analysis.insert")
            }
        }
        .onChange(of: request) { _ in pending = nil; output = nil; message = nil }
        .task(id: pending) {
            guard let ticket = pending else { return }
            let result = await Task.detached(priority: .userInitiated) { try ticket.calculate() }.result
            guard !Task.isCancelled, pending == ticket, ticket == request else { return }
            pending = nil
            switch result {
            case .success(let value):
                output = value
                if value == nil { message = "analysis.empty" }
            case .failure(let error):
                message = (error as? MathIssue) == .syntax ? "math.noValue" : "analysis.error"
            }
        }
    }
}
