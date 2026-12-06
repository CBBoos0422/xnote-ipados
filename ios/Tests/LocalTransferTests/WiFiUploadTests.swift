import XCTest
import Foundation
import Network
@testable import LocalTransfer

final class WiFiUploadTests: XCTestCase, @unchecked Sendable {
    func testStrictHeadersNamesOriginsAndSizeLimits() throws {
        let head = "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nX-Upload-Token: secret\r\nContent-Type: application/octet-stream\r\nX-Filename: notes.xnotebook\r\nContent-Length: 8"
        func parse(_ value: String) throws -> UploadRequest { try UploadRequest.parse(Data(value.utf8), authority: "127.0.0.1:1234", token: "secret") }
        XCTAssertEqual(try parse(head).length, 8)
        for value in [head + "\r\nContent-Length: 8", head + "\r\nTransfer-Encoding: chunked", head + "\r\nOrigin: https://untrusted.example",
                      head.replacingOccurrences(of: "secret", with: "bad"), head.replacingOccurrences(of: "notes.xnotebook", with: "..%2Foutside.pdf"),
                      head.replacingOccurrences(of: "notes.xnotebook", with: "a%00.pdf"), head.replacingOccurrences(of: "notes.xnotebook", with: "code.html"),
                      head.replacingOccurrences(of: "Length: 8", with: "Length: 1073741825"), head.replacingOccurrences(of: "127.0.0.1:1234", with: "rebind.example")] {
            XCTAssertThrowsError(try parse(value))
        }
        XCTAssertTrue(try parse("GET / HTTP/1.1\r\nHost: 127.0.0.1:1234").page)
        XCTAssertThrowsError(try parse("GET /notes HTTP/1.1\r\nHost: 127.0.0.1:1234"))
    }
    private final class Box: @unchecked Sendable {
        let lock = NSLock(); private var storage: String?
        func set(_ value: String) { lock.lock(); storage = value; lock.unlock() }
        func get() -> String? { lock.lock(); defer { lock.unlock() }; return storage }
    }
    /// 直接发送原始 HTTP，覆盖 URLSession 会规范化的截断/超长请求体。
    private final class Exchange: @unchecked Sendable {
        let connection: NWConnection
        let queue = DispatchQueue(label: "upload-raw-test")
        var continuation: CheckedContinuation<Data, Error>?
        var result = Data()
        init(port: Int) { connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp) }
        func send(_ message: String) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    self.continuation = continuation
                    connection.start(queue: queue)
                    connection.send(content: Data(message.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                        if let error { self.finish(.failure(error)) } else { self.receive() }
                    })
                    queue.asyncAfter(deadline: .now() + 10) { self.finish(.failure(UploadError.unavailable)) }
                }
            }
        }
        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, complete, error in
                if let data { self.result.append(data) }
                if let error { self.finish(.failure(error)) }
                else if complete { self.finish(.success(self.result)) }
                else { self.receive() }
            }
        }
        private func finish(_ value: Result<Data, Error>) {
            guard let continuation else { return }; self.continuation = nil
            connection.cancel(); continuation.resume(with: value)
        }
    }
    func testRejectedAndInterruptedUploadsReturnQuotaButCompletedFilesKeepIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ready = expectation(description: "ready"), stopped = expectation(description: "stopped"), box = Box()
        let server = WiFiUploadServer(directory: root) { event in
            if case let .ready(address) = event { box.set(address); ready.fulfill() }
            if case .stopped = event { stopped.fulfill() }
        }
        var hasStopped = false
        defer { if !hasStopped { server.stop() }; try? FileManager.default.removeItem(at: root) }
        server.startLoopback(); await fulfillment(of: [ready], timeout: 10)
        let components = try XCTUnwrap(URLComponents(string: try XCTUnwrap(box.get())))
        let port = try XCTUnwrap(components.port), token = try XCTUnwrap(components.fragment)
        func request(length: Int, body: String) async throws -> String {
            let head = "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nX-Upload-Token: \(token)\r\nX-Filename: retry.pdf\r\nContent-Type: application/octet-stream\r\nContent-Length: \(length)\r\n\r\n"
            return String(decoding: try await Exchange(port: port).send(head + body), as: UTF8.self)
        }
        // 超过文件数量上限的截断重试不能消耗收件箱名额。
        for _ in 0..<11 {
            let response = try await request(length: 1000, body: "partial")
            XCTAssertTrue(response.isEmpty, response)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty,
                          "Interrupted upload must be cleaned before the peer observes EOF")
        }
        // 预留 1 GB 后中断三次，也不能累积超过 2 GB 的虚假占用。
        for _ in 0..<3 {
            let response = try await request(length: UploadRequest.maximumBytes, body: "partial")
            XCTAssertTrue(response.isEmpty, response)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty,
                          "Large reservation must be cleaned before the peer observes EOF")
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        for _ in 0..<10 {
            let response = try await request(length: 2, body: "OK")
            XCTAssertTrue(response.hasPrefix("HTTP/1.1 201"))
        }
        let full = try await request(length: 2, body: "NO")
        XCTAssertTrue(full.hasPrefix("HTTP/1.1 413"))
        XCTAssertEqual(try WiFiUploadServer.received(in: root).count, 10)
        server.stop(); await fulfillment(of: [stopped], timeout: 5); hasStopped = true
    }
    func testInboxIgnoresSymlinksAmbiguousFoldersAndUUIDNamedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let original = outside.appendingPathComponent("original.pdf")
        try Data("original".utf8).write(to: original)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(UUID().uuidString), withDestinationURL: outside)
        try Data().write(to: root.appendingPathComponent(UUID().uuidString))
        let linked = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("linked.pdf"), withDestinationURL: original)
        let ambiguous = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: ambiguous, withIntermediateDirectories: false)
        for name in ["a.pdf", "b.pdf"] { try Data().write(to: ambiguous.appendingPathComponent(name)) }
        XCTAssertTrue(try WiFiUploadServer.received(in: root).isEmpty)
        try WiFiUploadServer.removeInterruptedUploads(in: root)
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ambiguous.path).count, 2)
    }
    func testDiscardNormalizesDirectorySlashAndRejectsForeignOrAmbiguousFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for isDirectory in [false, true] {
            let inbox = URL(fileURLWithPath: root.appendingPathComponent("Inbox").path, isDirectory: isDirectory)
            let id = UUID(), folder = inbox.appendingPathComponent(id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let note = folder.appendingPathComponent("note.pdf")
            try Data("saved upload".utf8).write(to: note)
            let item = try XCTUnwrap(WiFiUploadServer.received(in: inbox).first)
            let other = root.appendingPathComponent("Elsewhere", isDirectory: true)
            XCTAssertThrowsError(try WiFiUploadServer.discard(item, in: other))
            let unexpected = folder.appendingPathComponent("keep.bin")
            try Data("unknown payload".utf8).write(to: unexpected)
            XCTAssertThrowsError(try WiFiUploadServer.discard(item, in: inbox))
            XCTAssertEqual(try Data(contentsOf: unexpected), Data("unknown payload".utf8))
            try FileManager.default.removeItem(at: unexpected)
            try WiFiUploadServer.discard(item, in: inbox)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            XCTAssertTrue(try WiFiUploadServer.received(in: inbox).isEmpty)
        }
    }
    func testRestartCleanupPreservesCompletedAndUnrecognizedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var folders: [URL] = []
        for name in [".upload.part", "saved.pdf", "unrecognized.bin"] {
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("retain-or-clean".utf8).write(to: folder.appendingPathComponent(name)); folders.append(folder)
        }
        try WiFiUploadServer.removeInterruptedUploads(in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folders[0].path))
        XCTAssertEqual(try Data(contentsOf: folders[1].appendingPathComponent("saved.pdf")), Data("retain-or-clean".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folders[2].appendingPathComponent("unrecognized.bin").path))
        XCTAssertEqual(try WiFiUploadServer.received(in: root).count, 1)
    }
    func testStopDuringPartialUploadRemovesIncompleteFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ready = expectation(description: "ready"), stopped = expectation(description: "stopped"), sent = expectation(description: "partial sent"), box = Box()
        let server = WiFiUploadServer(directory: root) { event in
            if case let .ready(address) = event { box.set(address); ready.fulfill() }
            if case .stopped = event { stopped.fulfill() }
        }
        defer { try? FileManager.default.removeItem(at: root) }
        server.startLoopback(); await fulfillment(of: [ready], timeout: 10)
        let url = try XCTUnwrap(URLComponents(string: try XCTUnwrap(box.get())))
        let port = try XCTUnwrap(url.port), token = try XCTUnwrap(url.fragment)
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        defer { connection.cancel() }
        connection.start(queue: DispatchQueue(label: "upload-test"))
        let message = "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nX-Upload-Token: \(token)\r\nX-Filename: unfinished.pdf\r\nContent-Type: application/octet-stream\r\nContent-Length: 1000\r\n\r\npartial"
        connection.send(content: Data(message.utf8), completion: .contentProcessed { _ in sent.fulfill() })
        await fulfillment(of: [sent], timeout: 10)
        var partialFound = false
        for _ in 0..<100 {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            if files.contains(where: { $0.lastPathComponent == ".upload.part" }) { partialFound = true; break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(partialFound); server.stop(); await fulfillment(of: [stopped], timeout: 5)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        XCTAssertTrue(try WiFiUploadServer.received(in: root).isEmpty)
    }
    func testRealHTTPUploadIsStagedUntilExplicitImportAndBadTokenRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ready = expectation(description: "listener ready"), uploaded = expectation(description: "file received"), box = Box()
        let server = WiFiUploadServer(directory: root) { event in
            if case let .ready(address) = event { box.set(address); ready.fulfill() }
            if case .uploaded = event { uploaded.fulfill() }
        }
        defer { server.stop(); try? FileManager.default.removeItem(at: root) }
        server.startLoopback(); await fulfillment(of: [ready], timeout: 10)
        var components = try XCTUnwrap(URLComponents(string: try XCTUnwrap(box.get())))
        let token = try XCTUnwrap(components.fragment); components.fragment = nil
        let base = try XCTUnwrap(components.url)
        let (_, page) = try await URLSession.shared.data(from: base)
        XCTAssertEqual((page as? HTTPURLResponse)?.statusCode, 200)
        var request = URLRequest(url: base.appendingPathComponent("upload")); request.httpMethod = "POST"; request.timeoutInterval = 10
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("sample.pdf", forHTTPHeaderField: "X-Filename")
        request.setValue("bad", forHTTPHeaderField: "X-Upload-Token")
        request.httpBody = Data("%PDF-1.4\nexact original bytes".utf8)
        let (_, rejected) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((rejected as? HTTPURLResponse)?.statusCode, 403)
        XCTAssertTrue(try WiFiUploadServer.received(in: root).isEmpty)
        request.setValue(token, forHTTPHeaderField: "X-Upload-Token")
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 201)
        await fulfillment(of: [uploaded], timeout: 5)
        let files = try WiFiUploadServer.received(in: root); XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first).url), request.httpBody)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("XNotesDocuments").path))
    }
}
