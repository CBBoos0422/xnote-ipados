import Foundation

public enum UploadError: Error, Equatable { case malformed, unauthorized, tooLarge, unsupported, unavailable }

/// 一个连接只接收一条带固定 Content-Length 的请求，拒绝重复头、分块传输和路径型文件名。
struct UploadRequest: Equatable {
    let page: Bool
    let filename: String?
    let length: Int
    static let maximumBytes = 1024 * 1024 * 1024
    static func parse(_ data: Data, authority: String, token: String) throws -> UploadRequest {
        guard data.count <= 16_384, let text = String(data: data, encoding: .utf8) else { throw UploadError.malformed }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { throw UploadError.malformed }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { throw UploadError.malformed }
            let key = String(line[..<colon]).lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }), headers[key] == nil else { throw UploadError.malformed }
            headers[key] = value
        }
        guard headers["host"] == authority, headers["transfer-encoding"] == nil,
              headers["expect"] == nil, headers["origin"] == nil || headers["origin"] == "http://" + authority else { throw UploadError.unauthorized }
        if first == "GET / HTTP/1.1" {
            guard headers["content-length"] == nil || headers["content-length"] == "0" else { throw UploadError.malformed }
            return UploadRequest(page: true, filename: nil, length: 0)
        }
        guard first == "POST /upload HTTP/1.1" else { throw UploadError.unsupported }
        guard headers["x-upload-token"] == token else { throw UploadError.unauthorized }
        guard let raw = headers["content-length"], !raw.isEmpty, raw.allSatisfy({ $0 >= "0" && $0 <= "9" }), let count = Int(raw), count > 0 else { throw UploadError.malformed }
        guard count <= maximumBytes else { throw UploadError.tooLarge }
        guard headers["content-type"] == "application/octet-stream", let name = headers["x-filename"]?.removingPercentEncoding,
              validFilename(name) else { throw UploadError.unsupported }
        return UploadRequest(page: false, filename: name, length: count)
    }
    static func validFilename(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 200 && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
        !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        ["pdf", "xnote", "xcanvas", "xnotebook"].contains((name as NSString).pathExtension.lowercased())
    }
}
