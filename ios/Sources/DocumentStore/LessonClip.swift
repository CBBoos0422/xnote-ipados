import Foundation
import NoteArchive

/// 录音是文档中的独立资源。正常保存、导出和整库备份沿用同一份不可变包。
public struct LessonClip: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let created: Date
    public let duration: Double
    public init(id: UUID, created: Date, duration: Double) {
        self.id = id
        self.created = created
        self.duration = duration
    }
    private static let prefix = "assets/xnotes-lessons/"
    private var base: String { Self.prefix + id.uuidString.lowercased() }
    var audio: String { base + ".m4a" }
    var index: String { base + ".json" }
    var valid: Bool { duration.isFinite && duration > 0 && duration <= 24 * 3600 && created.timeIntervalSince1970.isFinite }
    public static func isResource(_ name: String) -> Bool {
        guard name.hasPrefix(prefix), name.hasSuffix(".json") || name.hasSuffix(".m4a") else { return false }
        let key = String(name.dropFirst(prefix.count).dropLast(name.hasSuffix(".json") ? 5 : 4))
        return UUID(uuidString: key)?.uuidString.lowercased() == key
    }
    static func list(_ archive: NoteArchive) throws -> [LessonClip] {
        let entries = Set(archive.entries.map(\.name))
        let indices = entries.filter { isResource($0) && $0.hasSuffix(".json") }
        guard indices.count <= 1024 else { throw DocumentStoreError.corruptRecord }
        return try indices.map { key in
            let clip = try JSONDecoder().decode(LessonClip.self, from: archive.data(named: key, maximum: 4096))
            guard clip.valid, key == clip.index, entries.contains(clip.audio) else { throw DocumentStoreError.corruptRecord }
            return clip
        }.sorted { $0.created > $1.created }
    }
}

/// 只把录音标识和时间存入笔画，拖动、翻页、撤销或删除后按当前笔画重建播放位置。
public struct LessonCue: Codable, Sendable, Equatable {
    public let id: UUID
    public let time: Double
    public init(id: UUID, time: Double) { self.id = id; self.time = time }
    public func annotate(_ stroke: String) throws -> String {
        guard stroke.last == "}", time.isFinite, (0...86400).contains(time) else { throw DocumentStoreError.corruptRecord }
        // 只在核心刚生成的 JSON 对象末尾追加，保留样本量化和其余字段原始字节。
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(stroke.dropLast()) + ",\"xnotes_cue\":" + String(decoding: try encoder.encode(self), as: UTF8.self) + "}"
    }
}
