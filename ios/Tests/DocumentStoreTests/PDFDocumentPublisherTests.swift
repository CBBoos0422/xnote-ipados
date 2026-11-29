import Foundation
import XCTest
import LocalStorage
import NoteArchive
@testable import DocumentStore

final class PDFDocumentPublisherTests: XCTestCase, @unchecked Sendable {
    private let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private struct Environment {
        let repository: DocumentRepository
        let store: PDFObjectStore
        let publisher: PDFDocumentPublisher
    }
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func environment(_ root: URL) throws -> Environment {
        let repository = try DocumentRepository(directory: root.appendingPathComponent("documents")) { manifest, identity in
            guard let note = try JSONSerialization.jsonObject(with: manifest) as? [String: Any], note["format"] as? String == "xnote",
                  let metadata = try JSONSerialization.jsonObject(with: identity) as? [String: Any], let id = metadata["documentId"] as? String else {
                throw DocumentStoreError.invalidIdentity
            }
            return id
        }
        let store = try PDFObjectStore(directory: root.appendingPathComponent("objects"), grace: 0)
        let publisher = try PDFDocumentPublisher(repository: repository, store: store, directory: root.appendingPathComponent("intents"))
        return Environment(repository: repository, store: store, publisher: publisher)
    }
    private func makeSource(_ root: URL, _ environment: Environment, byte: UInt8 = 0x50) async throws -> (URL, String) {
        // 存储测试只比较原字节；这份数据不是 PDFKit 有效性或真实文件提供者验收样本。
        let resource = root.appendingPathComponent(UUID().uuidString + ".pdf")
        try Data(repeating: byte, count: 130_001).write(to: resource)
        let hash = try await environment.store.admit(source: resource)
        let archive = root.appendingPathComponent(UUID().uuidString + ".xnote")
        try NoteArchive.create(at: archive, entries: [
            "manifest.json": Data("{\"format\":\"xnote\",\"has_pdf\":true}".utf8),
            "xnotes-identity.json": Data("{\"version\":2,\"documentId\":\"\(id)\",\"pdfResource\":\"\(hash)\"}".utf8),
            "future/unknown.bin": Data([1, 2, 3, 255])])
        return (archive, hash)
    }
    private func intents(_ root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("intents"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
    }

    func testPublishedDocumentPinsPDFBeforeReleasingTransactionAcrossRestart() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (source, hash) = try await makeSource(root, env)
        let original = try Data(contentsOf: source)
        let opened = try await env.publisher.importArchive(source: source, title: "PDF note")
        XCTAssertEqual(opened.record.id, id)
        XCTAssertEqual(try NoteArchive(source: opened.archiveURL).data(named: "future/unknown.bin"), Data([1, 2, 3, 255]))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertTrue(try intents(root).isEmpty)
        let restarted = try environment(root)
        try await restarted.publisher.recover()
        let references = await restarted.store.references(owner: "document:" + id)
        XCTAssertEqual(references, [hash])
        let collected = try await restarted.store.collect()
        XCTAssertEqual(collected, 0)
    }

    func testExitBeforeDocumentPublicationReleasesOnlyAbandonedTransaction() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (source, _) = try await makeSource(root, env)
        _ = try await env.publisher.prepare(source: source)
        let protected = try await env.store.collect(); XCTAssertEqual(protected, 0)
        let restarted = try environment(root)
        try await restarted.publisher.recover()
        let documents = try await restarted.repository.list(); XCTAssertTrue(documents.isEmpty)
        let collected = try await restarted.store.collect(); XCTAssertEqual(collected, 1)
        XCTAssertTrue(try intents(root).isEmpty)
    }

    func testExitAfterDocumentPublicationRecoversDurableReference() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (source, hash) = try await makeSource(root, env)
        let intent = try await env.publisher.prepare(source: source)
        let candidate = await env.publisher.candidate(intent)
        _ = try await env.repository.importArchive(source: candidate, title: "Published before exit")
        let restarted = try environment(root)
        let protected = try await restarted.store.collect(); XCTAssertEqual(protected, 0)
        try await restarted.publisher.recover()
        let references = await restarted.store.references(owner: "document:" + id)
        XCTAssertEqual(references, [hash])
        let collected = try await restarted.store.collect(); XCTAssertEqual(collected, 0)
        XCTAssertTrue(try intents(root).isEmpty)
    }

    func testIdentityCollisionNeverReplacesExistingPDFReference() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (first, firstHash) = try await makeSource(root, env)
        let confirmed = try await env.publisher.importArchive(source: first, title: "First")
        let (other, _) = try await makeSource(root, env, byte: 0x41)
        do { _ = try await env.publisher.importArchive(source: other, title: "Conflict"); XCTFail("identity conflict accepted") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .duplicateDocument) }
        try await env.publisher.recover()
        let reopened = try await env.repository.open(id)
        XCTAssertEqual(reopened.record, confirmed.record)
        let references = await env.store.references(owner: "document:" + id)
        XCTAssertEqual(references, [firstHash])
        let collected = try await env.store.collect(); XCTAssertEqual(collected, 1)
    }

    func testCorruptRecoveryIntentRetainsResourceAndEvidence() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (source, _) = try await makeSource(root, env)
        _ = try await env.publisher.prepare(source: source)
        let journal = try XCTUnwrap(intents(root).first)
        let corrupt = Data("{broken".utf8)
        try corrupt.write(to: journal)
        let restarted = try environment(root)
        do { try await restarted.publisher.recover(); XCTFail("corrupt intent silently discarded") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .recoveryConflict) }
        XCTAssertEqual(try Data(contentsOf: journal), corrupt)
        let collected = try await restarted.store.collect(); XCTAssertEqual(collected, 0)
    }

    func testParseableIntentWithChangedIdentityCannotReleaseAnotherDocumentsProtection() async throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let env = try environment(root)
        let (source, _) = try await makeSource(root, env)
        let intent = try await env.publisher.prepare(source: source)
        let candidate = await env.publisher.candidate(intent)
        _ = try await env.repository.importArchive(source: candidate, title: "Published")
        let journal = try XCTUnwrap(intents(root).first)
        var metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        metadata["documentID"] = UUID().uuidString.lowercased()
        let corrupt = try JSONSerialization.data(withJSONObject: metadata)
        try corrupt.write(to: journal)
        let restarted = try environment(root)
        do { try await restarted.publisher.recover(); XCTFail("changed transaction identity accepted") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .recoveryConflict) }
        let collected = try await restarted.store.collect(); XCTAssertEqual(collected, 0)
        XCTAssertEqual(try Data(contentsOf: journal), corrupt)
    }
}
