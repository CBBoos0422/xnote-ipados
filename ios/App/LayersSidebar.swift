import SwiftUI

private struct LayerRowFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, next in next }) }
}

/// 直接拖动名称/缩略图排序，落下只提交一次；关闭面板或取消手势不修改文档。
struct LayersSidebar: View {
    @ObservedObject var editor: EditingDocument
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("workspace.layerPreviews") private var preview = 1
    @State private var frames: [String: CGRect] = [:]
    @State private var renaming: String?
    @State private var name = ""
    @State private var failure = false
    @State private var deleting: String?
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            HStack {
                Text("layers.title").font(.system(size: TextSize.heading, weight: .semibold))
                Spacer()
                Button(action: close) { WorkspaceIcon(key: "layers.close", symbol: "xmark") }.accessibilityIdentifier("layers.close")
            }
            HStack {
                Button { perform { try editor.addLayer() } } label: { WorkspaceIcon(key: "layers.add", symbol: "plus") }.accessibilityIdentifier("layers.add")
                Menu {
                    Button("layers.previewNone") { preview = 0 }
                    Button("layers.previewContent") { preview = 1 }
                    if !editor.isCanvas { Button("layers.previewPage") { preview = 2 } }
                } label: { WorkspaceIcon(key: "layers.preview", symbol: "rectangle.on.rectangle") }
                Menu {
                    ForEach(editor.layers.filter { $0.id != editor.activeLayer && $0.visible && !$0.locked }) { layer in
                        Button(layer.name.isEmpty ? NSLocalizedString("layers.default", comment: "") : layer.name) {
                            perform { try editor.moveLayerContents(to: layer.id) }
                        }
                    }
                } label: { WorkspaceIcon(key: "layers.moveContents", symbol: "arrow.up.arrow.down") }
            }
            ScrollView {
                LazyVStack(spacing: Space.s4) {
                    ForEach(Array(editor.layers.reversed())) { layer in
                        VStack(spacing: Space.none) {
                            HStack(spacing: Space.s8) {
                                if preview != 0 { LayerThumbnail(editor: editor, layer: layer.id, entirePage: preview == 2 && !editor.isCanvas) }
                                if renaming == layer.id {
                                    TextField("layers.name", text: $name).onSubmit {
                                        perform { try editor.updateLayer(layer, name: name) }; renaming = nil
                                    }.accessibilityIdentifier("layers.rename")
                                } else {
                                    Text(layer.name.isEmpty ? NSLocalizedString("layers.default", comment: "") : layer.name).lineLimit(1)
                                }
                                Spacer(minLength: Space.none)
                            }
                            .frame(minHeight: minTouchTarget).contentShape(Rectangle())
                            .foregroundColor(layer.id == editor.activeLayer ? palette.paper : palette.ink)
                            .background(layer.id == editor.activeLayer ? palette.ink : palette.paper)
                            .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
                            .onTapGesture(count: 2) { renaming = layer.id; name = layer.name }
                            .onTapGesture { perform { try editor.selectLayer(layer.id) } }
                            .gesture(DragGesture(minimumDistance: Space.s8, coordinateSpace: .named("layerList"))
                                .onEnded { value in
                                    guard renaming == nil,
                                          let target = frames.min(by: { abs($0.value.midY - value.location.y) < abs($1.value.midY - value.location.y) })?.key,
                                          target != layer.id, let index = editor.layers.firstIndex(where: { $0.id == target }) else { return }
                                    perform { try editor.reorderLayer(layer.id, index: index) }
                                })
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("layers.select.\(layer.id)")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { perform { try editor.selectLayer(layer.id) } }
                            HStack(spacing: Space.none) {
                                Button { perform { try editor.updateLayer(layer, visible: !layer.visible) } } label: { WorkspaceIcon(key: layer.visible ? "layers.hide" : "layers.show", symbol: layer.visible ? "eye" : "eye.slash") }
                                    .accessibilityIdentifier("layers.visibility.\(layer.id)")
                                Button { perform { try editor.updateLayer(layer, locked: !layer.locked) } } label: { WorkspaceIcon(key: layer.locked ? "layers.unlock" : "layers.lock", symbol: layer.locked ? "lock" : "lock.open") }
                                    .accessibilityIdentifier("layers.lock.\(layer.id)")
                                Spacer(minLength: Space.none)
                                Button { deleting = layer.id } label: { WorkspaceIcon(key: "layers.delete", symbol: "trash") }
                                    .disabled(editor.layers.count == 1)
                            }
                        }
                        .padding(.horizontal, Space.s8)
                        .background(palette.paper)
                        .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius).stroke(layer.id == editor.activeLayer ? palette.ink : palette.line))
                        .background(GeometryReader { proxy in Color.clear.preference(key: LayerRowFrames.self, value: [layer.id: proxy.frame(in: .named("layerList"))]) })
                    }
                }.coordinateSpace(name: "layerList")
            }
            .onPreferenceChange(LayerRowFrames.self) { frames = $0 }
        }
        .font(.system(size: TextSize.body)).buttonStyle(WorkspaceButtonStyle())
        .foregroundColor(palette.ink).padding(Space.s8).background(palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius))
        .overlay(RoundedRectangle(cornerRadius: WorkspaceMetrics.radius).stroke(palette.line))
        .alert("layers.delete", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("common.cancel", role: .cancel) { deleting = nil }
            Button("layers.delete", role: .destructive) { if let deleting { perform { try editor.deleteLayer(deleting) } }; deleting = nil }
        } message: { Text("layers.deleteMessage") }
        .alert("document.operationFailed", isPresented: $failure) { Button("common.ok", role: .cancel) {} }
    }
    private func perform(_ action: () throws -> Void) { do { try action() } catch { failure = true } }
}

private struct LayerThumbnail: View {
    @ObservedObject var editor: EditingDocument
    let layer: String
    let entirePage: Bool
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFit() }
            else { Color.clear }
        }
        .frame(width: WorkspaceMetrics.thumbnailWidth, height: minTouchTarget)
        .background(Color.white)
        .task(id: "\(editor.revision):\(editor.pageIndex):\(layer):\(entirePage)") {
            image = nil
            do {
                let snapshot = try editor.canvasSnapshot()
                let worker = Task.detached(priority: .utility) { try snapshot.thumbnail(layer: layer, entirePage: entirePage) }
                let prepared = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard !Task.isCancelled else { return }; image = prepared
            } catch { /* 失败缩略图不替代文档或阻止编辑，正式画布仍报告渲染失败。 */ }
        }
    }
}
