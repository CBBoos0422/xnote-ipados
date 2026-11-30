#if XNOTES_UI_TESTING
import UIKit
import CryptoKit
import NoteArchive

enum EditorTestFixtures {
    @MainActor static func pdf() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDF-\(UUID().uuidString).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            for index in 1...2 {
                context.beginPage()
                ("XNotes PDF \(index)" as NSString).draw(at: CGPoint(x: 40, y: 160), withAttributes: [.font: UIFont.systemFont(ofSize: 28)])
                UIColor.black.setStroke()
                UIBezierPath(rect: CGRect(x: 40, y: 220, width: 300, height: 200)).stroke()
            }
        }
        return url
    }
    static func verifyPortable(_ url: URL) throws -> Bool {
        let archive = try NoteArchive(source: url)
        let identity = try JSONSerialization.jsonObject(with: archive.data(named: "xnotes-identity.json")) as? [String: Any]
        let pdf = try archive.data(named: "assets/source.pdf")
        let digest = SHA256.hash(data: pdf).map { String(format: "%02x", $0) }.joined()
        return identity?["version"] as? Int == 1 && identity?["pdfResource"] as? String == digest
    }
}
#endif
