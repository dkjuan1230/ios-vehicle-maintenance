import XCTest
@testable import AutoStep

final class AutoStepTests: XCTestCase {
    let vehicle = Choice(id: "10", name: "C37TB")

    func testTimer() {
        var record = Record()
        let start = Date(timeIntervalSince1970: 0)
        record.advance(start)
        record.toggle(start.addingTimeInterval(7))
        XCTAssertEqual(record.steps[0].seconds, 7)
        record.toggle(start.addingTimeInterval(90))
        record.advance(start.addingTimeInterval(95))
        XCTAssertEqual(record.steps[0].seconds, 12)
        XCTAssertEqual(record.timing, 1)
        XCTAssertEqual(clockText(125), "02:05")
    }

    func testSubmission() throws {
        var record = Record(vehicle: vehicle, title: "拆灯")
        record.steps[0] = Step(text: "拔插头", big: true, seconds: 3.7, photos: [Photo(remote: "https://example.com/a.jpg")])
        record.steps.append(Step())
        record.choose(Choice(id: "7", name: "灯组"), level: 1)
        record.choose(Choice(id: "9", name: "拆灯"), level: 2)
        let data = try record.submission()
        XCTAssertEqual(data["draft_id"], "9")
        XCTAssertEqual(data["group_sn"], "7")
        let bytes = Data(try XCTUnwrap(data["step_json"]).utf8)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [JSON])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.str("is_union"), "1")
        XCTAssertEqual(rows.first?.str("step_time"), "3")
        XCTAssertEqual(rows.first?.str("seq"), "1")
        record.serverID = "120"
        XCTAssertEqual(try record.submission()["draft_id"], "120")
        record.choose(Choice(id: "11", name: "C"), level: 0)
        XCTAssertNil(record.item)
        XCTAssertNil(record.group)
    }

    func testEmptyStepsAndPhotos() throws {
        var record = Record(vehicle: vehicle, title: "拆灯")
        XCTAssertThrowsError(try record.validated())
        record.steps.append(Step(text: "测试"))
        XCTAssertThrowsError(try record.validated())
        record.steps[0].text = "检查"
        record.steps.append(Step(photos: [Photo(file: "test.jpg")]))
        XCTAssertThrowsError(try record.validated())
        record.steps[2].text = "照片"
        XCTAssertThrowsError(try record.submission())
    }

    func testResumeAndArchive() throws {
        let photos = [Photo(file: "first.jpg", remote: "https://example.com/1"), Photo(file: "second.jpg")]
        let record = Record(vehicle: vehicle, title: "测试", steps: [Step(text: "检查", photos: photos)])
        let saved = try JSONEncoder().encode(Archive(draft: record))
        let loaded = try JSONDecoder().decode(Archive.self, from: saved)
        XCTAssertEqual(loaded.draft, record)
        var restored = loaded.draft
        restored.steps[0].photos[1].remote = "https://example.com/2"
        XCTAssertEqual(try restored.submission()["vs_id"], vehicle.id)
        restored.vehicle?.id = " "
        XCTAssertThrowsError(try restored.validated())
        XCTAssertEqual(loaded.draft.steps.flatMap(\.photos).filter { $0.remote == nil }.count, 1)
    }

    func testDetailAutosavePreservesLocalFieldsAndUndo() throws {
        let local = Record(vehicle: vehicle, group: Choice(id: "A", name: "本地组"), title: "本地",
                           steps: [Step(text: "本地步骤", photos: [Photo(file: "local.jpg")])],
                           status: .synced, serverID: "123")
        let row: JSON = ["vs_code": vehicle.name, "item_name": "服务器", "group_sn": "B",
                         "step_json": [["step_name": "步骤一"], ["step_name": "步骤二"]]]
        let server = try API.decodeDetail(row, for: local)
        XCTAssertEqual(try server.submission()["vs_id"], vehicle.id)
        var edited = server
        func snapshot() -> Record { edited.detailSnapshot(original: local, baseline: server) }
        XCTAssertEqual(snapshot(), local)
        edited.title = "新标题"
        var expected = local
        expected.title = edited.title
        expected.status = .pending
        XCTAssertEqual(snapshot(), expected)
        edited.title = server.title
        XCTAssertEqual(snapshot(), local)
        edited.steps[0].text = "修改步骤"
        expected.title = local.title
        expected.steps = edited.steps
        XCTAssertEqual(snapshot(), expected)
        edited.steps = server.steps
        XCTAssertEqual(snapshot(), local)

        var mismatch = row
        mismatch["vs_code"] = "其他车型"
        XCTAssertThrowsError(try API.decodeDetail(mismatch, for: local))
        XCTAssertThrowsError(try API.decodeDetail(["step_json": []], for: local))
    }

    func testPendingDetailKeepsSelectionChanges() {
        let local = Record(vehicle: vehicle, status: .pending)
        var edited = local
        edited.choose(Choice(id: "11", name: "其他车型"), level: 0)
        XCTAssertEqual(edited.detailSnapshot(original: local, baseline: local), edited)
    }

    func testResponseAndEncoding() throws {
        let data = Data(#"{"code":1,"data":{"code":0,"data":{"draft_id":123}}}"#.utf8)
        XCTAssertEqual((try API.unwrap(data) as? JSON)?.str("draft_id"), "123")
        XCTAssertThrowsError(try API.unwrap(Data(#"{"code":0,"msg":"无效的 token","data":[]}"#.utf8))) {
            XCTAssertTrue($0 is Expired)
        }
        XCTAssertEqual(API.form(["a": "+&="]), "a=%2B%26%3D")
    }
}