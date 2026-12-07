import ActivityKit
import AlarmKit
import AppIntents
import CryptoKit
import SwiftUI

struct ClockMetadata: AlarmMetadata {}

struct FinishAlarm: LiveActivityIntent {
    static var title: LocalizedStringResource = "关闭闹钟"
    @Parameter(title: "响铃编号") var occurrenceID: String
    init() {}
    init(_ id: UUID) { occurrenceID = id.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: occurrenceID) { try? AlarmManager.shared.stop(id: id) }
        await ClockStore.shared.refresh()
        return .result()
    }
}

struct Delivery {
    let rule: ClockRule
    let date: Date
    var id: UUID {
        let key = "\(rule.id.uuidString)|\(Int(date.timeIntervalSince1970))|\(rule.name)|\(rule.tone ?? "dawn")"
        // Rebook the four 1.0 sounds as their recordings changed in 1.1.
        let replaced = ["dawn", "joy", "stars", "round"].contains(rule.tone ?? "dawn")
        let deliveryKey = replaced ? key + "|recording-2" : key
        let bytes = Array(SHA256.hash(data: Data(deliveryKey.utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                           bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
}

@MainActor final class ClockStore: ObservableObject {
    static let shared = ClockStore()
    @Published private(set) var rules: [ClockRule] = []
    @Published private(set) var booked: [UUID: [Date]] = [:]
    @Published private(set) var message: String?
    @Published private(set) var denied = false
    @Published var calendarStatus = UserDefaults.standard.string(forKey: "zhishi.calendarStatus") ?? "已内置 2026、2027 年安排"
    @Published var checking = false
    func checkCalendar(force: Bool = false) async {
        guard !checking else { return }
        let now = Date(), parts = China.calendar.dateComponents([.year, .month], from: now)
        var targets = [Int]()
        if !China.years.contains(parts.year!) { targets.append(parts.year!) }
        if parts.month! >= 10 { targets.append(parts.year! + 1) }
        if targets.isEmpty && force { targets = [parts.year!] }
        guard !targets.isEmpty else { return }
        let key = "zhishi.checked." + targets.map(String.init).joined(separator: "-")
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard force || now.timeIntervalSince(last) > 86400 else { return }
        checking = true
        defer { checking = false }
        UserDefaults.standard.set(now, forKey: key)
        for year in targets {
            do {
                let notice = try await OfficialNotice.fetch(year)
                try China.store(notice)
                calendarStatus = "已核对" + String(year) + "年通知 · " + China.label(now, "M月d日")
                await refresh()
            } catch {
                calendarStatus = String(year) + "年 · " + (error is NoticeError ? error.localizedDescription : "官网暂时无法连接，稍后重试。")
            }
        }
        UserDefaults.standard.set(calendarStatus, forKey: "zhishi.calendarStatus")
    }
    private let manager = AlarmManager.shared
    private let key = "zhishi.rules.v1"
    private var worker: Task<Void, Never>?
    private var dirty = false
    private init() {
        if let data = UserDefaults.standard.data(forKey: key) {
            do { rules = try JSONDecoder().decode([ClockRule].self, from: data) }
            catch { message = "无法读取本机保存的闹钟。" }
        }
    }
    func save(_ rule: ClockRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule }
        else { rules.append(rule) }
        persist()
    }
    func remove(_ rule: ClockRule) {
        rules.removeAll { $0.id == rule.id }
        persist()
    }
    private func persist() {
        if let bytes = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(bytes, forKey: key) }
    }
    func observeAuthorization() async {
        for await _ in manager.authorizationUpdates {
            if Task.isCancelled { return }
            await refresh()
        }
    }
    func authorizeAndRefresh() async {
        if manager.authorizationState == .notDetermined {
            do { _ = try await manager.requestAuthorization() }
            catch { message = "系统未能授予闹钟权限，请稍后再试。"; return }
        }
        await refresh()
    }
    // A stop intent and foreground edits can arrive during the same AlarmKit call.
    func refresh() async {
        dirty = true
        if let worker { await worker.value; return }
        let task = Task { @MainActor in
            while dirty {
                dirty = false
                await reconcile()
            }
            worker = nil
        }
        worker = task
        await task.value
    }
    private func reconcile() async {
        denied = manager.authorizationState == .denied
        guard manager.authorizationState == .authorized else {
            booked = [:]
            message = rules.contains(where: \.enabled) ? "需要系统闹钟权限才能响铃。" : nil
            return
        }
        let now = Date()
        var onceChanged = false
        for i in rules.indices where rules[i].enabled && rules[i].cycle == .once {
            let rule = rules[i]
            if China.calendar.date(bySettingHour: rule.hour, minute: rule.minute, second: 0, of: rule.anchor)! <= now {
                rules[i].enabled = false
                onceChanged = true
            }
        }
        if onceChanged { persist() }
        let lists = rules.filter(\.enabled).map { rule in
            rule.occurrences(after: now, count: 48).map { Delivery(rule: rule, date: $0) }
        }
        // Reserve one slot per rule first, then fill the remaining slots chronologically.
        let firsts = lists.compactMap(\.first).sorted { $0.date < $1.date }
        let rest = lists.flatMap { $0.dropFirst() }.sorted { $0.date < $1.date }
        let plan = Array((firsts + rest).prefix(48))
        var confirmed: [UUID: [Date]] = [:]
        do {
            let current = try manager.alarms
            let wanted = Set(plan.map(\.id))
            for alarm in current where !wanted.contains(alarm.id) && alarm.state != .alerting {
                try manager.cancel(id: alarm.id)
            }
            let existing = Set(current.map(\.id))
            for item in plan where existing.contains(item.id) {
                confirmed[item.rule.id, default: []].append(item.date)
            }
            for item in plan where !existing.contains(item.id) {
                if dirty { return }
                let title = LocalizedStringResource("\(item.rule.name)")
                let alert: AlarmPresentation.Alert
                if #available(iOS 26.1, *) { alert = .init(title: title) }
                else { alert = .init(title: title, stopButton: .init(text: "关闭", textColor: .white, systemImageName: "stop.fill")) }
                let attrs = AlarmAttributes<ClockMetadata>(presentation: .init(alert: alert), tintColor: .orange)
                _ = try await manager.schedule(id: item.id, configuration: .alarm(schedule: .fixed(item.date), attributes: attrs, stopIntent: FinishAlarm(item.id), sound: Chime.sound(item.rule.tone)))
                confirmed[item.rule.id, default: []].append(item.date)
            }
            message = firsts.count > plan.count ? "系统排程空间有限，部分闹钟尚未排入。" : nil
        } catch AlarmManager.AlarmError.maximumLimitReached {
            message = "已达到系统闹钟数量上限。请以每项显示的已排日期为准。"
        } catch {
            message = "系统排程未完成，请点重试。\n\(error.localizedDescription)"
        }
        booked = confirmed.mapValues { $0.sorted() }
    }
}
