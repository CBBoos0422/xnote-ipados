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
            Rectangle().fill(scheme == .dark ? Color.black : Color.white)
                .overlay(Rectangle().stroke(scheme == .dark ? Color.white : Color.black))
                .accessibilityElement().accessibilityLabel(Text("document.page"))
                .accessibilityValue("\(editor.itemCount)").accessibilityIdentifier("document.page")
            HStack {
                Text("document.pages"); Text("\(editor.pageCount)")
                Spacer()
                #if XNOTES_UI_TESTING
                if ProcessInfo.processInfo.arguments.contains("--document-ui-testing") {
                    Button("test.replay") { do { try editor.replayStorageSample() } catch { failure = true } }
                        .buttonStyle(ProbeButtonStyle(selected: false)).accessibilityIdentifier("test.storageReplay")
                }
                #endif
            }.font(.system(size: TextSize.body))
        }.alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text("document.preserved") }
    }
}
