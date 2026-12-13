import SwiftUI
import UniformTypeIdentifiers
import LocalStorage

struct PDFRelinkSheet: View {
    let request: MissingPDF
    let recovered: () -> Void
    let cancel: () -> Void
    @State private var importing = false
    @State private var busy = false
    @State private var errorKey: String?
    @Environment(\.colorScheme) private var scheme
    private var palette: WorkspacePalette { WorkspacePalette(dark: scheme == .dark) }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            Text("pdf.relinkTitle").font(.system(size: TextSize.title, weight: .semibold))
            Text(LocalizedStringKey(request.reason == .hashMismatch ? "pdf.hashMismatch" : "pdf.relinkExplanation"))
            if let errorKey { Text(LocalizedStringKey(errorKey)).accessibilityIdentifier("pdf.relinkError") }
            if busy { ProgressView().tint(palette.ink).accessibilityIdentifier("pdf.relinkBusy") }
            HStack {
                Button("common.cancel", action: cancel).accessibilityIdentifier("pdf.relinkCancel")
                Spacer()
                Button("pdf.chooseOriginal") { importing = true }.accessibilityIdentifier("pdf.chooseOriginal")
            }.buttonStyle(WorkspaceButtonStyle()).disabled(busy)
            #if XNOTES_UI_TESTING
            if ProcessInfo.processInfo.arguments.contains("--relink-ui-testing") {
                Button("Restore fixture") { restore(EditorTestFixtures.relinkOriginal) }.accessibilityIdentifier("test.relinkOriginal")
                Button("Wrong fixture") { restore(EditorTestFixtures.relinkWrong) }.accessibilityIdentifier("test.relinkWrong")
            }
            #endif
        }.font(.system(size: TextSize.body)).padding(Space.s24)
            .foregroundColor(palette.ink).background(palette.paper)
            .interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let url): restore(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { errorKey = "pdf.relinkFailed" }
                }
            }
    }
    private func restore(_ source: URL) {
        guard !busy else { return }
        busy = true; errorKey = nil
        Task {
            defer { busy = false }
            do { try await DocumentLibraryModel.shared.relink(request, source: source); recovered() }
            catch PDFStoreError.hashMismatch { errorKey = "pdf.wrongOriginal" }
            catch { errorKey = "pdf.relinkFailed" }
        }
    }
}
