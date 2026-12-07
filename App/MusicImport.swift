import AVFoundation
import MediaPlayer
import SwiftUI

enum MusicError: LocalizedError {
    case unreadable, protected, permission
    var errorDescription: String? {
        switch self {
        case .unreadable: return "无法读取这段音频，请选择可播放的本地音乐文件。"
        case .protected: return "此曲目受保护或尚未下载。请选择本地可导出的音乐，或从「文件」导入。"
        case .permission: return "访问音乐资料库需要你的授权，也可以直接从「文件」导入。"
        }
    }
}

struct ImportSource: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
}

enum MusicImport {
    static let limit = 28.0
    static func duration(_ url: URL) async throws -> Double {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: url)
        guard try await !asset.load(.hasProtectedContent) else { throw MusicError.protected }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw MusicError.unreadable }
        return duration
    }
    // Decode only the chosen passage. The completed PCM file remains available to AlarmKit offline.
    static func render(_ source: ImportSource, from start: Double) async throws -> Chime {
        let scoped = source.url.startAccessingSecurityScopedResource()
        defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: source.url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw MusicError.unreadable }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 44100),
                                       duration: CMTime(seconds: limit, preferredTimescale: 44100))
        guard reader.canAdd(output) else { throw MusicError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MusicError.unreadable }
        defer { reader.cancelReading() }
        let fm = FileManager.default, directory = Chime.soundsDirectory
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = "user-" + UUID().uuidString
        let temporary = directory.appending(path: "." + id + ".wav")
        defer { try? fm.removeItem(at: temporary) }
        var framesWritten = 0
        do {
            let file = try AVAudioFile(forWriting: temporary, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = CMSampleBufferGetDataBuffer(sample) else { throw MusicError.unreadable }
                let frames = min(CMBlockBufferGetDataLength(block) / 2, Int(limit * 44100) - framesWritten)
                guard frames > 0 else { break }
                guard let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(frames)),
                      let ptr = pcm.int16ChannelData?[0],
                      CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: frames * 2, destination: ptr) == noErr
                else { throw MusicError.unreadable }
                pcm.frameLength = UInt32(frames)
                try file.write(from: pcm)
                framesWritten += frames
            }
        }
        if reader.status == .failed { throw reader.error ?? MusicError.unreadable }
        guard framesWritten > 0 else { throw MusicError.unreadable }
        let filename = id + ".wav"
        try fm.moveItem(at: temporary, to: directory.appending(path: filename))
        return Chime(id: id, title: source.name, detail: "自选音乐 · " + String(format: "%.1f 秒", Double(framesWritten)/44100),
                     category: "我的音乐", original: nil, isrc: nil, filename: filename)
    }
}

struct DeviceMusicPicker: UIViewControllerRepresentable {
    let onResult: (Result<ImportSource, Error>?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onResult) }
    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.showsCloudItems = false
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: MPMediaPickerController, context: Context) {}
    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        let result: (Result<ImportSource, Error>?) -> Void
        init(_ result: @escaping (Result<ImportSource, Error>?) -> Void) { self.result = result }
        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) { result(nil) }
        func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems items: MPMediaItemCollection) {
            guard let item = items.items.first, !item.hasProtectedAsset, let url = item.assetURL else {
                result(.failure(MusicError.protected)); return
            }
            result(.success(.init(url: url, name: item.title ?? "自选音乐")))
        }
    }
}

struct ImportClipView: View {
    let source: ImportSource
    let saved: (Chime) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var duration = 0.0
    @State private var start = 0.0
    @State private var busy = false
    @State private var error: String?
    private func stamp(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("音乐") { Text(source.name) }
                if duration > 0 {
                    Section {
                        LabeledContent("响铃片段", value: stamp(start) + " – " + stamp(min(start + MusicImport.limit, duration)))
                        if duration > MusicImport.limit {
                            Slider(value: $start, in: 0...(duration - MusicImport.limit), step: min(1, duration - MusicImport.limit))
                                .accessibilityLabel("片段起点")
                        }
                    } footer: { Text("拖动起点选择喜欢的乐句，最多保留 28 秒。导入后可离线试听和响铃。") }
                } else if error == nil { ProgressView("读取音乐") }
                if busy { ProgressView("正在制作铃声") }
                if let error { Text(error).foregroundStyle(.secondary) }
            }.navigationTitle("选择响铃片段").navigationBarTitleDisplayMode(.inline)
             .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) { Button("导入") {
                    busy = true
                    Task {
                        do {
                            let result = try await MusicImport.render(source, from: start)
                            try Chime.register(result)
                            saved(result)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                        busy = false
                    }
                }.disabled(busy || duration == 0) }
             }
        }.interactiveDismissDisabled(busy)
         .task { do { duration = try await MusicImport.duration(source.url) } catch { self.error = error.localizedDescription } }
    }
}
