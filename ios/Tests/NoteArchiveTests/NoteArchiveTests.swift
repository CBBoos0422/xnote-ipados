import Foundation
import XCTest
@testable import NoteArchive

final class NoteArchiveTests: XCTestCase {
    private func temporary(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("compatibility-tests/fixtures")
    }

    func testAndroidGoldenResourcesSurviveTwoZip64Rewrites() throws {
        try temporary { folder in
            let files = try FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)
                .filter { ["xnote", "xcanvas"].contains($0.pathExtension) }
            XCTAssertEqual(files.count, 8)
            for fixture in files {
                let original = try NoteArchive(source: fixture)
                try original.validate()
                var current = original
                for round in 1...2 {
                    let output = folder.appendingPathComponent("\(fixture.lastPathComponent)-\(round)")
                    try current.rewrite(to: output, replacements: ["manifest.json": current.data(named: "manifest.json")])
                    current = try NoteArchive(source: output)
                    XCTAssertEqual(current.entries.map(\.name), original.entries.map(\.name))
                    for entry in original.entries {
                        XCTAssertEqual(try current.data(named: entry.name), try original.data(named: entry.name), entry.name)
                    }
                }
            }
        }
    }

    func testStreamingLargeUnknownResourceAndExclusiveDestination() throws {
        try temporary { folder in
            let source = folder.appendingPathComponent("source.xnote")
            let resource = Data((0..<(3 * 65_536 + 17)).map { UInt8(truncatingIfNeeded: $0) })
            try NoteArchive.create(at: source, entries: ["future/object.bin": resource, "manifest.json": Data("{}".utf8)])
            let archive = try NoteArchive(source: source)
            let entry = try XCTUnwrap(archive.entries.first { $0.name == "future/object.bin" })
            var chunks = 0, received = Data()
            try archive.stream(entry) { XCTAssertLessThanOrEqual($0.count, 65_536); chunks += 1; received.append($0) }
            XCTAssertEqual(chunks, 4); XCTAssertEqual(received, resource)
            XCTAssertThrowsError(try archive.data(named: entry.name, maximum: 32))
            XCTAssertThrowsError(try archive.rewrite(to: source, replacements: [:])) { XCTAssertEqual($0 as? ArchiveError, .destinationExists) }
            XCTAssertEqual(try archive.data(named: entry.name), resource)
        }
    }

    func testCorruptionAndLimitsFailWithoutPublishingOutput() throws {
        try temporary { folder in
            let source = folder.appendingPathComponent("source.xnote")
            try NoteArchive.create(at: source, entries: ["manifest.json": Data("manifest contents".utf8)])
            var bytes = try Data(contentsOf: source)
            let payload = try XCTUnwrap(bytes.range(of: Data("manifest contents".utf8)))
            bytes[payload.lowerBound] ^= 1
            try bytes.write(to: source)
            let bad = try NoteArchive(source: source)
            XCTAssertThrowsError(try bad.validate()) { XCTAssertEqual($0 as? ArchiveError, .checksum) }
            let output = folder.appendingPathComponent("candidate.xnote")
            XCTAssertThrowsError(try bad.rewrite(to: output, replacements: [:]))
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            var limits = NoteArchive.Limits(); limits.totalBytes = 1
            XCTAssertThrowsError(try NoteArchive(source: source, limits: limits))
            bytes.removeLast()
            try bytes.write(to: source)
            XCTAssertThrowsError(try NoteArchive(source: source))
        }
    }

    func testDeflatedJavaStyleEntryWithDescriptor() throws {
        // Raw DEFLATE + trailing data descriptor, as emitted by ZipOutputStream.
        let fixture = Data(base64Encoded: "UEsDBBQACAgIAAAAAAAAAAAAAAAAAAAAAAAIAAAAYmxvYi50eHTLSM3JyecCAFBLBwggMDo2CAAAAAYAAABQSwECFAAUAAgICAAAAAAAIDA6NggAAAAGAAAACAAAAAAAAAAAAAAAAAAAAAAAYmxvYi50eHRQSwUGAAAAAAEAAQA2AAAAPgAAAAAA")!
        try temporary { folder in
            let url = folder.appendingPathComponent("compressed.zip")
            try fixture.write(to: url)
            let archive = try NoteArchive(source: url)
            XCTAssertEqual(try archive.data(named: "blob.txt"), Data("hello\n".utf8))
            var corrupted = fixture
            corrupted[50] ^= 1 // Descriptor CRC now disagrees with the central directory.
            try corrupted.write(to: url)
            XCTAssertThrowsError(try NoteArchive(source: url))
        }
    }

    func testLocalAndCentralMetadataMustAgree() throws {
        try temporary { folder in
            let source = folder.appendingPathComponent("metadata.zip")
            try NoteArchive.create(at: source, entries: ["a": Data([1, 2, 3])])
            var bytes = try Data(contentsOf: source)
            bytes[14] ^= 1
            try bytes.write(to: source)
            XCTAssertThrowsError(try NoteArchive(source: source))
        }
    }
}
