import XCTest
import CryptoKit
import NoteArchive
import LocalStorage
@testable import DocumentStore

final class PDFDocumentRelinkerTests: XCTestCase, @unchecked Sendable {
    private let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private func fixture() async throws -> (URL, URL, String, DocumentRepository, PDFObjectStore, OpenedDocument) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("original.pdf")
        // 存储协议验证字节与身份，不将此夹具作为 PDFKit/文件提供者验收。
        let bytes = Data(repeating: 0x50, count: 130001)
        try bytes.write(to: source)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let repository = try DocumentRepository(directory: root.appendingPathComponent("notes")) { _, metadata in
            guard let object = try JSONSerialization.jsonObject(with: metadata) as? [String: Any], let id = object["documentId"] as? String else { throw DocumentStoreError.invalidIdentity }
            return id
        }
        let store = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
        let archive = root.appendingPathComponent("backup.xnote")
        try NoteArchive.create(at: archive, entries: ["manifest.json": Data("{\"format\":\"xnote\",\"has_pdf\":true}".utf8),
            "xnotes-identity.json": Data("{\"version\":2,\"documentId\":\"\(id)\",\"pdfResource\":\"\(hash)\"}".utf8),
            "future/unknown.bin": Data([3, 2, 1, 255])])
        let opened = try await repository.importArchive(source: archive, title: "Recovered PDF")
        return (root, source, hash, repository, store, opened)
    }
    func testWrongSourcePreservesNoteThenExactSourceRestoresAcrossRestart() async throws {
        let (root, source, hash, repository, store, opened) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let originalNote = try Data(contentsOf: opened.archiveURL)
        let relinker = PDFDocumentRelinker(repository: repository, store: store)
        let wrong = root.appendingPathComponent("wrong.pdf"); try Data([99]).write(to: wrong)
        do { try await relinker.restore(documentID: id, expectedResourceID: hash, source: wrong); XCTFail("accepted different source") }
        catch { XCTAssertEqual(error as? PDFStoreError, .hashMismatch) }
        do { _ = try await store.acquire(hash); XCTFail("published mismatched source") }
        catch { XCTAssertEqual(error as? PDFStoreError, .missingObject) }
        XCTAssertEqual(try Data(contentsOf: opened.archiveURL), originalNote)
        try await relinker.restore(documentID: id, expectedResourceID: hash, source: source)
        XCTAssertEqual(try Data(contentsOf: opened.archiveURL), originalNote)
        let restarted = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
        let removed = try await restarted.collect(); XCTAssertEqual(removed, 0)
        let lease = try await restarted.acquire(hash)
        XCTAssertEqual(try Data(contentsOf: lease.url), try Data(contentsOf: source))
        try await restarted.release(lease)
        // 重新关联不能关闭其他视图已持有的会话，后续正常保存仍可用。
        let archive = try NoteArchive(source: opened.archiveURL)
        let saved = try await repository.save(sessionID: opened.sessionID, revision: 1,
            manifest: archive.data(named: "manifest.json"), identity: archive.data(named: "xnotes-identity.json"))
        XCTAssertEqual(try NoteArchive(source: saved.archiveURL).data(named: "future/unknown.bin"), Data([3, 2, 1, 255]))
    }
    func testStaleResourceAndCancellationDoNotPublish() async throws {
        let (root, source, hash, repository, store, opened) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let relinker = PDFDocumentRelinker(repository: repository, store: store)
        let before = try Data(contentsOf: opened.archiveURL)
        do { try await relinker.restore(documentID: id, expectedResourceID: String(repeating: "0", count: 64), source: source); XCTFail("changed resource identity") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .recoveryConflict) }
        let documentID = id
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await relinker.restore(documentID: documentID, expectedResourceID: hash, source: source)
        }
        do { try await task.value; XCTFail("ignored cancellation") } catch is CancellationError {} catch { XCTFail("unexpected error: \(error)") }
        do { _ = try await store.acquire(hash); XCTFail("published cancelled source") }
        catch { XCTAssertEqual(error as? PDFStoreError, .missingObject) }
        XCTAssertEqual(try Data(contentsOf: opened.archiveURL), before)
    }
}
