import SwiftUI

struct LibraryNameSheet: View {
    let titleKey: String
    let initial: String
    let save: (String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var busy = false
    @State private var failure = false
    @FocusState private var nameFocused: Bool
    var body: some View {
        let palette = WorkspacePalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: Space.s16) {
            Text(LocalizedStringKey(titleKey)).font(.system(size: TextSize.heading, weight: .semibold))
            HStack(spacing: Space.s8) {
                TextField("files.name", text: $name).focused($nameFocused)
                    .frame(minHeight: minTouchTarget).accessibilityIdentifier("files.name")
                Button { name = ""; failure = false; nameFocused = true } label: {
                    WorkspaceIcon(key: "files.clearName", symbol: "xmark.circle")
                }.buttonStyle(WorkspaceButtonStyle()).accessibilityIdentifier("files.clearName")
                    .disabled(name.isEmpty)
            }.disabled(busy)
            if failure { Text("files.nameFailed") }
            HStack {
                Button("common.cancel") { dismiss() }.accessibilityIdentifier("files.cancel")
                Spacer()
                Button("files.save") {
                    busy = true; failure = false
                    Task {
                        defer { busy = false }
                        do { try await save(name); dismiss() } catch { failure = true }
                    }
                }.accessibilityIdentifier("files.save")
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.buttonStyle(WorkspaceButtonStyle()).disabled(busy)
        }.font(.system(size: TextSize.body)).padding(Space.s24).foregroundColor(palette.ink).background(palette.paper)
            .onAppear { name = initial }.interactiveDismissDisabled(busy)
    }
}
