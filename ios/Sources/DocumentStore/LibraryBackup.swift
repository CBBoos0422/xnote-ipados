import Foundation
import CryptoKit
import NoteArchive
import LocalStorage

public struct LibraryBackupSummary: Sendable, Equatable {
    public let documents: Int
    public let folders: Int
    public let links: Int
    public let favorites: Int
    public let trashed: Int
}

/// ZIP 容器内保留原始笔记包与去重 PDF，不重新编码笔迹或未知资源。
/// 所有外来路径均由受验证的 UUID/哈希生成，绝不按 ZIP 条目名称直接解压到文件系统。
public actor LibraryBackup {
    struct Note: Codable { let id: String; let title: String; let sha256: String; let modified: Date }
    struct Index: Codable { let version: Int; let notes: [Note]; let resources: [String]; let catalogSHA256: String }
    struct Identity: Decodable { let version: Int; let documentId: String; let pdfResource: String? }
    private let validator: DocumentRepository.Validator
    public init(validator: @escaping DocumentRepository.Validator) { self.validator = validator }
    private static func notePath(_ id: String) -> String { "notes/" + id + ".xnote" }
    private static func resourcePath(_ id: String) -> String { "pdf/" + id + ".pdf" }
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func hash(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        var digest = SHA256()
        while let data = try file.read(upToCount: 65_536), !data.isEmpty { try Task.checkCancellation(); digest.update(data: data) }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private static func validHash(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) } }
    private static func summary(_ index: Index, _ catalog: CatalogSnapshot) -> LibraryBackupSummary {
        LibraryBackupSummary(documents: index.notes.count, folders: catalog.folders.count, links: catalog.links.count,
                             favorites: catalog.entries.values.filter { $0.pinned == true }.count,
                             trashed: catalog.entries.values.filter { $0.trashedAt != nil }.count)
    }
    public func export(repository: DocumentRepository, catalog: DocumentCatalog, pdfStore: PDFObjectStore, to destination: URL) async throws {
        var opened: [OpenedDocument] = [], pdfLeases: [PDFObjectStore.Lease] = []
        do {
            let records = try await repository.list()
            guard records.count <= 20_000 else { throw ArchiveError.limitExceeded }
            var state = await catalog.snapshot()
            let ids = Set(records.map(\.id))
            guard Set(state.entries.keys).isSubset(of: ids) else { throw LibraryBackupError.invalidBackup }
            var files: [String: URL] = [:], notes: [Note] = [], resources = Set<String>()
            for record in records {
                try Task.checkCancellation()
                let document = try await repository.open(record.id); opened.append(document)
                let archive = try NoteArchive(source: document.archiveURL)
                let identity = try JSONDecoder().decode(Identity.self, from: archive.data(named: "xnotes-identity.json", maximum: 4096))
                if identity.version == 2 {
                    guard let resource = identity.pdfResource, Self.validHash(resource) else { throw LibraryBackupError.missingResource }
                    if resources.insert(resource).inserted {
                        let lease = try await pdfStore.acquire(resource); pdfLeases.append(lease)
                        files[Self.resourcePath(resource)] = lease.url
                    }
                }
                files[Self.notePath(record.id)] = document.archiveURL
                notes.append(Note(id: record.id, title: state.entries[record.id]?.title ?? record.title,
                                  sha256: try Self.hash(document.archiveURL), modified: record.modified))
                if state.entries[record.id] == nil { state.entries[record.id] = CatalogEntry() }
            }
            try DocumentCatalog.validate(state)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let catalogData = try encoder.encode(state)
            let index = Index(version: 1, notes: notes.sorted { $0.id < $1.id }, resources: resources.sorted(), catalogSHA256: Self.hash(catalogData))
            let indexData = try encoder.encode(index)
            guard catalogData.count <= 16 * 1024 * 1024, indexData.count <= 16 * 1024 * 1024 else { throw ArchiveError.limitExceeded }
            try NoteArchive.create(at: destination, entries: ["library.json": indexData, "catalog.json": catalogData], resourceFiles: files)
            // ZIP 校验完成才将可分享的 URL 返回 UI。
            try NoteArchive(source: destination).validate()
            for lease in pdfLeases { try? await pdfStore.release(lease) }
            for document in opened { await repository.release(document.leaseID) }
        } catch {
            for lease in pdfLeases { try? await pdfStore.release(lease) }
            for document in opened { await repository.release(document.leaseID) }
            throw error
        }
    }
    private func index(_ archive: NoteArchive) throws -> (Index, CatalogSnapshot, Data) {
        let value = try JSONDecoder().decode(Index.self, from: archive.data(named: "library.json", maximum: 16 * 1024 * 1024))
        guard value.version == 1 else { throw LibraryBackupError.unsupportedVersion }
        guard value.notes.count <= 20_000, Set(value.notes.map(\.id)).count == value.notes.count,
              Set(value.resources).count == value.resources.count, value.resources.allSatisfy(Self.validHash) else { throw LibraryBackupError.invalidBackup }
        for note in value.notes {
            guard UUID(uuidString: note.id)?.uuidString.lowercased() == note.id, Self.validHash(note.sha256),
                  !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, note.title.count <= 200,
                  note.modified.timeIntervalSince1970.isFinite else { throw LibraryBackupError.invalidBackup }
        }
        let catalogData = try archive.data(named: "catalog.json", maximum: 16 * 1024 * 1024)
        guard Self.hash(catalogData) == value.catalogSHA256 else { throw LibraryBackupError.invalidBackup }
        let catalog = try JSONDecoder().decode(CatalogSnapshot.self, from: catalogData)
        try DocumentCatalog.validate(catalog)
        guard Set(catalog.entries.keys) == Set(value.notes.map(\.id)) else { throw LibraryBackupError.invalidBackup }
        let expected = Set(["library.json", "catalog.json"] + value.notes.map { Self.notePath($0.id) } + value.resources.map(Self.resourcePath))
        guard Set(archive.entries.map(\.name)) == expected else { throw LibraryBackupError.invalidBackup }
        return (value, catalog, catalogData)
    }
    public func inspect(_ source: URL) throws -> LibraryBackupSummary {
        let archive = try NoteArchive(source: source)
        let (value, catalog, _) = try index(archive)
        return Self.summary(value, catalog)
    }
    /// 恢复的 candidate 必须是新建空目录。全部校验/入库后才写 ready 标记，调用者再切换库指针。
    public func prepareRestore(_ source: URL, into candidate: URL) async throws -> LibraryBackupSummary {
        guard try FileManager.default.contentsOfDirectory(atPath: candidate.path).isEmpty else { throw LibraryBackupError.invalidBackup }
        let archive = try NoteArchive(source: source)
        let (value, catalog, catalogData) = try index(archive)
        let staging = candidate.appendingPathComponent("RestoreStaging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        let repo = try DocumentRepository(directory: candidate.appendingPathComponent("XNotesDocuments"), validator: validator)
        let pdf = try PDFObjectStore(directory: candidate.appendingPathComponent("PDFObjects"))
        let publisher = try PDFDocumentPublisher(repository: repo, store: pdf, directory: candidate.appendingPathComponent("PDFPublication"))
        for resource in value.resources {
            let url = staging.appendingPathComponent(resource + ".pdf")
            try extract(archive, name: Self.resourcePath(resource), to: url, expectedHash: resource)
            _ = try await pdf.admit(source: url, expectedID: resource)
            try FileManager.default.removeItem(at: url)
        }
        var usedResources = Set<String>()
        for note in value.notes {
            try Task.checkCancellation()
            let url = staging.appendingPathComponent(note.id + ".xnote")
            try extract(archive, name: Self.notePath(note.id), to: url, expectedHash: note.sha256)
            let package = try NoteArchive(source: url)
            let metadata = try package.data(named: "xnotes-identity.json", maximum: 4096)
            guard try validator(package.data(named: "manifest.json"), metadata) == note.id else { throw LibraryBackupError.invalidBackup }
            let identity = try JSONDecoder().decode(Identity.self, from: metadata)
            let document: OpenedDocument
            if identity.version == 2 {
                guard let resource = identity.pdfResource, value.resources.contains(resource) else { throw LibraryBackupError.missingResource }
                usedResources.insert(resource)
                document = try await publisher.importArchive(source: url, title: note.title)
            } else { document = try await repo.importArchive(source: url, title: note.title) }
            await repo.release(document.leaseID); await repo.close(sessionID: document.sessionID)
            try await repo.restoreModified(note.id, date: note.modified)
            try FileManager.default.removeItem(at: url)
        }
        guard usedResources == Set(value.resources) else { throw LibraryBackupError.invalidBackup }
        // 普通导入允许延后清理已发布 PDF 的事务；整库切换前必须先完成这些恢复，
        // 不能让新库首次打开时才发现未解决的对象引用或磁盘错误。
        try await publisher.recover()
        let catalogFolder = candidate.appendingPathComponent("XNotesCatalog", isDirectory: true)
        try FileManager.default.createDirectory(at: catalogFolder, withIntermediateDirectories: false)
        try DocumentRepository.atomicWrite(catalogData, to: catalogFolder.appendingPathComponent("catalog.json"))
        try Task.checkCancellation()
        try DocumentRepository.atomicWrite(Data("{\"version\":1}".utf8), to: candidate.appendingPathComponent("library-ready.json"))
        return Self.summary(value, catalog)
    }
    private func extract(_ archive: NoteArchive, name: String, to url: URL, expectedHash: String) throws {
        guard let entry = archive.entries.first(where: { $0.name == name }), FileManager.default.createFile(atPath: url.path, contents: nil) else { throw LibraryBackupError.invalidBackup }
        let file = try FileHandle(forWritingTo: url); defer { try? file.close() }
        var digest = SHA256()
        try archive.stream(entry) { data in try Task.checkCancellation(); digest.update(data: data); try file.write(contentsOf: data) }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == expectedHash else { throw LibraryBackupError.invalidBackup }
        try file.synchronize()
    }
}
