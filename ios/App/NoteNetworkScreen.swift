import SwiftUI
import DocumentStore

struct LinkSource: Identifiable {
    let id: String
}

/// 关联属于文档身份，不从标题推断，也不为查看链接打开或改写笔记包。
struct NoteLinkSheet: View {
    @ObservedObject var library: DocumentLibraryModel
    let sourceID: String
    let opened: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var busy = false
    @State private var failed = false
    @FocusState private var searchFocused: Bool
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    private var notes: [DocumentRecord] { library.activeDocuments.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    private var ids: Set<String> { Set(notes.map(\.id)) }
    private var outgoing: [DocumentRecord] {
        let linked = Set(library.catalogState.outgoing(sourceID, among: ids)); return notes.filter { linked.contains($0.id) }
    }
    private var incoming: [DocumentRecord] {
        let linked = Set(library.catalogState.incoming(sourceID, among: ids)); return notes.filter { linked.contains($0.id) }
    }
    private var candidates: [DocumentRecord] {
        let linked = Set(outgoing.map(\.id))
        return notes.filter { $0.id != sourceID && !linked.contains($0.id) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s24) {
                    Text(notes.first { $0.id == sourceID }?.title ?? "")
                        .font(.system(size: TextSize.heading, weight: .semibold)).accessibilityIdentifier("network.sourceTitle")
                    Text("network.linkHint").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                    section("network.outgoing", records: outgoing, removal: true)
                    section("network.incoming", records: incoming, removal: false)
                    VStack(alignment: .leading, spacing: Space.s8) {
                        Text("network.add").font(.system(size: TextSize.heading, weight: .semibold))
                        TextField("network.search", text: $query).textFieldStyle(.plain)
                            .focused($searchFocused)
                            .padding(Space.s8).frame(minHeight: minTouchTarget).background(palette.surface)
                            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
                            .accessibilityIdentifier("network.search")
                        if candidates.isEmpty { Text("network.noCandidates").foregroundColor(palette.secondary) }
                        ForEach(candidates, id: \.id) { note in
                            Button { change { try await library.connect(source: sourceID, target: note.id) } } label: {
                                HStack(spacing: Space.s8) { Text(note.title).lineLimit(2); Spacer(); Image(systemName: "plus") }
                                    .padding(.horizontal, Space.s8).frame(maxWidth: .infinity, minHeight: minTouchTarget, alignment: .leading)
                            }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("network.add.\(note.id)")
                        }
                    }
                }.padding(Space.s24).frame(maxWidth: .infinity, alignment: .leading).disabled(busy)
            }
            .foregroundColor(palette.ink).background(palette.paper).tint(palette.ink)
            .navigationTitle(Text("network.links")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("network.done") { dismiss() }.frame(minHeight: minTouchTarget).accessibilityIdentifier("network.done")
            } }
            .alert("network.saveFailed", isPresented: $failed) { Button("common.ok", role: .cancel) {} }
        }.navigationViewStyle(.stack).tint(palette.ink)
    }
    private func section(_ key: String, records: [DocumentRecord], removal: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            HStack { Text(LocalizedStringKey(key)).font(.system(size: TextSize.heading, weight: .semibold)); Spacer(); Text("\(records.count)").foregroundColor(palette.secondary).accessibilityIdentifier(key + ".count") }
            if records.isEmpty { Text("network.noLinks").foregroundColor(palette.secondary) }
            ForEach(records, id: \.id) { note in
                HStack(spacing: Space.s8) {
                    Button { dismiss(); opened(note.id) } label: {
                        HStack { Image(systemName: removal ? "arrow.up.right" : "arrow.down.left"); Text(note.title).lineLimit(2); Spacer() }
                            .padding(.horizontal, Space.s8).frame(maxWidth: .infinity, minHeight: minTouchTarget, alignment: .leading)
                    }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier((removal ? "network.outgoing." : "network.incoming.") + note.id)
                    Button {
                        change { try await library.disconnect(source: removal ? sourceID : note.id, target: removal ? note.id : sourceID) }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(WorkspaceButtonStyle()).accessibilityLabel(Text("network.remove"))
                        .accessibilityIdentifier("network.remove.\(removal ? "outgoing" : "incoming").\(note.id)")
                }
            }
        }.font(.system(size: TextSize.body))
    }
    private func change(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }; busy = true
        Task { defer { busy = false }; do { try await action(); searchFocused = false } catch { failed = true } }
    }
}

