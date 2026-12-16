import SwiftUI
import InkRenderer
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
    @State private var linksFor: LinkSource?
    @State private var graphPresented = false
    @State private var transferPresented = false
    @State private var guidePresented = false
    @AppStorage("library.cards") private var cards = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }

    var body: some View {
        GeometryReader { area in
            Group {
                if let editor {
                    DocumentSessionScreen(editor: editor, sidebar: $sidebar, close: close,
                                          connections: { editor.suspendInput(); linksFor = LinkSource(id: editor.id) },
                                          network: { editor.suspendInput(); graphPresented = true })
                        .id(editor.id)
                        .overlay(alignment: .topLeading) {
                            ZStack(alignment: .leading) {
                                if sidebar {
                                    noteSidebar
                                        .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                        .padding(Space.s8).padding(.top, WorkspaceMetrics.header)
                                        .transition(.move(edge: .leading).combined(with: .opacity))
                                }
                            }.animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: sidebar)
                        }
                } else {
                    home(wide: area.size.width >= WorkspaceMetrics.librarySplitWidth)
                }
            }
            .disabled(busy || library.maintenance)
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
        .sheet(item: $linksFor) { source in
            NoteLinkSheet(library: library, sourceID: source.id) { id in linksFor = nil; replace(with: id) }
        }
        .sheet(isPresented: $transferPresented) { LibraryTransferSheet(library: library) }
        .sheet(isPresented: $guidePresented) { WelcomeGuide { guidePresented = false } }
        .onChange(of: library.locationVersion) { _ in folder = nil; browseMode = "folder"; query = "" }
        .fullScreenCover(isPresented: $graphPresented) {
            NoteNetworkScreen(library: library, currentID: editor?.id,
                              opened: { id in graphPresented = false; replace(with: id) },
                              closed: { graphPresented = false })
        }
        .alert("document.operationFailed", isPresented: $failure) {
            Button("common.ok", role: .cancel) { }
        } message: { Text(LocalizedStringKey(errorKey)) }
    }

    private func home(wide: Bool) -> some View {
        let records = filtered
        let counts = cards && !records.isEmpty ? library.connectionCounts : [:]
        return HStack(spacing: Space.none) {
            if wide {
                VStack(alignment: .leading, spacing: Space.s24) {
                    brand
                    ScrollView { navigationScopes }
                    Label("workspace.local", systemImage: "internaldrive")
                        .font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                }
                .padding(Space.s16).frame(width: WorkspaceMetrics.sidebar)
                .background(palette.surface)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s16) {
                    if !wide { HStack { brand; Spacer(); transferButton } }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: Space.s4) {
                            Text("library.title").font(.system(size: TextSize.title, weight: .semibold))
                                .accessibilityIdentifier("library.title")
                            Text("workspace.resume").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                        }
                        Spacer(minLength: Space.s4)
                        Button { guidePresented = true } label: { WorkspaceIcon(key: "guide.open", symbol: "questionmark.circle") }
                            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.guide")
                    }
                    HStack(spacing: Space.s8) {
                        createButton; Spacer(minLength: Space.none); importButton
                        if wide { transferButton }
                    }
                    if !wide {
                        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: Space.s4) { scopeButtons } }
                    }
                    search
                    browserControls
                    HStack {
                        Text(String(format: NSLocalizedString("library.count", comment: ""), records.count))
                            .font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                        Spacer()
                        Button { cards = true } label: { WorkspaceIcon(key: "library.cards", symbol: "square.grid.2x2") }
                            .buttonStyle(WorkspaceButtonStyle(selected: cards)).accessibilityIdentifier("library.cards")
                        Button { cards = false } label: { WorkspaceIcon(key: "library.list", symbol: "list.bullet") }
                            .buttonStyle(WorkspaceButtonStyle(selected: !cards)).accessibilityIdentifier("library.list")
                    }
                    if cards && !records.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: WorkspaceMetrics.noteCardWidth), spacing: Space.s16)], spacing: Space.s16) {
                            ForEach(records, id: \.id) { record in documentButton(record, card: true, connections: counts[record.id, default: 0]) }
                        }
                    } else { documentRows(records) }
                }
                .padding(wide ? Space.s24 : Space.s16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.paper)
        }
    }
    private var brand: some View {
        HStack(spacing: Space.s8) {
            Image(systemName: "book.closed").font(.system(size: TextSize.heading))
            Text("XNotes").font(.system(size: TextSize.heading, weight: .semibold))
        }.foregroundColor(palette.ink)
    }
    private var navigationScopes: some View {
        VStack(alignment: .leading, spacing: Space.s4) { scopeButtons }
    }
    @ViewBuilder private var scopeButtons: some View {
        scopeButton("folder", key: "files.root", symbol: "books.vertical")
        scopeButton("recent", key: "files.recent", symbol: "clock")
        scopeButton("pinned", key: "files.pinned", symbol: "star")
        Button { editor?.suspendInput(); graphPresented = true } label: {
            Label("network.title", systemImage: "point.3.connected.trianglepath.dotted")
                .padding(.horizontal, Space.s8).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.network")
        scopeButton("trash", key: "files.trash", symbol: "trash")
    }
    private func scopeButton(_ mode: String, key: String, symbol: String) -> some View {
        Button {
            browseMode = mode; folder = nil; query = ""
        } label: {
            Label(LocalizedStringKey(key), systemImage: symbol)
                .padding(.horizontal, Space.s8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(WorkspaceButtonStyle(selected: browseMode == mode))
        .accessibilityIdentifier("library.scope.\(mode)")
        .accessibilityAddTraits(browseMode == mode ? .isSelected : [])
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
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s8) {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: Space.s4) { scopeButtons } }
                    HStack(spacing: Space.s4) { createButton; importButton }
                    browserControls
                    documentRows(filtered)
                }
            }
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
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.clearSearch")
            }
        }
        .padding(.horizontal, Space.s8).frame(minHeight: minTouchTarget)
        .background(palette.surface).clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
    }
    private var transferButton: some View {
        Button { transferPresented = true } label: { WorkspaceIcon(key: "backup.title", symbol: "externaldrive") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("library.transfer")
    }
    @ViewBuilder private var createButton: some View {
        Button { replace(with: nil) } label: {
            Label("library.create", systemImage: "plus").padding(.horizontal, Space.s8)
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
            if browseMode == "pinned" && entry?.pinned != true { return false }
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
                    Button("files.pinned") { browseMode = "pinned"; query = "" }.accessibilityIdentifier("files.scope.pinned")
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
    private func documentRows(_ records: [DocumentRecord]) -> some View {
        LazyVStack(alignment: .leading, spacing: Space.s4) {
            if records.isEmpty {
                VStack(spacing: Space.s8) {
                    Image(systemName: query.isEmpty ? (browseMode == "trash" ? "trash" : "doc.text") : "magnifyingglass")
                        .font(.system(size: TextSize.title))
                    Text(LocalizedStringKey(!query.isEmpty ? "workspace.noResults" : browseMode == "trash" ? "workspace.emptyTrash" : "library.empty"))
                        .font(.system(size: TextSize.heading, weight: .medium))
                    if query.isEmpty && browseMode != "trash" {
                        Text("workspace.emptyHint").font(.system(size: TextSize.body))
                    }
                }.foregroundColor(palette.secondary).multilineTextAlignment(.center)
                    .padding(Space.s16).frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.emptyArea)
                    .accessibilityElement(children: .combine).accessibilityIdentifier("library.emptyState")
            }
            ForEach(records, id: \.id) { record in documentButton(record, card: false) }
        }
    }
    private func documentButton(_ record: DocumentRecord, card: Bool, connections: Int = 0) -> some View {
        Button {
            if browseMode == "trash" { fileAction { try await library.setTrashed(record.id, trashed: false) } }
            else { replace(with: record.id) }
        } label: {
            if card {
            VStack(alignment: .leading, spacing: Space.s8) {
                HStack(alignment:.top) {
                    LibraryCardPreview(library:library,record:record)
                    Spacer()
                    if library.catalogState.entries[record.id]?.pinned == true { Image(systemName: "star.fill") }
                }.foregroundColor(palette.secondary)
                Text(record.title).font(.system(size: TextSize.noteTitle, weight: .semibold)).lineLimit(2)
                Spacer(minLength: Space.none)
                HStack {
                    Text(record.modified, style: .date)
                    Spacer()
                    if connections > 0 && browseMode != "trash" { Label("\(connections)", systemImage: "link") }
                    if browseMode == "trash" { Text("files.restore") }
                }.font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
            }.padding(Space.s16).frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.noteCardHeight, alignment: .leading)
                .background(palette.paper)
                .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
                .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
            } else {
            HStack(spacing: Space.s8) {
                Image(systemName: "doc.text").font(.system(size: TextSize.icon))
                    .frame(width: minTouchTarget)
                VStack(alignment: .leading, spacing: Space.s4) {
                    Text(record.title).font(.system(size: TextSize.noteTitle, weight: .medium)).lineLimit(1)
                    HStack(spacing: Space.s8) {
                        Text(record.modified, style: .date)
                        if !query.isEmpty || browseMode == "recent" {
                            Text(library.catalogState.entries[record.id]?.folder.map { library.catalogState.path($0) } ?? NSLocalizedString("files.root", comment: ""))
                                .lineLimit(1)
                        }
                    }.font(.system(size: TextSize.body)).opacity(0.65)
                }
                Spacer(minLength: Space.s8)
                if library.catalogState.entries[record.id]?.pinned == true { Image(systemName: "star.fill") }
                if editor?.id == record.id { Image(systemName: "checkmark") }
                if browseMode == "trash" { Text("files.restore") }
            }.padding(.horizontal, Space.s8).frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.libraryRow)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(WorkspaceButtonStyle(selected: editor?.id == record.id))
        .accessibilityLabel(Text(record.title))
        .accessibilityIdentifier("library.document.\(record.id)")
        .contextMenu {
            if browseMode == "trash" {
                Button("files.restore") { fileAction { try await library.setTrashed(record.id, trashed: false) } }
            } else {
                Button(LocalizedStringKey(library.catalogState.entries[record.id]?.pinned == true ? "files.unpin" : "files.pin")) {
                    fileAction { try await library.pin(record.id, pinned: library.catalogState.entries[record.id]?.pinned != true) }
                }.accessibilityIdentifier("files.pin")
                Button("network.links") { linksFor = LinkSource(id: record.id) }.accessibilityIdentifier("files.links")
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

private struct LibraryCardPreview: View {
    let library: DocumentLibraryModel
    let record: DocumentRecord
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFit()
                    .overlay(RoundedRectangle(cornerRadius:Space.s4).stroke(Color.secondary.opacity(0.25)))
            } else {
                Image(systemName:"doc.text").font(.system(size: TextSize.icon))
            }
        }.frame(height: WorkspaceMetrics.header)
        .accessibilityHidden(true)
        .task(id: "\(library.locationVersion)-\(record.generation)") {
            image = nil
            do { try await Task.sleep(nanoseconds:100_000_000) } catch { return }
            let next = await library.thumbnail(record)
            if !Task.isCancelled { image = next }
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
    let connections: () -> Void
    let network: () -> Void
    @State private var failure = false
    @State private var sharing: SharedArchive?
    @State private var exported: URL?
    @State private var exporting = false
    @State private var layersVisible = false
    @State private var pagesVisible = false
    @State private var brushSettings = false
    @State private var pencilPaletteSerial = 0
    @State private var colorsOnly = false
    @State private var focusedWriting = false
    @State private var toolsCollapsed = false
    @State private var paperSheet = false
    @State private var pageSizeSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if XNOTES_UI_TESTING
    @State private var portableEvidence = "pending"
    #endif
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }

    var body: some View {
        GeometryReader { window in
        VStack(spacing: Space.none) {
            if !focusedWriting { header(compact: window.size.width < WorkspaceMetrics.compactWidth) }
            GeometryReader { area in
                let reserved = focusedWriting ? minTouchTarget + Space.s8 : Space.none
                let available = max(minTouchTarget, area.size.width - reserved - Space.s16)
                let toolCount: CGFloat = toolsCollapsed ? 3 : CGFloat(DrawingTool.allCases.count) + (editor.tool == .lasso ? 7 : 5)
                let panelLength = (toolCount + 1) * minTouchTarget + Space.s8
                let vertical = available < panelLength && area.size.height >= panelLength + Space.s16
                PagedCanvas(editor: editor)
                    .id(editor.id)
                    .overlay(alignment: .topTrailing) {
                        LessonPanel(audio: editor.lessons)
                            .padding(.top, (editor.reviewing ? 2 : 1) * minTouchTarget + Space.s16)
                    }
                    .overlay(alignment: .top) {
                        if editor.reviewing {
                            HStack {
                                Text("review.hint").font(.footnote)
                                Button("review.reset") { editor.revealed.removeAll() }
                                Button("review.done") { editor.reviewing = false }
                                    .accessibilityIdentifier("review.done")
                            }
                            .buttonStyle(WorkspaceButtonStyle())
                            .padding(.horizontal, Space.s8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Space.s16))
                            .padding(.top, minTouchTarget + Space.s16)
                        }
                    }
                    .overlay {
                        FloatingWorkspacePanel(name: "tools", vertical: vertical, x: 0.5, y: 0) {
                            if vertical { VStack(spacing: Space.none) { tools } }
                            else if available < panelLength {
                                ScrollView(.horizontal, showsIndicators: true) { HStack(spacing: Space.none) { tools } }
                                    .frame(width: max(minTouchTarget, available - minTouchTarget - Space.s8), height: minTouchTarget)
                            }
                            else { HStack(spacing: Space.none) { tools } }
                        }
                        .padding(.leading, reserved)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: toolsCollapsed)
                    }
                    .overlay {
                        if !toolsCollapsed && area.size.height >= 6 * minTouchTarget {
                            FavoriteBrushes(editor: editor)
                        }
                    }
                    .overlay {
                        if !editor.isCanvas && !focusedWriting {
                            FloatingWorkspacePanel(name: "pages", x: 0.5, y: 1) {
                                if available < 7 * minTouchTarget + Space.s8 {
                                    ScrollView(.horizontal, showsIndicators: true) { pages }
                                        .frame(width: max(minTouchTarget, available - minTouchTarget - Space.s8), height: minTouchTarget)
                                } else { pages }
                            }
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if focusedWriting {
                            Button { focusedWriting = false } label: {
                                WorkspaceIcon(key: "workspace.exitFocus", symbol: "arrow.down.right.and.arrow.up.left")
                            }
                            .buttonStyle(WorkspaceButtonStyle())
                            .background(palette.paper)
                            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
                            .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
                            .padding(Space.s8)
                            .accessibilityIdentifier("workspace.exitFocus")
                            .keyboardShortcut("f", modifiers: [.command, .shift])
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        ZStack(alignment: .topTrailing) {
                            if pagesVisible && !editor.isCanvas {
                                PagesSidebar(editor: editor) { pagesVisible = false }
                                    .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                    .padding(Space.s8).padding(.top, minTouchTarget + Space.s8)
                                    .transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                            if layersVisible {
                                LayersSidebar(editor: editor) { layersVisible = false }
                                    .frame(width: min(WorkspaceMetrics.sidebar, area.size.width - Space.s16))
                                    .padding(Space.s8)
                                    .padding(.top, minTouchTarget + Space.s8)
                                    .transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: pagesVisible)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: layersVisible)
                    }
                    .overlay(alignment: .bottomLeading) {
                        if focusedWriting && editor.failed {
                            HStack(spacing: Space.s8) {
                                Text(LocalizedStringKey(editor.saveKey)).font(.system(size: TextSize.body))
                                Button { Task { do { try await editor.save() } catch { failure = true } } } label: {
                                    WorkspaceIcon(key: "document.save", symbol: "arrow.clockwise")
                                }.buttonStyle(WorkspaceButtonStyle())
                            }
                            .padding(Space.s8).frame(maxWidth: WorkspaceMetrics.sidebar)
                            .background(palette.paper)
                            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
                            .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
                            .padding(Space.s8).accessibilityIdentifier("workspace.focusSaveFailure")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if editor.lens != nil {
                            LensPanel(editor: editor)
                                .frame(height: max(minTouchTarget * 2, min(area.size.height * 0.38, minTouchTarget * 5)))
                                .padding(Space.s8)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: editor.lens != nil)
                    .overlay(alignment: .bottomTrailing) { testControls }
            }
        }
        }
        .background(palette.surface)
        .onAppear { pencilPaletteSerial = editor.pencilPaletteRequest }
        .sheet(isPresented: $paperSheet) { PaperChooser(editor: editor) }
        .sheet(isPresented: $pageSizeSheet) { PageSizeChooser(editor:editor) }
        .sheet(item: $editor.formulaDraft) { FormulaEditor(editor: editor, draft: $0) }
        .sheet(item: $editor.axesDraft) { AxesEditor(editor: editor, draft: $0) }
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
    private func header(compact: Bool) -> some View {
        HStack(spacing: Space.s4) {
            Button { sidebar.toggle(); layersVisible = false; pagesVisible = false } label: { WorkspaceIcon(key: "workspace.toggleSidebar", symbol: "sidebar.left") }
                .buttonStyle(WorkspaceButtonStyle(selected: sidebar)).accessibilityIdentifier("workspace.sidebarToggle")
            if !compact {
            Button(action: close) { WorkspaceIcon(key: "workspace.home", symbol: "house") }
                .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.close")
            }
            VStack(alignment: .leading, spacing: Space.s4) {
                Text(editor.title).font(.system(size: TextSize.body, weight: .semibold)).lineLimit(1)
                    .accessibilityIdentifier("document.title")
                Text(LocalizedStringKey(editor.saveKey)).font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                    .lineLimit(1).accessibilityIdentifier("document.saveStatus")
            }.frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: Space.none)
            if compact {
                Menu {
                    Button("network.links", action: connections).accessibilityIdentifier("document.links")
                    Button("network.title", action: network).accessibilityIdentifier("document.network")
                    Button("workspace.home", action: close).accessibilityIdentifier("document.close")
                    Button("layers.title") { toggleLayers() }.accessibilityIdentifier("document.layers")
                    Button("document.export", action: exportDocument).disabled(exporting).accessibilityIdentifier("document.export")
                } label: { WorkspaceIcon(key: "workspace.more", symbol: "ellipsis") }
                    .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("workspace.more")
            } else {
            Menu {
                Button("network.links", action: connections).accessibilityIdentifier("document.links")
                Button("network.title", action: network).accessibilityIdentifier("document.network")
            } label: { WorkspaceIcon(key: "network.links", symbol: "link") }
                .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.connections")
            Button { toggleLayers() } label: { WorkspaceIcon(key: "layers.title", symbol: "square.3.layers.3d") }
                .accessibilityIdentifier("document.layers")
                .buttonStyle(WorkspaceButtonStyle(selected: layersVisible))
            Button(action: exportDocument) { WorkspaceIcon(key: "document.export", symbol: "square.and.arrow.up") }
                .disabled(exporting).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.export")
            }
            Button {
                sidebar = false; layersVisible = false; pagesVisible = false; brushSettings = false
                editor.suspendInput(); focusedWriting = true
            } label: { WorkspaceIcon(key: "workspace.focus", symbol: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("workspace.focus")
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button { Task { do { try await editor.save() } catch { failure = true } } } label: {
                WorkspaceIcon(key: "document.save", symbol: "checkmark.circle")
            }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.save")
        }
        .padding(.horizontal, Space.s8).frame(height: WorkspaceMetrics.header).background(palette.paper)
    }
    private func toggleLayers() { layersVisible.toggle(); pagesVisible = false; sidebar = false }
    private func exportDocument() {
        guard !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let url = try await DocumentLibraryModel.shared.exportDocument(editor)
                exported = url; sharing = SharedArchive(url: url)
            } catch { failure = true }
        }
    }
    @ViewBuilder private var tools: some View {
        if toolsCollapsed {
            Button { toolsCollapsed = false } label: { WorkspaceIcon(key: "workspace.expandTools", symbol: symbol(editor.tool)) }
                .buttonStyle(WorkspaceButtonStyle(selected: true)).accessibilityIdentifier("workspace.expandTools")
                .popover(isPresented: $brushSettings) { BrushSettings(editor: editor, colorsOnly: colorsOnly) }
        } else {
        ForEach(DrawingTool.allCases, id: \.rawValue) { tool in
            Button {
                editor.tool = tool
                if tool == .pen { editor.drafting = .free }
            } label: { WorkspaceIcon(key: "tool." + tool.rawValue, symbol: symbol(tool)) }
                .buttonStyle(WorkspaceButtonStyle(selected: editor.tool == tool))
                .accessibilityLabel(Text(LocalizedStringKey(tool == .eraser && editor.partialErase ? "eraser.partial" : "tool." + tool.rawValue)))
                .accessibilityIdentifier("tool.\(tool.rawValue)")
        }
        Button { colorsOnly = false; brushSettings.toggle() } label: { WorkspaceIcon(key: "brush.settings", symbol: "slider.horizontal.3") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("brush.settings")
            .popover(isPresented: $brushSettings) { BrushSettings(editor: editor, colorsOnly: colorsOnly) }
        Menu {
            Button("math.title") { perform { try editor.newFormula() } }.accessibilityIdentifier("math.open")
            Button("audio.title") { editor.lessons.libraryVisible = true }.accessibilityIdentifier("audio.open")
            Button("selection.paste") { perform { try editor.pasteInk() } }.disabled(!editor.hasCopiedInk)
            Menu("draft.title") {
                ForEach(DraftingMode.allCases, id: \.rawValue) { mode in
                    Button {
                        editor.drafting = mode; editor.tool = .pen
                    } label: {
                        Label(LocalizedStringKey("draft." + mode.rawValue), systemImage: editor.drafting == mode ? "checkmark" : "pencil.and.ruler")
                    }.accessibilityIdentifier("draft." + mode.rawValue)
                }
            }
            Toggle("draft.snap", isOn: $editor.angleSnap)
            Toggle("draft.fill", isOn: $editor.fillShapes).accessibilityIdentifier("draft.fill")
            Button("review.start") { editor.reviewing = true }.accessibilityIdentifier("review.start")
            if !editor.isCanvas {
                Button("lens.start") { perform { try editor.startLens() } }.accessibilityIdentifier("lens.start")
            }
            Menu("draft.pitch") {
                ForEach([2,5,10,15,20], id: \.self) { pitch in
                    Button("\(pitch) mm") { editor.tickSpacing = Double(pitch) }
                }
            }
            if !editor.isCanvas && editor.pdfRenderer == nil {
                Button("paper.newSize") { editor.suspendInput(); pageSizeSheet = true }
            }
            if editor.pdfRenderer == nil {
                Button("paper.title") { editor.suspendInput(); paperSheet = true }
                    .accessibilityIdentifier("paper.open")
            }
            Button("layers.title") { toggleLayers() }
        } label: { WorkspaceIcon(key: "classroom.tools", symbol: "plus.circle") }
        .accessibilityIdentifier("classroom.tools")
        if editor.tool == .lasso {
            // 选区建立前就预留位置，圈选结束时不移动其他工具。
            Button(action: recognizeSelection) {
                WorkspaceIcon(key: "math.recognize", symbol: "function")
            }
            .buttonStyle(WorkspaceButtonStyle())
            .disabled(editor.selectedTokens.isEmpty)
            .accessibilityIdentifier("math.recognizeSelection")
            Menu {
                Button("math.recognize", action: recognizeSelection)
                    .accessibilityIdentifier("math.recognize")
                Button("recognition.text") { perform { try editor.newFormula(fromSelection: true, asText: true) } }
                    .accessibilityIdentifier("recognition.text")
                Button("selection.delete") { perform { try editor.deleteSelection() } }
                    .accessibilityIdentifier("selection.delete")
                Button("selection.enlarge") { perform { try editor.transformSelection(scale: 1.25, radians: 0) } }.accessibilityIdentifier("selection.enlarge")
                Button("selection.shrink") { perform { try editor.transformSelection(scale: 0.8, radians: 0) } }
                Button("selection.rotateRight") { perform { try editor.transformSelection(scale: 1, radians: .pi / 2) } }
                Button("selection.rotateLeft") { perform { try editor.transformSelection(scale: 1, radians: -.pi / 2) } }
                Menu("selection.organize") {
                    Button("selection.join") { perform { try editor.groupSelection(join: true) } }
                        .disabled(editor.selectedTokens.count < 2)
                    Button("selection.split") { perform { try editor.groupSelection(join: false) } }
                    Button("selection.flipX") { perform { try editor.mirrorSelection(horizontal: true) } }
                    Button("selection.flipY") { perform { try editor.mirrorSelection(horizontal: false) } }
                }
                Button("selection.copy") { perform { try editor.copySelection(cut:false) } }
                Button("selection.cut") { perform { try editor.copySelection(cut:true) } }
                Menu("brush.color") {
                    ForEach(InkColor.allCases, id:\.rawValue) { color in
                        Button(LocalizedStringKey("color." + color.rawValue)) { perform { try editor.restyleSelection(color) } }
                    }
                }
                Button("selection.currentWidth") { perform { try editor.restyleSelection(nil) } }
                ForEach(editor.layers.filter { $0.id != editor.activeLayer && $0.visible && !$0.locked }) { layer in
                    Button(String(format: NSLocalizedString("selection.moveLayer", comment: ""), layer.name.isEmpty ? NSLocalizedString("layers.default", comment: "") : layer.name)) {
                        perform { try editor.moveSelection(to: layer.id) }
                    }
                }
                Button("selection.clear") { editor.select(tokens: [], bounds: nil) }
            } label: { WorkspaceIcon(key: "selection.actions", symbol: "ellipsis") }
                .disabled(editor.selectedTokens.isEmpty).accessibilityIdentifier("selection.actions")
        }
        Button { brushSettings = false; toolsCollapsed = true } label: { WorkspaceIcon(key: "workspace.collapseTools", symbol: "chevron.compact.left") }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("workspace.collapseTools")
        }
        Button { perform { try editor.undo() } } label: { WorkspaceIcon(key: "document.undo", symbol: "arrow.uturn.backward") }
            .disabled(!editor.canUndo).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.undo")
        Button { perform { try editor.redo() } } label: { WorkspaceIcon(key: "document.redo", symbol: "arrow.uturn.forward") }
            .disabled(!editor.canRedo).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("document.redo")
    }
    private func recognizeSelection() {
        perform { try editor.newFormula(fromSelection: true) }
    }
    private var pages: some View {
        HStack(spacing: Space.none) {
            Button { pagesVisible.toggle(); layersVisible = false; sidebar = false } label: { WorkspaceIcon(key: "pages.title", symbol: "rectangle.grid.1x2") }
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
                if ProcessInfo.processInfo.arguments.contains("--math-ink-ui-testing") {
                    Text(editor.testFormulaSource()).accessibilityIdentifier("test.formulaSource")
                }
                if ProcessInfo.processInfo.arguments.contains("--pencil-ui-testing") {
                    Button("Pencil down") { editor.testPencilPhase = 1 }.accessibilityIdentifier("test.pencilDown")
                    Button("Pencil up") { editor.testPencilPhase = 2 }.accessibilityIdentifier("test.pencilUp")
                    Button("Pencil cancel") { editor.testPencilPhase = 3 }.accessibilityIdentifier("test.pencilCancel")
                    Button("System eraser action") { editor.pencilAction(.switchEraser) }.accessibilityIdentifier("test.pencilTap")
                    Text(editor.tool.rawValue).accessibilityIdentifier("test.pencilTool")
                }
                if ProcessInfo.processInfo.arguments.contains("--tools-ui-testing") {
                    Text(editor.testStyleEvidence()).accessibilityIdentifier("test.styleEvidence")
                    if ProcessInfo.processInfo.arguments.contains("--brush-ui-testing") {
                        Text(editor.testBrushEvidence()).accessibilityIdentifier("test.brushEvidence")
                    }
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
        case .pen:
            switch editor.drafting {
            case .free: return "pencil.tip"
            case .laser: return "scope"
            case .shape: return "square.on.circle"
            case .protractor: return "ruler"
            default: return "pencil.and.ruler"
            }
        case .highlighter: return "highlighter"
        case .lasso: return "lasso"
        case .eraser:
            if #available(iOS 16, *) { return "eraser" }
            return "pencil.slash"
        }
    }
    private func perform(_ action: () throws -> Void) { do { try action() } catch { failure = true } }
}
