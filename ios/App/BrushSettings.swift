import SwiftUI
import InkRenderer

extension Double {
    func clampedBrush(fallback: Double) -> Double { isFinite && (1...144).contains(self) ? self : fallback }
    var clampedOpacity: Double { isFinite && (0.1...1).contains(self) ? self : 0.9 }
}

enum PenNib: String, CaseIterable, Codable { case pressure, uniform, calligraphy, gel, brush, pencil, dashed, speed, taper }

struct InkColor: RawRepresentable, Hashable, Codable {
    let rawValue: String
    static let black = InkColor(rawValue: "black")!
    static let yellow = InkColor(rawValue: "yellow")!
    static let allCases = ["black", "gray", "red", "blue", "yellow"].compactMap(InkColor.init(rawValue:))
    init?(rawValue: String) {
        if ["black", "gray", "red", "blue", "yellow"].contains(rawValue) { self.rawValue = rawValue }
        else {
            guard rawValue.count == 7, rawValue.first == "#", rawValue.dropFirst().allSatisfy(\.isHexDigit),
                  UInt32(rawValue.dropFirst(), radix: 16) != nil else { return nil }
            self.rawValue = rawValue.uppercased()
        }
    }
    var argb: Int32 {
        switch rawValue {
        case "black": return Int32(bitPattern: 0xff000000)
        case "gray": return Int32(bitPattern: 0xff777777)
        case "red": return Int32(bitPattern: 0xffc62828)
        case "blue": return Int32(bitPattern: 0xff1565c0)
        case "yellow": return Int32(bitPattern: 0xffffd54f)
        default: return Int32(bitPattern: 0xff000000 | (UInt32(rawValue.dropFirst(), radix: 16) ?? 0))
        }
    }
    var color: Color {
        let bits = UInt32(bitPattern: argb)
        return Color(red: Double((bits >> 16) & 255) / 255, green: Double((bits >> 8) & 255) / 255, blue: Double(bits & 255) / 255)
    }
}

struct PageSizeChooser: View {
    @ObservedObject var editor: EditingDocument
    @Environment(\.dismiss) private var dismiss
    @State private var width = 210.0
    @State private var height = 297.0
    @State private var landscape = false
    @State private var failed = false
    private let sizes: [(String, Double, Double)] = [("A3",297,420),("A4",210,297),("A5",148,210),("B5",176,250),("Letter",215.9,279.4)]
    var body: some View {
        NavigationView {
            Form {
                Section {
                    ForEach(sizes.indices,id:\.self) { i in
                        let item = sizes[i]
                        Button { width = item.1; height = item.2 } label: {
                            HStack {
                                Text(item.0); Spacer()
                                if width == item.1 && height == item.2 { Image(systemName:"checkmark") }
                            }
                        }
                    }
                }
                Section {
                    Toggle("paper.landscape",isOn:$landscape)
                    HStack {
                        Text("paper.width")
                        TextField("mm",value:$width,format:.number).keyboardType(.decimalPad)
                    }
                    HStack {
                        Text("paper.height")
                        TextField("mm",value:$height,format:.number).keyboardType(.decimalPad)
                    }
                    if failed { Text("document.preserved") }
                }
            }.navigationTitle("paper.newSize")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("document.addPage") {
                        let short = min(width,height), long = max(width,height)
                        do {
                            try editor.appendPage(sizeMM: CGSize(width:landscape ? long : short, height:landscape ? short : long))
                            dismiss()
                        } catch { failed = true }
                    }.disabled(!(25...1000).contains(width) || !(25...1000).contains(height))
                }
            }
        }.navigationViewStyle(.stack).tint(.primary)
    }
}

