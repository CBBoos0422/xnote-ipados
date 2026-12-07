import Foundation
import Darwin
import CZlib

public enum ArchiveError: Error, Equatable {
    case malformed, unsupported, duplicateName, checksum, limitExceeded, missingEntry, destinationExists
}

/// 只处理容器与资源流，不解释笔记模型，也不把 ZIP 路径展开到文件系统。
/// 调用者在后台执行，并保证 source 是本次会话拥有的不可变文件。
public struct NoteArchive: Sendable {
    public struct Limits: Sendable {
        public var entries = 100_000
        public var totalBytes: UInt64 = 16 * 1024 * 1024 * 1024
        public var manifestBytes: UInt64 = 256 * 1024 * 1024
        public var directoryBytes: UInt64 = 64 * 1024 * 1024
        public init() {}
    }
    public struct Entry: Sendable, Equatable {
        public let name: String
        public let size: UInt64
        public let crc: UInt32
        fileprivate let compressedSize: UInt64
        fileprivate let method: UInt16
        fileprivate let offset: UInt64
    }
    public let source: URL
    public let entries: [Entry]
    public let limits: Limits
    private let byName: [String: Entry]

    public init(source: URL, limits: Limits = Limits()) throws {
        self.source = source
        self.limits = limits
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard length >= 22 else { throw ArchiveError.malformed }
        let tailOffset = length > 65_557 ? length - 65_557 : 0
        let tail = try Self.read(file, at: tailOffset, count: Int(length - tailOffset))
        var eocd: Int?
        for i in stride(from: tail.count - 22, through: 0, by: -1) {
            if try tail.u32(i) == 0x06054b50, i + 22 + Int(try tail.u16(i + 20)) == tail.count { eocd = i; break }
        }
        guard let end = eocd else { throw ArchiveError.malformed }
        guard try tail.u16(end + 4) == 0, try tail.u16(end + 6) == 0 else { throw ArchiveError.unsupported }
        var count = UInt64(try tail.u16(end + 10))
        guard try tail.u16(end + 8) == UInt16(count) else { throw ArchiveError.unsupported }
        var directorySize = UInt64(try tail.u32(end + 12))
        var directoryOffset = UInt64(try tail.u32(end + 16))
        var directoryEnd = tailOffset + UInt64(end)
        if count == 0xffff || directorySize == 0xffffffff || directoryOffset == 0xffffffff {
            guard directoryEnd >= 20 else { throw ArchiveError.malformed }
            let locator = try Self.read(file, at: directoryEnd - 20, count: 20)
            guard try locator.u32(0) == 0x07064b50, try locator.u32(4) == 0, try locator.u32(16) == 1 else { throw ArchiveError.unsupported }
            let zip64Offset = try locator.u64(8)
            guard zip64Offset <= directoryEnd - 20, directoryEnd - 20 - zip64Offset >= 56 else { throw ArchiveError.malformed }
            let record = try Self.read(file, at: zip64Offset, count: 56)
            let recordSize = try record.u64(4)
            guard try record.u32(0) == 0x06064b50, recordSize >= 44,
                  recordSize == directoryEnd - 20 - zip64Offset - 12,
                  try record.u32(16) == 0, try record.u32(20) == 0,
                  try record.u64(24) == record.u64(32) else { throw ArchiveError.unsupported }
            count = try record.u64(32)
            directorySize = try record.u64(40)
            directoryOffset = try record.u64(48)
            directoryEnd = zip64Offset
        }
        guard count <= UInt64(max(0, limits.entries)), directorySize <= limits.directoryBytes, directoryOffset <= directoryEnd,
              directorySize == directoryEnd - directoryOffset else { throw ArchiveError.limitExceeded }
        var cursor = directoryOffset
        var total: UInt64 = 0
        var found: [Entry] = []
        var names = Set<String>()
        var ranges: [(UInt64, UInt64)] = []
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor <= directoryEnd, directoryEnd - cursor >= 46 else { throw ArchiveError.malformed }
            let header = try Self.read(file, at: cursor, count: 46)
            guard try header.u32(0) == 0x02014b50 else { throw ArchiveError.malformed }
            let flags = try header.u16(8), method = try header.u16(10)
            guard flags & ~UInt16(0x080e) == 0, method == 0 || method == 8 else { throw ArchiveError.unsupported }
            let nameLength = Int(try header.u16(28)), extraLength = Int(try header.u16(30)), commentLength = Int(try header.u16(32))
            let variableLength = nameLength + extraLength + commentLength
            guard UInt64(46 + variableLength) <= directoryEnd - cursor else { throw ArchiveError.malformed }
            let variable = try Self.read(file, at: cursor + 46, count: variableLength)
            let nameBytes = variable.prefix(nameLength)
            guard let name = String(data: nameBytes, encoding: .utf8), !name.isEmpty, !name.contains("\0") else { throw ArchiveError.unsupported }
            guard names.insert(name).inserted else { throw ArchiveError.duplicateName }
            var compressed = UInt64(try header.u32(20)), size = UInt64(try header.u32(24)), offset = UInt64(try header.u32(42))
            let disk = try header.u16(34)
            guard disk == 0 || disk == 0xffff else { throw ArchiveError.unsupported }
            if size == 0xffffffff || compressed == 0xffffffff || offset == 0xffffffff || disk == 0xffff {
                let extra = Data(variable[nameLength..<(nameLength + extraLength)])
                var at = 0
                var extended: Data?
                while at + 4 <= extra.count {
                    let tag = try extra.u16(at), n = Int(try extra.u16(at + 2))
                    guard n <= extra.count - at - 4 else { throw ArchiveError.malformed }
                    if tag == 1 { guard extended == nil else { throw ArchiveError.malformed }; extended = Data(extra[(at + 4)..<(at + 4 + n)]) }
                    at += 4 + n
                }
                guard at == extra.count, let extended else { throw ArchiveError.malformed }
                var p = 0
                if size == 0xffffffff { size = try extended.u64(p); p += 8 }
                if compressed == 0xffffffff { compressed = try extended.u64(p); p += 8 }
                if offset == 0xffffffff { offset = try extended.u64(p); p += 8 }
                if disk == 0xffff { guard try extended.u32(p) == 0 else { throw ArchiveError.unsupported } }
            }
            guard size <= limits.totalBytes, total <= limits.totalBytes - size else { throw ArchiveError.limitExceeded }
            total += size
            guard offset <= directoryOffset, directoryOffset - offset >= 30 else { throw ArchiveError.malformed }
            let local = try Self.read(file, at: offset, count: 30)
            guard try local.u32(0) == 0x04034b50, try local.u16(6) == flags, try local.u16(8) == method,
                  try Int(local.u16(26)) == nameLength else { throw ArchiveError.malformed }
            let start = offset + 30 + UInt64(nameLength) + UInt64(try local.u16(28))
            guard start <= directoryOffset, compressed <= directoryOffset - start else { throw ArchiveError.malformed }
            guard try Self.read(file, at: offset + 30, count: nameLength) == nameBytes else { throw ArchiveError.malformed }
            let checksum = try header.u32(16)
            var rangeEnd = start + compressed
            if flags & 8 == 0 {
                // ZipInputStream uses local metadata; central-directory readers must agree.
                guard try local.u32(14) == checksum else { throw ArchiveError.checksum }
                var localSize = UInt64(try local.u32(22)), localCompressed = UInt64(try local.u32(18))
                if localSize == 0xffffffff || localCompressed == 0xffffffff {
                    let extra = try Self.read(file, at: offset + 30 + UInt64(nameLength), count: Int(local.u16(28)))
                    let extended = try Self.zip64Extra(extra)
                    var p = 0
                    if localSize == 0xffffffff { localSize = try extended.u64(p); p += 8 }
                    if localCompressed == 0xffffffff { localCompressed = try extended.u64(p) }
                }
                guard localSize == size, localCompressed == compressed else { throw ArchiveError.malformed }
            } else {
                let descriptor = try Self.read(file, at: rangeEnd, count: Int(min(24, directoryOffset - rangeEnd)))
                var matched: Int?
                // The signature is optional; try both interpretations if CRC equals the signature.
                for p in [0, 4] {
                    if p == 4, (try? descriptor.u32(0)) != 0x08074b50 { continue }
                    guard (try? descriptor.u32(p)) == checksum else { continue }
                    if descriptor.count >= p + 12, try UInt64(descriptor.u32(p + 4)) == compressed,
                       try UInt64(descriptor.u32(p + 8)) == size { matched = p + 12; break }
                    if descriptor.count >= p + 20, try descriptor.u64(p + 4) == compressed,
                       try descriptor.u64(p + 12) == size { matched = p + 20; break }
                }
                guard let matched else { throw ArchiveError.malformed }
                rangeEnd += UInt64(matched)
            }
            found.append(Entry(name: name, size: size, crc: checksum, compressedSize: compressed, method: method, offset: start))
            ranges.append((offset, rangeEnd))
            cursor += UInt64(46 + variableLength)
        }
        guard cursor == directoryEnd else { throw ArchiveError.malformed }
        let ordered = ranges.sorted { $0.0 < $1.0 }
        for index in ordered.indices.dropFirst() { guard ordered[index - 1].1 <= ordered[index].0 else { throw ArchiveError.malformed } }
        self.entries = found
        self.byName = Dictionary(uniqueKeysWithValues: found.map { ($0.name, $0) })
    }

    /// 解压按 64 KiB 分块，逐项校验长度和 CRC；未识别的条目也必须保留。
    public func stream(_ entry: Entry, consume: (Data) throws -> Void) throws {
        guard byName[entry.name] == entry else { throw ArchiveError.missingEntry }
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        try file.seek(toOffset: entry.offset)
        var remaining = entry.compressedSize, written: UInt64 = 0
        var checksum: UInt32 = 0
        func emit(_ data: Data) throws {
            guard UInt64(data.count) <= entry.size - written else { throw ArchiveError.checksum }
            written += UInt64(data.count)
            checksum = Self.crc(data, initial: checksum)
            try consume(data)
        }
        var inflater = z_stream()
        if entry.method == 8 {
            guard inflateInit2_(&inflater, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ArchiveError.unsupported }
        }
        defer { if entry.method == 8 { inflateEnd(&inflater) } }
        var ended = false
        while remaining > 0 {
            try Task.checkCancellation()
            let amount = Int(min(remaining, 65_536))
            var input = try Self.readCurrent(file, count: amount)
            remaining -= UInt64(input.count)
            if entry.method == 0 { try emit(input); continue }
            guard !ended else { throw ArchiveError.malformed }
            try input.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                inflater.next_in = bytes.bindMemory(to: Bytef.self).baseAddress
                inflater.avail_in = uInt(bytes.count)
                repeat {
                    var output = Data(count: 65_536)
                    let status: Int32 = output.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                        inflater.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
                        inflater.avail_out = uInt(buffer.count)
                        return inflate(&inflater, Z_NO_FLUSH)
                    }
                    let produced = 65_536 - Int(inflater.avail_out)
                    output.count = produced
                    try emit(output)
                    if status == Z_STREAM_END { ended = true; break }
                    guard status == Z_OK else { throw ArchiveError.malformed }
                } while inflater.avail_in > 0 || inflater.avail_out == 0
                guard inflater.avail_in == 0 else { throw ArchiveError.malformed }
            }
        }
        guard (entry.method == 0 || ended), written == entry.size, checksum == entry.crc else { throw ArchiveError.checksum }
    }

    public func data(named name: String, maximum: UInt64? = nil) throws -> Data {
        guard let entry = byName[name] else { throw ArchiveError.missingEntry }
        guard entry.size <= (maximum ?? limits.manifestBytes), entry.size <= UInt64(Int.max) else { throw ArchiveError.limitExceeded }
        var result = Data()
        try stream(entry) { result.append($0) }
        return result
    }
    public func validate() throws { for entry in entries { try stream(entry) { _ in } } }

    /// 创建独占暂存包；不会覆盖已有文件。发布/恢复由 DocumentRepository 负责。
    /// 原件和未知资源逐条解压复制，保持原始负载字节；ZIP 压缩方式不是文档语义。
    public func rewrite(to destination: URL, replacements: [String: Data], resourceFiles: [String: URL] = [:], removing: Set<String> = []) throws {
        try Self.write(to: destination, original: self, replacements: replacements, resourceFiles: resourceFiles, removing: removing, limits: limits)
    }
    public static func create(at destination: URL, entries: [String: Data], resourceFiles: [String: URL] = [:], limits: Limits = Limits()) throws {
        try write(to: destination, original: nil, replacements: entries, resourceFiles: resourceFiles, removing: [], limits: limits)
    }

    private static func write(to destination: URL, original: NoteArchive?, replacements: [String: Data], resourceFiles: [String: URL], removing: Set<String>, limits: Limits) throws {
        let supplied = Set(replacements.keys).union(resourceFiles.keys)
        guard Set(replacements.keys).isDisjoint(with: resourceFiles.keys), supplied.isDisjoint(with: removing) else { throw ArchiveError.duplicateName }
        guard resourceFiles.values.allSatisfy({ $0.resolvingSymlinksInPath().standardizedFileURL != destination.resolvingSymlinksInPath().standardizedFileURL }) else { throw ArchiveError.unsupported }
        var names = (original?.entries.map(\.name) ?? []).filter { !removing.contains($0) }
        let existing = Dictionary(uniqueKeysWithValues: (original?.entries ?? []).map { ($0.name, $0) })
        names += supplied.filter { existing[$0] == nil }.sorted()
        guard names.count <= limits.entries else { throw ArchiveError.limitExceeded }
        let fd = Darwin.open(destination.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { if errno == EEXIST { throw ArchiveError.destinationExists }; throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var completed = false
        defer { try? file.close(); if !completed { try? FileManager.default.removeItem(at: destination) } }
        var central = Data(), position: UInt64 = 0, total: UInt64 = 0
        for name in names {
            try Task.checkCancellation()
            let nameData = Data(name.utf8)
            guard !name.isEmpty, !name.contains("\0"), nameData.count <= 65_535 else { throw ArchiveError.unsupported }
            let old = existing[name]
            let replacement = replacements[name]
            let resource = resourceFiles[name]
            let scanned = try resource.map { try fileDigest($0, maximum: limits.totalBytes - total) }
            let size = scanned?.size ?? replacement.map { UInt64($0.count) } ?? old!.size
            let checksum = scanned?.crc ?? replacement.map { crc($0) } ?? old!.crc
            guard size <= limits.totalBytes, total <= limits.totalBytes - size else { throw ArchiveError.limitExceeded }
            guard UInt64(central.count) + UInt64(74 + nameData.count) <= limits.directoryBytes else { throw ArchiveError.limitExceeded }
            total += size
            var local = Data()
            local.put32(0x04034b50); local.put16(45); local.put16(0x0800); local.put16(0)
            local.put16(0); local.put16(33); local.put32(checksum); local.put32(0xffffffff); local.put32(0xffffffff)
            local.put16(UInt16(nameData.count)); local.put16(20); local.append(nameData)
            local.put16(1); local.put16(16); local.put64(size); local.put64(size)
            try file.write(contentsOf: local)
            if let resource, let scanned { try copyResource(resource, size: scanned.size, checksum: scanned.crc, to: file) }
            else if let replacement { try file.write(contentsOf: replacement) }
            else if let old, let original { try original.stream(old) { try file.write(contentsOf: $0) } }
            central.put32(0x02014b50); central.put16(45); central.put16(45); central.put16(0x0800); central.put16(0)
            central.put16(0); central.put16(33); central.put32(checksum); central.put32(0xffffffff); central.put32(0xffffffff)
            central.put16(UInt16(nameData.count)); central.put16(28); central.put16(0); central.put16(0); central.put16(0); central.put32(0); central.put32(0xffffffff)
            central.append(nameData); central.put16(1); central.put16(24); central.put64(size); central.put64(size); central.put64(position)
            position += UInt64(local.count) + size
        }
        let directoryOffset = position
        try file.write(contentsOf: central)
        let zip64Offset = position + UInt64(central.count)
        var tail = Data()
        tail.put32(0x06064b50); tail.put64(44); tail.put16(45); tail.put16(45); tail.put32(0); tail.put32(0)
        tail.put64(UInt64(names.count)); tail.put64(UInt64(names.count)); tail.put64(UInt64(central.count)); tail.put64(directoryOffset)
        tail.put32(0x07064b50); tail.put32(0); tail.put64(zip64Offset); tail.put32(1)
        tail.put32(0x06054b50); tail.put16(0); tail.put16(0); tail.put16(0xffff); tail.put16(0xffff)
        tail.put32(0xffffffff); tail.put32(0xffffffff); tail.put16(0)
        try file.write(contentsOf: tail)
        try file.synchronize(); try file.close()
        let candidate = try NoteArchive(source: destination, limits: limits)
        try candidate.validate()
        guard candidate.entries.map(\.name) == names else { throw ArchiveError.malformed }
        completed = true
    }

    /// 文件资源只用 64 KiB 缓冲；不把大型 PDF 装入 Data。调用者拥有不可变源文件。
    private static func fileDigest(_ url: URL, maximum: UInt64) throws -> (size: UInt64, crc: UInt32) {
        let input = try FileHandle(forReadingFrom: url); defer { try? input.close() }
        var size: UInt64 = 0, checksum: UInt32 = 0
        while true {
            try Task.checkCancellation()
            let chunk = try input.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            guard UInt64(chunk.count) <= maximum - size else { throw ArchiveError.limitExceeded }
            size += UInt64(chunk.count); checksum = crc(chunk, initial: checksum)
        }
        return (size, checksum)
    }
    private static func copyResource(_ url: URL, size: UInt64, checksum: UInt32, to output: FileHandle) throws {
        let input = try FileHandle(forReadingFrom: url); defer { try? input.close() }
        var remaining = size, actualCRC: UInt32 = 0
        while remaining > 0 {
            try Task.checkCancellation()
            let chunk = try input.read(upToCount: Int(min(remaining, 65_536))) ?? Data()
            guard !chunk.isEmpty else { throw ArchiveError.malformed }
            remaining -= UInt64(chunk.count); actualCRC = crc(chunk, initial: actualCRC)
            try output.write(contentsOf: chunk)
        }
        // 即使调用者意外修改源文件，也不能发布长度或校验不一致的资源。
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw ArchiveError.malformed }
        guard actualCRC == checksum else { throw ArchiveError.checksum }
    }
    private static func crc(_ data: Data, initial: UInt32 = 0) -> UInt32 {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            // Calls use bounded chunks (replacement Data is limited by the caller's metadata budget).
            var value = uLong(initial), offset = 0
            while offset < bytes.count {
                let n = min(bytes.count - offset, 65_536)
                value = crc32(value, bytes.bindMemory(to: Bytef.self).baseAddress! + offset, uInt(n)); offset += n
            }
            return UInt32(value)
        }
    }
    private static func read(_ file: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try file.seek(toOffset: offset); return try readCurrent(file, count: count)
    }
    private static func readCurrent(_ file: FileHandle, count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            let part = try file.read(upToCount: count - result.count) ?? Data()
            guard !part.isEmpty else { throw ArchiveError.malformed }
            result.append(part)
        }
        return result
    }
    private static func zip64Extra(_ extra: Data) throws -> Data {
        var at = 0, result: Data?
        while at + 4 <= extra.count {
            let tag = try extra.u16(at), count = Int(try extra.u16(at + 2))
            guard count <= extra.count - at - 4 else { throw ArchiveError.malformed }
            if tag == 1 {
                guard result == nil else { throw ArchiveError.malformed }
                result = Data(extra[(at + 4)..<(at + 4 + count)])
            }
            at += 4 + count
        }
        guard at == extra.count, let result else { throw ArchiveError.malformed }
        return result
    }
}

private extension Data {
    func integer(_ at: Int, bytes: Int) throws -> UInt64 {
        guard at >= 0, at <= count, bytes <= count - at else { throw ArchiveError.malformed }
        return (0..<bytes).reduce(UInt64(0)) { $0 | (UInt64(self[at + $1]) << ($1 * 8)) }
    }
    func u16(_ at: Int) throws -> UInt16 { UInt16(try integer(at, bytes: 2)) }
    func u32(_ at: Int) throws -> UInt32 { UInt32(try integer(at, bytes: 4)) }
    func u64(_ at: Int) throws -> UInt64 { try integer(at, bytes: 8) }
    mutating func put16(_ value: UInt16) { put64Bytes(UInt64(value), count: 2) }
    mutating func put32(_ value: UInt32) { put64Bytes(UInt64(value), count: 4) }
    mutating func put64(_ value: UInt64) { put64Bytes(value, count: 8) }
    mutating func put64Bytes(_ value: UInt64, count: Int) { for n in 0..<count { append(UInt8(truncatingIfNeeded: value >> (n * 8))) } }
}
