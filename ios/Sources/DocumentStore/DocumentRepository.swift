import Foundation
import CryptoKit
import Darwin
import NoteArchive

public enum DocumentStoreError: Error, Equatable {
    case invalidIdentity, invalidTitle, missingDocument, duplicateDocument, corruptRecord
    case staleSession, staleRevision, recoveryConflict
}

public struct DocumentRecord: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let generation: String
    public let sha256: String
    public let modified: Date
    public func displayTitle(_ title: String) -> DocumentRecord { DocumentRecord(id: id, title: title, generation: generation, sha256: sha256, modified: modified) }
}

public struct OpenedDocument: Sendable {
    public let record: DocumentRecord
    public let sessionID: String
    public let leaseID: UUID
    public let archiveURL: URL
}

/// 私有库的串行存储边界。UI 不直接覆写文件；只发布完整、已验证的不可变版本。
/// validator 由正式核心适配器提供，返回包内 documentId；文件/URL 不进入 KMP 模型。
public actor DocumentRepository {
    public typealias Validator = @Sendable (_ manifest: Data, _ identity: Data) throws -> String
    private struct Session { let id: String; var revision: Int64 = 0 }
    struct Transaction: Codable, Sendable {
        let previous: String?
        let next: DocumentRecord
    }
    private let root: URL
    private let validateManifest: Validator
    private var sessions: [String: Session] = [:]
    private var leases: [UUID: (String, String)] = [:]
    private let fileManager = FileManager.default

    public init(directory: URL, validator: @escaping Validator) throws {
        root = directory.standardizedFileURL
        validateManifest = validator
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func list() throws -> [DocumentRecord] {
        try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { Self.validID($0.lastPathComponent) }
            // 创建进程可能在写入事务意图前退出。保留未发布目录作恢复证据，
            // 但它不是已确认文档，不能阻断整个文档库的枚举。
            .filter { fileManager.fileExists(atPath: $0.appendingPathComponent("current.json").path)
                || fileManager.fileExists(atPath: $0.appendingPathComponent("pending.json").path) }
            .map { try recover($0.lastPathComponent); return try record($0.lastPathComponent) }
            .sorted { $0.modified > $1.modified }
    }

    public func create(title: String, manifest: Data, identity: Data) throws -> OpenedDocument {
        try create(title: title, manifest: manifest, identity: identity, importedArchive: nil)
    }

    /// 源包先暂存到应用拥有的位置；未知条目与资源保留，身份冲突明确拒绝，不覆盖现有笔记。
    public func importArchive(source: URL, title: String) throws -> OpenedDocument {
        let metadata = try validatedImportMetadata(source: source)
        return try create(title: title, manifest: metadata.manifest, identity: metadata.identity, importedArchive: source)
    }

    func validatedImportMetadata(source: URL) throws -> (id: String, manifest: Data, identity: Data) {
        let archive = try NoteArchive(source: source)
        try archive.validate()
        let manifest = try archive.data(named: "manifest.json")
        let identity = try archive.data(named: "xnotes-identity.json", maximum: 4096)
        let id = try validateManifest(manifest, identity)
        guard Self.validID(id) else { throw DocumentStoreError.invalidIdentity }
        return (id, manifest, identity)
    }

    private func create(title: String, manifest: Data, identity: Data, importedArchive: URL?) throws -> OpenedDocument {
        let id = try validateManifest(manifest, identity)
        guard Self.validID(id) else { throw DocumentStoreError.invalidIdentity }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { throw DocumentStoreError.invalidTitle }
        let directory = folder(id)
        guard !fileManager.fileExists(atPath: directory.path) else { throw DocumentStoreError.duplicateDocument }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        var prepared: Transaction?
        do {
            try fileManager.createDirectory(at: versions(id), withIntermediateDirectories: false)
            let transaction = try prepare(id: id, title: title, previous: nil, manifest: manifest, identity: identity, importedArchive: importedArchive)
            prepared = transaction
            try Task.checkCancellation()
            try publish(transaction)
            let session = Session(id: UUID().uuidString.lowercased())
            sessions[id] = session
            return lease(transaction.next, session: session.id)
        } catch {
            if let prepared { rollback(prepared) }
            // 不删除可能已经发布的文档；未发布的失败由恢复记录明确描述。
            if !fileManager.fileExists(atPath: current(id).path), !fileManager.fileExists(atPath: journal(id).path) {
                try? fileManager.removeItem(at: directory)
            }
            throw error
        }
    }

    /// 首页只读取指定代次的元数据，不打开/关闭编辑会话，避免影响正在编辑的另一窗口。
    public func previewData(_ value: DocumentRecord) throws -> (Data,Data) {
        guard Self.validID(value.id), Self.validID(value.generation),
              try record(value.id).generation == value.generation else { throw DocumentStoreError.staleRevision }
        let archive = try NoteArchive(source: bundle(value.id,value.generation))
        let manifest = try archive.data(named:"manifest.json",maximum:2*1024*1024)
        let identity = try archive.data(named:"xnotes-identity.json",maximum:64*1024)
        return (manifest,identity)
    }
    public func open(_ id: String) throws -> OpenedDocument {
        guard Self.validID(id) else { throw DocumentStoreError.invalidIdentity }
        try recover(id)
        let value = try record(id)
        try verify(value)
        if sessions[id] == nil { sessions[id] = Session(id: UUID().uuidString.lowercased()) }
        return lease(value, session: sessions[id]!.id)
    }

    private func recordingSource(_ sessionID: String) throws -> (DocumentRecord, NoteArchive) {
        guard let id = sessions.first(where: { $0.value.id == sessionID })?.key else { throw DocumentStoreError.staleSession }
        let record = try record(id)
        return (record, try NoteArchive(source: bundle(id, record.generation)))
    }
    public func recordings(sessionID: String) throws -> [LessonClip] {
        try LessonClip.list(recordingSource(sessionID).1)
    }
    public func extractRecording(sessionID: String, clip: LessonClip, to destination: URL) throws {
        let archive = try recordingSource(sessionID).1
        guard try LessonClip.list(archive).contains(clip),
              let entry = archive.entries.first(where: { $0.name == clip.audio }),
              entry.size > 0, entry.size <= 1_073_741_824 else { throw DocumentStoreError.corruptRecord }
        try Data().write(to: destination, options: .withoutOverwriting)
        var done = false
        defer { if !done { try? fileManager.removeItem(at: destination) } }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        try archive.stream(entry) { chunk in try Task.checkCancellation(); try file.write(contentsOf: chunk) }
        try file.synchronize()
        done = true
    }
    /// 资源事务不推进笔迹 revision，始终从仓库当前代读取，不用旧编辑快照覆盖新笔迹。
    public func changeRecording(sessionID: String, clip: LessonClip, adding file: URL?) throws -> OpenedDocument {
        let (previous, archive) = try recordingSource(sessionID)
        let existing = try LessonClip.list(archive)
        guard clip.valid else { throw DocumentStoreError.corruptRecord }
        if let file {
            guard existing.count < 1024, !archive.entries.contains(where: { $0.name == clip.audio || $0.name == clip.index }),
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...1_073_741_824).contains(size)
            else { throw DocumentStoreError.recoveryConflict }
        } else if !existing.contains(clip) { throw DocumentStoreError.missingDocument }
        let metadata = try JSONEncoder().encode(clip)
        let transaction = try prepare(id: previous.id, title: previous.title, previous: previous,
            manifest: archive.data(named: "manifest.json"), identity: archive.data(named: "xnotes-identity.json"),
            extra: file == nil ? [:] : [clip.index: metadata], files: file.map { [clip.audio: $0] } ?? [:],
            removing: file == nil ? [clip.audio,clip.index] : [])
        do {
            try Task.checkCancellation()
            try publish(transaction)
        } catch { rollback(transaction); throw error }
        let result = lease(transaction.next, session: sessionID)
        try? prune(previous.id)
        return result
    }

    /// 此方法中没有 await，actor 不会在暂存/校验/发布中途接受另一次保存。
    public func save(sessionID: String, revision: Int64, manifest: Data, identity: Data) throws -> OpenedDocument {
        guard let (id, session) = sessions.first(where: { $0.value.id == sessionID }) else { throw DocumentStoreError.staleSession }
        guard revision > session.revision else { throw DocumentStoreError.staleRevision }
        let previous = try record(id)
        let transaction = try prepare(id: id, title: previous.title, previous: previous, manifest: manifest, identity: identity)
        do {
            try Task.checkCancellation()
            try publish(transaction)
        } catch {
            // 当前索引仍指向旧版本。只撤销本次事务，保留旧版本与所有活跃读租约。
            rollback(transaction)
            throw error
        }
        sessions[id]?.revision = revision
        let result = lease(transaction.next, session: sessionID)
        try? prune(id)
        return result
    }

    public func release(_ leaseID: UUID) {
        guard let (id, _) = leases.removeValue(forKey: leaseID) else { return }
        try? prune(id)
    }
    public func close(sessionID: String) {
        guard let id = sessions.first(where: { $0.value.id == sessionID })?.key else { return }
        sessions.removeValue(forKey: id)
    }

    // 仅供尚未发布的整库恢复目录使用，保留备份内排序日期。
    func restoreModified(_ id: String, date: Date) throws {
        guard date.timeIntervalSince1970.isFinite, sessions[id] == nil else { throw DocumentStoreError.staleSession }
        let old = try record(id)
        let next = DocumentRecord(id: old.id, title: old.title, generation: old.generation, sha256: old.sha256, modified: date)
        try Self.atomicWrite(JSONEncoder().encode(next), to: current(id))
    }

    /// prepare/publish 也是恢复协议的边界；测试可在两步之间模拟进程退出。
    func prepare(id: String, title: String, previous: DocumentRecord?, manifest: Data, identity: Data, importedArchive: URL? = nil,
                 extra: [String: Data] = [:], files: [String: URL] = [:], removing: Set<String> = []) throws -> Transaction {
        try Task.checkCancellation()
        guard try validateManifest(manifest, identity) == id else { throw DocumentStoreError.invalidIdentity }
        guard !fileManager.fileExists(atPath: journal(id).path) else { throw DocumentStoreError.recoveryConflict }
        let generation = UUID().uuidString.lowercased()
        let candidate = bundle(id, generation)
        var prepared = false
        defer { if !prepared { try? fileManager.removeItem(at: candidate) } }
        if let previous {
            try verify(previous)
            try NoteArchive(source: bundle(id, previous.generation)).rewrite(to: candidate,
                replacements: ["manifest.json": manifest, "xnotes-identity.json": identity].merging(extra) { old,_ in old },
                resourceFiles: files, removing: removing)
        } else if let importedArchive {
            try NoteArchive(source: importedArchive).rewrite(to: candidate,
                replacements: ["manifest.json": manifest, "xnotes-identity.json": identity])
        } else {
            try NoteArchive.create(at: candidate, entries: ["manifest.json": manifest, "xnotes-identity.json": identity])
        }
        let next = DocumentRecord(id: id, title: title, generation: generation, sha256: try Self.hash(candidate), modified: Date())
        try verify(next)
        try Task.checkCancellation()
        let transaction = Transaction(previous: previous?.generation, next: next)
        try Self.atomicWrite(JSONEncoder().encode(transaction), to: journal(id))
        prepared = true
        return transaction
    }

    func publish(_ transaction: Transaction) throws {
        let next = transaction.next
        let existing = try optionalRecord(next.id)
        guard existing?.generation == transaction.previous || existing == next else { throw DocumentStoreError.recoveryConflict }
        try verify(next)
        try Self.atomicWrite(JSONEncoder().encode(next), to: current(next.id))
        // 发布完成后的清理失败不伪装成保存失败；下次恢复会识别同一个已发布版本。
        try? fileManager.removeItem(at: journal(next.id))
    }

    private func recover(_ id: String) throws {
        let path = journal(id)
        guard fileManager.fileExists(atPath: path.path) else { return }
        let transaction: Transaction
        do { transaction = try JSONDecoder().decode(Transaction.self, from: Data(contentsOf: path)) }
        catch { throw DocumentStoreError.recoveryConflict }
        guard transaction.next.id == id, transaction.previous == nil || Self.validID(transaction.previous!) else { throw DocumentStoreError.recoveryConflict }
        try publish(transaction)
    }
    private func rollback(_ transaction: Transaction) {
        // 无覆盖发布时才能删除本次候选。失败保留旧版本；无法清理时下次明确恢复。
        do {
            guard try optionalRecord(transaction.next.id)?.generation == transaction.previous else { return }
            if fileManager.fileExists(atPath: journal(transaction.next.id).path) { try fileManager.removeItem(at: journal(transaction.next.id)) }
        } catch { return }
        try? fileManager.removeItem(at: bundle(transaction.next.id, transaction.next.generation))
    }
    private func record(_ id: String) throws -> DocumentRecord {
        guard let value = try optionalRecord(id) else { throw DocumentStoreError.missingDocument }
        return value
    }
    private func optionalRecord(_ id: String) throws -> DocumentRecord? {
        guard fileManager.fileExists(atPath: current(id).path) else { return nil }
        do {
            let value = try JSONDecoder().decode(DocumentRecord.self, from: Data(contentsOf: current(id)))
            guard value.id == id, Self.validID(value.generation), !value.title.isEmpty,
                  value.sha256.count == 64, value.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw DocumentStoreError.corruptRecord }
            return value
        } catch { throw DocumentStoreError.corruptRecord }
    }
    private func verify(_ value: DocumentRecord) throws {
        guard Self.validID(value.id), Self.validID(value.generation) else { throw DocumentStoreError.invalidIdentity }
        guard !value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.title.count <= 200,
              value.sha256.count == 64, value.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw DocumentStoreError.corruptRecord }
        let url = bundle(value.id, value.generation)
        guard try Self.hash(url) == value.sha256 else { throw DocumentStoreError.corruptRecord }
        let archive = try NoteArchive(source: url)
        try archive.validate()
        guard try validateManifest(archive.data(named: "manifest.json"), archive.data(named: "xnotes-identity.json", maximum: 4096)) == value.id else {
            throw DocumentStoreError.invalidIdentity
        }
    }
    private func lease(_ value: DocumentRecord, session: String) -> OpenedDocument {
        let token = UUID(); leases[token] = (value.id, value.generation)
        return OpenedDocument(record: value, sessionID: session, leaseID: token, archiveURL: bundle(value.id, value.generation))
    }
    private func prune(_ id: String) throws {
        guard !fileManager.fileExists(atPath: journal(id).path) else { return }
        let currentVersion = try record(id).generation
        let protected = Set(leases.values.filter { $0.0 == id }.map { $0.1 }).union([currentVersion])
        for url in try fileManager.contentsOfDirectory(at: versions(id), includingPropertiesForKeys: nil) {
            let generation = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "xnote", Self.validID(generation), !protected.contains(generation) else { continue }
            try fileManager.removeItem(at: url)
        }
    }
    private func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private func versions(_ id: String) -> URL { folder(id).appendingPathComponent("versions", isDirectory: true) }
    private func bundle(_ id: String, _ generation: String) -> URL { versions(id).appendingPathComponent(generation + ".xnote") }
    private func current(_ id: String) -> URL { folder(id).appendingPathComponent("current.json") }
    private func journal(_ id: String) -> URL { folder(id).appendingPathComponent("pending.json") }
    private static func validID(_ text: String) -> Bool { UUID(uuidString: text)?.uuidString.lowercased() == text }
    private static func hash(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        var digest = SHA256()
        while true {
            try Task.checkCancellation()
            let data = try file.read(upToCount: 65_536) ?? Data()
            if data.isEmpty { break }; digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
    static func atomicWrite(_ data: Data, to destination: URL) throws {
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".write-" + UUID().uuidString)
        let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close(); try? FileManager.default.removeItem(at: temporary) }
        try file.write(contentsOf: data); try file.synchronize(); try file.close()
        try Task.checkCancellation()
        guard Darwin.rename(temporary.path, destination.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
