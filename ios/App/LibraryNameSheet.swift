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
    var body: some View {
        let palette = WorkspacePalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: Space.s16) {
            Text(LocalizedStringKey(titleKey)).font(.system(size: TextSize.heading, weight: .semibold))
            TextField("files.name", text: $name).frame(minHeight: minTouchTarget).accessibilityIdentifier("files.name")
            if failure { Text("files.nameFailed") }
            HStack {
                Button("common.cancel") { dismiss() }
                Spacer()
                Button("files.save") {
                    busy = true; failure = false
                    Task {
                        defer { busy = false }
                        do { try await save(name); dismiss() } catch { failure = true }
                    }
                }.accessibilityIdentifier("files.save")
            }.buttonStyle(WorkspaceButtonStyle()).disabled(busy)
        }.font(.system(size: TextSize.body)).padding(Space.s24).foregroundColor(palette.ink).background(palette.paper)
            .onAppear { name = initial }.interactiveDismissDisabled(busy)
    }
}
