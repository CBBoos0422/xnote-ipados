import SwiftUI
import DocumentStore
import UniformTypeIdentifiers
import LocalStorage

struct DocumentLibraryScreen: View {
    @StateObject private var library = DocumentLibraryModel.shared
    @State private var owner = UUID()
    @State private var editor: EditingDocument?
    @State private var busy = false
    @State private var failure = false
    @State private var sidebar = false
    @State private var query = ""
    @State private var importing = false
    @State private var errorKey = "document.preserved"
    @State private var missingPDF: MissingPDF?
    @State private var folder: String?
    @State private var browseMode = "folder"
    @State private var naming: LibraryNameRequest?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }

    var body: some View {
        GeometryReader { area in
            Group {
                if let editor {
                    DocumentSessionScreen(editor: editor, sidebar: $sidebar, close: close)
                        .id(editor.id)
                        .overlay(alignment: .topLeading) {
                            if sidebar {
                                noteSidebar
                                    .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                    .padding(Space.s8).padding(.top, WorkspaceMetrics.header)
                            }
                        }
                } else {
                    home
                }
            }
            .disabled(busy)
            .overlay {
                if busy {
                    ProgressView().tint(palette.ink).padding(Space.s24)
                        .background(palette.paper).clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
                        .accessibilityIdentifier("library.busy")
                }
            }
        }
        .foregroundColor(palette.ink).background(palette.surface)
        .task { do { try await library.refresh() } catch { failure = true } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, UTType(filenameExtension: "xnote") ?? .data, UTType(filenameExtension: "xcanvas") ?? .data]) { result in
            if case let .success(url) = result { replace(with: nil, source: url) }
        }
        .onChange(of: phase) { value in if value == .background { Task { await library.saveAll() } } }
        .sheet(item: $missingPDF) { request in
            PDFRelinkSheet(request: request, recovered: {
                missingPDF = nil; replace(with: request.documentID)
            }, cancel: { missingPDF = nil })
        }
        .sheet(item: $naming) { request in
            LibraryNameSheet(titleKey: request.documentID == nil ? "files.newFolder" : "files.rename", initial: request.initial) { name in
                if let id = request.documentID { try await library.rename(id, title: name) }
                else { try await library.addFolder(name: name, parent: request.parent) }
            }
        }
        .alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text(LocalizedStringKey(errorKey)) }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: Space.s24) {
            HStack {
                Image(systemName: "book.closed").font(.system(size: TextSize.heading))
                Text("XNotes").font(.system(size: TextSize.heading, weight: .semibold))
                Spacer()
                Text("workspace.local").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
            }
            HStack {
                VStack(alignment: .leading, spacing: Space.s8) {
                    Text("library.title").font(.system(size: TextSize.title, weight: .semibold))
                        .accessibilityIdentifier("library.title")
                    Text("workspace.resume").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                }
                Spacer()
                importButton
                createButton
            }
            search
            browserControls
            if library.documents.isEmpty {
                VStack(spacing: Space.s16) {
                    Image(systemName: "doc.text").font(.system(size: TextSize.title))
                    Text("library.empty").font(.system(size: TextSize.heading))
                    Text("workspace.emptyHint").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                documentRows
            }
        }
        .padding(Space.s24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.paper)
    }
    private var noteSidebar: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            HStack {
                Text("library.title").font(.system(size: TextSize.heading, weight: .semibold))
                Spacer()
                Button { sidebar = false } label: { WorkspaceIcon(key: "workspace.hideSidebar", symbol: "sidebar.left") }
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("workspace.hideSidebar")
            }
            search
            browserControls
            createButton
            importButton
            documentRows
        }
        .padding(Space.s8).background(palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
        .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
        // 不在容器设置 identifier：SwiftUI 会把它传播给搜索/新建/关闭按钮，覆盖各自的稳定标识。
    }
    private var search: some View {
        HStack(spacing: Space.s8) {
            Image(systemName: "magnifyingglass").foregroundColor(palette.secondary)
            TextField("workspace.search", text: $query)
                .textFieldStyle(.plain).font(.system(size: TextSize.body))
                .accessibilityIdentifier("library.search")
            if !query.isEmpty {
                Button { query = "" } label: { WorkspaceIcon(key: "workspace.clearSearch", symbol: "xmark") }
                    .buttonStyle(WorkspaceButtonStyle())
            }
        }
        .padding(.horizontal, Space.s8).frame(minHeight: minTouchTarget)
        .background(palette.surface).clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
    }
    @ViewBuilder private var createButton: some View {
        Button { replace(with: nil) } label: {
            Label("library.create", systemImage: "plus").padding(.horizontal, Space.s16)
        }.buttonStyle(WorkspaceButtonStyle(selected: true)).accessibilityIdentifier("library.create")
        Button { replace(with: nil, canvas: true) } label: { WorkspaceIcon(key: "library.createCanvas", symbol: "infinity") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.createCanvas")
    }
    @ViewBuilder private var importButton: some View {
        Button { importing = true } label: { WorkspaceIcon(key: "library.import", symbol: "square.and.arrow.down") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.import")
        #if XNOTES_UI_TESTING
        if ProcessInfo.processInfo.arguments.contains("--pdf-ui-testing") {
            Button("Import test PDF") {
                do { replace(with: nil, source: try EditorTestFixtures.pdf()) } catch { failure = true }
            }.accessibilityIdentifier("test.importPDF")
        }
        if ProcessInfo.processInfo.arguments.contains("--relink-ui-testing") {
            Button("Missing PDF fixture") {
                Task {
                    do { let id = try await library.createMissingPDFFixture(); replace(with: id) }
                    catch { failure = true }
                }
            }.accessibilityIdentifier("test.missingPDF")
        }
        #endif
    }
    private var filtered: [DocumentRecord] {
        library.documents.filter { record in
            let entry = library.catalogState.entries[record.id]
            guard (entry?.trashedAt != nil) == (browseMode == "trash") else { return false }
            if !query.isEmpty { return record.title.localizedCaseInsensitiveContains(query) }
            return browseMode != "folder" || entry?.folder == folder
        }.sorted { left, right in
            if browseMode == "recent" { return (library.catalogState.entries[left.id]?.lastOpened ?? left.modified) > (library.catalogState.entries[right.id]?.lastOpened ?? right.modified) }
            return left.modified > right.modified
        }
    }
    private var browserControls: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            HStack(spacing: Space.none) {
                Menu {
                    Button("files.root") { folder = nil; browseMode = "folder"; query = "" }.accessibilityIdentifier("files.scope.root")
                    Button("files.recent") { browseMode = "recent"; query = "" }.accessibilityIdentifier("files.scope.recent")
                    Button("files.trash") { browseMode = "trash"; query = "" }.accessibilityIdentifier("files.scope.trash")
                } label: { WorkspaceIcon(key: "files.location", symbol: browseMode == "trash" ? "trash" : "folder") }.accessibilityIdentifier("files.location")
                Text(browseMode == "folder" ? folder.map { library.catalogState.path($0) } ?? NSLocalizedString("files.root", comment: "") : NSLocalizedString("files." + browseMode, comment: "")).lineLimit(2)
                Spacer(minLength: Space.none)
                Button { naming = LibraryNameRequest(documentID: nil, parent: folder, initial: "") } label: { WorkspaceIcon(key: "files.newFolder", symbol: "folder.badge.plus") }.disabled(browseMode != "folder").accessibilityIdentifier("files.newFolder")
            }.buttonStyle(WorkspaceButtonStyle())
            if browseMode == "folder", query.isEmpty {
                if let folder {
                    Button { self.folder = library.catalogState.folders[folder]?.parent } label: { Label("files.parent", systemImage: "arrow.up") }.buttonStyle(WorkspaceButtonStyle())
                }
                let children = library.catalogState.folders.values.filter { $0.parent == folder }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                ScrollView { LazyVStack(spacing: Space.none) { ForEach(children) { child in
                    Button { folder = child.id } label: {
                        HStack {
                            Image(systemName: "folder"); Text(child.name); Spacer()
                            if library.catalogState.folders.values.contains(where: { $0.parent == child.id }) { Image(systemName: "chevron.right") }
                        }.frame(maxWidth: .infinity, minHeight: minTouchTarget)
                    }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("files.folder.\(child.id)")
                } } }.frame(height: minTouchTarget * min(CGFloat(children.count), 3))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("files.folders")
            }
        }.font(.system(size: TextSize.body))
    }
    private var documentRows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s4) {
                if filtered.isEmpty {
                    Text("workspace.noResults").font(.system(size: TextSize.body)).foregroundColor(palette.secondary).padding(Space.s16)
                }
                ForEach(filtered, id: \.id) { record in
                    Button {
                        if browseMode == "trash" { fileAction { try await library.setTrashed(record.id, trashed: false) } }
                        else { replace(with: record.id) }
                    } label: {
                        HStack(spacing: Space.s8) {
                            Image(systemName: "doc.text")
                            VStack(alignment: .leading, spacing: Space.s4) {
                                Text(record.title).lineLimit(1)
                                Text(record.modified, style: .date).font(.system(size: TextSize.body))
                                    .opacity(0.65)
                            }
                            Spacer(minLength: Space.s8)
                            if editor?.id == record.id { Image(systemName: "checkmark") }
                            if browseMode == "trash" { Text("files.restore") }
                        }.padding(.horizontal, Space.s8).frame(maxWidth: .infinity, minHeight: minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceButtonStyle(selected: editor?.id == record.id))
                    .accessibilityLabel(Text(record.title))
                    .accessibilityIdentifier("library.document.\(record.id)")
                    .contextMenu {
                        if browseMode == "trash" {
                            Button("files.restore") { fileAction { try await library.setTrashed(record.id, trashed: false) } }
                        } else {
                            Button("files.rename") { naming = LibraryNameRequest(documentID: record.id, parent: nil, initial: record.title) }.accessibilityIdentifier("files.rename")
                            Menu("files.move") {
                                Button("files.root") { fileAction { try await library.move(record.id, folder: nil) } }.accessibilityIdentifier("files.destination.root")
                                ForEach(library.catalogState.folders.values.sorted { library.catalogState.path($0.id) < library.catalogState.path($1.id) }) { destination in
                                    Button(library.catalogState.path(destination.id)) { fileAction { try await library.move(record.id, folder: destination.id) } }.accessibilityIdentifier("files.destination.\(destination.id)")
                                }
                            }.accessibilityIdentifier("files.move")
                            Button("files.toTrash", role: .destructive) { fileAction { try await library.setTrashed(record.id, trashed: true) } }
                                .disabled(editor?.id == record.id).accessibilityIdentifier("files.toTrash")
                        }
                    }
                }
            }
        }
    }

    /// 新文档先取得独立 owner，旧文档保存且关闭成功才替换界面。
    /// 打开失败保留旧会话；busy 阻止并发切换和等待期间继续书写。
    private func replace(with id: String?, source: URL? = nil, canvas: Bool = false) {
        #if XNOTES_UI_TESTING
        NSLog("Library replace requested: busy=%d existing=%d import=%d", busy, id != nil, source != nil)
        #endif
        guard !busy else { return }
        if let id, id == editor?.id { sidebar = false; return }
        busy = true
        let previous = editor
        previous?.suspendInput()
        let previousOwner = owner
        let candidateOwner = UUID()
        Task {
            #if XNOTES_UI_TESTING
            NSLog("Library replace task started")
            #endif
            defer { busy = false }
            var candidate: EditingDocument?
            do {
                try await previous?.save()
                if let source { candidate = try await library.importFile(source, owner: candidateOwner) }
                else if let id { candidate = try await library.open(id, owner: candidateOwner) }
                else { candidate = try await library.create(owner: candidateOwner, canvas: canvas) }
                if id == nil, let candidate, let folder, browseMode == "folder" { try await library.move(candidate.id, folder: folder) }
                if id == nil && browseMode != "folder" { folder = nil; browseMode = "folder" }
                if let previous { try await library.release(previous.id, owner: previousOwner) }
                editor = candidate; owner = candidateOwner; sidebar = false; query = ""
                #if XNOTES_UI_TESTING
                NSLog("Library replace published")
                #endif
            } catch {
                #if XNOTES_UI_TESTING
                NSLog("Library replace failed: %@", error.localizedDescription)
                #endif
                if let candidate { try? await library.release(candidate.id, owner: candidateOwner) }
                if let request = error as? MissingPDF { missingPDF = request; return }
                if error as? DocumentStoreError == .duplicateDocument { errorKey = "document.duplicate" }
                else if error as? PDFStoreError == .missingObject { errorKey = "document.missingPDF" }
                else { errorKey = "document.preserved" }
                failure = true
            }
        }
    }
    private func close() {
        guard !busy, let current = editor else { return }
        busy = true; current.suspendInput()
        Task {
            defer { busy = false }
            do { try await library.release(current.id, owner: owner); editor = nil; sidebar = false; query = "" }
            catch { failure = true }
        }
    }
    private func fileAction(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }; busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { errorKey = error as? CatalogError == .documentInUse ? "files.inUse" : "files.operationFailed"; failure = true }
        }
    }
}