struct NoteNetworkScreen: View {
    @ObservedObject var library: DocumentLibraryModel
    let currentID: String?
    let opened: (String) -> Void
    let closed: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var local = false
    @State private var linksFor: LinkSource?
    @State private var positions: [String: NetworkPoint] = [:]
    @State private var dragged: [String: NetworkPoint] = [:]
    @State private var dragOrigins: [String: NetworkPoint] = [:]
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @GestureState private var panGesture = CGSize.zero
    @GestureState private var zoomGesture: CGFloat = 1
    @State private var failed = false
    @State private var loading = true
    @State private var layoutRequest = UUID()
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    private var allNotes: [DocumentRecord] { library.activeDocuments.sorted { $0.id < $1.id } }
    private var allIDs: Set<String> { Set(allNotes.map(\.id)) }
    private var filtered: [DocumentRecord] {
        let connected = currentID.map { library.catalogState.neighbors($0, among: allIDs).union([$0]) } ?? allIDs
        return allNotes.filter { (!local || connected.contains($0.id)) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }
    private var visible: [DocumentRecord] { Array(filtered.prefix(NoteNetworkLayout.limit)) }
    private var visibleIDs: Set<String> { Set(visible.map(\.id)) }
    private var edges: [NoteLink] {
        let ids = visibleIDs
        return library.catalogState.links.filter { ids.contains($0.source) && ids.contains($0.target) }
    }
    private var layoutKey: String {
        visible.map(\.id).joined(separator: ",") + "|" + edges.map { $0.source + ">" + $0.target }.sorted().joined(separator: ",")
    }
    var body: some View {
        VStack(spacing: Space.none) {
            HStack(spacing: Space.s8) {
                Button(action: closed) { WorkspaceIcon(key: "network.close", symbol: "chevron.left") }.accessibilityIdentifier("network.close")
                VStack(alignment: .leading, spacing: Space.s4) {
                    Text("network.title").font(.system(size: TextSize.heading, weight: .semibold))
                    Text(String(format: NSLocalizedString("network.summary", comment: ""), visible.count, edges.count))
                        .font(.system(size: TextSize.body)).foregroundColor(palette.secondary).accessibilityIdentifier("network.summary")
                }
                Spacer(minLength: Space.none)
                if let currentID {
                    Button { local.toggle(); resetView() } label: { WorkspaceIcon(key: "network.local", symbol: "scope") }
                        .buttonStyle(WorkspaceButtonStyle(selected: local)).accessibilityIdentifier("network.local")
                    Button { linksFor = LinkSource(id: currentID) } label: { WorkspaceIcon(key: "network.links", symbol: "link") }
                        .accessibilityIdentifier("network.currentLinks")
                }
            }.buttonStyle(WorkspaceButtonStyle()).padding(Space.s8).background(palette.paper)
            HStack(spacing: Space.s8) {
                Image(systemName: "magnifyingglass")
                TextField("network.search", text: $query).textFieldStyle(.plain).accessibilityIdentifier("network.graphSearch")
                if !query.isEmpty { Button { query = "" } label: { WorkspaceIcon(key: "workspace.clearSearch", symbol: "xmark") }.buttonStyle(WorkspaceButtonStyle()) }
            }.font(.system(size: TextSize.body)).padding(.horizontal, Space.s16).frame(minHeight: minTouchTarget).background(palette.surface)
            if filtered.count > visible.count {
                Text(String(format: NSLocalizedString("network.limit", comment: ""), visible.count, filtered.count))
                    .font(.system(size: TextSize.body)).padding(Space.s8).foregroundColor(palette.secondary)
            }
            GeometryReader { area in
                ZStack {
                    palette.paper
                    if !loading { graph(size: area.size) }
                    if loading { ProgressView().tint(palette.ink) }
                    if !loading && visible.isEmpty {
                        VStack(spacing: Space.s8) {
                            Image(systemName: "link").font(.system(size: TextSize.title))
                            Text(LocalizedStringKey(query.isEmpty ? "network.empty" : "workspace.noResults")).font(.system(size: TextSize.heading))
                            Text("network.emptyHint").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                        }.padding(Space.s24)
                    }
                    VStack { Spacer(); HStack(spacing: Space.none) {
                        Button { zoom = max(0.25, zoom / 1.25) } label: { WorkspaceIcon(key: "network.zoomOut", symbol: "minus") }
                        Button(action: resetView) { WorkspaceIcon(key: "network.fit", symbol: "arrow.up.left.and.arrow.down.right") }
                        Button { zoom = min(4, zoom * 1.25) } label: { WorkspaceIcon(key: "network.zoomIn", symbol: "plus") }
                    }.buttonStyle(WorkspaceButtonStyle()).padding(Space.s4).background(palette.paper)
                        .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
                        .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
                    }.padding(Space.s16)
                }.clipped()
            }
            Text("network.gestureHint").font(.system(size: TextSize.body)).foregroundColor(palette.secondary)
                .padding(Space.s8).frame(maxWidth: .infinity).background(palette.surface)
        }.foregroundColor(palette.ink).background(palette.paper)
            .task(id: layoutKey) { await arrange() }
            .sheet(item: $linksFor) { source in NoteLinkSheet(library: library, sourceID: source.id, opened: opened) }
            .alert("network.saveFailed", isPresented: $failed) { Button("common.ok", role: .cancel) {} }
    }
    // 视口边界每次绘制只求一次；拖动期间不因节点移动重新拟合，避免坐标跳动。
    private func viewport(for size: CGSize) -> NetworkViewport {
        let values = Array(positions.values)
        let minX = values.map(\.x).min() ?? 0, maxX = values.map(\.x).max() ?? 0
        let minY = values.map(\.y).min() ?? 0, maxY = values.map(\.y).max() ?? 0
        let fit = min(max(1, size.width - WorkspaceMetrics.graphNodeWidth) / CGFloat(max(300, maxX - minX)),
                      max(1, size.height - WorkspaceMetrics.graphNodeHeight * 2) / CGFloat(max(300, maxY - minY)))
        return NetworkViewport(center: NetworkPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2),
                               origin: CGPoint(x: size.width / 2 + pan.width + panGesture.width, y: size.height / 2 + pan.height + panGesture.height),
                               scale: fit * min(4, max(0.25, zoom * zoomGesture)))
    }
    private func point(_ id: String, using viewport: NetworkViewport) -> CGPoint {
        let value = dragged[id] ?? positions[id] ?? NetworkPoint(x: 0, y: 0)
        return CGPoint(x: viewport.origin.x + CGFloat(value.x - viewport.center.x) * viewport.scale,
                       y: viewport.origin.y + CGFloat(value.y - viewport.center.y) * viewport.scale)
    }
    private func graph(size: CGSize) -> some View {
        let viewport = viewport(for: size)
        return ZStack {
            Canvas { context, _ in
                for edge in edges {
                    var path = Path(); path.move(to: point(edge.source, using: viewport)); path.addLine(to: point(edge.target, using: viewport))
                    context.stroke(path, with: .color(palette.line), lineWidth: 1)
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture().updating($panGesture) { value, state, _ in state = value.translation }.onEnded { pan.width += $0.translation.width; pan.height += $0.translation.height })
            ForEach(visible, id: \.id) { note in
                Button { opened(note.id) } label: {
                    // 圆点固定在节点坐标上；标题单独下移，连线不会终止在文字中。
                    ZStack {
                        Circle().fill(palette.ink).frame(width: WorkspaceMetrics.graphDot, height: WorkspaceMetrics.graphDot)
                            .padding(Space.s4)
                            .overlay(Circle().stroke(note.id == currentID ? palette.ink : .clear, lineWidth: 1))
                        Text(note.title).font(.system(size: TextSize.body)).lineLimit(2).multilineTextAlignment(.center)
                            .frame(width: WorkspaceMetrics.graphNodeWidth - Space.s8)
                            .padding(.horizontal, Space.s4).background(palette.paper)
                            .offset(y: WorkspaceMetrics.graphLabelOffset)
                    }.frame(width: WorkspaceMetrics.graphNodeWidth, height: WorkspaceMetrics.graphNodeHeight)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(Text(note.title)).accessibilityIdentifier("network.node.\(note.id)")
                    .accessibilityAddTraits(note.id == currentID ? .isSelected : [])
                    // 节点自身会移动，手势必须在固定坐标中取位移；抬手样本也要提交。
                    .highPriorityGesture(DragGesture(minimumDistance: Space.s8, coordinateSpace: .global).onChanged { value in
                        updateDrag(note.id, translation: value.translation, viewport: viewport)
                    }.onEnded { value in
                        updateDrag(note.id, translation: value.translation, viewport: viewport)
                        dragOrigins.removeValue(forKey: note.id)
                        guard let moved = dragged[note.id] else { return }
                        Task { do { try await library.graphPosition(note.id, point: moved) } catch { await arrange(); failed = true } }
                    })
                    .contextMenu {
                        Button("network.links") { linksFor = LinkSource(id: note.id) }
                        Button("network.resetNode") {
                            Task { do { try await library.graphPosition(note.id, point: nil); dragged.removeValue(forKey: note.id); await arrange() } catch { failed = true } }
                        }
                    }
                    .position(point(note.id, using: viewport))
            }
        }.simultaneousGesture(MagnificationGesture().updating($zoomGesture) { value, state, _ in state = value }.onEnded { zoom = min(4, max(0.25, zoom * $0)) })
    }
    private func updateDrag(_ id: String, translation: CGSize, viewport: NetworkViewport) {
        let origin = dragOrigins[id] ?? dragged[id] ?? positions[id] ?? NetworkPoint(x: 0, y: 0)
        if dragOrigins[id] == nil { dragOrigins[id] = origin }
        let scale = max(0.001, viewport.scale)
        dragged[id] = NetworkPoint(x: min(100_000, max(-100_000, origin.x + Double(translation.width / scale))),
                                   y: min(100_000, max(-100_000, origin.y + Double(translation.height / scale))))
    }
    private func resetView() {
        positions.merge(dragged) { _, moved in moved }; dragged = [:]
        zoom = 1; pan = .zero
    }
    @MainActor private func arrange() async {
        let request = UUID(); layoutRequest = request; loading = true
        let ids = visible.map(\.id), graphEdges = edges
        let fixed = Dictionary(uniqueKeysWithValues: ids.compactMap { id in library.catalogState.entries[id]?.graphPosition.map { (id, $0) } })
        let worker = Task.detached(priority: .userInitiated) { try NoteNetworkLayout.positions(ids: ids, links: graphEdges, fixed: fixed) }
        do {
            let next = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, layoutRequest == request else { return }
            positions = next; dragged = [:]; dragOrigins = [:]; loading = false
        } catch { if !Task.isCancelled && layoutRequest == request { loading = false; failed = true } }
    }
}

private struct NetworkViewport {
    let center: NetworkPoint
    let origin: CGPoint
    let scale: CGFloat
}
