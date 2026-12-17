import UIKit
import CryptoKit

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String {
        if let value = self[key] as? NSNumber { return value.stringValue }
        return self[key] as? String ?? ""
    }
}

func setting(_ name: String) -> String {
    (Bundle.main.object(forInfoDictionaryKey: name) as? String ?? "").clean
}

struct Expired: LocalizedError {
    var errorDescription: String? { "登录已过期，请重新登录" }
}

struct API {
    let token: String
    static let base = "https://api.example.invalid"
    static var version: String { setting("CFBundleShortVersionString") }

    static func form(_ fields: [String: String]) -> String {
        func encode(_ s: String) -> String {
            s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        }
        return fields.sorted { $0.key < $1.key }.map { encode($0.key) + "=" + encode($0.value) }.joined(separator: "&")
    }

    static func unwrap(_ data: Data) throws -> Any {
        guard let root = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Problem("服务器响应异常") }
        let msg = root.str("msg")
        if root.str("code") == "-1" || msg.localizedCaseInsensitiveContains("无效的 token") { throw Expired() }
        guard root.str("code") == "1" else { throw Problem(msg.isEmpty ? "请求失败" : msg) }
        if let inner = root["data"] as? JSON, let value = inner["data"] { return value }
        return root["data"] ?? JSON()
    }

    func call(_ path: String, _ query: [String: String] = [:], body: Data? = nil,
              type: String = "application/json", auth: String? = nil) async throws -> Any {
        let suffix = query.isEmpty ? "" : "?" + Self.form(query)
        guard let url = URL(string: Self.base + path + suffix) else { throw Problem("接口地址无效") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue(auth ?? token, forHTTPHeaderField: "token")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && auth == nil { throw Expired() }
        guard (200..<300).contains(code) else { throw Problem("请求失败 HTTP \(code)") }
        return try Self.unwrap(data)
    }

    func login(_ account: String, _ password: String) async throws -> JSON {
        let form = Self.form(["account": account, "password": password, "terminal": setting("Terminal")])
        guard let info = try await call("/adminapi/login/account", body: Data(form.utf8),
                                       type: "application/x-www-form-urlencoded") as? JSON,
              !info.str("token").isEmpty else { throw Problem("未返回登录凭证") }
        return info
    }

    func choices(_ level: Int, record: Record) async throws -> [Choice] {
        let paths = ["getBrandVSList", "getVsSubGroupList", "getVsMaintainItemList"]
        var params = [String: String]()
        if level > 0 { params["vs_id"] = record.vehicle?.id }
        if level > 1 { params["group_sn"] = record.group?.id }
        let rows = try await call("/adminapi/ccms/" + paths[level], params) as? [JSON] ?? []
        func parse(_ row: JSON) -> Choice {
            Choice(id: row.str("id"), name: row.str(["vs_code", "name", "item_name"][level]),
                   children: (row["children"] as? [JSON] ?? []).map(parse))
        }
        return rows.map(parse)
    }

    func upload(_ file: URL, rate: Double) async throws -> String {
        let key = setting("UploadKey")
        guard !key.isEmpty else { throw Problem("缺少图片上传配置") }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let digest = Insecure.MD5.hash(data: Data((key + df.string(from: Date())).utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        let boundary = UUID().uuidString
        var data = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file.lastPathComponent)\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        let original = try Data(contentsOf: file)
        if rate > 0, rate < 1, let compressed = UIImage(data: original)?.jpegData(compressionQuality: rate) {
            data.append(compressed)
        } else { data.append(original) }
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let result = try await call("/api/upload/step_image", body: data,
                                    type: "multipart/form-data; boundary=\(boundary)", auth: hash) as? JSON
        guard let uri = result?.str("uri"), !uri.isEmpty else { throw Problem("上传未返回图片地址") }
        return uri
    }

    func submit(_ record: Record) async throws -> String? {
        let fields = try record.submission()
        var query = fields
        query.removeValue(forKey: "step_json")
        query["app_version"] = Self.version
        let result = try await call("/adminapi/ccms/addContent", query,
                                    body: JSONSerialization.data(withJSONObject: fields)) as? JSON
        let id = result?.str("draft_id") ?? ""
        return id.isEmpty ? record.serverID : id
    }

    func detail(_ record: Record) async throws -> Record {
        guard let id = record.serverID else { return record }
        guard let row = try await call("/adminapi/ccms/getDraftDetail", ["draft_id": id]) as? JSON else {
            throw Problem("没有服务器详情")
        }
        return try Self.decodeDetail(row, for: record)
    }

    static func decodeDetail(_ row: JSON, for record: Record) throws -> Record {
        var rows = row["step_json"] as? [JSON]
        if rows == nil, let data = row["step_json"] as? String {
            rows = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [JSON]
        }
        guard let rows, !rows.isEmpty else { throw Problem("服务器没有步骤") }
        var output = record
        if !row.str("item_name").isEmpty { output.title = row.str("item_name") }
        let code = row.str("vs_code").clean
        let vehicleID = row.str("vs_id").clean
        if !code.isEmpty && !vehicleID.isEmpty {
            output.vehicle = Choice(id: vehicleID, name: code)
        } else if !code.isEmpty && code != record.vehicle?.name.clean {
            throw Problem("服务器车型缺少 ID")
        }
        if !row.str("group_sn").isEmpty { output.group = Choice(id: row.str("group_sn"), name: row.str("group_name")) }
        let originals = record.steps.flatMap(\.photos)
        output.steps = rows.map { step in
            let photos = (step["images"] as? [String] ?? []).map { url in
                originals.first { $0.remote == url } ?? Photo(remote: url)
            }
            return Step(text: step.str("step_name"), big: step.str("is_union") == "1",
                        seconds: Double(step.str("step_time")) ?? 0, photos: photos)
        }
        return output
    }
}