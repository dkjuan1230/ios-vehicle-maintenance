import SwiftUI
import PhotosUI
import ImageIO

extension Color {
    static let brand = Color(red: 0, green: 122/255, blue: 1)
    static let paper = Color(white: 245/255)
    static let leaf = Color(red: 82/255, green: 196/255, blue: 26/255)
    static let danger = Color(red: 1, green: 77/255, blue: 79/255)
    static let amber = Color(red: 250/255, green: 173/255, blue: 20/255)
}

extension View {
    func card() -> some View {
        padding(12).background(.white, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
    }
    func bar(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.brand, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct ActionStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.72)
            .frame(maxWidth: .infinity, minHeight: 45).foregroundStyle(.white)
            .background(color.opacity(configuration.isPressed ? 0.65 : 1), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct HoldMic: View {
    let large: Bool
    let active: Bool
    let press: () -> Void
    let release: () -> Void
    @GestureState private var held = false
    var body: some View {
        Image(systemName: "mic.fill").font(large ? .title : .title3)
            .foregroundStyle(large ? Color.white : active ? Color.danger : Color.brand)
            .frame(width: large ? 60 : 42, height: large ? 60 : 42)
            .background(large ? (active ? Color.danger : Color.leaf) : Color.clear, in: Circle())
            .shadow(color: .black.opacity(large ? 0.18 : 0), radius: 4, y: 3)
            .contentShape(Rectangle()).accessibilityLabel("按住说话")
            .gesture(DragGesture(minimumDistance: 0).updating($held) { _, state, _ in state = true })
            .onChange(of: held) { _, down in if down { press() } else { release() } }
    }
}

struct ChoiceList: View {
    let title: String
    let choices: [Choice]
    let selected: String?
    let choose: (Choice) -> Void
    @State private var search = ""
    var body: some View {
        List(choices.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { option in
            if option.children.isEmpty {
                Button { choose(option) } label: {
                    HStack {
                        Text(option.name).foregroundStyle(.primary)
                        Spacer()
                        if option.id == selected { Image(systemName: "checkmark") }
                    }
                }
            } else {
                NavigationLink(option.name) {
                    ChoiceList(title: option.name, choices: option.children, selected: selected, choose: choose)
                }
            }
        }
        .searchable(text: $search, prompt: "搜索")
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

struct Camera: UIViewControllerRepresentable {
    let receive: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(receive) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let receive: (UIImage?) -> Void
        init(_ receive: @escaping (UIImage?) -> Void) { self.receive = receive }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { receive(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            receive(info[.originalImage] as? UIImage)
        }
    }
}

struct Picture: View {
    let photo: Photo
    let folder: URL
    var full = false
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable() }
            else if let remote = photo.remote, let url = URL(string: remote) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable()
                    case .failure: Image(systemName: "photo.badge.exclamationmark")
                    default: ProgressView()
                    }
                }
            } else { Image(systemName: "photo") }
        }
        .task(id: photo.id) {
            guard let name = photo.file else { return }
            let url = folder.appending(path: name)
            let size = full ? 4096 : 240
            image = await Task.detached {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as UIImage? }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceThumbnailMaxPixelSize: size]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
            }.value
        }
    }
}

struct TimeEditor: View {
    let save: (Int) -> Void
    @State var minutes: Int
    @State var seconds: Int
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    Picker("分", selection: $minutes) {
                        ForEach(0..<max(181, minutes + 1), id: \.self) { Text("\($0) 分") }
                    }
                    Picker("秒", selection: $seconds) {
                        ForEach(0..<60, id: \.self) { Text("\($0) 秒") }
                    }
                }.pickerStyle(.wheel)
                HStack {
                    ForEach([1, 3, 5, 10], id: \.self) { value in
                        Button("\(value) 分钟") { minutes = value; seconds = 0 }.buttonStyle(.bordered)
                    }
                }
            }.navigationTitle("编辑时间").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("确定") { save(minutes * 60 + seconds); dismiss() } }
                }
        }.presentationDetents([.height(370)])
    }
}

struct StepCard: View {
    @Binding var step: Step
    let number: Int
    let folder: URL
    let active: Bool
    let mic: HoldMic
    let camera: () -> Void
    let attach: (UIImage) -> Void
    let fail: (Error) -> Void
    @State private var selection: PhotosPickerItem?
    @State private var preview: Photo?
    @State private var editing = false
    @State private var expanded = false
    @State private var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("\(number)" + (step.big ? "U" : "")).font(.subheadline.bold()).foregroundStyle(.white)
                    .frame(minWidth: 32, minHeight: 32).background(step.big ? Color.danger : Color.brand, in: Circle())
                    .onLongPressGesture { step.big.toggle() }.accessibilityHint("长按切换大步骤")
                Button(action: camera) { Image(systemName: "camera.fill").frame(width: 38, height: 42) }
                PhotosPicker(selection: $selection, matching: .images) {
                    Image(systemName: "photo.fill").frame(width: 38, height: 42)
                }
                Spacer()
                mic
                Button { editing = true } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(clockText(step.elapsed(context.date))).monospacedDigit().font(.subheadline.bold())
                            .padding(7).background(Color.paper, in: Capsule())
                            .foregroundStyle(step.started == nil ? Color.secondary : Color.danger)
                    }
                }
            }
            if !step.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(step.photos) { photo in
                            Picture(photo: photo, folder: folder).scaledToFill().frame(width: 78, height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                                .onTapGesture { scale = 1; preview = photo }
                                .overlay(alignment: .topTrailing) {
                                    Button { step.photos.removeAll { $0.id == photo.id } } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white, Color.danger).padding(3)
                                    }
                                }
                        }
                    }
                }
            }
            HStack {
                TextField("点击语音按钮或手动输入", text: $step.text, axis: .vertical)
                    .lineLimit(1...(expanded ? 30 : 3))
                Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
            }.font(.subheadline).padding(10).background(Color(white: 0.975), in: RoundedRectangle(cornerRadius: 6))
        }
        .card().overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Color.danger : Color.clear, lineWidth: 2))
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task {
                defer { selection = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data)
                    else { throw Problem("无法打开所选图片") }
                    attach(image)
                } catch { fail(error) }
            }
        }
        .sheet(isPresented: $editing) {
            let value = Int(step.elapsed())
            TimeEditor(save: { value in
                step.seconds = Double(value)
                if step.started != nil { step.started = Date() }
            }, minutes: value / 60, seconds: value % 60)
        }
        .fullScreenCover(item: $preview) { photo in
            ZStack {
                Color.black.ignoresSafeArea()
                Picture(photo: photo, folder: folder, full: true).scaledToFit().scaleEffect(scale)
                    .gesture(MagnifyGesture().onChanged { scale = min(4, max(1, $0.magnification)) })
                    .onTapGesture { preview = nil }
                VStack {
                    HStack {
                        Button("关闭") { preview = nil }
                        Spacer()
                        Button("删除图片", role: .destructive) {
                            step.photos.removeAll { $0.id == photo.id }
                            preview = nil
                        }
                    }.padding()
                    Spacer()
                }
            }.tint(.white)
        }
    }
}