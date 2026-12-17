import SwiftUI
import AVFoundation

struct Editor: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var voice = Dictation()
    @State private var record: Record
    @State private var baseline: Record
    @State private var titleID = UUID()
    @State private var cameraID: UUID?
    @State private var choices = [Choice]()
    @State private var level = 0
    @State private var choosing = false
    @State private var resetting = false
    @State private var showHistory = false
    @State private var showSettings = false
    @State private var progress = ""
    @State private var submitted = false
    @State private var dirty = false
    @State private var savingImage = false
    @State private var loadedDetail = false
    @State private var submitting = false
    private let original: Record
    let detail: Bool
    let locked: Bool
    private let names = ["车型", "分组", "维修项"]

    init(_ initial: Record) {
        original = initial
        _record = State(initialValue: initial)
        _baseline = State(initialValue: initial)
        detail = initial.status != .draft
        locked = initial.status == .synced || initial.serverID != nil
    }

    private var busy: Bool { !progress.isEmpty || savingImage }

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        fields
                        HStack {
                            Text(detail ? "步骤详情" : "步骤记录").font(.headline)
                            Spacer()
                            Button("+ 手动添加步骤") { record.advance() }.font(.subheadline)
                        }
                        ForEach($record.steps) { $step in
                            let id = step.id
                            StepCard(step: $step, number: (record.steps.firstIndex { $0.id == id } ?? 0) + 1,
                                     folder: library.folder, active: voice.target == id,
                                     mic: mic(id), camera: { camera(id) }, attach: { attach($0, to: id) },
                                     fail: { library.report($0) }).id(id)
                        }
                        Color.clear.frame(height: 66).id("end")
                    }.padding(14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: record.steps.count) { old, new in
                    if new > old { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .disabled(busy)
            if busy {
                Color.black.opacity(0.22).ignoresSafeArea()
                VStack(spacing: 14) { ProgressView(); Text(savingImage ? "保存照片…" : progress) }.card()
            }
        }
        .bar(detail ? "拆卸项详情" : "拆装记录 - 第\(record.steps.count)步")
        .navigationBarBackButtonHidden(detail && busy)
        .toolbar {
            if !detail {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("重新录制", systemImage: "arrow.counterclockwise") { resetting = true }
                        Button("历史记录", systemImage: "clock.arrow.circlepath") { showHistory = true }
                        Button("设置", systemImage: "gearshape") { showSettings = true }
                    } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.white) }
                    .disabled(busy || voice.target != nil)
                }
            }
        }
        .navigationDestination(isPresented: $showHistory) { History() }
        .navigationDestination(isPresented: $showSettings) { SettingsView() }
        .confirmationDialog("清空当前草稿并重新录制？", isPresented: $resetting, titleVisibility: .visible) {
            Button("重新录制", role: .destructive) {
                do { try library.store(Record(vehicle: record.vehicle, group: record.group)); library.prune() }
                catch { library.report(error) }
            }
        }
        .sheet(isPresented: $choosing) {
            NavigationStack {
                ChoiceList(title: "选择" + names[level], choices: choices, selected: selected(level)?.id) { choice in
                    record.choose(choice, level: level)
                    choosing = false
                }.toolbar { Button("取消") { choosing = false } }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { cameraID != nil }, set: { if !$0 { cameraID = nil } })) {
            Camera { image in
                if let image, let id = cameraID { attach(image, to: id) }
                cameraID = nil
            }.ignoresSafeArea()
        }
        .task {
            if detail && !loadedDetail && !dirty && record.status == .synced && record.serverID != nil {
                progress = "读取服务器记录…"
                defer { progress = "" }
                do {
                    let latest = try await library.api.detail(record)
                    guard !Task.isCancelled, !dirty, record == original else { return }
                    loadedDetail = true
                    baseline = latest
                    record = latest
                } catch {
                    if error is Expired { library.report(error) }
                    else if !Task.isCancelled { library.message = "无法读取服务器详情，已显示本地记录" }
                }
            }
        }
        .onChange(of: record) { _, value in
            persist(value)
        }
        .onChange(of: phase) { _, value in if value == .background { voice.finish() } }
        .onDisappear { voice.finish() }
    }

    private func persist(_ value: Record) {
        guard !library.login.token.isEmpty, !submitted, !submitting else { return }
        if !detail && library.archive.draft.id != value.id { return }
        if detail && value == baseline && !dirty { return }
        let copy = detail ? value.detailSnapshot(original: original, baseline: baseline) : value
        do {
            try library.store(copy)
            dirty = value != baseline
        } catch { library.report(error) }
    }

    private func selected(_ index: Int) -> Choice? {
        [record.vehicle, record.group, record.item][index]
    }

    private var fields: some View {
        VStack(spacing: 10) {
            ForEach(0..<(locked ? 2 : 3), id: \.self) { index in
                HStack {
                    Text("选择" + names[index] + ":").frame(width: 90, alignment: .leading)
                    Button { Task { await pick(index) } } label: {
                        HStack {
                            Text(selected(index)?.name ?? ("请选择" + names[index]))
                                .foregroundStyle(selected(index) == nil ? Color.secondary : Color.primary)
                            Spacer()
                            Image(systemName: locked ? "lock.fill" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                        }.card()
                    }.disabled(locked)
                }
            }
            HStack {
                mic(titleID).frame(width: 90)
                TextField("语音录入或输入拆卸步骤名称", text: $record.title, axis: .vertical).card()
            }
            if detail {
                HStack {
                    Text(record != baseline ? Status.pending.rawValue : record.status.rawValue)
                    Spacer()
                    Text(record.modified.formatted(date: .numeric, time: .shortened))
                }.foregroundStyle(.secondary)
            }
        }.font(.subheadline)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(detail ? "提交" : "全部提交") { Task { await submit() } }
                .buttonStyle(ActionStyle(color: .brand)).disabled(voice.target != nil)
            Button("停止计时") { record.stop() }.buttonStyle(ActionStyle(color: .danger))
            Button(record.paused == nil ? "暂停计时" : "恢复计时") { record.toggle() }
                .buttonStyle(ActionStyle(color: .amber))
        }.padding(12).background(.white)
            .overlay(alignment: .topLeading) {
                HStack {
                    if let id = record.steps.last?.id { mic(id, large: true) }
                    if voice.target != nil {
                        Text(voice.finishing ? "识别中…" : "正在录音中…").foregroundStyle(.white)
                            .padding(9).background(Color.danger, in: Capsule())
                    }
                }.padding(.leading, 16).offset(y: -72)
            }
    }

    private func mic(_ id: UUID, large: Bool = false) -> HoldMic {
        HoldMic(large: large, active: voice.target == id) {
            voice.start(id, config: library.config) { result in
                switch result {
                case .failure(let error): library.report(error)
                case .success(let text):
                    if id == titleID {
                        record.title = (record.title + " " + text).clean
                    } else if let i = record.steps.firstIndex(where: { $0.id == id }) {
                        let content = text.replacingOccurrences(of: "拍照", with: "")
                        record.steps[i].text = (record.steps[i].text + " " + content).clean
                        if i == record.steps.count - 1 { record.advance() }
                        if text.contains("拍照") { camera(id) }
                    }
                }
            }
        } release: {
            if voice.target == id { voice.release() }
        }
    }

    private func camera(_ id: UUID) {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            library.message = "相机不可用，请从相册选择图片"; return
        }
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { cameraID = id }
            else { library.message = "请在系统设置中允许相机访问" }
        }
    }

    private func attach(_ image: UIImage, to id: UUID) {
        let file = UUID().uuidString + ".jpg"
        let url = library.folder.appending(path: file)
        savingImage = true
        Task {
            defer { savingImage = false }
            do {
                try await Task.detached {
                    guard let data = image.jpegData(compressionQuality: 0.96) else { throw Problem("图片编码失败") }
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                }.value
                guard url.deletingLastPathComponent().standardizedFileURL.path == library.folder.standardizedFileURL.path else { return }
                if let i = record.steps.firstIndex(where: { $0.id == id }) {
                    record.steps[i].photos.append(Photo(file: file))
                    persist(record)
                }
            } catch { library.report(error) }
        }
    }

    private func pick(_ index: Int) async {
        guard !busy, voice.target == nil else { return }
        if index > 0 && record.vehicle == nil { library.message = "请先选择车型"; return }
        if index == 2 && record.group == nil { library.message = "请先选择分组"; return }
        progress = "加载" + names[index] + "…"
        defer { progress = "" }
        do {
            choices = try await library.api.choices(index, record: record)
            guard !choices.isEmpty else { throw Problem("暂无可选" + names[index]) }
            level = index
            choosing = true
        } catch { library.report(error) }
    }

    private func submit() async {
        guard !busy, voice.target == nil else { return }
        do { _ = try record.validated() } catch { library.report(error); return }
        // Submission owns its full snapshot, including incremental upload progress.
        submitting = true
        defer { submitting = false }
        record.stop()
        record.modified = Date()
        progress = "保存记录…"
        defer { progress = "" }
        let api = library.api
        var savedOnServer = false
        do {
            var copy = record
            if detail { copy.status = .pending }
            try library.store(copy)
            let photos = record.steps.flatMap(\.photos).filter { $0.remote == nil }
            let rate = Double(library.config.str("compress_rate")) ?? 0
            var count = 0
            for i in record.steps.indices {
                for j in record.steps[i].photos.indices {
                    let photo = record.steps[i].photos[j]
                    if photo.remote != nil { continue }
                    guard let name = photo.file else { throw Problem("找不到原始照片") }
                    count += 1
                    progress = "上传图片 \(count) / \(photos.count)"
                    let remote = try await api.upload(library.folder.appending(path: name), rate: rate)
                    guard api.token == library.login.token else { return }
                    record.steps[i].photos[j].remote = remote
                    copy.steps = record.steps
                    try library.store(copy)
                }
            }
            progress = "正在提交数据…"
            let id = try await api.submit(record)
            guard api.token == library.login.token else { return }
            savedOnServer = true
            submitted = true
            copy.steps = try record.validated()
            copy.serverID = id
            copy.status = .synced
            try library.store(copy)
            library.prune()
            if detail { dismiss() }
            library.message = "提交成功"
        } catch {
            guard api.token == library.login.token else { return }
            if savedOnServer {
                library.message = "服务器提交成功，本地写入失败，请勿重复提交"
                return
            }
            var failed = record
            failed.status = .pending
            do {
                try library.store(failed)
                submitted = true
                if detail { dismiss() }
                if error is Expired { library.report(error) }
                else { library.message = "提交失败，已保存到历史记录，可重新提交。\n" + error.localizedDescription }
            } catch { library.report(error) }
        }
    }
}