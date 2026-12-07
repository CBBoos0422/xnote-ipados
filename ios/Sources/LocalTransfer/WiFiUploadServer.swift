import Foundation
import Network
import Darwin

public struct ReceivedUpload: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let url: URL
    public var name: String { url.lastPathComponent }
}

/// 所有监听器、连接和文件句柄只在串行 queue 使用。回调不携带笔记库写权限，收到文件仍须在 iPad 确认导入。
public final class WiFiUploadServer: @unchecked Sendable {
    public enum Event: Sendable { case ready(String), uploaded(ReceivedUpload), stopped, failed }
    private let queue = DispatchQueue(label: "com.xnotes.wifi-upload")
    private let directory: URL
    private let callback: @Sendable (Event) -> Void
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var authority = ""
    private var token = ""
    private var session = UUID()
    private var reserved = 0
    private var accepted = 0
    private final class Client: @unchecked Sendable {
        let id = UUID(), connection: NWConnection
        let started = Date()
        var header = Data(), request: UploadRequest?, file: FileHandle?, folder: URL?, part: URL?, received = 0
        var timer: DispatchWorkItem?
        var responding = false
        // 完成前只是预留；拒绝、断连和停止都归还，成功发布后转为收件箱占用。
        var reservation: Int?
        init(_ connection: NWConnection) { self.connection = connection }
    }
    public init(directory: URL, callback: @escaping @Sendable (Event) -> Void) { self.directory = directory; self.callback = callback }
    public func start() { start(host: Self.wifiAddress(), wifi: true) }
    // 仅供 package 测试使用的回环入口，不向应用暴露。
    func startLoopback() { start(host: "127.0.0.1", wifi: false) }
    private func start(host: String?, wifi: Bool) {
        queue.async { [self] in
            shutdown(notify: false)
            guard let host else { callback(.failed); return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let existing = try Self.received(in: directory)
                accepted = existing.count
                reserved = try existing.reduce(0) { try $0 + ($1.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
                token = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                let parameters = NWParameters.tcp
                if wifi { parameters.requiredInterfaceType = .wifi }
                parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: .any)
                let server = try NWListener(using: parameters, on: .any)
                listener = server; let generation = session
                server.stateUpdateHandler = { [weak self] state in
                    guard let self, self.session == generation else { return }
                    switch state {
                    case .ready:
                        guard let port = server.port else { self.shutdown(notify: false); self.callback(.failed); return }
                        self.authority = host + ":" + String(port.rawValue)
                        self.callback(.ready("http://" + self.authority + "/#" + self.token))
                    case .failed: self.shutdown(notify: false); self.callback(.failed)
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self] connection in
                    guard let self, self.session == generation, self.clients.count < 3 else { connection.cancel(); return }
                    let client = Client(connection); self.clients[client.id] = client
                    connection.start(queue: self.queue); self.receive(client)
                }
                server.start(queue: queue)
            } catch { shutdown(notify: false); callback(.failed) }
        }
    }
    public func stop() { queue.async { [self] in shutdown(notify: true) } }
    private func shutdown(notify: Bool) {
        session = UUID(); listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil; listener?.cancel(); listener = nil
        for client in Array(clients.values) { remove(client) }
        token = ""; authority = ""
        if notify { callback(.stopped) }
    }
    private func receive(_ client: Client) {
        client.timer?.cancel()
        let timer = DispatchWorkItem { [weak self, weak client] in if let self, let client { self.remove(client) } }
        client.timer = timer; queue.asyncAfter(deadline: .now() + 30, execute: timer)
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self, weak client] data, _, complete, error in
            guard let self, let client, self.clients[client.id] != nil else { return }
            do {
                guard error == nil, Date().timeIntervalSince(client.started) < 300 else { throw UploadError.unavailable }
                if let data, !data.isEmpty { try self.consume(data, client) }
                if client.responding { return }
                guard self.clients[client.id] != nil else { return }
                if complete { self.remove(client) } else if client.received != client.request?.length { self.receive(client) }
            } catch {
                let response: (String, String)
                switch error {
                case UploadError.unauthorized: response = ("403 Forbidden", "接收链接已失效或来源不符，请重新复制完整链接。 / Copy the current receive link from iPad.")
                case UploadError.tooLarge: response = ("413 Content Too Large", "容量不足，请先在 iPad 导入或移除收件，再重新开启接收。 / Inbox full or file too large. Import or remove received files on iPad, then restart receiving.")
                case UploadError.unsupported: response = ("415 Unsupported Media Type", "文件格式或名称不受支持。 / Unsupported file type or filename.")
                case UploadError.malformed: response = ("400 Bad Request", "上传数据不完整或格式有误。 / Invalid upload data.")
                default: response = ("500 Internal Server Error", "无法保存，请检查 iPad 存储空间。 / Unable to save. Check iPad storage.")
                }
                self.respond(client, status: response.0, body: response.1)
            }
        }
    }
    private func consume(_ data: Data, _ client: Client) throws {
        var body = data
        if client.request == nil {
            client.header.append(data)
            guard let end = client.header.range(of: Data("\r\n\r\n".utf8)) else {
                if client.header.count > 16_384 { throw UploadError.tooLarge }; return
            }
            let request = try UploadRequest.parse(Data(client.header[..<end.lowerBound]), authority: authority, token: token)
            client.request = request; body = Data(client.header[end.upperBound...]); client.header.removeAll()
            if request.page { guard body.isEmpty else { throw UploadError.malformed }; respond(client, status: "200 OK", body: Self.page, html: true); return }
            guard accepted < 10, reserved <= 2 * UploadRequest.maximumBytes - request.length else { throw UploadError.tooLarge }
            accepted += 1; reserved += request.length
            client.reservation = request.length
            let folder = directory.appendingPathComponent(client.id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false); client.folder = folder
            let part = folder.appendingPathComponent(".upload.part"); client.part = part
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw UploadError.unavailable }
            client.file = try FileHandle(forWritingTo: part)
        }
        guard let request = client.request, !request.page, body.count <= request.length - client.received else { throw UploadError.malformed }
        try client.file?.write(contentsOf: body); client.received += body.count
        if client.received == request.length {
            try client.file?.synchronize(); try client.file?.close(); client.file = nil
            guard let folder = client.folder, let part = client.part, let name = request.filename else { throw UploadError.malformed }
            let target = folder.appendingPathComponent(name)
            try FileManager.default.moveItem(at: part, to: target)
            client.folder = nil; client.part = nil; client.reservation = nil
            callback(.uploaded(ReceivedUpload(id: client.id, url: target)))
            respond(client, status: "201 Created", body: "Received. Confirm import on your iPad. / 已接收，请在 iPad 上确认导入。")
        }
    }
    private func respond(_ client: Client, status: String, body: String, html: Bool = false) {
        guard !client.responding else { return }; client.responding = true
        client.timer?.cancel()
        let payload = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(html ? "text/html" : "text/plain"); charset=utf-8\r\nContent-Length: \(payload.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'\r\n\r\n"
        client.connection.send(content: Data(header.utf8) + payload, completion: .contentProcessed { [weak self, weak client] _ in
            if let self, let client { self.remove(client) }
        })
        // 慢客户端不能占住连接；即使响应写入未结束也有明确上限。
        let timer = DispatchWorkItem { [weak self, weak client] in if let self, let client { self.remove(client) } }
        client.timer = timer; queue.asyncAfter(deadline: .now() + 10, execute: timer)
    }
    private func remove(_ client: Client) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        // 连接关闭会让发送端立即观察到 EOF；先完成文件清理与额度归还，再发布这一完成信号。
        // 所有步骤仍在同一串行队列，迟到的 receive/send 回调无法重复移除。
        defer { client.connection.cancel() }
        client.timer?.cancel(); try? client.file?.close()
        if let folder = client.folder { try? FileManager.default.removeItem(at: folder) }
        if let bytes = client.reservation {
            accepted -= 1; reserved -= bytes; client.reservation = nil
        }
    }
    public static func received(in directory: URL) throws -> [ReceivedUpload] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]).compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { return nil }
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            // 一次上传只发布一个普通文件。异常目录留在原处，不能任取一个文件或跟随链接导入。
            guard files.count == 1, let file = files.first, UploadRequest.validFilename(file.lastPathComponent) else { return nil }
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return ReceivedUpload(id: id, url: file)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public static func discard(_ item: ReceivedUpload, in directory: URL) throws {
        let root = directory.standardizedFileURL, folder = item.url.deletingLastPathComponent().standardizedFileURL
        // URL 的目录尾斜杠参与相等比较；首次创建收件箱之前生成的 URL 可能没有尾斜杠。
        // 比较规范化路径组件，同时重新确认这是当前收件箱里的单个普通文件。
        guard root.isFileURL, item.url.isFileURL,
              folder.deletingLastPathComponent().pathComponents == root.pathComponents,
              UUID(uuidString: folder.lastPathComponent) == item.id,
              try received(in: root).contains(where: { $0.id == item.id && $0.url.standardizedFileURL.pathComponents == item.url.standardizedFileURL.pathComponents }) else { throw UploadError.malformed }
        try FileManager.default.removeItem(at: folder)
    }
    /// 仅在应用启动、没有监听器时调用。清理进程退出留下的半文件，绝不清理已完整收到的上传。
    public static func removeInterruptedUploads(in directory: URL) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        for folder in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard UUID(uuidString: folder.lastPathComponent) != nil, values.isDirectory == true, values.isSymbolicLink != true else { continue }
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard files.count <= 1, files.allSatisfy({ $0.lastPathComponent == ".upload.part" }) else { continue }
            if let file = files.first {
                let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { continue }
                try FileManager.default.removeItem(at: file)
            }
            try FileManager.default.removeItem(at: folder)
        }
    }
    private static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }; defer { freeifaddrs(list) }
        var cursor = list
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name).hasPrefix("en"), (item.pointee.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return nil
    }
    static let page = #"""
    <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>XNotes · Wi-Fi 上传</title><style>
    :root{color-scheme:light dark}*{box-sizing:border-box}body{font:17px/1.6 system-ui,sans-serif;margin:0;background:#fff;color:#000}main{max-width:640px;margin:8vh auto;padding:24px}h1{font-size:32px;margin-bottom:8px}p{color:#666}input,button{font:inherit;min-height:48px;width:100%;margin:12px 0;border:1px solid #888;border-radius:12px;padding:12px;background:transparent;color:inherit}button{background:#000;color:#fff}button:disabled{opacity:.45}progress{width:100%;accent-color:#666}output{display:block;white-space:pre-wrap;overflow-wrap:anywhere}#queue{list-style:none;padding:0}#queue li{padding:12px 0;border-bottom:1px solid #888;overflow-wrap:anywhere}#cancel{background:transparent;color:inherit}:focus-visible{outline:2px solid currentColor;outline-offset:3px} @media(prefers-color-scheme:dark){body{background:#000;color:#fff}button{background:#fff;color:#000}p{color:#aaa}}</style>
    <main><h1>发送到 iPad</h1><p>Send to iPad · PDF / XNotes / 整库备份<br>同一 Wi-Fi，保持 iPad 接收页面打开。单文件最多 1 GB，每次最多 10 个文件、合计 2 GB。连接使用局域网 HTTP，请使用可信网络。</p>
    <input aria-label="选择文件 / Choose files" id="file" type="file" multiple accept=".pdf,.xnote,.xcanvas,.xnotebook"><button id="send" disabled>上传所选文件 / Upload selected files</button><button id="cancel" hidden>停止上传 / Stop uploading</button><progress aria-label="当前文件进度 / Current file progress" id="progress" value="0" max="100"></progress><output id="status" role="status"></output><ul id="queue" aria-label="上传队列 / Upload queue"></ul><p>文件将逐个上传；完成后在 iPad 确认导入。上传备份不会自动替换笔记库。停止或断线时请先检查 iPad 收件，已收到的文件不会撤回。</p></main>
    <script>
    const token=location.hash.slice(1);history.replaceState(null,'',location.pathname);
    const file=document.querySelector('#file'),send=document.querySelector('#send'),cancel=document.querySelector('#cancel'),status=document.querySelector('#status'),progress=document.querySelector('#progress'),queue=document.querySelector('#queue');
    const validToken=/^[0-9a-fA-F]{64}$/.test(token);let active=null,busy=false;
    if(!validToken)status.textContent='请复制 iPad 上的完整接收链接 / Open the complete link from iPad.';
    file.onchange=()=>{if(busy)return;queue.replaceChildren();progress.value=0;send.disabled=!validToken||!file.files.length;if(validToken)status.textContent='已选择 '+file.files.length+' 个文件 / Files selected';};
    send.onclick=()=>{
      if(busy||!validToken)return;
      const files=Array.from(file.files);
      if(!files.length||files.length>10||files.reduce((n,f)=>n+f.size,0)>2147483648||files.some(f=>f.size<=0||f.size>1073741824||!/\.(pdf|xnote|xcanvas|xnotebook)$/i.test(f.name)||new TextEncoder().encode(f.name).length>200||/^[.]|[\\/:\x00-\x1f\x7f]/.test(f.name))){status.textContent='请选择 1–10 个支持的文件，每个最多 1 GB，合计最多 2 GB；文件名不可超过 200 字节或包含路径。 / Check file types, names and size limits.';return;}
      queue.replaceChildren();const rows=files.map(f=>{const row=document.createElement('li');row.textContent=f.name+' — 等待 / Waiting';queue.append(row);return row;});
      busy=true;file.disabled=true;send.disabled=true;cancel.hidden=false;
      const finish=message=>{busy=false;active=null;file.disabled=false;file.value='';cancel.hidden=true;status.textContent=message;};
      const next=index=>{
        if(index===files.length){finish('全部已收到，请在 iPad 确认导入。 / All received. Confirm import on iPad.');return;}
        const f=files[index],request=new XMLHttpRequest();active=request;progress.value=0;
        status.textContent=(index+1)+' / '+files.length+' · '+f.name;rows[index].textContent=f.name+' — 上传中 / Uploading';
        request.open('POST','/upload');request.timeout=300000;request.setRequestHeader('X-Upload-Token',token);request.setRequestHeader('X-Filename',encodeURIComponent(f.name));request.setRequestHeader('Content-Type','application/octet-stream');
        request.upload.onprogress=e=>{if(active===request&&e.lengthComputable)progress.value=e.loaded/e.total*100;};
        const failed=message=>{if(active!==request)return;rows[index].textContent=f.name+' — 未确认 / Not confirmed';for(let i=index+1;i<rows.length;i++)rows[i].textContent=files[i].name+' — 未发送 / Not sent';finish(message+' 已收到的文件会保留，请先检查 iPad 收件再重试。 / Check the iPad inbox before retrying.');};
        request.onload=()=>{if(active!==request)return;if(request.status!==201){failed(request.responseText||'上传被拒绝 / Upload rejected');return;}progress.value=100;rows[index].textContent=f.name+' — 已收到 / Received';next(index+1);};
        request.onerror=request.ontimeout=()=>failed('连接中断 / Connection interrupted.');request.onabort=()=>failed('上传已停止 / Upload stopped.');
        request.send(f);
      };next(0);
    };
    cancel.onclick=()=>{if(active)active.abort();};
    </script></html>
    """#
}