struct PaperChooser: View {
    @ObservedObject var editor: EditingDocument
    @Environment(\.dismiss) private var dismiss
    @State private var selected = 0
    @State private var millimeters = 5.0
    @State private var all = false
    @State private var error = false
    private let options: [(String, String, Int)] = [
        ("blank","none",0), ("grid","grid",0), ("lines","lines",0), ("dots","dots",0),
        ("axes","grid",1), ("cornell","lines",2), ("double","lines",3), ("triple","lines",4),
        ("review","none",5), ("schedule","none",6), ("language","lines",7), ("music","lines",8),
        ("polar","none",9), ("isometric","none",10), ("log","lines",11), ("calendar","none",12),
        ("vocabulary","lines",13), ("tian","grid",14), ("mi","grid",15)
    ]
    var body: some View {
        NavigationView {
            Form {
                Section {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum: WorkspaceMetrics.pagePreviewHeight),spacing:Space.s8)],spacing:Space.s8) {
                        ForEach(0..<(editor.isCanvas ? 4 : options.count), id: \.self) { index in
                            Button { selected = index } label: {
                                VStack(spacing:Space.s8) {
                                    PaperSample(pattern:options[index].1,layout:options[index].2)
                                        .frame(width:WorkspaceMetrics.thumbnailWidth,height:WorkspaceMetrics.pagePreviewHeight)
                                    Text(LocalizedStringKey("paper." + options[index].0)).lineLimit(2)
                                }.padding(Space.s8).frame(maxWidth:.infinity)
                            }.buttonStyle(WorkspaceButtonStyle(selected:selected == index))
                                .accessibilityIdentifier("paper." + options[index].0)
                        }
                    }
                }
                Section {
                    Stepper("\(Int(millimeters)) mm", value: $millimeters, in: 1...20)
                    if !editor.isCanvas { Toggle("paper.all", isOn: $all) }
                }
                if error { Text("document.preserved") }
            }
            .navigationTitle("paper.title")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.ok") {
                        do {
                            let option = options[selected]
                            let spacing = max(1, millimeters * editor.dpi / 25.4)
                            try editor.applyPaper(PaperTemplate(pattern: option.1, spacing: spacing, layout: option.2), all: all)
                            dismiss()
                        } catch { self.error = true }
                    }.accessibilityIdentifier("paper.apply")
                }
            }
        }.navigationViewStyle(.stack).tint(.primary)
        .onAppear {
            let paper = editor.paper
            selected = options.firstIndex { $0.1 == paper.pattern && $0.2 == paper.layout } ?? 0
            millimeters = max(1, min(20, (paper.spacing * 25.4 / editor.dpi).rounded()))
        }
    }
}

private struct PaperSample: View {
    let pattern: String
    let layout: Int
    var body: some View {
        Canvas { context,size in
            let page = CGRect(origin:.zero,size:size)
            context.fill(Path(page),with:.color(.white))
            let template = PaperTemplate(pattern:pattern,spacing:10,layout:layout)
            if let mesh = template.mesh(in:page) {
                var path = Path()
                for i in stride(from:0,to:mesh.vertices.count,by:3) {
                    let v = mesh.vertices[i]
                    path.move(to:CGPoint(x:CGFloat(v.x),y:CGFloat(v.y)))
                    for offset in 1...2 {
                        let p = mesh.vertices[i+offset]
                        path.addLine(to:CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)))
                    }
                    path.closeSubpath()
                }
                context.fill(path,with:.color(.gray))
            }
        }.overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
    }
}

struct BrushSettings: View {
    @State private var hex = ""
    @State private var contentHeight: CGFloat = 0
    @AppStorage("brush.favorites") private var presets = Data()
    @ObservedObject var editor: EditingDocument
    var colorsOnly = false
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    var body: some View {
        ScrollView {
            controls
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { contentHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { contentHeight = $0 }
                })
        }
        .frame(idealWidth: WorkspaceMetrics.brushPanel, maxWidth: WorkspaceMetrics.brushPanel,
               idealHeight: contentHeight > 0 ? contentHeight : nil,
               maxHeight: contentHeight > 0 ? contentHeight : nil)
        .background(palette.paper)
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            Text(LocalizedStringKey(colorsOnly ? "brush.color" : "tool." + editor.tool.rawValue)).font(.system(size: TextSize.heading, weight: .semibold))
            if !colorsOnly && editor.tool == .lasso {
                Toggle("selection.rect", isOn:$editor.rectangularSelection)
                Text("selection.hint")
            }
            if !colorsOnly && editor.tool == .eraser {
                Toggle("eraser.partial", isOn: $editor.partialErase).accessibilityIdentifier("eraser.partial")
                Toggle("eraser.markers", isOn: $editor.markerEraseOnly)
                Toggle("eraser.color", isOn: $editor.matchInkColor)
                if editor.matchInkColor {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minTouchTarget), spacing: Space.none)]) {
                        ForEach(InkColor.allCases,id:\.rawValue) { color in
                            Button { editor.brushColor = color } label: {
                                Circle().fill(color.color).frame(width:Space.s24,height:Space.s24)
                            }.buttonStyle(WorkspaceButtonStyle(selected:editor.brushColor == color))
                            .accessibilityLabel(Text(LocalizedStringKey("color." + color.rawValue)))
                        }
                    }
                }
                Toggle("eraser.return", isOn: $editor.returnAfterErasing)
            }
            if !colorsOnly && editor.tool == .pen {
                Text("brush.nib")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s4), count: 3), spacing: Space.s4) {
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
                HStack {
                    Text("brush.stabilizer")
                    Slider(value: $editor.stabilizer, in: 0...2, step: 0.1)
                        .tint(palette.ink).accessibilityLabel(Text("brush.stabilizer"))
                        .accessibilityIdentifier("brush.stabilizer")
                    Text("\(Int((editor.stabilizer * 100).rounded()))%").monospacedDigit()
                }.frame(minHeight: minTouchTarget)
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minTouchTarget), spacing: Space.none)]) {
                    ForEach(InkColor.allCases, id: \.rawValue) { color in
                        Button { editor.brushColor = color } label: {
                            Circle().fill(color.color).frame(width: WorkspaceMetrics.inkSwatch, height: WorkspaceMetrics.inkSwatch)
                                .overlay(Circle().stroke(editor.brushColor == color ? palette.paper : palette.ink, lineWidth: 1))
                        }.buttonStyle(WorkspaceButtonStyle(selected: editor.brushColor == color))
                            .accessibilityLabel(Text(LocalizedStringKey("color." + color.rawValue)))
                            .accessibilityIdentifier("brush.color." + color.rawValue)
                    }
                    ColorPicker("brush.color", selection: Binding(get: { editor.brushColor.color }, set: { color in
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        func byte(_ component: CGFloat) -> Int { Int((min(1,max(0,component))*255).rounded()) }
                        if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a),
                           let picked = InkColor(rawValue: String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))) {
                            editor.brushColor = picked
                        }
                    }), supportsOpacity: false).labelsHidden().frame(minWidth: minTouchTarget, minHeight: minTouchTarget)
                }
                HStack {
                    TextField("#RRGGBB", text: $hex).textFieldStyle(.roundedBorder)
                        .disableAutocorrection(true)
                    Button("common.ok") {
                        if let color = InkColor(rawValue: hex) { editor.brushColor = color; hex = "" }
                    }.buttonStyle(WorkspaceButtonStyle()).disabled(InkColor(rawValue: hex) == nil)
                    if editor.tool == .pen || editor.tool == .highlighter {
                        Button {
                            let pen = BrushPreset(editor)
                            presets = BrushPreset.encode([pen] + BrushPreset.read(presets).filter { $0 != pen })
                        } label: { WorkspaceIcon(key: "brush.favorite", symbol: "star") }
                        .accessibilityIdentifier("brush.favorite")
                    }
                }
            }
        }.font(.system(size: TextSize.body)).foregroundColor(palette.ink)
            .padding(Space.s16).frame(maxWidth: WorkspaceMetrics.brushPanel).background(palette.paper)
    }
}

