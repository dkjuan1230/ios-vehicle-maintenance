import SwiftUI
import CryptoKit
import Security

struct Credentials: Codable {
    var account = ""
    var password = ""
    var name = ""
    var token = ""

    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "AutoStep",
         kSecAttrAccount as String: "login"]
    }

    static func read() -> Credentials {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Credentials() }
        return value
    }

    func save() throws {
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var code = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if code == errSecItemNotFound {
            code = SecItemAdd(Self.query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        if code != errSecSuccess { throw Problem("无法写入钥匙串 \(code)") }
    }
}

struct Archive: Codable {
    var draft = Record()
    var history: [Record] = []
}

@MainActor
final class Library: ObservableObject {
    @Published var login = Credentials.read()
    @Published var archive = Archive()
    @Published var message = ""
    @Published var config = JSON()
    @Published var update: JSON?
    @Published var blocked = false
    var api: API { API(token: login.token) }
    var folder: URL {
        let name = SHA256.hash(data: Data(login.account.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
    }
    var index: URL { folder.appending(path: "records.json") }

    init() {
        if !login.token.isEmpty { load() }
    }

    func load() {
        blocked = false
        archive = Archive()
        config = [:]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: index.path) {
                archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: index))
            }
        } catch {
            blocked = true
            message = "读取记录失败，已停止写入以保护原数据。\(error.localizedDescription)"
        }
    }

    func write() throws {
        guard !blocked else { throw Problem("本地记录不可写") }
        try JSONEncoder().encode(archive).write(to: index, options: [.atomic, .completeFileProtection])
    }

    func store(_ record: Record) throws {
        let previous = archive
        if record.status == .draft {
            archive.draft = record
        } else {
            archive.history.removeAll { $0.id == record.id }
            archive.history.insert(record, at: 0)
            if archive.draft.id == record.id { archive.draft = Record(vehicle: record.vehicle, group: record.group) }
        }
        do { try write() } catch { archive = previous; throw error }
    }

    func prune() {
        let names = Set(([archive.draft] + archive.history).flatMap(\.steps).flatMap(\.photos).compactMap(\.file))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "jpg" && !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func delete(_ id: UUID?) {
        let before = archive
        if let id { archive.history.removeAll { $0.id == id } }
        else { archive = Archive() }
        do { try write(); prune() }
        catch { archive = before; message = error.localizedDescription }
    }

    func logout(remote: Bool = true) {
        let previous = api
        login.token = ""
        do { try login.save() } catch { message = error.localizedDescription }
        if remote { Task { _ = try? await previous.call("/adminapi/login/logout", body: Data()) } }
        config = [:]
        update = nil
        archive = Archive()
    }

    func report(_ error: Error) {
        if error is Expired { logout(remote: false) }
        message = error.localizedDescription
    }

    func prepare() async {
        let token = login.token
        do {
            let response = try await api.call("/adminapi/ccms/getVoiceConfig") as? JSON
            guard token == login.token else { return }
            config = response ?? [:]
        } catch {
            guard !Task.isCancelled, token == login.token else { return }
            if error is Expired { report(error); return }
        }
        await checkVersion(manual: false)
    }

    func checkVersion(manual: Bool) async {
        let sessionToken = login.token
        let id = setting("VersionID")
        guard !id.isEmpty else {
            if manual { message = "尚未配置 iOS 更新渠道。当前版本 v\(API.version)" }
            return
        }
        do {
            let data = try await api.call("/adminapi/version.version/getVersion", ["app_id": id]) as? JSON
            guard sessionToken == login.token else { return }
            if let info = data?["version"] as? JSON, info.str("is_publish") == "1",
               info.str("version").compare(API.version, options: .numeric) == .orderedDescending,
               let url = URL(string: info.str("download_url")), url.scheme == "https", url.pathExtension.lowercased() != "apk" {
                update = info
            } else if manual { message = "没有可用的 iOS 更新" }
        } catch { if manual || error is Expired { report(error) } }
    }
}