import AVFoundation
import CryptoKit
import SwiftUI

struct VoiceKeys {
    let app: String
    let key: String
    let secret: String

    init(_ config: JSON) {
        let local = setting("VoiceApp")
        let matched = (local.isEmpty || config.str("appid") == local)
            && !config.str("api_key").isEmpty && !config.str("api_secret").isEmpty
        app = local.isEmpty ? config.str("appid") : local
        key = matched ? config.str("api_key") : setting("VoiceKey")
        secret = matched ? config.str("api_secret") : setting("VoiceSecret")
    }

    func endpoint() throws -> URL {
        guard !app.isEmpty, !key.isEmpty, !secret.isEmpty else { throw Problem("讯飞听写配置不完整") }
        let host = "iat-api.xfyun.cn"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let date = df.string(from: Date())
        let original = "host: \(host)\ndate: \(date)\nGET /v2/iat HTTP/1.1"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(original.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        let auth = "api_key=\"\(key)\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(Data(mac).base64EncodedString())\""
        let query = API.form(["host": host, "date": date, "authorization": Data(auth.utf8).base64EncodedString()])
        guard let url = URL(string: "wss://\(host)/v2/iat?" + query) else { throw Problem("无法生成听写地址") }
        return url
    }

    func packet(_ status: Int, audio: Data) throws -> URLSessionWebSocketTask.Message {
        let frame: JSON = ["status": status, "format": "audio/L16;rate=16000",
                           "encoding": "raw", "audio": audio.base64EncodedString()]
        var object: JSON = ["data": frame]
        if status == 0 {
            object["common"] = ["app_id": app]
            object["business"] = ["language": "zh_cn", "domain": "iat", "accent": "mandarin",
                                  "vad_eos": 10000, "ptt": 1] as JSON
        }
        return .string(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }

    func send(_ stream: AsyncStream<Data>, to socket: URLSessionWebSocketTask) async throws {
        var pending = Data()
        var status = 0
        for await chunk in stream {
            pending.append(chunk)
            while pending.count >= 1280 {
                try Task.checkCancellation()
                try await socket.send(packet(status, audio: Data(pending.prefix(1280))))
                pending.removeFirst(1280)
                status = 1
                try await Task.sleep(nanoseconds: 40_000_000)
            }
        }
        if !pending.isEmpty {
            try await socket.send(packet(status, audio: pending))
            status = 1
        }
        guard status != 0 else { throw Problem("请按住话筒说话") }
        try await socket.send(packet(2, audio: Data()))
    }

    static func receive(_ socket: URLSessionWebSocketTask) async throws -> String {
        var parts = [Int: String]()
        while true {
            let bytes: Data
            switch try await socket.receive() {
            case .data(let data): bytes = data
            case .string(let str): bytes = Data(str.utf8)
            @unknown default: throw Problem("无法读取讯飞响应")
            }
            guard let root = try JSONSerialization.jsonObject(with: bytes) as? JSON,
                  root.str("code") == "0", let data = root["data"] as? JSON else {
                let response = (try? JSONSerialization.jsonObject(with: bytes)) as? JSON
                throw Problem("讯飞听写失败 \(response?.str("code") ?? "") \(response?.str("message") ?? "")")
            }
            if let result = data["result"] as? JSON, let words = result["ws"] as? [JSON] {
                let text = words.compactMap { ($0["cw"] as? [JSON])?.first?.str("w") }.joined()
                if !text.isEmpty { parts[Int(result.str("sn")) ?? parts.count] = text }
            }
            if data.str("status") == "2" {
                let text = parts.keys.sorted().compactMap { parts[$0] }.joined().clean
                guard !text.isEmpty else { throw Problem("未识别到语音，请重试") }
                return text
            }
        }
    }
}

private final class PCMSource {
    let engine = AVAudioEngine()
    var continuation: AsyncStream<Data>.Continuation?
    func begin() throws -> AsyncStream<Data> {
        let node = engine.inputNode
        let input = node.outputFormat(forBus: 0)
        guard input.sampleRate > 0, input.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output) else { throw Problem("麦克风不可用") }
        let stream = AsyncStream<Data> { sink in
            continuation = sink
            node.installTap(onBus: 0, bufferSize: 1024, format: input) { buffer, _ in
                let size = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / input.sampleRate)) + 16
                guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: size) else { return }
                var consumed = false
                var error: NSError?
                converter.convert(to: pcm, error: &error) { _, state in
                    if consumed { state.pointee = .noDataNow; return nil }
                    consumed = true
                    state.pointee = .haveData
                    return buffer
                }
                if error == nil, let channels = pcm.int16ChannelData, pcm.frameLength > 0 {
                    sink.yield(Data(bytes: channels[0], count: Int(pcm.frameLength) * 2))
                }
            }
        }
        try engine.start()
        return stream
    }

    func stop() {
        if let continuation {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            continuation.finish()
            self.continuation = nil
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

@MainActor
final class Dictation: ObservableObject {
    @Published var target: UUID?
    @Published var finishing = false
    private var source: PCMSource?
    private var socket: URLSessionWebSocketTask?
    private var timeout: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var completion: ((Result<String, Error>) -> Void)?

    func start(_ id: UUID, config: JSON, done: @escaping (Result<String, Error>) -> Void) {
        guard target == nil else { return }
        let session = AVAudioSession.sharedInstance()
        guard session.recordPermission == .granted else {
            session.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    done(.failure(Problem(granted ? "麦克风已开启，请再次按住说话" : "请在系统设置中允许麦克风访问")))
                }
            }
            return
        }
        target = id
        completion = done
        do {
            let keys = VoiceKeys(config)
            let ws = URLSession.shared.webSocketTask(with: try keys.endpoint())
            socket = ws
            let mic = PCMSource()
            source = mic
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let stream = try mic.begin()
            ws.resume()
            sender = Task {
                do { try await keys.send(stream, to: ws) }
                catch { if socket === ws { finish(.failure(error)) } }
            }
            Task {
                do {
                    let result = try await VoiceKeys.receive(ws)
                    if socket === ws { finish(.success(result)) }
                } catch { if socket === ws { finish(.failure(error)) } }
            }
            timeout = Task {
                try? await Task.sleep(nanoseconds: 55_000_000_000)
                if !Task.isCancelled { release() }
            }
        } catch { finish(.failure(error)) }
    }

    func release() {
        guard target != nil, !finishing else { return }
        finishing = true
        source?.stop()
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if !Task.isCancelled { finish(.failure(Problem("讯飞识别超时，请重试"))) }
        }
    }

    func finish(_ result: Result<String, Error>? = nil) {
        timeout?.cancel()
        sender?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        source?.stop()
        source = nil
        target = nil
        finishing = false
        let callback = completion
        completion = nil
        if let result { callback?(result) }
    }
}