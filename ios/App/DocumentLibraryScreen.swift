import SwiftUI

struct DocumentLibraryScreen: View {
    @StateObject private var library = DocumentLibraryModel.shared
    @State private var owner = UUID()
    @State private var editor: EditingDocument?
    @State private var busy = false
    @State private var failure = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            if let editor {
                DocumentSessionScreen(editor: editor, close: close)
            } else {
                HStack {
                    Text("library.title").font(.system(size: TextSize.heading)).accessibilityIdentifier("library.title")
                    Spacer()
                    Button("library.create", action: create).buttonStyle(ProbeButtonStyle(selected: true))
                        .accessibilityIdentifier("library.create")
                }
                if library.documents.isEmpty {
                    Text("library.empty").font(.system(size: TextSize.body))
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: Space.s8) {
                            ForEach(library.documents, id: \.id) { record in
                                Button { open(record.id) } label: {
                                    HStack {
                                        Text(record.title)
                                        Spacer()
                                        Text(record.modified, style: .date)
                                    }.frame(minHeight: minTouchTarget)
                                        // 行中间是 Spacer；整行都必须命中，不能只点到文字时才打开。
                                        .contentShape(Rectangle())
                                }.buttonStyle(ProbeButtonStyle(selected: false))
                                    .accessibilityIdentifier("library.document.\(record.id)")
                            }
                        }
                    }
                }
            }
            if busy { ProgressView().tint(scheme == .dark ? .white : .black).accessibilityIdentifier("library.busy") }
        }
        .padding(Space.s16)
        .foregroundColor(scheme == .dark ? .white : .black)
        .background(scheme == .dark ? Color.black : Color.white)
        .disabled(busy)
        .task { do { try await library.refresh() } catch { failure = true } }
        .onChange(of: phase) { value in if value == .background { Task { await library.saveAll() } } }
        .alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text("document.preserved") }
    }
    private func create() {
        busy = true
        Task { defer { busy = false }; do { editor = try await library.create(owner: owner) } catch { failure = true } }
    }
    private func open(_ id: String) {
        busy = true
        Task { defer { busy = false }; do { editor = try await library.open(id, owner: owner) } catch { failure = true } }
    }
    private func close() {
        guard let current = editor else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await library.release(current.id, owner: owner); editor = nil } catch { failure = true }
        }
    }
}

private struct DocumentSessionScreen: View {
    @ObservedObject var editor: EditingDocument
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var failure = false
    var body: some View {
        VStack(spacing: Space.s16) {
            HStack(spacing: Space.s16) {
                Button("document.close", action: close).buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("document.close")
                Text(editor.title).font(.system(size: TextSize.heading)).accessibilityIdentifier("document.title")
                Spacer()
                Text(LocalizedStringKey(editor.saveKey)).accessibilityIdentifier("document.saveStatus")
                Button("document.save") { Task { do { try await editor.save() } catch { failure = true } } }
                    .buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("document.save")
            }
            HStack(spacing: Space.s8) {
                ForEach(DrawingTool.allCases, id: \.rawValue) { tool in
                    Button { editor.tool = tool } label: { Text(NSLocalizedString("tool." + tool.rawValue, comment: "")) }
                        .buttonStyle(ProbeButtonStyle(selected: editor.tool == tool))
                        .accessibilityIdentifier("tool.\(tool.rawValue)")
                }
                Spacer()
                #if XNOTES_UI_TESTING
                if ProcessInfo.processInfo.arguments.contains("--ink-ui-testing") {
                    Button("test.replay") { editor.testInkReplay += 1 }
                        .buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("test.inkReplay")
                    Button("Cancel replay") { editor.testInkCancel += 1 }
                        .buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("test.inkCancel")
                    Text(editor.testInkEvidence()).accessibilityIdentifier("test.inkEvidence")
                }
                #endif
            }
            PagedCanvas(editor: editor).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button("document.previousPage") { perform { try editor.navigate(by: -1) } }
                    .disabled(editor.pageIndex == 0).accessibilityIdentifier("document.previousPage")
                Text("\(editor.pageIndex + 1)/\(editor.pageCount)").accessibilityIdentifier("document.pageNumber")
                Button("document.nextPage") { perform { try editor.navigate(by: 1) } }
                    .disabled(editor.pageIndex + 1 == editor.pageCount).accessibilityIdentifier("document.nextPage")
                Button("document.addPage") { perform { try editor.appendPage() } }.accessibilityIdentifier("document.addPage")
                Button("document.undo") { perform { try editor.undo() } }.disabled(!editor.canUndo).accessibilityIdentifier("document.undo")
                Button("document.redo") { perform { try editor.redo() } }.disabled(!editor.canRedo).accessibilityIdentifier("document.redo")
                Spacer()
                #if XNOTES_UI_TESTING
                if ProcessInfo.processInfo.arguments.contains("--document-ui-testing") {
                    Button("test.replay") { do { try editor.replayStorageSample() } catch { failure = true } }
                        .buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("test.storageReplay")
                }
                #endif
            }.font(.system(size: TextSize.body)).buttonStyle(ProbeButtonStyle(selected: false))
        }.alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text("document.preserved") }
    }
    private func perform(_ action: () throws -> Void) { do { try action() } catch { failure = true } }
}
