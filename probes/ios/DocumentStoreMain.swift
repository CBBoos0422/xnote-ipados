import Foundation
import Darwin
import NoteArchive
import LocalStorage
@testable import DocumentStore
import XNotesCore

/// 独立测试可执行程序，未编入应用；在持久事务后 _exit，绕过清理模拟突然终止。
@main
struct DocumentStoreMain {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { fatalError("prepare/recover directory") }
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let repository = try DocumentRepository(directory: root) { manifest, identity in
            guard let json = String(data: manifest, encoding: .utf8), let metadata = String(data: identity, encoding: .utf8),
                  let id = try NoteCodec().open(manifestJSON: json, identityJSON: metadata).documentId else { throw DocumentStoreError.invalidIdentity }
            return id
        }
        if CommandLine.arguments[1].hasPrefix("pdf-") {
            try await pdfPublication(mode: CommandLine.arguments[1], root: root, repository: repository)
            return
        }
        let codec = NoteCodec()
        let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
        let batch = KotlinDoubleArray(size: 4)
        for (i, value) in [10.0, 20.0, 0.5, 0.0].enumerated() { batch.set(index: Int32(i), value: value) }
        let ink = try codec.strokeJSON(samples: SampleBatch(packed: batch), width: 3, highlighter: false, layerId: "default", argb: -16777216)
        if CommandLine.arguments[1] == "prepare" {
            let note = try codec.create(documentId: id, width: 800, height: 1000, dpi: 300)
            let opened = try await repository.create(title: "Recovery fixture", manifest: Data(try note.manifestJSON().utf8), identity: Data(note.identityJSON()!.utf8))
            let session = try DocumentSession(document: note, sessionId: opened.sessionID, initiallySaved: true, historyLimit: 100)
            _ = try session.append(page: 0, itemJSON: ink, acceptsCorrections: false)
            let snapshot = session.snapshot
            let saved = try await repository.save(sessionID: opened.sessionID, revision: snapshot.revision,
                manifest: Data(try snapshot.document.manifestJSON().utf8), identity: Data(snapshot.document.identityJSON()!.utf8))
            try session.markSaved(saved: snapshot)
            _ = try session.append(page: 0, itemJSON: ink, acceptsCorrections: false)
            let next = session.snapshot
            _ = try await repository.prepare(id: id, title: saved.record.title, previous: saved.record,
                manifest: Data(try next.document.manifestJSON().utf8), identity: Data(next.document.identityJSON()!.utf8))
            _exit(23)
        }
        precondition(CommandLine.arguments[1] == "recover")
        let opened = try await repository.open(id)
        let archive = try NoteArchive(source: opened.archiveURL)
        let recovered = try codec.open(manifestJSON: String(decoding: archive.data(named: "manifest.json"), as: UTF8.self),
            identityJSON: String(decoding: archive.data(named: "xnotes-identity.json"), as: UTF8.self))
        let page = try recovered.page(index: 0)
        precondition(page.itemCount == 2)
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent(id + "/pending.json").path))
        let same = try await repository.open(id)
        precondition(same.sessionID == opened.sessionID)
        await repository.close(sessionID: opened.sessionID)
        var rejected = false
        do {
            _ = try await repository.save(sessionID: opened.sessionID, revision: 3,
                manifest: Data(try recovered.manifestJSON().utf8), identity: Data(recovered.identityJSON()!.utf8))
        } catch DocumentStoreError.staleSession { rejected = true }
        precondition(rejected)
        print("PASS: iOS abrupt process exit, validated transaction recovery, shared open session and stale callback rejection")
    }

    static func pdfPublication(mode: String, root: URL, repository: DocumentRepository) async throws {
        let store = try PDFObjectStore(directory: root.appendingPathComponent("pdf-objects"), grace: 0)
        let intents = root.appendingPathComponent("pdf-intents")
        let publisher = try PDFDocumentPublisher(repository: repository, store: store, directory: intents)
        let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
        // 此探针验证跨存储发布协议与原字节，PDFKit 有效性另由 PDFMain 检查。
        let original = Data(repeating: 0x50, count: 130_001)
        if mode.hasPrefix("pdf-prepare-") {
            let source = root.appendingPathComponent("source.pdf")
            try original.write(to: source)
            let resource = try await store.admit(source: source)
            let dimensions = KotlinDoubleArray(size: 2)
            dimensions.set(index: 0, value: 200); dimensions.set(index: 1, value: 300)
            let note = try NoteCodec().createPDF(documentId: id, resourceId: resource, pageDimensions: dimensions, dpi: 300)
            let archive = root.appendingPathComponent("source.xnote")
            try NoteArchive.create(at: archive, entries: ["manifest.json": Data(try note.manifestJSON().utf8),
                "xnotes-identity.json": Data(note.identityJSON()!.utf8), "future/object.bin": Data([1, 2, 255])])
            let intent = try await publisher.prepare(source: archive)
            if mode == "pdf-prepare-published" {
                let candidate = await publisher.candidate(intent)
                _ = try await repository.importArchive(source: candidate, title: "PDF recovery fixture")
            } else { precondition(mode == "pdf-prepare-abandoned") }
            _exit(24)
        }
        let protected = try await store.collect(); precondition(protected == 0)
        try await publisher.recover()
        let pending = try FileManager.default.contentsOfDirectory(at: intents, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        precondition(pending.isEmpty)
        if mode == "pdf-recover-abandoned" {
            let records = try await repository.list(); precondition(records.isEmpty)
            let collected = try await store.collect(); precondition(collected == 1)
            print("PASS: iOS process exit before document publication releases abandoned PDF transaction protection")
            return
        }
        precondition(mode == "pdf-recover-published")
        let opened = try await repository.open(id)
        let archive = try NoteArchive(source: opened.archiveURL)
        let note = try NoteCodec().open(manifestJSON: String(decoding: archive.data(named: "manifest.json"), as: UTF8.self),
            identityJSON: String(decoding: archive.data(named: "xnotes-identity.json"), as: UTF8.self))
        let resource = note.pdfResourceId!
        let references = await store.references(owner: "document:" + id)
        precondition(references == [resource])
        let lease = try await store.acquire(resource)
        let bytes = try Data(contentsOf: lease.url); precondition(bytes == original)
        try await store.release(lease)
        let collected = try await store.collect(); precondition(collected == 0)
        let future = try archive.data(named: "future/object.bin"); precondition(future == Data([1, 2, 255]))
        print("PASS: iOS process exit after document publication retains PDF bytes and recovers durable document protection")
    }
}
