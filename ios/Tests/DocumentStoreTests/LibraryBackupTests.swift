import XCTest
import NoteArchive
import LocalStorage
@testable import DocumentStore

final class LibraryBackupTests: XCTestCase, @unchecked Sendable {
    private static let validator: DocumentRepository.Validator = { manifest, identity in
        let object = try JSONSerialization.jsonObject(with: manifest) as? [String: Any]
        let metadata = try JSONSerialization.jsonObject(with: identity) as? [String: Any]
        guard let format = object?["format"] as? String, ["xnote", "xcanvas"].contains(format), let id = metadata?["documentId"] as? String else { throw DocumentStoreError.invalidIdentity }
        return id
    }
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func fixture(_ root: URL) async throws -> (DocumentRepository, DocumentCatalog, PDFObjectStore, [String], String) {
        let repo = try DocumentRepository(directory: root.appendingPathComponent("XNotesDocuments"), validator: Self.validator)
        let catalog = try DocumentCatalog(url: root.appendingPathComponent("XNotesCatalog/catalog.json"))
        let pdf = try PDFObjectStore(directory: root.appendingPathComponent("PDFObjects"))
        let original = root.appendingPathComponent("original.pdf"); try Data("%PDF-1.4\nimmutable source".utf8).write(to: original)
        let resource = try await pdf.admit(source: original)
        let ids = (0..<3).map { _ in UUID().uuidString.lowercased() }
        for (index, id) in ids.enumerated() {
            let format = index == 0 ? "xcanvas" : "xnote"
            let identity = index == 0 ? "{\"version\":1,\"documentId\":\"\(id)\"}" : "{\"version\":2,\"documentId\":\"\(id)\",\"pdfResource\":\"\(resource)\"}"
            let url = root.appendingPathComponent(id + ".xnote")
            try NoteArchive.create(at: url, entries: ["manifest.json": Data("{\"format\":\"\(format)\",\"items\":[{\"future\":true}]}".utf8),
                "xnotes-identity.json": Data(identity.utf8), "future/blob.bin": Data([0, 255, 7, 42])])
            let opened = try await repo.importArchive(source: url, title: "Note \(index)")
            await repo.release(opened.leaseID); await repo.close(sessionID: opened.sessionID)
        }
        let folder = try await catalog.addFolder(name: "课程", parent: nil)
        let child = try await catalog.addFolder(name: "数学", parent: folder)
        try await catalog.move(ids[0], folder: child); try await catalog.rename(ids[0], title: "微积分")
        try await catalog.pin(ids[0], pinned: true); try await catalog.connect(source: ids[0], target: ids[1])
        try await catalog.connect(source: ids[1], target: ids[2]); try await catalog.trash(ids[2])
        try await catalog.position(ids[0], at: NetworkPoint(x: -125, y: 420))
        try await catalog.reading(ids[0], position: ReadingPosition(page: 0, x: 20, y: 15, zoom: 2))
        return (repo, catalog, pdf, ids, resource)
    }
    func testRecordingAndIndexTravelInsideTheRestoredPDFNote() async throws {
        let source = try root(), target = try root()
        defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        let (repo, catalog, pdf, ids, _) = try await fixture(source)
        let clip = LessonClip(id:UUID(),created:Date(timeIntervalSince1970:3000),duration:5.25)
        let audio = source.appendingPathComponent("fixture.m4a")
        let bytes = Data(repeating:0x7a,count:160_000)
        try bytes.write(to:audio)
        let opened = try await repo.open(ids[1])
        let saved = try await repo.changeRecording(sessionID:opened.sessionID,clip:clip,adding:audio)
        await repo.release(opened.leaseID)
        await repo.release(saved.leaseID)
        await repo.close(sessionID:opened.sessionID)
        let archive = source.appendingPathComponent("lesson.xnotebook")
        let backup = LibraryBackup(validator:Self.validator)
        try await backup.export(repository:repo,catalog:catalog,pdfStore:pdf,to:archive)
        let candidate = try LibraryLocation(support:target).newCandidate()
        _ = try await backup.prepareRestore(archive,into:candidate.directory)
        let restored = try DocumentRepository(directory:candidate.directory.appendingPathComponent("XNotesDocuments"),validator:Self.validator)
        let note = try await restored.open(ids[1])
        let list = try await restored.recordings(sessionID:note.sessionID)
        XCTAssertEqual(list,[clip])
        let copy = target.appendingPathComponent("copy.m4a")
        try await restored.extractRecording(sessionID:note.sessionID,clip:clip,to:copy)
        XCTAssertEqual(try Data(contentsOf:copy),bytes)
    }
    func testTwoDeviceRoundTripsPreserveNetworkTrashUnknownPayloadAndDeduplicatedPDF() async throws {
        let source = try root(), target = try root(); defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        let (repo, catalog, pdf, ids, resource) = try await fixture(source)
        let backup = LibraryBackup(validator: Self.validator), url = source.appendingPathComponent("whole.xnotebook")
        try await backup.export(repository: repo, catalog: catalog, pdfStore: pdf, to: url)
        let summary = try await backup.inspect(url)
        XCTAssertEqual(summary, LibraryBackupSummary(documents: 3, folders: 2, links: 2, favorites: 1, trashed: 1))
        XCTAssertEqual(try NoteArchive(source: url).entries.filter { $0.name.hasPrefix("pdf/") }.count, 1)
        let location = LibraryLocation(support: target), candidate = try location.newCandidate()
        _ = try await backup.prepareRestore(url, into: candidate.directory)
        XCTAssertEqual(try location.directory(), target)
        try location.activate(candidate.id, expectedDirectory: target)
        let current = try location.directory()
        let reopened = try DocumentRepository(directory: current.appendingPathComponent("XNotesDocuments"), validator: Self.validator)
        let restoredCatalog = try DocumentCatalog(url: current.appendingPathComponent("XNotesCatalog/catalog.json"))
        let restoredState = await restoredCatalog.snapshot(), originalState = await catalog.snapshot()
        XCTAssertEqual(restoredState, originalState)
        let sourceRecords = try await repo.list(), restoredRecords = try await reopened.list()
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: sourceRecords.map { ($0.id, $0.modified) }), Dictionary(uniqueKeysWithValues: restoredRecords.map { ($0.id, $0.modified) }))
        for id in ids {
            let document = try await reopened.open(id)
            XCTAssertEqual(try NoteArchive(source: document.archiveURL).data(named: "future/blob.bin"), Data([0, 255, 7, 42]))
            await reopened.release(document.leaseID); await reopened.close(sessionID: document.sessionID)
        }
        let restoredPDF = try PDFObjectStore(directory: current.appendingPathComponent("PDFObjects")), lease = try await restoredPDF.acquire(resource)
        XCTAssertEqual(try Data(contentsOf: lease.url), Data("%PDF-1.4\nimmutable source".utf8)); try await restoredPDF.release(lease)
        let owners = await restoredPDF.references(owner: "document:" + ids[1]); XCTAssertEqual(owners, [resource])
        let second = target.appendingPathComponent("second.xnotebook")
        try await backup.export(repository: reopened, catalog: restoredCatalog, pdfStore: restoredPDF, to: second)
        let next = try location.newCandidate(); _ = try await backup.prepareRestore(second, into: next.directory)
        try location.activate(next.id, expectedDirectory: current)
        try location.switchBack(expectedDirectory: next.directory); XCTAssertEqual(try location.directory(), current)
        XCTAssertTrue(FileManager.default.fileExists(atPath: next.directory.path))
    }
    func testTamperedInventoryAndPayloadCannotPublishPartialRestore() async throws {
        let source = try root(), target = try root(); defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        let (repo, catalog, pdf, ids, _) = try await fixture(source)
        let backup = LibraryBackup(validator: Self.validator), url = source.appendingPathComponent("whole.xnotebook")
        try await backup.export(repository: repo, catalog: catalog, pdfStore: pdf, to: url)
        let archive = try NoteArchive(source: url), location = LibraryLocation(support: target)
        let mutations: [([String: Data], Set<String>)] = [
            (["notes/" + ids[1] + ".xnote": Data("truncated".utf8)], []),
            (["../escape": Data()], []), ([:], ["notes/" + ids[0] + ".xnote"]),
            (["catalog.json": Data("{}".utf8)], [])]
        for (number, mutation) in mutations.enumerated() {
            let damaged = source.appendingPathComponent("bad-\(number).xnotebook")
            try archive.rewrite(to: damaged, replacements: mutation.0, removing: mutation.1)
            let candidate = try location.newCandidate()
            do { _ = try await backup.prepareRestore(damaged, into: candidate.directory); XCTFail("damaged backup accepted") } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: candidate.directory.appendingPathComponent("library-ready.json").path))
            XCTAssertThrowsError(try location.activate(candidate.id, expectedDirectory: target))
            XCTAssertEqual(try location.directory(), target)
        }
    }
    func testPointerWriteFailureAndCancelledPreparationKeepOriginalLibrary() async throws {
        let source = try root(), target = try root(); defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        let (repo, catalog, pdf, _, _) = try await fixture(source)
        let backup = LibraryBackup(validator: Self.validator), url = source.appendingPathComponent("whole.xnotebook")
        try await backup.export(repository: repo, catalog: catalog, pdfStore: pdf, to: url)
        let location = LibraryLocation(support: target), candidate = try location.newCandidate()
        _ = try await backup.prepareRestore(url, into: candidate.directory)
        let failing = LibraryLocation(support: target, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertThrowsError(try failing.activate(candidate.id, expectedDirectory: target))
        XCTAssertEqual(try location.directory(), target)
        try location.activate(candidate.id, expectedDirectory: target)
        XCTAssertEqual(try LibraryLocation(support: target).directory(), candidate.directory)
        let incomplete = try location.newCandidate()
        let task = Task { try Task.checkCancellation(); return try await backup.prepareRestore(url, into: incomplete.directory) }
        task.cancel()
        do { _ = try await task.value; XCTFail("cancellation ignored") } catch is CancellationError {} catch { XCTFail("unexpected \(error)") }
        XCTAssertEqual(try location.directory(), candidate.directory)
        try location.switchBack(expectedDirectory: candidate.directory); XCTAssertEqual(try location.directory(), target)
    }
    func testCorruptPreviousLibraryIsRejectedBeforeChangingSelection() async throws {
        let source = try root(), target = try root(); defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: target) }
        let (repo, catalog, pdf, _, _) = try await fixture(source)
        let backup = LibraryBackup(validator: Self.validator), archive = source.appendingPathComponent("whole.xnotebook")
        try await backup.export(repository: repo, catalog: catalog, pdfStore: pdf, to: archive)
        let location = LibraryLocation(support: target), first = try location.newCandidate(), second = try location.newCandidate()
        _ = try await backup.prepareRestore(archive, into: first.directory)
        _ = try await backup.prepareRestore(archive, into: second.directory)
        try location.activate(first.id, expectedDirectory: target)
        try location.activate(second.id, expectedDirectory: first.directory)
        let index = first.directory.appendingPathComponent("XNotesCatalog/catalog.json"), original = try Data(contentsOf: index)
        let selectionURL = target.appendingPathComponent("library-selection.json"), selection = try Data(contentsOf: selectionURL)
        for damaged in [Data("truncated".utf8), Data("{\"version\":99,\"entries\":{},\"folders\":{},\"links\":[]}".utf8)] {
            try damaged.write(to: index)
            XCTAssertThrowsError(try location.switchBack(expectedDirectory: second.directory))
            XCTAssertEqual(try Data(contentsOf: selectionURL), selection)
            XCTAssertEqual(try location.directory(), second.directory)
        }
        try original.write(to: index)
        let marker = first.directory.appendingPathComponent("library-ready.json")
        try Data("{\"version\":99}".utf8).write(to: marker)
        XCTAssertThrowsError(try location.switchBack(expectedDirectory: second.directory))
        XCTAssertEqual(try Data(contentsOf: selectionURL), selection)
        try Data("{\"version\":1}".utf8).write(to: marker)
        try location.switchBack(expectedDirectory: second.directory)
        XCTAssertEqual(try location.directory(), first.directory)
    }
}
