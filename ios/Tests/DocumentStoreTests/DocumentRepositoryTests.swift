import Foundation
import XCTest
import NoteArchive
@testable import DocumentStore

final class DocumentRepositoryTests: XCTestCase, @unchecked Sendable {
    private let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private var identity: Data { Data("{\"documentId\":\"\(id)\"}".utf8) }
    private func manifest(_ revision: Int) -> Data { Data("{\"format\":\"xnote\",\"fixtureRevision\":\(revision)}".utf8) }
    private static let validator: DocumentRepository.Validator = { manifest, identity in
        guard let document = try JSONSerialization.jsonObject(with: manifest) as? [String: Any], document["format"] as? String == "xnote",
              let metadata = try JSONSerialization.jsonObject(with: identity) as? [String: Any], let id = metadata["documentId"] as? String else {
            throw DocumentStoreError.invalidIdentity
        }
        return id
    }
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func store(_ root: URL) throws -> DocumentRepository { try DocumentRepository(directory: root, validator: Self.validator) }

    func testRecordingPublicationRecoveryAndRemovalPreserveInkRevision() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try store(root)
        let opened = try await repo.create(title:"Lesson", manifest:manifest(0), identity:identity)
        let clip = LessonClip(id:UUID(),created:Date(timeIntervalSince1970:1000),duration:42)
        let bytes = Data(repeating:0x32,count:210_000)
        let url = root.appendingPathComponent("input.m4a")
        do { _ = try await repo.changeRecording(sessionID:opened.sessionID,clip:clip,adding:url); XCTFail("missing source") }
        catch { }
        try bytes.write(to:url)
        let withAudio = try await repo.changeRecording(sessionID:opened.sessionID,clip:clip,adding:url)
        let saved = try await repo.save(sessionID:opened.sessionID,revision:1,manifest:manifest(1),identity:identity)
        let list = try await repo.recordings(sessionID:opened.sessionID)
        XCTAssertEqual(list,[clip])
        let exported = root.appendingPathComponent("exported.m4a")
        try await repo.extractRecording(sessionID:opened.sessionID,clip:clip,to:exported)
        XCTAssertEqual(try Data(contentsOf: exported), bytes)
        let removed = try await repo.changeRecording(sessionID:opened.sessionID,clip:clip,adding:nil)
        XCTAssertEqual(try NoteArchive(source:removed.archiveURL).data(named:"manifest.json"),manifest(1))
        XCTAssertEqual(try NoteArchive(source:saved.archiveURL).data(named:clip.audio),bytes)
        XCTAssertEqual(try NoteArchive(source:withAudio.archiveURL).data(named:"manifest.json"),manifest(0))
        let remaining = try await repo.recordings(sessionID:opened.sessionID)
        XCTAssertTrue(remaining.isEmpty)
        let cue = LessonCue(id:clip.id,time:2)
        let annotated = try cue.annotate(#"{"kind":"stroke","samples":[[0,1,0.2]]}"#)
        XCTAssertTrue(annotated.hasPrefix(#"{"kind":"stroke","samples":[[0,1,0.2]],"#))
        XCTAssertFalse(LessonClip.isResource("assets/xnotes-lessons/../file.m4a"))
    }

    func testCardReadDoesNotTakeOwnershipOfEditorSession() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try store(root)
        let opened = try await repo.create(title:"Test",manifest:manifest(0),identity:identity)
        let preview = try await repo.previewData(opened.record)
        XCTAssertEqual(preview.0,manifest(0))
        _ = try await repo.save(sessionID:opened.sessionID,revision:1,manifest:manifest(1),identity:identity)
        do { _ = try await repo.previewData(opened.record); XCTFail("read stale preview") }
        catch { XCTAssertEqual(error as? DocumentStoreError,.staleRevision) }
    }

    func testImportPreservesResourcesAcrossSaveAndRejectsIdentityCollision() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.xnote")
        let future = Data("unchanged extension object".utf8)
        let pdf = Data(repeating: 0x50, count: 130_001)
        try NoteArchive.create(at: source, entries: ["manifest.json": manifest(0), "xnotes-identity.json": identity,
            "future/object.bin": future, "assets/source.pdf": pdf])
        let original = try Data(contentsOf: source)
        let destination = root.appendingPathComponent("library")
        let repository = try store(destination)
        let opened = try await repository.importArchive(source: source, title: "Imported")
        let saved = try await repository.save(sessionID: opened.sessionID, revision: 1, manifest: manifest(1), identity: identity)
        let archive = try NoteArchive(source: saved.archiveURL)
        XCTAssertEqual(try archive.data(named: "future/object.bin"), future)
        XCTAssertEqual(try archive.data(named: "assets/source.pdf"), pdf)
        do { _ = try await repository.importArchive(source: source, title: "Collision"); XCTFail("identity conflict accepted") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .duplicateDocument) }
        let reopened = try await store(destination).open(id)
        XCTAssertEqual(reopened.record.generation, saved.record.generation)
        XCTAssertEqual(try NoteArchive(source: reopened.archiveURL).data(named: "manifest.json"), manifest(1))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testCorruptImportDoesNotPublishLibraryEntry() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.xnote")
        try NoteArchive.create(at: source, entries: ["manifest.json": manifest(0), "xnotes-identity.json": identity,
            "future/object.bin": Data("corruption-target".utf8)])
        var bytes = try Data(contentsOf: source)
        let range = try XCTUnwrap(bytes.range(of: Data("corruption-target".utf8)))
        bytes[range.lowerBound] ^= 1; try bytes.write(to: source)
        let repository = try store(root.appendingPathComponent("library"))
        do { _ = try await repository.importArchive(source: source, title: "Invalid"); XCTFail("corrupt archive accepted") }
        catch { XCTAssertEqual(error as? ArchiveError, .checksum) }
        let records = try await repository.list()
        XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSaveReopenAndSharedSessionRetainLeasedSnapshots() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let first = try await repository.create(title: "课堂笔记", manifest: manifest(0), identity: identity)
        let secondView = try await repository.open(id)
        XCTAssertEqual(first.sessionID, secondView.sessionID)
        let saved = try await repository.save(sessionID: first.sessionID, revision: 1, manifest: manifest(1), identity: identity)
        XCTAssertEqual(try NoteArchive(source: first.archiveURL).data(named: "manifest.json"), manifest(0))
        XCTAssertEqual(try NoteArchive(source: saved.archiveURL).data(named: "manifest.json"), manifest(1))
        await repository.release(first.leaseID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.archiveURL.path))
        await repository.release(secondView.leaseID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.archiveURL.path))
        await repository.close(sessionID: first.sessionID)
        let reopened = try await repository.open(id)
        XCTAssertNotEqual(reopened.sessionID, first.sessionID)
        XCTAssertEqual(reopened.record.title, "课堂笔记")
        XCTAssertEqual(try NoteArchive(source: reopened.archiveURL).data(named: "manifest.json"), manifest(1))
    }

    func testStaleRevisionOrClosedSessionCannotOverwriteNewerSave() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let opened = try await repository.create(title: "Note", manifest: manifest(0), identity: identity)
        let latest = try await repository.save(sessionID: opened.sessionID, revision: 2, manifest: manifest(2), identity: identity)
        do {
            _ = try await repository.save(sessionID: opened.sessionID, revision: 1, manifest: manifest(1), identity: identity)
            XCTFail("stale revision accepted")
        } catch { XCTAssertEqual(error as? DocumentStoreError, .staleRevision) }
        await repository.close(sessionID: opened.sessionID)
        do {
            _ = try await repository.save(sessionID: opened.sessionID, revision: 3, manifest: manifest(3), identity: identity)
            XCTFail("closed session accepted")
        } catch { XCTAssertEqual(error as? DocumentStoreError, .staleSession) }
        XCTAssertEqual(try NoteArchive(source: latest.archiveURL).data(named: "manifest.json"), manifest(2))
    }

    func testValidationAndWriteFailurePreserveConfirmedVersion() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let opened = try await repository.create(title: "Note", manifest: manifest(0), identity: identity)
        do {
            _ = try await repository.save(sessionID: opened.sessionID, revision: 1, manifest: Data("invalid".utf8), identity: identity)
            XCTFail("invalid manifest accepted")
        } catch { }
        let versions = opened.archiveURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: versions.path)
        do {
            _ = try await repository.save(sessionID: opened.sessionID, revision: 1, manifest: manifest(1), identity: identity)
            XCTFail("write to read-only version directory succeeded")
        } catch { }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: versions.path)
        let reopened = try await repository.open(id)
        XCTAssertEqual(reopened.record.generation, opened.record.generation)
        XCTAssertEqual(try NoteArchive(source: reopened.archiveURL).data(named: "manifest.json"), manifest(0))
    }

    func testRestartFinishesValidatedPendingPublication() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let opened = try await repository.create(title: "恢复样本", manifest: manifest(0), identity: identity)
        _ = try await repository.prepare(id: id, title: opened.record.title, previous: opened.record, manifest: manifest(1), identity: identity)
        // 模拟持久事务后的重建；实际进程终止由 iOS 探针单独验证。
        let restarted = try store(root)
        let recovered = try await restarted.open(id)
        XCTAssertEqual(try NoteArchive(source: recovered.archiveURL).data(named: "manifest.json"), manifest(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(id + "/pending.json").path))
    }

    func testCorruptRecoveryCandidateNeverReplacesConfirmedData() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let opened = try await repository.create(title: "Note", manifest: manifest(0), identity: identity)
        let transaction = try await repository.prepare(id: id, title: "Note", previous: opened.record, manifest: manifest(1), identity: identity)
        let candidate = opened.archiveURL.deletingLastPathComponent().appendingPathComponent(transaction.next.generation + ".xnote")
        try Data("broken".utf8).write(to: candidate)
        let restarted = try store(root)
        do { _ = try await restarted.open(id); XCTFail("corrupt recovery silently accepted") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .corruptRecord) }
        XCTAssertEqual(try NoteArchive(source: opened.archiveURL).data(named: "manifest.json"), manifest(0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: candidate.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(id + "/pending.json").path))
    }

    func testInterruptedCreationBeforeJournalDoesNotHideConfirmedDocuments() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let confirmed = try await repository.create(title: "Confirmed", manifest: manifest(0), identity: identity)
        let abandonedID = UUID().uuidString.lowercased()
        let versions = root.appendingPathComponent(abandonedID + "/versions")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let partial = versions.appendingPathComponent(UUID().uuidString.lowercased() + ".xnote")
        try Data("interrupted before validation and journal".utf8).write(to: partial)
        let restarted = try store(root)
        let records = try await restarted.list()
        XCTAssertEqual(records, [confirmed.record])
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path))
        do { _ = try await restarted.open(abandonedID); XCTFail("unpublished creation opened") }
        catch { XCTAssertEqual(error as? DocumentStoreError, .missingDocument) }
    }

    func testCancelledSaveDoesNotPublishOrLeaveRecoveryIntent() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let repository = try store(root)
        let opened = try await repository.create(title: "Note", manifest: manifest(0), identity: identity)
        let bytes = manifest(1), identityBytes = identity
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await repository.save(sessionID: opened.sessionID, revision: 1, manifest: bytes, identity: identityBytes)
        }
        do { _ = try await task.value; XCTFail("cancelled save published") } catch { XCTAssertTrue(error is CancellationError) }
        let reopened = try await repository.open(id)
        XCTAssertEqual(reopened.record.generation, opened.record.generation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(id + "/pending.json").path))
    }
}
