import Foundation

public enum CatalogError: Error, Equatable { case invalidName, invalidIdentity, missingFolder, cycle, duplicateName, corruptCatalog, documentInUse }

public struct ReadingPosition: Codable, Sendable, Equatable {
    public var page: Int
    public var x: Double
    public var y: Double
    public var zoom: Double
    public init(page: Int, x: Double, y: Double, zoom: Double) { self.page = page; self.x = x; self.y = y; self.zoom = zoom }
    public var valid: Bool { page >= 0 && x.isFinite && y.isFinite && zoom.isFinite && (0.25...8).contains(zoom) }
}
public struct CatalogEntry: Codable, Sendable, Equatable {
    public var title: String?
    public var folder: String?
    public var trashedAt: Date?
    public var lastOpened: Date?
    public var reading: ReadingPosition?
    public init() {}
}
public struct CatalogFolder: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var parent: String?
}
public struct CatalogSnapshot: Codable, Sendable, Equatable {
    public var version = 1
    public var entries: [String: CatalogEntry] = [:]
    public var folders: [String: CatalogFolder] = [:]
    public init() {}
    public func path(_ id: String) -> String {
        var names: [String] = [], cursor: String? = id, seen = Set<String>()
        while let current = cursor, seen.insert(current).inserted, let folder = folders[current] { names.insert(folder.name, at: 0); cursor = folder.parent }
        return names.joined(separator: " / ")
    }
}

/// 文件库元数据独立于不可变笔记版本；先原子发布，再更新内存。损坏索引不会被空库覆盖。
public actor DocumentCatalog {
    public typealias Writer = @Sendable (Data, URL) throws -> Void
    private let url: URL
    private let writer: Writer
    private var state: CatalogSnapshot
    public init(url: URL, writer: @escaping Writer = { try $0.write(to: $1, options: .atomic) }) throws {
        self.url = url; self.writer = writer
        if FileManager.default.fileExists(atPath: url.path) {
            do { state = try JSONDecoder().decode(CatalogSnapshot.self, from: Data(contentsOf: url)); try Self.validate(state) }
            catch { throw CatalogError.corruptCatalog }
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            state = CatalogSnapshot()
        }
    }
    public func snapshot() -> CatalogSnapshot { state }
    public func rename(_ id: String, title: String) throws {
        try edit(id) { $0.title = try Self.name(title) }
    }
    public func move(_ id: String, folder: String?) throws {
        if let folder, state.folders[folder] == nil { throw CatalogError.missingFolder }
        try edit(id) { $0.folder = folder }
    }
    public func trash(_ id: String, at date: Date = Date()) throws { try edit(id) { $0.trashedAt = date } }
    public func restore(_ id: String) throws { try edit(id) { $0.trashedAt = nil } }
    public func opened(_ id: String, at date: Date = Date()) throws { try edit(id) { $0.lastOpened = date } }
    public func reading(_ id: String, position: ReadingPosition?) throws {
        guard position?.valid != false else { throw CatalogError.invalidIdentity }
        try edit(id) { $0.reading = position }
    }
    @discardableResult public func addFolder(name: String, parent: String?) throws -> String {
        if let parent, state.folders[parent] == nil { throw CatalogError.missingFolder }
        var next = state
        let id = UUID().uuidString.lowercased()
        next.folders[id] = CatalogFolder(id: id, name: try Self.name(name), parent: parent)
        try commit(next); return id
    }
    public func updateFolder(_ id: String, name: String, parent: String?) throws {
        guard state.folders[id] != nil else { throw CatalogError.missingFolder }
        var next = state
        next.folders[id] = CatalogFolder(id: id, name: try Self.name(name), parent: parent)
        try commit(next)
    }
    private func edit(_ id: String, _ update: (inout CatalogEntry) throws -> Void) throws {
        guard UUID(uuidString: id) != nil else { throw CatalogError.invalidIdentity }
        var next = state; var entry = next.entries[id] ?? CatalogEntry()
        try update(&entry); next.entries[id] = entry; try commit(next)
    }
    private func commit(_ next: CatalogSnapshot) throws {
        try Self.validate(next)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try writer(encoder.encode(next), url); state = next
    }
    private static func name(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 200, !value.contains("/"), !value.contains("\\"), !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw CatalogError.invalidName }
        return value
    }
    private static func validate(_ value: CatalogSnapshot) throws {
        guard value.version == 1 else { throw CatalogError.corruptCatalog }
        var siblingNames = Set<String>()
        for (id, folder) in value.folders {
            guard UUID(uuidString: id) != nil && folder.id == id else { throw CatalogError.invalidIdentity }
            _ = try name(folder.name)
            guard siblingNames.insert((folder.parent ?? "root") + "/" + folder.name.lowercased()).inserted else { throw CatalogError.duplicateName }
            var visited: Set<String> = [id], parent = folder.parent
            while let current = parent {
                guard visited.insert(current).inserted else { throw CatalogError.cycle }
                guard let ancestor = value.folders[current] else { throw CatalogError.missingFolder }
                parent = ancestor.parent
            }
        }
        for (id, entry) in value.entries {
            guard UUID(uuidString: id) != nil, entry.reading?.valid != false else { throw CatalogError.invalidIdentity }
            if let title = entry.title { _ = try name(title) }
            if let folder = entry.folder, value.folders[folder] == nil { throw CatalogError.missingFolder }
        }
    }
}
