import Foundation
import NoteArchive
import DocumentStore
import LocalStorage
import PDFPlatform
import XNotesCore

/// 文件协调、哈希、归档转换和 PDFKit 均在后台 actor 执行。
/// 发布期间的持久原件保护由 PDFDocumentPublisher 管理，导出只读取保存快照。
actor DocumentTransfer {
    private let repository: DocumentRepository
    private let store: PDFObjectStore
    private let publisher: PDFDocumentPublisher
    private let staging: URL
    init(repository: DocumentRepository, store: PDFObjectStore, directory: URL) throws {
        self.repository = repository; self.store = store
        staging = directory.appendingPathComponent("Transfers", isDirectory: true)
        publisher = try PDFDocumentPublisher(repository: repository, store: store,
            directory: directory.appendingPathComponent("PDFPublication", isDirectory: true))
    }
    func recover() async throws { try await publisher.recover() }

    func relink(documentID: String, resourceID: String, source: URL) async throws {
        let staged = try await CoordinatedFileImport.stage(source: source, directory: staging)
        defer { try? FileManager.default.removeItem(at: staged) }
        let relinker = PDFDocumentRelinker(repository: repository, store: store)
        try await relinker.restore(documentID: documentID, expectedResourceID: resourceID, source: staged)
    }

    func importFile(_ source: URL, title: String) async throws -> String {
        let staged = try await CoordinatedFileImport.stage(source: source, directory: staging)
        let candidate = staging.appendingPathComponent(UUID().uuidString + ".xnote")
        let extracted = staging.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { for file in [staged, candidate, extracted] { try? FileManager.default.removeItem(at: file) } }
        var resourceLease: PDFObjectStore.Lease?
        var renderer: PDFRenderSession?
        do {
            let note: NoteManifest
            if source.pathExtension.lowercased() == "pdf" {
                let resource = try await store.admit(source: staged)
                resourceLease = try await store.acquire(resource)
                let pdf = try await PDFRenderSession.open(store: store, id: resource)
                renderer = pdf
                let count = try await pdf.pageCount
                let dimensions = KotlinDoubleArray(size: Int32(count * 2))
                for index in 0..<count {
                    try Task.checkCancellation()
                    let geometry = try await pdf.geometry(page: index)
                    dimensions.set(index: Int32(index * 2), value: geometry.displaySize.width)
                    dimensions.set(index: Int32(index * 2 + 1), value: geometry.displaySize.height)
                }
                note = try NoteCodec().createPDF(documentId: UUID().uuidString.lowercased(), resourceId: resource,
                    pageDimensions: dimensions, dpi: 72)
                try NoteArchive.create(at: candidate, entries: Self.metadata(note))
            } else {
                let archive = try NoteArchive(source: staged)
                try archive.validate()
                let original = try NoteCodec().open(manifestJSON: String(decoding: archive.data(named: "manifest.json"), as: UTF8.self),
                    identityJSON: String(decoding: archive.data(named: "xnotes-identity.json"), as: UTF8.self))
                if try original.propertyJSON(name: "has_pdf") == "true" {
                    if original.externalPDF, let resource = original.pdfResourceId {
                        resourceLease = try await store.acquire(resource)
                        note = original
                    } else {
                        guard let entry = archive.entries.first(where: { $0.name == "assets/source.pdf" }) else { throw ArchiveError.missingEntry }
                        guard FileManager.default.createFile(atPath: extracted.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
                        let file = try FileHandle(forWritingTo: extracted)
                        do { try archive.stream(entry) { try file.write(contentsOf: $0) }; try file.synchronize(); try file.close() }
                        catch { try? file.close(); throw error }
                        let resource = try await store.admit(source: extracted, expectedID: original.pdfResourceId)
                        resourceLease = try await store.acquire(resource)
                        note = try original.withPDFStorage(resourceId: resource, external: true)
                    }
                    // 校验原件可读，不能发布引用损坏或加密锁定原件的编辑文档。
                    if let resource = note.pdfResourceId { renderer = try await PDFRenderSession.open(store: store, id: resource) }
                    try archive.rewrite(to: candidate, replacements: Self.metadata(note), removing: ["assets/source.pdf"])
                } else {
                    note = original
                    try archive.rewrite(to: candidate, replacements: [:])
                }
            }
            try Task.checkCancellation()
            let opened: OpenedDocument
            if note.externalPDF { opened = try await publisher.importArchive(source: candidate, title: title) }
            else { opened = try await repository.importArchive(source: candidate, title: title) }
            await repository.release(opened.leaseID)
            await repository.close(sessionID: opened.sessionID)
            if let renderer { try? await renderer.close() }
            if let resourceLease { try? await store.release(resourceLease) }
            return opened.record.id
        } catch {
            if let renderer { try? await renderer.close() }
            if let resourceLease { try? await store.release(resourceLease) }
            throw error
        }
    }

    /// 读取 repository 的独立租约，避免用户继续保存时替换导出所读的旧快照。
    func exportDocument(_ id: String) async throws -> URL {
        let opened = try await repository.open(id)
        var resourceLease: PDFObjectStore.Lease?
        let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let archive = try NoteArchive(source: opened.archiveURL)
            let note = try NoteCodec().open(manifestJSON: String(decoding: archive.data(named: "manifest.json"), as: UTF8.self),
                identityJSON: String(decoding: archive.data(named: "xnotes-identity.json"), as: UTF8.self))
            let target = folder.appendingPathComponent("Note." + note.format)
            if note.externalPDF, let resource = note.pdfResourceId {
                let lease = try await store.acquire(resource); resourceLease = lease
                let portable = try note.withPDFStorage(resourceId: resource, external: false)
                try archive.rewrite(to: target, replacements: Self.metadata(portable), resourceFiles: ["assets/source.pdf": lease.url])
            } else { try archive.rewrite(to: target, replacements: [:]) }
            try NoteArchive(source: target).validate()
            if let resourceLease { try? await store.release(resourceLease) }
            await repository.release(opened.leaseID)
            // open() 可共享当前会话；不能 close(sessionID:) 关闭仍在编辑的会话。
            return target
        } catch {
            if let resourceLease { try? await store.release(resourceLease) }
            await repository.release(opened.leaseID)
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
    static func metadata(_ note: NoteManifest) throws -> [String: Data] {
        guard let identity = note.identityJSON() else { throw DocumentStoreError.invalidIdentity }
        return ["manifest.json": Data(try note.manifestJSON().utf8), "xnotes-identity.json": Data(identity.utf8)]
    }
    func releaseExport(_ url: URL) throws {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard folder.deletingLastPathComponent() == staging.standardizedFileURL,
              UUID(uuidString: folder.lastPathComponent) != nil else { throw ArchiveError.malformed }
        try FileManager.default.removeItem(at: folder)
    }
}
