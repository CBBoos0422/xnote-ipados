import Foundation

public enum DocumentPDFError: Error { case invalidDocumentID }

/// 正式文档的持久引用与活跃读取租约分别保护原 PDF。关闭编辑器只释放读取租约。
/// PDF 身份不可被普通保存替换；将来的导入/重新关联流程必须先完成校验再发布文档。
public final class DocumentPDFLease: Sendable {
    public let resourceID: String
    public let url: URL
    private let lease: PDFObjectStore.Lease
    private let store: PDFObjectStore

    private init(lease: PDFObjectStore.Lease, store: PDFObjectStore) {
        self.lease = lease; self.store = store; resourceID = lease.resourceID; url = lease.url
    }

    public static func open(documentID: String, resourceID: String, store: PDFObjectStore) async throws -> DocumentPDFLease {
        guard UUID(uuidString: documentID) != nil else { throw DocumentPDFError.invalidDocumentID }
        let owner = "document:\(documentID.lowercased())"
        let lease = try await store.acquireReference(owner: owner, id: resourceID)
        do {
            try Task.checkCancellation()
            return DocumentPDFLease(lease: lease, store: store)
        } catch { try? await store.release(lease); throw error }
    }

    public func close() async throws { try await store.release(lease) }
    deinit {
        let store = store, lease = lease
        Task { try? await store.release(lease) }
    }
}
