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
        XCTAssertEqual((rejected as? HTTPURLResponse)?.statusCode, 400)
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
