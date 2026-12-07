import Foundation
import NoteArchive
import LocalStorage

/// 文档库与 PDF 对象库之间的发布协议。每个应用数据目录只创建一个实例。
/// 事务引用先保护原件；文档发布后再转为 document: 引用，最后清理事务。
public actor PDFDocumentPublisher {
    struct Intent: Codable, Sendable {
        let token: String
        let documentID: String
        let resourceID: String
        var owner: String { "pdf-import:" + token }
    }
    private struct Identity: Decodable {
        let version: Int
        let documentId: String
        let pdfResource: String?
    }
    private let repository: DocumentRepository
    private let store: PDFObjectStore
    private let directory: URL
    private var busy = false

    public init(repository: DocumentRepository, store: PDFObjectStore, directory: URL) throws {
        self.repository = repository; self.store = store; self.directory = directory.standardizedFileURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 输入必须已转换为私有引用包，原 PDF 必须已校验入库；调用方保留资源读取租约直到返回。
    public func importArchive(source: URL, title: String) async throws -> OpenedDocument {
        guard !busy else { throw DocumentStoreError.recoveryConflict }
        busy = true; defer { busy = false }
        try await recoverPending()
        let intent = try await prepare(source: source)
        do {
            let opened = try await repository.importArchive(source: candidate(intent), title: title)
            // 发布已确认，事务持久引用仍保护原件。清理失败不能伪装成文档保存失败。
            try? await resolve(intent)
            return opened
        } catch {
            // 先让文档库处理自己的恢复意图，再判断能否解除本事务保护。
            // 无法确认状态时保留意图和原件，下次恢复明确报错而非静默清空。
            try? await resolve(intent)
            throw error
        }
    }

    public func recover() async throws {
        guard !busy else { throw DocumentStoreError.recoveryConflict }
        busy = true; defer { busy = false }
        try await recoverPending()
    }

    /// 也是故障注入边界；此方法不是应用 API，测试可在持久保护后模拟进程终止。
    func prepare(source: URL) async throws -> Intent {
        let token = UUID().uuidString.lowercased()
        let snapshot = directory.appendingPathComponent(token + ".xnote")
        var recorded = false
        defer { if !recorded { try? FileManager.default.removeItem(at: snapshot) } }
        try NoteArchive(source: source).rewrite(to: snapshot, replacements: [:])
        let metadata = try await repository.validatedImportMetadata(source: snapshot)
        let identity = try JSONDecoder().decode(Identity.self, from: metadata.identity)
        guard identity.version == 2, identity.documentId == metadata.id,
              let resourceID = identity.pdfResource, Self.validResource(resourceID) else { throw DocumentStoreError.invalidIdentity }
        // 引用包不得带第二份底稿，避免不同读者选取不同原件。
        let archive = try NoteArchive(source: snapshot)
        guard !archive.entries.contains(where: { $0.name == "assets/source.pdf" }) else {
            throw DocumentStoreError.invalidIdentity
        }
        let intent = Intent(token: token, documentID: metadata.id, resourceID: resourceID)
        try DocumentRepository.atomicWrite(JSONEncoder().encode(intent), to: journal(intent))
        recorded = true
        try await store.pin(owner: intent.owner, ids: [resourceID])
        return intent
    }

    private func recoverPending() async throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let intent: Intent
            do { intent = try JSONDecoder().decode(Intent.self, from: Data(contentsOf: file)) }
            catch { throw DocumentStoreError.recoveryConflict }
            guard Self.validID(intent.token), Self.validID(intent.documentID), Self.validResource(intent.resourceID),
                  file.lastPathComponent == intent.token + ".json" else { throw DocumentStoreError.recoveryConflict }
            try await resolve(intent)
        }
    }

    private func resolve(_ intent: Intent) async throws {
        // 意图不能单独决定解除谁的保护：同时核对不可变候选包与已持久化引用。
        // 即使损坏后的 JSON 仍能解析，也不能因 UUID/哈希被改动而释放另一份文档的原件。
        let metadata = try await repository.validatedImportMetadata(source: candidate(intent))
        let candidateIdentity = try JSONDecoder().decode(Identity.self, from: metadata.identity)
        let owned = await store.references(owner: intent.owner)
        guard metadata.id == intent.documentID, candidateIdentity.version == 2,
              candidateIdentity.pdfResource == intent.resourceID,
              owned.isEmpty || owned == [intent.resourceID] else { throw DocumentStoreError.recoveryConflict }
        let opened: OpenedDocument?
        do { opened = try await repository.open(intent.documentID) }
        catch DocumentStoreError.missingDocument { opened = nil }
        if let opened {
            do {
                let bytes = try NoteArchive(source: opened.archiveURL).data(named: "xnotes-identity.json", maximum: 4096)
                let identity = try JSONDecoder().decode(Identity.self, from: bytes)
                if identity.version == 2 && identity.pdfResource == intent.resourceID {
                    let lease = try await store.acquireReference(owner: "document:" + intent.documentID, id: intent.resourceID)
                    try? await store.release(lease)
                }
                await repository.release(opened.leaseID)
            } catch { await repository.release(opened.leaseID); throw error }
        }
        // 缺失文档或同 UUID 的另一份文档不会取得本次底稿；只解除本事务自己的引用。
        try await store.pin(owner: intent.owner, ids: [])
        try FileManager.default.removeItem(at: journal(intent))
        try? FileManager.default.removeItem(at: candidate(intent))
    }

    func candidate(_ intent: Intent) -> URL { directory.appendingPathComponent(intent.token + ".xnote") }
    private func journal(_ intent: Intent) -> URL { directory.appendingPathComponent(intent.token + ".json") }
    private static func validID(_ value: String) -> Bool { UUID(uuidString: value)?.uuidString.lowercased() == value }
    private static func validResource(_ value: String) -> Bool {
        value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
