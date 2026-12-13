import Foundation
import LocalStorage
import DocumentStore

/// One store actor per private object directory across windows and probe screens.
@MainActor
final class AppServices {
    static let shared = AppServices()
    private var pdfObjects: PDFObjectStore?
    private var pdfDirectory: URL?
    private init() {}
    func pdfStore() throws -> PDFObjectStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        // 创建目录前后保持相同的 URL，确保导入和编辑器复用同一份内存索引。
        let directory = try LibraryLocation(support: support).directory()
            .appendingPathComponent("PDFObjects", isDirectory: true).standardizedFileURL
        if let pdfObjects, pdfDirectory == directory { return pdfObjects }
        let created = try PDFObjectStore(directory: directory)
        pdfDirectory = directory
        pdfObjects = created
        return created
    }
}