private struct LibraryNameRequest: Identifiable {
    let id = UUID()
    let documentID: String?
    let parent: String?
    let initial: String
}

private struct DocumentSessionScreen: View {
    @ObservedObject var editor: EditingDocument
    @Binding var sidebar: Bool
    let close: () -> Void
    @State private var failure = false
    @State private var sharing: SharedArchive?
    @State private var exported: URL?
    @State private var exporting = false
    @State private var layersVisible = false
    @State private var pagesVisible = false
    @State private var brushSettings = false
    @State private var pencilPaletteSerial = 0
    @State private var colorsOnly = false
    #if XNOTES_UI_TESTING
    @State private var portableEvidence = "pending"
    #endif
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }

    var body: some View {
        VStack(spacing: Space.none) {
            header
            GeometryReader { area in
                let vertical = area.size.width < WorkspaceMetrics.compactWidth && area.size.height > minTouchTarget * 8 + Space.s16
                PagedCanvas(editor: editor)
                    .id(editor.id)
                    .overlay {
                        FloatingWorkspacePanel(name: "tools", vertical: vertical, x: 0.5, y: 0) {
                            if vertical { VStack(spacing: Space.none) { tools } }
                            else { HStack(spacing: Space.none) { tools } }
                        }
                    }
                    .overlay {
                        if !editor.isCanvas { FloatingWorkspacePanel(name: "pages", x: 0.5, y: 1) { pages } }
                    }
                    .overlay(alignment: .topTrailing) {
                        if pagesVisible && !editor.isCanvas {
                            PagesSidebar(editor: editor) { pagesVisible = false }
                                .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                .padding(Space.s8).padding(.top, minTouchTarget + Space.s8)
                        }
                        if layersVisible {
                            LayersSidebar(editor: editor) { layersVisible = false }
                                .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                .padding(Space.s8)
                                .padding(.top, minTouchTarget + Space.s8)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) { testControls }
            }
        }
        .background(palette.surface)
        .onAppear { pencilPaletteSerial = editor.pencilPaletteRequest }
        .onChange(of: editor.id) { _ in
            brushSettings = false; pencilPaletteSerial = editor.pencilPaletteRequest
        }
        .onChange(of: editor.pencilPaletteRequest) { serial in
            colorsOnly = editor.pencilPalette == .colors
            if (serial - pencilPaletteSerial) % 2 != 0 { brushSettings.toggle() }
            pencilPaletteSerial = serial
        }
        .sheet(item: $sharing, onDismiss: {
            if let exported { Task { await DocumentLibraryModel.shared.releaseExport(exported) }; self.exported = nil }
        }) { ArchiveShare(url: $0.url) }
        .alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text("document.preserved") }
    }
    private var header: some View {
        HStack(spacing: Space.s8) {
            Button { sidebar.toggle() } label: { WorkspaceIcon(key: "workspace.toggleSidebar", symbol: "sidebar.left") }
                .buttonStyle(WorkspaceButtonStyle(selected: sidebar)).accessibilityIdentifier("workspace.sidebarToggle")
            Button(action: close) { WorkspaceIcon(key: "workspace.home", symbol: "house") }
                .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.close")
            Text(editor.title).font(.system(size: TextSize.body, weight: .semibold)).lineLimit(1)
                .accessibilityIdentifier("document.title")
            Spacer(minLength: Space.none)
            Button { layersVisible.toggle(); pagesVisible = false } label: { WorkspaceIcon(key: "layers.title", symbol: "square.3.layers.3d") }
                .accessibilityIdentifier("document.layers")
                .buttonStyle(WorkspaceButtonStyle(selected: layersVisible))
            Button {
                guard !exporting else { return }
                exporting = true
                Task {
                    defer { exporting = false }
                    do {
                        let url = try await DocumentLibraryModel.shared.exportDocument(editor)
                        exported = url; sharing = SharedArchive(url: url)
                    } catch { failure = true }
                }
            } label: { WorkspaceIcon(key: "document.export", symbol: "square.and.arrow.up") }
                .disabled(exporting).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.export")
            Text(LocalizedStringKey(editor.saveKey)).font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                .lineLimit(1).accessibilityIdentifier("document.saveStatus")
            Button { Task { do { try await editor.save() } catch { failure = true } } } label: {
                WorkspaceIcon(key: "document.save", symbol: "checkmark.circle")
            }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.save")
        }
        .padding(.horizontal, Space.s8).frame(height: WorkspaceMetrics.header).background(palette.paper)
    }
    @ViewBuilder private var tools: some View {
        ForEach(DrawingTool.allCases, id: \.rawValue) { tool in
            Button { editor.tool = tool } label: { WorkspaceIcon(key: "tool." + tool.rawValue, symbol: symbol(tool)) }
                .buttonStyle(WorkspaceButtonStyle(selected: editor.tool == tool))
                .accessibilityLabel(Text(LocalizedStringKey("tool." + tool.rawValue)))
                .accessibilityIdentifier("tool.\(tool.rawValue)")
        }
        Button { colorsOnly = false; brushSettings.toggle() } label: { WorkspaceIcon(key: "brush.settings", symbol: "slider.horizontal.3") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("brush.settings")
            .popover(isPresented: $brushSettings) { BrushSettings(editor: editor, colorsOnly: colorsOnly) }
        if editor.tool == .lasso {
            Menu {
                Button("selection.delete") { perform { try editor.deleteSelection() } }
                    .accessibilityIdentifier("selection.delete")
                Button("selection.enlarge") { perform { try editor.transformSelection(scale: 1.25, radians: 0) } }.accessibilityIdentifier("selection.enlarge")
                Button("selection.shrink") { perform { try editor.transformSelection(scale: 0.8, radians: 0) } }
                Button("selection.rotateRight") { perform { try editor.transformSelection(scale: 1, radians: .pi / 2) } }
                Button("selection.rotateLeft") { perform { try editor.transformSelection(scale: 1, radians: -.pi / 2) } }
                ForEach(editor.layers.filter { $0.id != editor.activeLayer && $0.visible && !$0.locked }) { layer in
                    Button(String(format: NSLocalizedString("selection.moveLayer", comment: ""), layer.name.isEmpty ? NSLocalizedString("layers.default", comment: "") : layer.name)) {
                        perform { try editor.moveSelection(to: layer.id) }
                    }
                }
                Button("selection.clear") { editor.select(tokens: [], bounds: nil) }
            } label: { WorkspaceIcon(key: "selection.actions", symbol: "ellipsis") }
                .disabled(editor.selectedTokens.isEmpty).accessibilityIdentifier("selection.actions")
        }
        Button { perform { try editor.undo() } } label: { WorkspaceIcon(key: "document.undo", symbol: "arrow.uturn.backward") }
            .disabled(!editor.canUndo).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.undo")
        Button { perform { try editor.redo() } } label: { WorkspaceIcon(key: "document.redo", symbol: "arrow.uturn.forward") }
            .disabled(!editor.canRedo).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.redo")
    }
    private var pages: some View {
        HStack(spacing: Space.none) {
            Button { pagesVisible.toggle(); layersVisible = false } label: { WorkspaceIcon(key: "pages.title", symbol: "rectangle.grid.1x2") }
                .accessibilityIdentifier("document.pages")
            Button { perform { try editor.navigate(by: -1) } } label: { WorkspaceIcon(key: "document.previousPage", symbol: "chevron.left") }
                .disabled(editor.pageIndex == 0).accessibilityIdentifier("document.previousPage")
            Text("\(editor.pageIndex + 1)/\(editor.pageCount)").font(.system(size: TextSize.body)).monospacedDigit()
                .frame(minWidth: minTouchTarget).accessibilityIdentifier("document.pageNumber")
            Button { perform { try editor.navigate(by: 1) } } label: { WorkspaceIcon(key: "document.nextPage", symbol: "chevron.right") }
                .disabled(editor.pageIndex + 1 == editor.pageCount).accessibilityIdentifier("document.nextPage")
            Button { perform { try editor.appendPage() } } label: { WorkspaceIcon(key: "document.addPage", symbol: "plus") }
                .accessibilityIdentifier("document.addPage")
        }.buttonStyle(WorkspaceButtonStyle())
    }
    @ViewBuilder private var testControls: some View {
        #if XNOTES_UI_TESTING
        VStack(spacing: Space.none) {
            if ProcessInfo.processInfo.arguments.contains("--pdf-ui-testing") {
                Button("Verify portable PDF") {
                    Task {
                        do {
                            let url = try await DocumentLibraryModel.shared.exportDocument(editor)
                            portableEvidence = try await Task.detached { try EditorTestFixtures.verifyPortable(url) }.value ? "valid" : "invalid"
                            await DocumentLibraryModel.shared.releaseExport(url)
                        } catch { portableEvidence = "error" }
                    }
                }.accessibilityIdentifier("test.verifyPortable")
                Text(portableEvidence).accessibilityIdentifier("test.portableEvidence")
            }
            if ProcessInfo.processInfo.arguments.contains("--ink-ui-testing") {
                Button("test.replay") { editor.testInkReplay += 1 }.accessibilityIdentifier("test.inkReplay")
                Button("Cancel replay") { editor.testInkCancel += 1 }.accessibilityIdentifier("test.inkCancel")
                Text(editor.testInkEvidence()).accessibilityIdentifier("test.inkEvidence")
                if ProcessInfo.processInfo.arguments.contains("--pencil-ui-testing") {
                    Button("Pencil down") { editor.testPencilPhase = 1 }.accessibilityIdentifier("test.pencilDown")
                    Button("Pencil up") { editor.testPencilPhase = 2 }.accessibilityIdentifier("test.pencilUp")
                    Button("Pencil cancel") { editor.testPencilPhase = 3 }.accessibilityIdentifier("test.pencilCancel")
                    Button("System eraser action") { editor.pencilAction(.switchEraser) }.accessibilityIdentifier("test.pencilTap")
                    Text(editor.tool.rawValue).accessibilityIdentifier("test.pencilTool")
                }
                if ProcessInfo.processInfo.arguments.contains("--tools-ui-testing") {
                    Text(editor.testStyleEvidence()).accessibilityIdentifier("test.styleEvidence")
                    Text("\(editor.selectedTokens.count)").accessibilityIdentifier("test.selectionEvidence")
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--document-ui-testing") {
                Button("test.replay") { perform { try editor.replayStorageSample() } }.accessibilityIdentifier("test.storageReplay")
            }
        }.font(.system(size: TextSize.body)).buttonStyle(WorkspaceButtonStyle())
            .background(palette.paper).clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
            .padding(Space.s8).padding(.bottom, minTouchTarget + Space.s16)
        #endif
    }
    private func symbol(_ tool: DrawingTool) -> String {
        switch tool {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .lasso: return "lasso"
        case .eraser:
            if #available(iOS 16, *) { return "eraser" }
            return "pencil.slash"
        }
    }
    private func perform(_ action: () throws -> Void) { do { try action() } catch { failure = true } }
}
