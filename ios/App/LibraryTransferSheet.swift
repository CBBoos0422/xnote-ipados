import SwiftUI
import UIKit
import UniformTypeIdentifiers
import DocumentStore
import LocalTransfer

@MainActor
final class WiFiInboxModel: ObservableObject {
    static let shared = WiFiInboxModel()
    @Published private(set) var address: String?
    @Published private(set) var state = "wifi.off"
    @Published private(set) var files: [ReceivedUpload] = []
    private var server: WiFiUploadServer?
    private var generation = UUID()
    private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WiFiInbox")
    private init() {
        do { try WiFiUploadServer.removeInterruptedUploads(in: directory); reload() }
        catch { state = "wifi.failed" }
    }
    private func reload() { do { files = try WiFiUploadServer.received(in: directory) } catch { state = "wifi.failed" } }
    func start() {
        stop(); state = "wifi.starting"; let token = generation
        let server = WiFiUploadServer(directory: directory) { [weak self] event in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                switch event {
                case let .ready(address): self.address = address; self.state = "wifi.ready"
                case .uploaded: self.reload()
                case .stopped: self.address = nil; self.state = "wifi.off"
                case .failed: self.address = nil; self.state = "wifi.failed"
                }
            }
        }
        self.server = server; server.start()
    }
    func stop() { generation = UUID(); server?.stop(); server = nil; address = nil; state = "wifi.off"; reload() }
    func discard(_ item: ReceivedUpload) throws {
        let folder = item.url.deletingLastPathComponent().standardizedFileURL
        guard folder.deletingLastPathComponent() == directory.standardizedFileURL, UUID(uuidString: folder.lastPathComponent) == item.id else { throw UploadError.malformed }
        try FileManager.default.removeItem(at: folder); reload()
    }
    #if XNOTES_UI_TESTING
    /// 只注入接收完成的文件以检查确认界面；真实 HTTP 由 LocalTransferTests 独立验证。
    func stageFixture(_ source: URL) throws {
        stop()
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent("Received library.xnotebook")); reload() }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
    #endif
}

struct PendingLibraryRestore: Identifiable {
    let id = UUID()
    let url: URL
    let summary: LibraryBackupSummary
}

