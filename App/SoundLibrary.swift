import SwiftUI
import MediaPlayer
import UniformTypeIdentifiers

private struct AudioFilePicker: UIViewControllerRepresentable {
    let result: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(result) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.audio], asCopy: false)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let result: (URL?) -> Void
        init(_ result: @escaping (URL?) -> Void) { self.result = result }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { result(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { result(nil) }
    }
}

private enum ImportPanel: Identifiable {
    case files, music, clip(ImportSource)
    var id: String {
        switch self {
        case .files: return "files"
        case .music: return "music"
        case .clip(let source): return source.id.uuidString
        }
    }
}

struct SoundLibrary: View {
    @Binding var selected: String?
    @ObservedObject var preview: Audition
    @State private var imported = Chime.imports
    @State private var panel: ImportPanel?
    @State private var pending: ImportSource?
    @State private var problem: String?
    @State private var search = ""

    private func choose(_ tone: Chime) {
        selected = tone.id
        if preview.current == tone.id || tone == .system { preview.stop() } else { preview.play(tone) }
    }
    private func row(_ tone: Chime) -> some View {
        let isSelected = (selected ?? "dawn") == tone.id
        return Button { choose(tone) } label: {
            HStack(spacing: 14) {
                if preview.current == tone.id && preview.preparing {
                    ProgressView().controlSize(.small).frame(width: 22)
                } else {
                    Image(systemName: preview.current == tone.id ? "speaker.wave.2.fill" : "music.note")
                        .foregroundStyle(Color.pine).frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(tone.title).foregroundStyle(.primary)
                    if !tone.detail.isEmpty { Text(tone.detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if isSelected { Image(systemName: "checkmark").foregroundStyle(Color.pine) }
            }.contentShape(Rectangle())
        }.accessibilityAddTraits(isSelected ? .isSelected : [])
         .accessibilityIdentifier("tone-" + tone.id)
         .accessibilityValue(preview.current == tone.id ? (preview.preparing ? "准备试听" : "正在试听") : "")
    }
    private func matching(_ music: [Chime]) -> [Chime] {
        music.filter { search.isEmpty || [$0.title, $0.detail, $0.original ?? "", $0.category].joined().localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        List {
            Section("自选音乐") {
                Button { preview.stop(); panel = .files } label: { Label("从「文件」选择", systemImage: "folder") }
                Button {
                    preview.stop()
                    Task {
                        let status = await withCheckedContinuation { continuation in
                            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
                        }
                        if status == .authorized { panel = .music } else { problem = MusicError.permission.localizedDescription }
                    }
                } label: { Label("从音乐资料库选择", systemImage: "music.note.list") }
                ForEach(matching(imported)) { row($0) }
            }
            if search.isEmpty { row(.system) }
            ForEach(Chime.categories, id: \.self) { category in
                let tracks = matching(Chime.bundled.filter { $0.category == category })
                if !tracks.isEmpty { Section(category) { ForEach(tracks) { row($0) } } }
            }
            if let message = preview.error { Text(message).font(.footnote) }
            NavigationLink("音乐来源与授权") {
                List {
                    Section {
                        Text("录音由 Kevin MacLeod（incompetech.com）提供，采用 Creative Commons 署名 4.0 国际许可。应用截取了原曲片段，调整了响度和淡入淡出。")
                        Link("查看 CC BY 4.0 许可", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                    }
                    Section("曲目原名与作者页面") {
                        ForEach(Chime.bundled) { tone in
                            if let isrc = tone.isrc, let url = URL(string: "https://incompetech.com/music/royalty-free/index.html?isrc=" + isrc) {
                                Link(destination: url) {
                                    VStack(alignment: .leading) { Text(tone.title); Text(tone.original ?? "").foregroundStyle(.secondary).font(.caption) }
                                }
                            }
                        }
                    }
                }.navigationTitle("音乐来源与授权")
            }
        }.navigationTitle("选择铃声")
         .searchable(text: $search, prompt: "搜索曲名、乐器或风格")
         .onDisappear { preview.stop() }
         .sheet(item: $panel, onDismiss: {
            if let source = pending { pending = nil; panel = .clip(source) }
         }) { active in
            switch active {
            case .files:
                AudioFilePicker { url in
                    if let url { pending = .init(url: url, name: url.deletingPathExtension().lastPathComponent) }
                    panel = nil
                }
            case .music:
                DeviceMusicPicker { result in
                    switch result {
                    case .success(let source): pending = source
                    case .failure(let error): problem = error.localizedDescription
                    case nil: break
                    }
                    panel = nil
                }
            case .clip(let source):
                ImportClipView(source: source) { tone in
                    imported = Chime.imports
                    search = ""
                    choose(tone)
                }
            }
         }
         .alert("无法选择音乐", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
             Button("好") { problem = nil }
         } message: { Text(problem ?? "") }
    }
}
