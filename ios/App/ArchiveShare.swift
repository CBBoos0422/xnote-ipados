import SwiftUI
import UIKit

struct SharedArchive: Identifiable { let id = UUID(); let url: URL }
struct ArchiveShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}
