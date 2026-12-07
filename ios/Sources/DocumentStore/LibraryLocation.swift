import Foundation

public enum LibraryBackupError: Error, Equatable {
    case invalidBackup, unsupportedVersion, missingResource, libraryBusy, changedLibrary, noPreviousLibrary
}

/// 整库恢复不覆盖当前目录。新库完全落盘后只原子切换一个指针；旧库留存，断电前后总有完整库可用。
public struct LibraryLocation: Sendable {
    struct Selection: Codable, Equatable { var current: String?; var previous: String?; var hasPrevious: Bool }
    public let support: URL
    private let write: @Sendable (Data, URL) throws -> Void
    public init(support: URL) { self.support = support.standardizedFileURL; write = DocumentRepository.atomicWrite }
    init(support: URL, writer: @escaping @Sendable (Data, URL) throws -> Void) { self.support = support.standardizedFileURL; write = writer }
    private var pointer: URL { support.appendingPathComponent("library-selection.json") }
    func selection() throws -> Selection {
        guard FileManager.default.fileExists(atPath: pointer.path) else { return Selection(current: nil, previous: nil, hasPrevious: false) }
        let value = try JSONDecoder().decode(Selection.self, from: Data(contentsOf: pointer))
        for id in [value.current, value.previous].compactMap({ $0 }) {
            guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw LibraryBackupError.invalidBackup }
        }
        return value
    }
    public func directory() throws -> URL {
        let value = try selection(), url = try directory(value.current)
        if value.current != nil {
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent("library-ready.json").path),
                  FileManager.default.fileExists(atPath: url.appendingPathComponent("XNotesCatalog/catalog.json").path),
                  FileManager.default.fileExists(atPath: url.appendingPathComponent("XNotesDocuments").path) else { throw LibraryBackupError.invalidBackup }
        }
        return url
    }
    func directory(_ id: String?) throws -> URL {
        guard let id else { return support }
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw LibraryBackupError.invalidBackup }
        return support.appendingPathComponent("Libraries/" + id, isDirectory: true)
    }
    public func hasPrevious() throws -> Bool { try selection().hasPrevious }
    public func newCandidate() throws -> (id: String, directory: URL) {
        let id = UUID().uuidString.lowercased(), url = try directory(id)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (id, url)
    }
    public func activate(_ id: String, expectedDirectory: URL) throws {
        guard try directory() == expectedDirectory.standardizedFileURL else { throw LibraryBackupError.changedLibrary }
        try validateSwitchTarget(id)
        let old = try selection()
        guard old.current != id else { throw LibraryBackupError.changedLibrary }
        try write(JSONEncoder().encode(Selection(current: id, previous: old.current, hasPrevious: true)), pointer)
    }
    public func switchBack(expectedDirectory: URL) throws {
        let old = try selection()
        guard old.hasPrevious else { throw LibraryBackupError.noPreviousLibrary }
        guard try directory() == expectedDirectory.standardizedFileURL else { throw LibraryBackupError.changedLibrary }
        try validateSwitchTarget(old.previous)
        try write(JSONEncoder().encode(Selection(current: old.previous, previous: old.current, hasPrevious: true)), pointer)
    }
    /// 旧库在保留期间也可能损坏。先检查可打开的目录和目录索引，再修改选择指针；
    /// 不能先切到坏库，等 loadLocation 失败后才让用户看到空白首页。
    private func validateSwitchTarget(_ id: String?) throws {
        let target = try directory(id), files = FileManager.default
        let documents = target.appendingPathComponent("XNotesDocuments")
        let catalog = target.appendingPathComponent("XNotesCatalog/catalog.json")
        if id != nil {
            struct Ready: Decodable { let version: Int }
            guard (try? documents.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let marker = try? Data(contentsOf: target.appendingPathComponent("library-ready.json")),
                  (try? JSONDecoder().decode(Ready.self, from: marker).version) == 1,
                  files.fileExists(atPath: catalog.path) else { throw LibraryBackupError.invalidBackup }
        }
        if files.fileExists(atPath: catalog.path) {
            do { try DocumentCatalog.validate(JSONDecoder().decode(CatalogSnapshot.self, from: Data(contentsOf: catalog))) }
            catch { throw LibraryBackupError.invalidBackup }
        } else if files.fileExists(atPath: documents.path) {
            // 尚未创建笔记的旧版空库可以没有 catalog；有文档却缺索引时不得按空目录发布。
            let entries = try files.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)
            guard !entries.contains(where: { UUID(uuidString: $0.lastPathComponent) != nil }) else { throw LibraryBackupError.invalidBackup }
        }
    }
}
