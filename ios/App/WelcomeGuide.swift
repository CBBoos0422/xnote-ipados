import SwiftUI

/// 使用真实工具的图标说明操作。教学只展示示意图，不生成示例文档或更改书写偏好。
struct WelcomeGuide: View {
    let finish: () -> Void
    @State private var index = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    private let lessons = [
        Lesson("start", "plus", "square.and.arrow.down", "sidebar.left"),
        Lesson("write", "slider.horizontal.3", "hand.draw", "arrow.up.left.and.arrow.down.right"),
        Lesson("class", "plus.circle", "pencil.and.ruler", "function")
    ]

    var body: some View {
        VStack(spacing: Space.s8) {
            HStack {
                Label("XNotes", systemImage: "book.closed").font(.headline)
                Spacer()
                Button("guide.skip", action: finish)
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("guide.skip")
            }
            if reduceMotion {
                page(lessons[index]).id(index)
            } else {
                TabView(selection: $index) {
                    ForEach(lessons.indices, id: \.self) { number in
                        page(lessons[number]).tag(number)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
            }
            HStack(spacing: Space.s8) {
                ForEach(lessons.indices, id: \.self) { number in
                    Capsule().fill(index == number ? palette.ink : palette.line)
                        .frame(width: index == number ? Space.s24 : Space.s8, height: Space.s8)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: NSLocalizedString("guide.progress", comment: ""), index + 1, lessons.count)))
            .accessibilityIdentifier("guide.progress")
            .padding(.bottom, Space.s8)
            HStack(spacing: Space.s8) {
                if index > 0 {
                    Button { move(-1) } label: { WorkspaceIcon(key: "guide.back", symbol: "chevron.backward") }
                        .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("guide.back")
                }
                let last = index == lessons.count - 1
                Button {
                    if last { finish() } else { move(1) }
                } label: {
                    Text(LocalizedStringKey(last ? "guide.finish" : "guide.next"))
                        .font(.headline).frame(maxWidth: .infinity, minHeight: minTouchTarget)
                }
                .buttonStyle(WorkspaceButtonStyle(selected: true))
                .accessibilityIdentifier(last ? "guide.finish" : "guide.next")
            }
        }
        .frame(maxWidth: WorkspaceMetrics.guideWidth, maxHeight: WorkspaceMetrics.guideHeight)
        .padding(Space.s16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(palette.ink).background(palette.paper.ignoresSafeArea())
    }

    private func move(_ delta: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
            index = min(lessons.count - 1, max(0, index + delta))
        }
    }

    private func page(_ lesson: Lesson) -> some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: Space.s24) {
                    if area.size.height > WorkspaceMetrics.guideArtHeight * 2 {
                        GuideIllustration(name: lesson.name, palette: palette)
                            .frame(height: min(WorkspaceMetrics.guideArtHeight, area.size.height / 3))
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: lesson.text("title"))
                        .font(.largeTitle.bold()).multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("guide.\(lesson.name)")
                    VStack(alignment: .leading, spacing: Space.s16) {
                        ForEach(lesson.icons.indices, id: \.self) { row in
                            HStack(alignment: .center, spacing: Space.s16) {
                                Image(systemName: lesson.icons[row])
                                    .font(.title2).frame(width: minTouchTarget, height: minTouchTarget)
                                    .background(palette.surface, in: RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius, style: .continuous))
                                    .accessibilityHidden(true)
                                Text(verbatim: lesson.text(String(row)))
                                    .font(.body).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("guide.\(lesson.name).tip.\(row)")
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, Space.s16)
                .frame(minHeight: area.size.height)
            }
        }
    }

    private struct Lesson {
        let name: String
        let icons: [String]
        init(_ name: String, _ icons: String...) { self.name = name; self.icons = icons }

        // 先构建普通字符串，再按完整键查表。直接插值到 LocalizedStringKey 会查找带占位符的格式串。
        func text(_ field: String) -> String {
            let key = "guide.\(name).\(field)"
            return NSLocalizedString(key, comment: "")
        }
    }
}

private struct GuideIllustration: View {
    let name: String
    let palette: WorkspacePalette

    var body: some View {
        Canvas { context, size in
            // 使用固定设计坐标绘制纸张、墨迹与函数，随窗口等比缩放。
            let scale = min(size.width / 320, size.height / 200)
            context.translateBy(x: (size.width - 320 * scale) / 2, y: (size.height - 200 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let cover = Path(roundedRect: CGRect(x: 68, y: 16, width: 200, height: 174), cornerRadius: 18)
            context.fill(cover, with: .color(palette.ink))
            let sheet = Path(roundedRect: CGRect(x: 58, y: 8, width: 200, height: 174), cornerRadius: 18)
            context.fill(sheet, with: .color(palette.paper))
            context.stroke(sheet, with: .color(palette.ink), lineWidth: 2)
            var rules = Path()
            for y in stride(from: 38, through: 158, by: 20) {
                rules.move(to: CGPoint(x: 78, y: y))
                rules.addLine(to: CGPoint(x: 238, y: y))
            }
            if name == "class" {
                for x in stride(from: 78, through: 238, by: 20) {
                    rules.move(to: CGPoint(x: x, y: 38))
                    rules.addLine(to: CGPoint(x: x, y: 158))
                }
            }
            context.stroke(rules, with: .color(palette.line), lineWidth: 1)
            if name == "start" {
                var binding = Path()
                for y in stride(from: 36, through: 156, by: 24) {
                    binding.move(to: CGPoint(x: 48, y: y))
                    binding.addLine(to: CGPoint(x: 72, y: y))
                }
                context.stroke(binding, with: .color(palette.ink), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                context.draw(Text("XNotes").font(.system(size: TextSize.title, weight: .bold, design: .serif)).foregroundColor(palette.ink), at: CGPoint(x: 162, y: 94))
            } else {
                var line = Path()
                if name == "class" {
                    var axes = Path()
                    axes.move(to: CGPoint(x: 78, y: 98)); axes.addLine(to: CGPoint(x: 238, y: 98))
                    axes.move(to: CGPoint(x: 158, y: 38)); axes.addLine(to: CGPoint(x: 158, y: 158))
                    context.stroke(axes, with: .color(palette.secondary), lineWidth: 2)
                    line.move(to: CGPoint(x: 86, y: 50))
                    line.addQuadCurve(to: CGPoint(x: 230, y: 50), control: CGPoint(x: 158, y: 222))
                } else {
                    line.move(to: CGPoint(x: 86, y: 124))
                    line.addCurve(to: CGPoint(x: 136, y: 92), control1: CGPoint(x: 156, y: 10), control2: CGPoint(x: 158, y: 38))
                    line.addCurve(to: CGPoint(x: 224, y: 66), control1: CGPoint(x: 86, y: 194), control2: CGPoint(x: 166, y: 92))
                }
                context.stroke(line, with: .color(palette.ink), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            let badge = CGRect(x: 224, y: 126, width: 68, height: 68)
            context.fill(Path(ellipseIn: badge), with: .color(palette.ink))
            context.stroke(Path(ellipseIn: badge), with: .color(palette.paper), lineWidth: 4)
            let symbol = name == "start" ? "plus" : name == "write" ? "pencil.tip" : "function"
            let icon = context.resolve(Image(systemName: symbol).renderingMode(.template))
            context.draw(icon, in: badge.insetBy(dx: 20, dy: 20))
        }.foregroundColor(palette.paper)
    }
}
