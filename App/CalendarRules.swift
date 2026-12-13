import Foundation

enum China {
    static let zone = TimeZone(identifier: "Asia/Shanghai")!
    static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }()
    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    static func label(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: date)
    }
    static var downloaded: [Int: YearNotice] = {
        guard let data = UserDefaults.standard.data(forKey: "zhishi.notices.v1") else { return [:] }
        return (try? JSONDecoder().decode([Int: YearNotice].self, from: data)) ?? [:]
    }()
    static var years: [Int] { Set(holidays.keys).union(downloaded.keys).sorted() }
    static func store(_ notice: YearNotice) throws {
        var updated = downloaded
        updated[notice.year] = notice
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: "zhishi.notices.v1")
        downloaded = updated
    }
    // MMDD intervals are inclusive, including weekends covered by the official notice.
    static let holidays: [Int: [ClosedRange<Int>]] = [
        2026: [101...103, 215...223, 404...406, 501...505, 619...621, 925...927, 1001...1007],
        2027: [101...103, 205...213, 403...405, 501...505, 609...609, 915...915, 1001...1007]
    ]
    static let makeup: [Int: Set<Int>] = [
        2026: [104, 214, 228, 509, 920, 1010],
        2027: [131, 214, 508, 926, 1009]
    ]
    static let sources = [
        2026: "https://www.beijing.gov.cn/fuwu/bmfw/sy/jrts/202511/t20251104_4258838.html",
        2027: "https://chinajob.mohrss.gov.cn/h5/c/2026-11-09/635850.shtml"
    ]
    enum Day { case holiday, makeup, weekday, weekend, unknown }
    static func kind(_ parts: DateComponents) -> Day {
        let year = parts.year!, code = parts.month! * 100 + parts.day!
        if let notice = downloaded[year] {
            if notice.daysOff.contains(code) { return .holiday }
            if notice.onDuty.contains(code) { return .makeup }
            return (2...6).contains(parts.weekday!) ? .weekday : .weekend
        }
        guard let ranges = holidays[year] else { return .unknown }
        if ranges.contains(where: { $0.contains(code) }) { return .holiday }
        if makeup[year]?.contains(code) == true { return .makeup }
        return (2...6).contains(parts.weekday!) ? .weekday : .weekend
    }
}

enum Cycle: String, CaseIterable, Codable, Identifiable {
    case once = "仅一次", daily = "每天", work = "中国工作日", weekly = "每周", monthly = "每月", yearly = "每年"
    var id: Self { self }
}

struct ClockRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = "起床"
    var enabled = true
    var tone: String? = "dawn"
    var hour = 7
    var minute = 30
    var cycle = Cycle.work
    var skipHoliday = true
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var anchor = China.calendar.startOfDay(for: Date().addingTimeInterval(86400))
    var day = 1
    var month = 1
    var timeText: String { String(format: "%02d:%02d", hour, minute) }
    var needsCalendar: Bool { cycle == .work || skipHoliday }
    static let weekOrder = [2, 3, 4, 5, 6, 7, 1]
    static let weekNames = ["", "日", "一", "二", "三", "四", "五", "六"]
    var summary: String {
        switch cycle {
        case .weekly: return "每周" + Self.weekOrder.filter(weekdays.contains).map { Self.weekNames[$0] }.joined(separator: "、")
        case .monthly: return "每月\(day)日"
        case .yearly: return "每年\(month)月\(day)日"
        case .once: return China.label(anchor, "yyyy年M月d日") + " · 仅一次"
        default: return cycle.rawValue
        }
    }
    var onceDate: Date {
        China.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: anchor)!
    }
    func onceProblem(at now: Date) -> String? {
        guard onceDate > now else { return "所选时间已过去，请选择将来的日期或时间。" }
        guard skipHoliday else { return nil }
        let parts = China.calendar.dateComponents([.year, .month, .day, .weekday], from: onceDate)
        switch China.kind(parts) {
        case .holiday: return "所选日期是放假日。若要当天响铃，请关闭「国务院放假期间停响」。"
        case .unknown: return "该年的放假安排尚未收录。若要按指定日期响铃，请关闭「国务院放假期间停响」。"
        default: return nil
        }
    }
    func occurrences(after now: Date, count: Int) -> [Date] {
        guard count > 0, cycle != .weekly || !weekdays.isEmpty else { return [] }
        if cycle == .once { return onceProblem(at: now) == nil ? [onceDate] : [] }
        let cal = China.calendar
        var cursor = cal.startOfDay(for: now)
        let component: Calendar.Component = cycle == .yearly ? .year : cycle == .monthly ? .month : .day
        if component != .day { cursor = cal.dateInterval(of: component, for: cursor)!.start }
        if needsCalendar { cursor = max(cursor, China.date(China.years.first!, 1, 1)) }
        var result: [Date] = []
        // Leap-day schedules can span an eight-year gap across a non-leap century.
        let maxSteps = needsCalendar ? max(800, (China.years.last! - cal.component(.year, from: cursor) + 1) * 366) : count * 8 + 16
        for _ in 0..<maxSteps {
            var parts = cal.dateComponents([.year, .month, .day], from: cursor)
            if needsCalendar && parts.year! > China.years.last! { break }
            if component != .day { parts.day = day }
            if component == .year { parts.month = month }
            parts.hour = hour
            parts.minute = minute
            if let date = cal.date(from: parts), date > now {
                let p = cal.dateComponents([.year, .month, .day, .weekday], from: date)
                if p.day == parts.day, p.month == parts.month {
                    let kind = China.kind(p)
                    let allowed = !needsCalendar || (kind != .unknown && kind != .holiday)
                    let work = cycle != .work || kind == .weekday || kind == .makeup
                    if allowed && work && (cycle != .weekly || weekdays.contains(p.weekday!)) {
                        result.append(date)
                    }
                }
            }
            if result.count == count { break }
            cursor = cal.date(byAdding: component, value: 1, to: cursor)!
        }
        return result
    }
}
