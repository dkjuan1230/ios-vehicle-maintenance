import SwiftUI

@main
struct AutoStepApp: App {
    @StateObject private var library = Library()
    init() {
        UINavigationBar.appearance().tintColor = .white
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if library.login.token.isEmpty {
                    Login()
                } else if library.blocked {
                    ContentUnavailableView {
                        Label("无法打开本地数据", systemImage: "externaldrive.badge.exclamationmark")
                    } description: { Text("已停止写入，避免覆盖原有记录。") } actions: { Button("重新读取") { library.load() } }
                } else {
                    NavigationStack {
                        Editor(library.archive.draft).id(library.archive.draft.id)
                    }
                    .task(id: library.login.token) { await library.prepare() }
                }
            }
            .environmentObject(library).preferredColorScheme(.light).tint(Color.brand)
            .alert("拆装记录", isPresented: Binding(get: { !library.message.isEmpty },
                                                set: { if !$0 { library.message = "" } })) {
                Button("确定") { library.message = "" }
            } message: { Text(library.message) }
            .overlay {
                if let info = library.update { UpdateNotice(info: info).environmentObject(library) }
            }
        }
    }
}

struct Login: View {
    @EnvironmentObject var library: Library
    @State private var account = ""
    @State private var password = ""
    @State private var visible = false
    @State private var busy = false
    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            VStack(spacing: 22) {
                Text("德和顺天").font(.system(size: 32, weight: .bold)).foregroundStyle(Color.brand).padding(.bottom, 20)
                VStack(spacing: 18) {
                    HStack {
                        Image(systemName: "person.fill").foregroundStyle(Color.brand)
                        TextField("用户名", text: $account).textContentType(.username).textInputAutocapitalization(.never)
                    }
                    Divider()
                    HStack {
                        Image(systemName: "lock.fill").foregroundStyle(Color.brand)
                        Group {
                            if visible { TextField("密码", text: $password) }
                            else { SecureField("密码", text: $password) }
                        }.textContentType(.password).textInputAutocapitalization(.never)
                        Button { visible.toggle() } label: { Image(systemName: visible ? "eye.slash" : "eye") }
                    }
                }.autocorrectionDisabled().padding(10).card()
                Button { Task { await signIn() } } label: {
                    if busy { ProgressView().tint(.white) } else { Text("登录") }
                }.buttonStyle(ActionStyle(color: .brand))
            }.padding(28).disabled(busy)
        }.onAppear {
            account = library.login.account
            password = library.login.password
        }
    }
    private func signIn() async {
        guard !account.clean.isEmpty, !password.isEmpty else { library.message = "请输入用户名和密码"; return }
        busy = true
        defer { busy = false }
        do {
            let info = try await library.api.login(account.clean, password)
            let credentials = Credentials(account: account.clean, password: password,
                                          name: info.str("name"), token: info.str("token"))
            try credentials.save()
            library.login = credentials
            library.load()
        } catch { library.report(error) }
    }
}

struct History: View {
    @EnvironmentObject var library: Library
    @State private var deleting: UUID?
    @State private var opened: Record?
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(library.archive.history) { row in
                    HStack {
                        Button { opened = row } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(row.title).font(.headline).foregroundStyle(.primary)
                                    Spacer()
                                    Text(row.status.rawValue).font(.caption.bold())
                                        .foregroundStyle(row.status == .synced ? Color.leaf : Color.amber)
                                }
                                Text("\(row.vehicle?.name ?? "")  ·  \(row.steps.count) 步")
                                Text(row.modified.formatted(date: .numeric, time: .standard))
                            }.font(.subheadline).foregroundStyle(.secondary).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { deleting = row.id } label: {
                            Image(systemName: "trash").foregroundStyle(Color.danger).padding(8)
                        }
                    }.card()
                }
            }.padding()
        }.background(Color.paper).bar("历史记录")
            .overlay { if library.archive.history.isEmpty { ContentUnavailableView("暂无拆卸记录", systemImage: "tray") } }
            .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                if let opened { Editor(opened) }
            }
            .alert("删除这条本地记录及其照片？", isPresented: Binding(get: { deleting != nil },
                                                          set: { if !$0 { deleting = nil } })) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { if let deleting { library.delete(deleting) } }
            }
    }
}

struct SettingsView: View {
    @EnvironmentObject var library: Library
    @State private var clearing = false
    @State private var loggingOut = false
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("退出登录")
                        Text("登录用户：" + (library.login.name.isEmpty ? library.login.account : library.login.name))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("退出") { loggingOut = true }.tint(Color.danger)
                }.card()
                HStack {
                    Text("清除所有数据")
                    Spacer()
                    Button("清除") { clearing = true }.tint(Color.danger)
                }.card()
                HStack {
                    VStack(alignment: .leading) {
                        Text("检查更新")
                        Text("v" + API.version).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("检查") { Task { await library.checkVersion(manual: true) } }
                }.card()
            }.padding().buttonStyle(.bordered)
        }.background(Color.paper).bar("设置")
            .alert("确定退出登录？", isPresented: $loggingOut) {
                Button("取消", role: .cancel) {}
                Button("退出", role: .destructive) { library.logout() }
            }
            .alert("清除本账号在本机的所有记录和照片？未同步内容将无法恢复。", isPresented: $clearing) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { library.delete(nil) }
            }
    }
}

struct UpdateNotice: View {
    @EnvironmentObject var library: Library
    let info: JSON
    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("发现新版本 " + info.str("version")).font(.headline)
                Text(info.str("content"))
                if let url = URL(string: info.str("download_url")) {
                    Link("立即更新", destination: url).buttonStyle(.borderedProminent)
                }
                if info.str("is_force_update") != "1" { Button("稍后再说") { library.update = nil } }
            }.card().padding(26)
        }
    }
}