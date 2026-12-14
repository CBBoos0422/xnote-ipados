import InkRenderer
import SwiftUI

struct OriginalInkPreview: View {
    let reading: InkReading
    var body: some View {
        Canvas { context, size in
            let bounds = reading.strokes.joined().reduce(CGRect.null) {
                $0.union(CGRect(origin:$1,size:CGSize(width:1,height:1)))
            }
            guard !bounds.isNull else { return }
            let zoom = min(size.width/bounds.width,size.height/bounds.height)*0.85
            func fit(_ p: CGPoint) -> CGPoint {
                CGPoint(x:(p.x-bounds.midX)*zoom+size.width/2, y:(p.y-bounds.midY)*zoom+size.height/2)
            }
            for stroke in reading.strokes {
                guard let first = stroke.first else { continue }
                if stroke.count == 1 {
                    let p = fit(first)
                    context.fill(Path(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4)),with:.color(.primary))
                } else {
                    var path = Path()
                    path.addLines(stroke.map(fit))
                    context.stroke(path,with:.color(.primary),style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                }
            }
        }.frame(height:WorkspaceMetrics.header)
            .accessibilityLabel(Text("math.original")).accessibilityIdentifier("math.original")
    }
}

struct MathControls: View {
    @Binding var source: String
    @Binding var argument: String
    let calculation: FormulaCalculation?
    private var isGraph: Bool { source.hasPrefix(#"\plot{"#) && source.hasSuffix("}") }
    private var result: FormulaCalculation? {
        guard let calculation, calculation.source == source, calculation.argument == argument else { return nil }
        return calculation
    }

    var body: some View {
        VStack(alignment:.leading,spacing:Space.s4) {
            HStack(spacing:Space.s8) {
                // 输入过程中结果会暂时失效，保留输入框和键盘焦点直到公式本身改变。
                if calculation?.source == source && calculation?.variable == true {
                    Text("x =")
                    TextField("x",text:$argument).textFieldStyle(.roundedBorder)
                        .frame(maxWidth:WorkspaceMetrics.thumbnailWidth).accessibilityIdentifier("math.x")
                }
                if let value = result?.value {
                    Text("≈ " + value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityIdentifier("math.result")
                    Button("math.append") {
                        if let inserted = result?.insert { source = inserted }
                    }.buttonStyle(.borderless).accessibilityIdentifier("math.append")
                }
                Spacer(minLength:Space.s4)
                Button {
                    if isGraph { source = String(source.dropFirst(6).dropLast()) }
                    else { source = #"\plot{"# + (source.isEmpty ? "x^2;sin(x)" : source) + "}" }
                } label: {
                    Label(LocalizedStringKey(isGraph ? "math.unplot" : "math.plot"),systemImage:"waveform.path.ecg")
                }.buttonStyle(.borderless).accessibilityIdentifier("math.plot")
            }.frame(minHeight:minTouchTarget)
            if isGraph {
                Text("math.plotHint").font(.footnote).foregroundColor(.secondary)
            } else if let message = result?.message {
                Text(LocalizedStringKey(message)).font(.footnote).foregroundColor(.secondary)
            }
        }
    }
}
