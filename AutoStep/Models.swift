import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct Choice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var children: [Choice] = []
    var leaf: Choice { Choice(id: id, name: name) }
}

struct Photo: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String?
    var remote: String?
}

struct Step: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var big = false
    var seconds: TimeInterval = 0
    var started: Date?
    var photos: [Photo] = []

    func elapsed(_ date: Date = Date()) -> TimeInterval {
        seconds + max(0, started.map { date.timeIntervalSince($0) } ?? 0)
    }

    mutating func stop(_ date: Date = Date()) {
        seconds = elapsed(date)
        started = nil
    }
}

enum Status: String, Codable {
    case draft = "草稿", pending = "未同步", synced = "已同步"
}

struct Record: Identifiable, Codable, Equatable {
    var id = UUID()
    var vehicle: Choice?
    var group: Choice?
    var item: Choice?
    var title = ""
    var steps = [Step()]
    var paused: UUID?
    var status = Status.draft
    var modified = Date()
    var serverID: String?
    var timing: Int? { steps.firstIndex { $0.started != nil } }
    var hasContent: Bool {
        !title.clean.isEmpty || steps.contains { !$0.text.clean.isEmpty || !$0.photos.isEmpty }
    }

    mutating func choose(_ choice: Choice, level: Int) {
        switch level {
        case 0:
            if vehicle != choice.leaf {
                vehicle = choice.leaf
                group = nil
                item = nil
            }
        case 1:
            if group != choice.leaf { item = nil }
            group = choice.leaf
        default:
            item = choice.leaf
            title = choice.name
        }
    }

    mutating func stop(_ date: Date = Date()) {
        if let i = timing { steps[i].stop(date) }
        paused = nil
    }

    mutating func toggle(_ date: Date = Date()) {
        if let i = timing {
            paused = steps[i].id
            steps[i].stop(date)
        } else if let i = steps.firstIndex(where: { $0.id == paused }) {
            steps[i].started = date
            paused = nil
        }
    }

    mutating func advance(_ date: Date = Date()) {
        stop(date)
        if !steps.isEmpty { steps[steps.count - 1].started = date }
        steps.append(Step())
    }

    // Server detail is a display snapshot. Keep untouched fields from the local archive.
    func detailSnapshot(original: Record, baseline: Record) -> Record {
        if self == baseline { return original }
        var copy = self
        if original.status == .synced && original.serverID != nil {
            copy = original
            if title != baseline.title { copy.title = title }
            if steps != baseline.steps || paused != baseline.paused {
                copy.steps = steps
                copy.paused = paused
            }
        }
        copy.status = .pending
        return copy
    }

    func validated() throws -> [Step] {
        guard let vehicle, !vehicle.id.clean.isEmpty else { throw Problem("请先选择车型") }
        guard !title.clean.isEmpty else { throw Problem("拆卸项名称不可为空") }
        var result = steps
        if let last = result.last, last.text.clean.isEmpty, last.photos.isEmpty { result.removeLast() }
        guard !result.isEmpty else { throw Problem("请至少录制一条步骤内容") }
        for (index, step) in result.enumerated() where step.text.clean.isEmpty {
            throw Problem("第 \(index + 1) 步缺少步骤内容，请语音输入或手动填写")
        }
        return result
    }

    func submission() throws -> [String: String] {
        let rows: [JSON] = try validated().enumerated().map { index, step in
            let images = step.photos.compactMap(\.remote)
            guard images.count == step.photos.count else { throw Problem("仍有照片未上传") }
            return ["seq": index + 1, "step_name": step.text.clean,
                    "is_union": step.big ? 1 : 0, "step_time": max(1, Int(step.seconds)),
                    "images": images]
        }
        let data = try JSONSerialization.data(withJSONObject: rows)
        var fields = ["vs_id": vehicle?.id ?? "", "item_name": title.clean,
                      "module_type": "maintain", "draft_id": serverID ?? item?.id ?? "0",
                      "step_json": String(decoding: data, as: UTF8.self)]
        fields["group_sn"] = group?.id
        return fields
    }
}

func clockText(_ seconds: TimeInterval) -> String {
    let value = max(0, Int(seconds))
    return String(format: "%02d:%02d", value / 60, value % 60)
}