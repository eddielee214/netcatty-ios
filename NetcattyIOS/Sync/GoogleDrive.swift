import Foundation

/// Google Drive appDataFolder 里的 netcatty-vault.json(与桌面版 GoogleDriveAdapter 相同)。
struct GoogleDrive {
    static let fileName = "netcatty-vault.json"
    let accessToken: String

    enum Failure: LocalizedError {
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case .http(401, _): return "Google 授权已失效，请重新登录"
            case .http(let code, let msg): return "Google Drive 出错(\(code)): \(msg)"
            }
        }
    }

    private func send(_ req: URLRequest) async throws -> Data {
        var req = req
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONValue.from(data: data))?["error"]?["message"]?.stringValue ?? String(decoding: data.prefix(200), as: UTF8.self)
            throw Failure.http(code, msg)
        }
        return data
    }

    func findFile() async throws -> String? {
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            .init(name: "spaces", value: "appDataFolder"),
            .init(name: "q", value: "name = '\(Self.fileName)'"),
            .init(name: "fields", value: "files(id, name, modifiedTime)"),
        ]
        let data = try await send(URLRequest(url: comps.url!))
        return (try JSONValue.from(data: data))["files"]?.arrayValue?.first?["id"]?.stringValue
    }

    func download(fileId: String) async throws -> JSONObject? {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileId)?alt=media")!
        do {
            let data = try await send(URLRequest(url: url))
            return try JSONValue.from(data: data).objectValue
        } catch Failure.http(404, _) {
            return nil
        }
    }

    func create(_ file: JSONObject) async throws -> String {
        let boundary = "netcatty-\(UUID().uuidString)"
        let meta = try JSONValue.object(["name": .string(Self.fileName), "parents": .array([.string("appDataFolder")])]).data()
        var body = Data()
        body.append("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)
        body.append(meta)
        body.append("\r\n--\(boundary)\r\nContent-Type: application/json\r\n\r\n".data(using: .utf8)!)
        body.append(try JSONValue.object(file).data(pretty: true))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart")!)
        req.httpMethod = "POST"
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let data = try await send(req)
        guard let id = try JSONValue.from(data: data)["id"]?.stringValue else { throw Failure.http(0, "创建文件没有返回 id") }
        return id
    }

    func update(fileId: String, _ file: JSONObject) async throws {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files/\(fileId)?uploadType=media")!)
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONValue.object(file).data(pretty: true)
        _ = try await send(req)
    }
}
