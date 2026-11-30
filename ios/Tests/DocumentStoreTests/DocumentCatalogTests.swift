import XCTest
@testable import DocumentStore

final class DocumentCatalogTests: XCTestCase, @unchecked Sendable {
    private let id = "8a5894d4-5696-40ab-bbf7-b0dd458b4265"
    private func location() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("catalog.json") }
    func testFoldersNamesTrashAndReadingSurviveRestart() async throws {
        let url = location(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let catalog = try DocumentCatalog(url: url)
        let folder = try await catalog.addFolder(name: "课程", parent: nil)
        let child = try await catalog.addFolder(name: "数学", parent: folder)
        try await catalog.rename(id, title: "课堂笔记"); try await catalog.move(id, folder: child)
        try await catalog.reading(id, position: ReadingPosition(page: 2, x: -100000, y: 90000, zoom: 2))
        try await catalog.trash(id)
        let reopened = try DocumentCatalog(url: url)
        let state = await reopened.snapshot()
        XCTAssertEqual(state.path(child), "课程 / 数学")
        XCTAssertEqual(state.entries[id]?.title, "课堂笔记")
        XCTAssertNotNil(state.entries[id]?.trashedAt)
        XCTAssertEqual(state.entries[id]?.reading?.x, -100000)
        try await reopened.restore(id)
        let restored = await reopened.snapshot(); XCTAssertNil(restored.entries[id]?.trashedAt)
        XCTAssertEqual(restored.entries[id]?.folder, child)
    }
    func testCyclesDuplicatesAndFailedPublicationKeepPriorState() async throws {
        let url = location(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let catalog = try DocumentCatalog(url: url)
        let parent = try await catalog.addFolder(name: "Folder", parent: nil)
        let child = try await catalog.addFolder(name: "Child", parent: parent)
        do { try await catalog.updateFolder(parent, name: "Folder", parent: child); XCTFail("cycle") } catch { XCTAssertEqual(error as? CatalogError, .cycle) }
        do { _ = try await catalog.addFolder(name: "folder", parent: nil); XCTFail("duplicate") } catch { XCTAssertEqual(error as? CatalogError, .duplicateName) }
        let before = try Data(contentsOf: url)
        let failing = try DocumentCatalog(url: url, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { try await failing.trash(id); XCTFail("accepted failed write") } catch {}
        XCTAssertEqual(try Data(contentsOf: url), before)
        let state = await failing.snapshot(); XCTAssertNil(state.entries[id])
        try Data("damaged".utf8).write(to: url)
        XCTAssertThrowsError(try DocumentCatalog(url: url))
        XCTAssertEqual(try Data(contentsOf: url), Data("damaged".utf8))
    }
}
