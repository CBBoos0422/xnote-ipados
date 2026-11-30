import Foundation
import NoteArchive
import LocalStorage

/// 重新关联只修复内容寻址的原件，不重写笔记、身份、图层或未知 ZIP 条目。
public actor PDFDocumentRelinker {
    private struct Identity: Decodable {
        let version: Int
        let documentId: String
        let pdfResource: String?
    }
    private let repository: DocumentRepository
    private let store: PDFObjectStore
    public init(repository: DocumentRepository, store: PDFObjectStore) { self.repository = repository; self.store = store }

    public func restore(documentID: String, expectedResourceID: String, source: URL) async throws {
        let opened = try await repository.open(documentID)
        do {
            try validate(opened.archiveURL, documentID: documentID, resourceID: expectedResourceID)
            // store 流式校验完整 SHA-256，错误文件不会覆盖缺失或损坏的原件。
            try Task.checkCancellation()
            _ = try await store.restore(source: source, expectedID: expectedResourceID)
            // 恢复期间可能发生其他视图保存；再次确认当前记录仍引用同一原件。
            let current = try await repository.open(documentID)
            do { try validate(current.archiveURL, documentID: documentID, resourceID: expectedResourceID) }
            catch { await repository.release(current.leaseID); throw error }
            await repository.release(current.leaseID)
            let lease = try await DocumentPDFLease.open(documentID: documentID, resourceID: expectedResourceID, store: store)
            try await lease.close()
            await repository.release(opened.leaseID)
        } catch { await repository.release(opened.leaseID); throw error }
        // repository.open 可能共享正在使用的会话；只能释放自己的租约，不能关闭会话。
    }
    private func validate(_ source: URL, documentID: String, resourceID: String) throws {
        let archive = try NoteArchive(source: source)
        let identity = try JSONDecoder().decode(Identity.self, from: archive.data(named: "xnotes-identity.json", maximum: 4096))
        guard identity.version == 2, identity.documentId == documentID, identity.pdfResource == resourceID else { throw DocumentStoreError.recoveryConflict }
    }
}
