import SwiftUI
import PDFPlatform

/// 分块浏览而非为整份 PDF 持有缩略图；最多七个小图和一个串行 PDFKit 请求队列。
struct PagesSidebar: View {
    @ObservedObject var editor: EditingDocument
    let close: () -> Void
    @State private var start: Int32 = 0
    @State private var pageNumber = ""
    @State private var failure = false
    @State private var deleting = false
    @FocusState private var enteringPage: Bool
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    private var lower: Int32 { min(max(0, start), max(0, editor.pageCount - 1)) }
    private var upper: Int32 { lower + min(7, editor.pageCount - lower) }
    var body: some View {
        VStack(spacing: Space.s8) {
            HStack {
                Text("pages.title").font(.system(size: TextSize.heading, weight: .semibold))
                Spacer()
                Menu {
                    Button("pages.moveEarlier") { edit { try editor.movePage(by: -1) } }.disabled(editor.pageIndex == 0).accessibilityIdentifier("pages.moveEarlier")
                    Button("pages.moveLater") { edit { try editor.movePage(by: 1) } }.disabled(editor.pageIndex + 1 == editor.pageCount).accessibilityIdentifier("pages.moveLater")
                    Button("pages.delete", role: .destructive) { deleting = true }.disabled(editor.pageCount <= 1).accessibilityIdentifier("pages.delete")
                } label: { WorkspaceIcon(key: "pages.actions", symbol: "ellipsis") }
                    .disabled(!editor.canManagePages).accessibilityIdentifier("pages.actions")
                Button(action: close) { WorkspaceIcon(key: "pages.close", symbol: "xmark") }.accessibilityIdentifier("pages.close")
            }
            if !editor.canManagePages { Text("pages.linkedContent").foregroundColor(palette.secondary) }
            HStack(spacing: Space.s4) {
                // 带提交键的数字键盘让用户直接跳页；浮动 numberPad 的外部点击可能只收起键盘。
                TextField("pages.number", text: $pageNumber).keyboardType(.numbersAndPunctuation).submitLabel(.go)
                    .focused($enteringPage)
                    .onSubmit(jump).frame(minHeight: minTouchTarget).accessibilityIdentifier("pages.number")
                Text("/\(editor.pageCount)").monospacedDigit()
                Button(action: jump) { WorkspaceIcon(key: "pages.go", symbol: "arrow.right") }.accessibilityIdentifier("pages.go")
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: Space.s8) {
                        ForEach(Array(lower..<upper), id: \.self) { index in
                            Button { navigate(index) } label: {
                                VStack(spacing: Space.s4) {
                                    PageThumbnail(editor: editor, index: index)
                                    Text("\(index + 1)").monospacedDigit()
                                }.padding(Space.s8).frame(maxWidth: .infinity)
                            }.buttonStyle(WorkspaceButtonStyle(selected: editor.pageIndex == index))
                                .accessibilityLabel(Text(String(format: NSLocalizedString("pages.page", comment: ""), index + 1)))
                                .accessibilityIdentifier("pages.item.\(index)").id(index)
                        }
                    }
                }.onChange(of: editor.pageIndex) { index in scroll.scrollTo(index, anchor: .center) }
                    .onAppear { scroll.scrollTo(editor.pageIndex, anchor: .center) }
            }
            HStack {
                Button { start = max(0, lower - 7) } label: { WorkspaceIcon(key: "pages.previousGroup", symbol: "chevron.up") }.disabled(lower == 0)
                Spacer()
                Text("\(lower + 1)–\(upper)").monospacedDigit()
                Spacer()
                Button { start = upper } label: { WorkspaceIcon(key: "pages.nextGroup", symbol: "chevron.down") }.disabled(upper == editor.pageCount)
            }
        }.font(.system(size: TextSize.body)).buttonStyle(WorkspaceButtonStyle())
            .foregroundColor(palette.ink).padding(Space.s8).background(palette.paper)
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
            .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
            .onAppear { followPage() }
            .onChange(of: editor.pageIndex) { _ in followPage() }
            .onChange(of: editor.pageCount) { _ in followPage() }
            .alert("pages.invalid", isPresented: $failure) { Button("common.ok", role: .cancel) {} }
            .confirmationDialog("pages.deleteMessage", isPresented: $deleting, titleVisibility: .visible) {
                Button("pages.delete", role: .destructive) { edit { try editor.removePage() } }.accessibilityIdentifier("pages.deleteConfirm")
                Button("common.cancel", role: .cancel) {}
            }
    }
    private func followPage() { start = editor.pageIndex / 7 * 7; pageNumber = String(editor.pageIndex + 1) }
    private func jump() {
        guard let number = Int32(pageNumber.trimmingCharacters(in: .whitespacesAndNewlines)), number >= 1, number <= editor.pageCount else { failure = true; return }
        enteringPage = false; navigate(number - 1)
    }
    private func navigate(_ index: Int32) { do { try editor.navigate(to: index) } catch { failure = true } }
    private func edit(_ action: () throws -> Void) { do { try action() } catch { failure = true } }
}

private struct PageThumbnail: View {
    @ObservedObject var editor: EditingDocument
    let index: Int32
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFit() }
            else if failed { Image(systemName: "exclamationmark.triangle").accessibilityLabel(Text("pages.previewFailed")) }
            else { ProgressView().tint(.black) }
        }.frame(height: WorkspaceMetrics.pagePreviewHeight).frame(maxWidth: .infinity).background(Color.white).foregroundColor(.black)
            .task(id: "\(editor.id):\(editor.revision):\(index)") {
                image = nil; failed = false
                do {
                    let snapshot = try editor.canvasSnapshot(at: index), pdf = editor.pdfRenderer
                    let worker = Task.detached(priority: .utility) { () async throws -> CGImage? in
                        var background: CGImage?
                        if let page = snapshot.page.pdfPage, let pdf {
                            background = try await pdf.preview(page: page.intValue, width: 240, height: 300).image
                        }
                        try Task.checkCancellation()
                        return try snapshot.pageThumbnail(background: background)
                    }
                    let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                    guard !Task.isCancelled else { return }; image = result; failed = result == nil
                } catch { if !Task.isCancelled { failed = true } }
            }
            .onDisappear { image = nil }
    }
}
