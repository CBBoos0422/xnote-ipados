#if XNOTES_UI_TESTING
import UIKit
import CryptoKit
import NoteArchive
import XNotesCore

enum EditorTestFixtures {
    static var relinkOriginal: URL { FileManager.default.temporaryDirectory.appendingPathComponent("relink-original.pdf") }
    static var relinkWrong: URL { FileManager.default.temporaryDirectory.appendingPathComponent("relink-wrong.pdf") }
    @MainActor static func missingPDFArchive() throws -> URL {
        let generated = try pdf(label: "Recovery \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: generated) }
        let bytes = try Data(contentsOf: generated)
        try bytes.write(to: relinkOriginal, options: .atomic)
        try Data("Wrong original for recovery test".utf8).write(to: relinkWrong, options: .atomic)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let dimensions = KotlinDoubleArray(size: 4)
        for (index, value) in [612.0, 792, 612, 792].enumerated() { dimensions.set(index: Int32(index), value: value) }
        let note = try NoteCodec().createPDF(documentId: UUID().uuidString.lowercased(), resourceId: digest, pageDimensions: dimensions, dpi: 72)
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).xnote")
        try NoteArchive.create(at: archive, entries: ["manifest.json": Data(try note.manifestJSON().utf8),
            "xnotes-identity.json": Data(note.identityJSON()!.utf8), "future/keep.bin": Data([0, 1, 2, 255])])
        return archive
    }
    @MainActor static func pdf(label: String = "XNotes PDF") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDF-\(UUID().uuidString).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            for index in 1...2 {
                context.beginPage()
                ("\(label) \(index)" as NSString).draw(at: CGPoint(x: 40, y: 160), withAttributes: [.font: UIFont.systemFont(ofSize: 28)])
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
