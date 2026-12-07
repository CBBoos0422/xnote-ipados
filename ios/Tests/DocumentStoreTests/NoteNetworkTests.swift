import XCTest
@testable import DocumentStore

final class NoteNetworkTests: XCTestCase, @unchecked Sendable {
    private let a = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private let b = "b1c2d3e4-5696-40ab-bbf7-b0dd458b4265"
    private let c = "c1c2d3e4-5696-40ab-bbf7-b0dd458b4265"
    private func location() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("catalog.json") }

    func testLegacyCatalogMigratesOnWriteAndLinksSurviveRenameMoveAndRestart() async throws {
        let url = location(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = Data(#"{"version":1,"entries":{},"folders":{}}"#.utf8)
        try legacy.write(to: url)
        let catalog = try DocumentCatalog(url: url)
        XCTAssertEqual(try Data(contentsOf: url), legacy)
        try await catalog.connect(source: a, target: b); try await catalog.connect(source: a, target: b)
        try await catalog.connect(source: b, target: a)
        try await catalog.rename(b, title: "关联后的新名称")
        let folder = try await catalog.addFolder(name: "课程", parent: nil)
        try await catalog.move(b, folder: folder); try await catalog.pin(a, pinned: true)
        let point = NetworkPoint(x: -400, y: 230)
        try await catalog.position(a, at: point)
        let reopened = try DocumentCatalog(url: url), ids: Set<String> = [a, b]
        let state = await reopened.snapshot()
        XCTAssertEqual(state.version, 2); XCTAssertEqual(state.links.count, 2)
        XCTAssertEqual(state.outgoing(a, among: ids), [b]); XCTAssertEqual(state.incoming(b, among: ids), [a])
        XCTAssertEqual(state.neighbors(a, among: ids), [b])
        XCTAssertEqual(state.entries[a]?.graphPosition, point); XCTAssertEqual(state.entries[a]?.pinned, true)
        XCTAssertEqual(state.entries[b]?.title, "关联后的新名称"); XCTAssertEqual(state.entries[b]?.folder, folder)
        try await reopened.disconnect(source: a, target: b)
        let removed = await reopened.snapshot()
        XCTAssertEqual(removed.outgoing(a, among: ids), []); XCTAssertEqual(removed.incoming(a, among: ids), [b])
    }

    func testTrashAndUnavailableNotesAreHiddenWithoutLosingLinks() async throws {
        let url = location(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let catalog = try DocumentCatalog(url: url), ids: Set<String> = [a, b]
        try await catalog.connect(source: a, target: b)
        try await catalog.trash(b)
        let trashed = await catalog.snapshot()
        XCTAssertEqual(trashed.links.count, 1); XCTAssertTrue(trashed.neighbors(a, among: ids).isEmpty)
        do { try await catalog.connect(source: b, target: a); XCTFail("linked trashed note") } catch { XCTAssertEqual(error as? CatalogError, .invalidLink) }
        try await catalog.restore(b)
        let restored = await catalog.snapshot()
        XCTAssertEqual(restored.neighbors(a, among: ids), [b]); XCTAssertTrue(restored.outgoing(a, among: [a]).isEmpty)
        for target in [a, a.uppercased(), "bad"] {
            do { try await catalog.connect(source: a, target: target); XCTFail("invalid link") } catch { XCTAssertEqual(error as? CatalogError, .invalidLink) }
        }
    }

    func testFailedNetworkWriteKeepsDiskAndMemoryAndCorruptionIsNotReset() async throws {
        let url = location(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let catalog = try DocumentCatalog(url: url)
        try await catalog.connect(source: a, target: b)
        let before = try Data(contentsOf: url), prior = await catalog.snapshot()
        let failing = try DocumentCatalog(url: url, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { try await failing.connect(source: b, target: c); XCTFail("write should fail") } catch {}
        let state = await failing.snapshot()
        XCTAssertEqual(state, prior); XCTAssertEqual(try Data(contentsOf: url), before)
        let corrupt = Data(#"{"version":2,"entries":{},"folders":{}}"#.utf8)
        try corrupt.write(to: url)
        XCTAssertThrowsError(try DocumentCatalog(url: url)); XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testLayoutIsDeterministicBoundedAndRetainsDraggedNodes() throws {
        let ids = [a, b, c], fixed = [a: NetworkPoint(x: -200, y: 80)]
        let links = [NoteLink(source: a, target: b), NoteLink(source: b, target: c)]
        let first = try NoteNetworkLayout.positions(ids: ids, links: links, fixed: fixed)
        XCTAssertEqual(first, try NoteNetworkLayout.positions(ids: Array(ids.reversed()), links: links, fixed: fixed))
        XCTAssertEqual(first[a], fixed[a]); XCTAssertEqual(Set(first.keys), Set(ids)); XCTAssertTrue(first.values.allSatisfy(\.valid))
        XCTAssertThrowsError(try NoteNetworkLayout.positions(ids: [a, a], links: [], fixed: [:]))
        XCTAssertThrowsError(try NoteNetworkLayout.positions(ids: (0...NoteNetworkLayout.limit).map(String.init), links: [], fixed: [:]))
        XCTAssertThrowsError(try NoteNetworkLayout.positions(ids: ids, links: links, fixed: [a: NetworkPoint(x: .nan, y: 0)]))
    }
}
