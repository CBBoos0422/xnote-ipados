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
        let next = try directory(id)
        guard FileManager.default.fileExists(atPath: next.appendingPathComponent("library-ready.json").path),
              try directory() == expectedDirectory.standardizedFileURL else { throw LibraryBackupError.changedLibrary }
        let old = try selection()
        guard old.current != id else { throw LibraryBackupError.changedLibrary }
        try write(JSONEncoder().encode(Selection(current: id, previous: old.current, hasPrevious: true)), pointer)
    }
    public func switchBack(expectedDirectory: URL) throws {
        let old = try selection()
        guard old.hasPrevious else { throw LibraryBackupError.noPreviousLibrary }
        guard try directory() == expectedDirectory.standardizedFileURL else { throw LibraryBackupError.changedLibrary }
        if let id = old.previous {
            guard FileManager.default.fileExists(atPath: try directory(id).appendingPathComponent("library-ready.json").path) else { throw LibraryBackupError.invalidBackup }
        }
        try write(JSONEncoder().encode(Selection(current: old.previous, previous: old.current, hasPrevious: true)), pointer)
    }
}