struct BrushPreset: Codable, Hashable {
    let marker: Bool
    let nib: PenNib
    let color: InkColor
    let width: Double
    let opacity: Double
    @MainActor init(_ editor: EditingDocument) {
        marker = editor.tool == .highlighter; nib = editor.penNib
        color = editor.brushColor; width = editor.brushWidth; opacity = editor.markerOpacity
    }
    static func read(_ data: Data) -> [Self] {
        (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
    static func encode(_ values: [Self]) -> Data {
        (try? JSONEncoder().encode(values)) ?? Data()
    }
    @MainActor func apply(to editor: EditingDocument) {
        editor.drafting = .free
        editor.tool = marker ? .highlighter : .pen
        if marker { editor.markerOpacity = opacity } else { editor.penNib = nib }
        editor.brushColor = color; editor.brushWidth = width
    }
}

struct FavoriteBrushes: View {
    @ObservedObject var editor: EditingDocument
    @AppStorage("brush.favorites") private var presets = Data()
    var body: some View {
        let pens = BrushPreset.read(presets)
        if !pens.isEmpty {
            FloatingWorkspacePanel(name: "favorites", vertical: true, x: 1, y: 0.5) {
                GeometryReader { _ in
                    ScrollView {
                        VStack(spacing: Space.none) {
                            ForEach(pens, id: \.self) { pen in
                                Button { pen.apply(to: editor) } label: {
                                    VStack(spacing: Space.none) {
                                        Image(systemName: pen.marker ? "highlighter" : "pencil.tip")
                                        Capsule().fill(pen.color.color).frame(width: Space.s24, height: Space.s4)
                                            .overlay(Capsule().stroke(Color.secondary, lineWidth: 0.5))
                                    }
                                }.buttonStyle(WorkspaceButtonStyle(selected: (editor.tool == .pen || editor.tool == .highlighter) && BrushPreset(editor) == pen))
                                    .accessibilityLabel(Text(LocalizedStringKey(pen.marker ? "tool.highlighter" : "brush.nib." + pen.nib.rawValue)))
                                    .accessibilityValue(Text("\(Int(pen.width))"))
                                    .contextMenu {
                                        Button("brush.unfavorite") { presets = BrushPreset.encode(pens.filter { $0 != pen }) }
                                    }
                            }
                        }
                    }
                }.frame(width: minTouchTarget, height: CGFloat(min(pens.count, 4)) * minTouchTarget)
            }
        }
    }
}
