import ActivityKit
import AVFoundation
import SwiftUI

struct Chime: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let category: String
    let original: String?
    let isrc: String?
    let filename: String

    static let categories = ["轻柔晨光", "原声与民谣", "爵士与拉丁", "轻快出发"]
    static let bundled: [Self] = {
        guard let url = Bundle.main.url(forResource: "tone-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }()
    static let system = Self(id: "system", title: "系统闹铃", detail: "", category: "", original: nil, isrc: nil, filename: "")
    static var imports: [Self] {
        guard let data = UserDefaults.standard.data(forKey: "zhishi.importedMusic") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
    static let soundsDirectory = URL.libraryDirectory.appending(path: "Sounds", directoryHint: .isDirectory)
    var url: URL? {
        if self == .system { return nil }
        if isrc != nil { return Bundle.main.url(forResource: filename, withExtension: nil) }
        return Self.soundsDirectory.appending(path: filename)
    }
    static func selected(_ id: String?) -> Self {
        if id == system.id { return .system }
        let key = id ?? "dawn"
        return bundled.first { $0.id == key } ?? imports.first { $0.id == key } ?? bundled.first ?? .system
    }
    static func sound(_ id: String?) -> AlertConfiguration.AlertSound {
        let chime = selected(id)
        return chime == .system ? .default : .named(chime.filename)
    }
    @MainActor static func register(_ track: Self) throws {
        let data = try JSONEncoder().encode([track] + imports)
        UserDefaults.standard.set(data, forKey: "zhishi.importedMusic")
    }
}


// The audio session is process-wide. Serialize changes off the UI thread and
// ignore earlier commands that reach the actor after a newer tap.
private actor PreviewOutput {
    static let shared = PreviewOutput()
    private var latest = 0
    private var active = false
    private var player: AVAudioPlayer?

    func start(_ tone: Chime, revision: Int) throws {
        guard revision > latest else { throw CancellationError() }
        latest = revision
        player?.stop()
        player = nil
        do {
            try Task.checkCancellation()
            guard let url = tone.url else { throw MusicError.unreadable }
            let next = try AVAudioPlayer(contentsOf: url)
            try Task.checkCancellation()
            if !active {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
                try session.setActive(true)
                active = true
            }
            guard next.prepareToPlay() else { throw MusicError.unreadable }
            try Task.checkCancellation()
            guard next.play() else { throw MusicError.unreadable }
            player = next
        } catch {
            stop(revision: revision)
            throw error
        }
    }
    func playing(revision: Int) -> Bool {
        latest == revision && player?.isPlaying == true
    }
    func stop(revision: Int) {
        guard revision >= latest else { return }
        latest = revision
        player?.stop()
        player = nil
        if active {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            active = false
        }
    }
}

@MainActor final class Audition: ObservableObject {
    private static var revision = 0
    private var task: Task<Void, Never>?
    @Published private(set) var current: String?
    @Published private(set) var preparing = false
    @Published private(set) var error: String?
    var playing: Bool { current != nil }

    func stop() {
        guard current != nil else { return }
        task?.cancel()
        task = nil
        current = nil
        preparing = false
        Self.revision += 1
        let revision = Self.revision
        Task { await PreviewOutput.shared.stop(revision: revision) }
    }
    func play(_ tone: Chime) {
        task?.cancel()
        error = nil
        current = tone.id
        preparing = true
        Self.revision += 1
        let revision = Self.revision
        task = Task {
            let output = PreviewOutput.shared
            do {
                try await output.start(tone, revision: revision)
                try Task.checkCancellation()
                preparing = false
                while await output.playing(revision: revision) {
                    try await Task.sleep(for: .milliseconds(400))
                }
                await output.stop(revision: revision)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "试听失败。" + error.localizedDescription
            }
            if !Task.isCancelled { current = nil; preparing = false }
        }
    }
}