struct LibraryTransferSheet: View {
    @ObservedObject var library: DocumentLibraryModel
    @StateObject private var wifi = WiFiInboxModel.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var busy = false
    @State private var message = "backup.hint"
    @State private var selecting = false
    @State private var pending: PendingLibraryRestore?
    @State private var sharing: SharedArchive?
    @State private var exportURL: URL?
    @State private var previousConfirmation = false
    @State private var discarding: ReceivedUpload?
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s24) {
                    VStack(alignment: .leading, spacing: Space.s8) {
                        Text("backup.library").font(.system(size: TextSize.heading, weight: .semibold))
                        Text("backup.contents").foregroundColor(palette.secondary)
                        action("backup.export", symbol: "square.and.arrow.up") {
                            run {
                                wifi.stop()
                                let url = try await library.exportLibrary(); cleanupExport(); exportURL = url
                                #if XNOTES_UI_TESTING
                                if ProcessInfo.processInfo.arguments.contains("--backup-ui-testing") { message = "backup.exported"; return }
                                #endif
                                sharing = SharedArchive(url: url); message = "backup.exported"
                            }
                        }
                        action("backup.restore", symbol: "square.and.arrow.down") { wifi.stop(); selecting = true }
                        if library.hasPreviousLibrary() {
                            action("backup.previous", symbol: "arrow.uturn.backward") { previousConfirmation = true }
                        }
                        #if XNOTES_UI_TESTING
                        if ProcessInfo.processInfo.arguments.contains("--backup-ui-testing"), let exportURL {
                            Button("Review exported backup") { review(exportURL) }.accessibilityIdentifier("test.reviewBackup")
                            Button("Stage backup in inbox") { run { try wifi.stageFixture(exportURL); message = "backup.exported" } }.accessibilityIdentifier("test.stageBackupInbox")
                        }
                        #endif
                    }
                    Divider().overlay(palette.line)
                    VStack(alignment: .leading, spacing: Space.s8) {
                        Text("wifi.title").font(.system(size: TextSize.heading, weight: .semibold))
                        Text("wifi.hint").foregroundColor(palette.secondary)
                        Text(LocalizedStringKey(wifi.state)).accessibilityIdentifier("wifi.state")
                        if let address = wifi.address {
                            Text(address).textSelection(.enabled).font(.system(size: TextSize.body, design: .monospaced))
                            action("wifi.copy", symbol: "doc.on.doc") { UIPasteboard.general.string = address }
                            action("wifi.stop", symbol: "stop") { wifi.stop() }
                        } else {
                            action("wifi.start", symbol: "wifi") { wifi.start() }
                        }
                        Text("wifi.limits").foregroundColor(palette.secondary)
                        if !wifi.files.isEmpty {
                            Text("wifi.inbox").font(.system(size: TextSize.heading, weight: .semibold))
                            Text(String(format: NSLocalizedString("wifi.receivedCount", comment: ""), wifi.files.count)).foregroundColor(palette.secondary).accessibilityIdentifier("wifi.receivedCount")
                        } else { Text("wifi.emptyInbox").foregroundColor(palette.secondary).accessibilityIdentifier("wifi.emptyInbox") }
                        ForEach(wifi.files) { item in
                            VStack(alignment: .leading, spacing: Space.s4) {
                                Text(item.name).lineLimit(3).accessibilityIdentifier("wifi.filename." + item.id.uuidString)
                                if let bytes = try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)).foregroundColor(palette.secondary).accessibilityIdentifier("wifi.size." + item.id.uuidString)
                                }
                                HStack {
                                    Button {
                                        wifi.stop()
                                        if item.url.pathExtension.lowercased() == "xnotebook" { review(item.url) }
                                        else { run { try await library.receiveFile(item.url, title: item.url.deletingPathExtension().lastPathComponent); try wifi.discard(item); message = "wifi.imported" } }
                                    } label: {
                                        Text(LocalizedStringKey(item.url.pathExtension.lowercased() == "xnotebook" ? "backup.review" : "wifi.import"))
                                    }.buttonStyle(WorkspaceButtonStyle(selected: true)).accessibilityIdentifier("wifi.import." + item.id.uuidString)
                                    Button("wifi.discard") { discarding = item }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("wifi.discard." + item.id.uuidString)
                                }
                            }.padding(Space.s8).frame(maxWidth: .infinity, alignment: .leading).background(palette.surface)
                                .clipShape(RoundedRectangle(cornerRadius: WorkspaceMetrics.controlRadius))
                        }
                    }
                    if busy { ProgressView().tint(palette.ink) }
                    Text(LocalizedStringKey(message)).foregroundColor(palette.secondary).accessibilityIdentifier("backup.status")
                }.font(.system(size: TextSize.body)).padding(Space.s24).disabled(busy)
            }.foregroundColor(palette.ink).background(palette.paper)
                .navigationTitle(Text("backup.title")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("network.done") { dismiss() }.disabled(busy).frame(minHeight: minTouchTarget).accessibilityIdentifier("backup.done") } }
        }.navigationViewStyle(.stack).tint(palette.ink).interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $selecting, allowedContentTypes: [UTType(filenameExtension: "xnotebook") ?? .data]) { result in
                switch result { case let .success(url): review(url); case .failure: message = "backup.failed" }
            }
            .sheet(item: $sharing) { ArchiveShare(url: $0.url) }
            .sheet(item: $pending, onDismiss: {}) { value in
                RestoreConfirmation(summary: value.summary, confirm: {
                    pending = nil
                    run {
                        defer { try? FileManager.default.removeItem(at: value.url) }
                        wifi.stop(); try await library.restoreLibrary(value.url); message = "backup.restored"
                    }
                }, cancel: { try? FileManager.default.removeItem(at: value.url); pending = nil })
            }
            .confirmationDialog("backup.previousConfirm", isPresented: $previousConfirmation, titleVisibility: .visible) {
                Button("backup.previous") { run { wifi.stop(); try await library.previousLibrary(); message = "backup.restored" } }.accessibilityIdentifier("backup.confirmPrevious")
            }
            .alert("wifi.discardConfirm", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }), presenting: discarding) { item in
                Button("wifi.discard") { run { try wifi.discard(item); message = "wifi.removed" } }.accessibilityIdentifier("wifi.confirmDiscard")
                Button("backup.cancel", role: .cancel) { }.accessibilityIdentifier("wifi.cancelDiscard")
            } message: { item in Text(item.name) }
            .onChange(of: phase) { if $0 != .active { wifi.stop() } }
            .onDisappear { wifi.stop(); cleanupExport() }
    }
    private func action(_ key: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Label(LocalizedStringKey(key), systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.s8) }
            .buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier(key)
    }
    private func review(_ url: URL) { run { let (staged, summary) = try await library.stageLibrary(url); pending = PendingLibraryRestore(url: staged, summary: summary) } }
    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }; busy = true; message = "backup.working"
        Task {
            defer { busy = false }
            do { try await action() }
            catch LibraryBackupError.libraryBusy { message = "backup.busy" }
            catch LibraryBackupError.unsupportedVersion { message = "backup.newerVersion" }
            catch LibraryBackupError.missingResource { message = "backup.missingResource" }
            catch DocumentStoreError.duplicateDocument { message = "wifi.duplicate" }
            catch { message = "backup.failed" }
        }
    }
    private func cleanupExport() { if let exportURL { try? FileManager.default.removeItem(at: exportURL.deletingLastPathComponent()); self.exportURL = nil } }
}

private struct RestoreConfirmation: View {
    let summary: LibraryBackupSummary
    let confirm: () -> Void
    let cancel: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let palette = WorkspacePalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: Space.s24) {
            Text("backup.review").font(.system(size: TextSize.heading, weight: .semibold))
            Text(String(format: NSLocalizedString("backup.summary", comment: ""), summary.documents, summary.folders, summary.links, summary.favorites, summary.trashed))
                .accessibilityIdentifier("backup.summary")
            Text("backup.confirmHint").foregroundColor(palette.secondary)
            Button("backup.confirm", action: confirm).buttonStyle(WorkspaceButtonStyle(selected: true)).accessibilityIdentifier("backup.confirm")
            Button("backup.cancel", action: cancel).buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("backup.cancel")
        }.font(.system(size: TextSize.body)).padding(Space.s24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundColor(palette.ink).background(palette.paper).interactiveDismissDisabled()
    }
}
