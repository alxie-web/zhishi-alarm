import Foundation

@main struct Checks {
    static func main() async throws {
        var r = ClockRule()
        func dates(_ start: Date, _ n: Int) -> [String] {
            r.occurrences(after: start, count: n).map { China.label($0, "yyyy-MM-dd HH:mm") }
        }
        precondition(dates(China.date(2027,2,4,8), 2) == ["2027-02-14 07:30","2027-02-15 07:30"])
        precondition(dates(China.date(2026,12,31,8), 1) == ["2027-01-04 07:30"])
        r.cycle = .daily
        precondition(dates(China.date(2027,2,4,8), 1) == ["2027-02-14 07:30"])
        r.skipHoliday = false
        precondition(dates(China.date(2027,2,4,8), 1) == ["2027-02-05 07:30"])
        r.cycle = .weekly; r.weekdays = [2, 4]
        precondition(dates(China.date(2027,1,3), 2) == ["2027-01-04 07:30","2027-01-06 07:30"])
        r.cycle = .monthly; r.day = 31
        precondition(dates(China.date(2027,1,31,8), 1) == ["2027-03-31 07:30"])
        r.cycle = .yearly; r.day = 29; r.month = 2
        precondition(dates(China.date(2027,1,1), 2) == ["2028-02-29 07:30","2032-02-29 07:30"])
        r.cycle = .once; r.anchor = China.date(2027,10,1); r.skipHoliday = true
        precondition(dates(China.date(2027,9,30),1).isEmpty)
        r.skipHoliday = false
        precondition(dates(China.date(2027,9,30),2) == ["2027-10-01 07:30"])
        precondition(dates(China.date(2027,10,1,7,30),1).isEmpty)
        r.anchor = China.date(2032,2,29); r.hour = 0; r.minute = 5
        precondition(dates(China.date(2032,2,28,23,59),48) == ["2032-02-29 00:05"])
        precondition(dates(r.onceDate,48).isEmpty)
        r.skipHoliday = true
        precondition(r.onceProblem(at: China.date(2032,1,1))?.contains("尚未收录") == true)
        let saved = try JSONDecoder().decode(ClockRule.self, from: JSONEncoder().encode(r))
        precondition(saved.cycle.rawValue == "仅一次" && saved.onceDate == r.onceDate && saved.skipHoliday)
        r.cycle = .work
        precondition(dates(China.date(2028,1,1),1).isEmpty)
        print("通过：六种循环、跨年、春节、周日补班、月末、闰年及未知年份。")
        if CommandLine.arguments.contains("--online") {
            for year in [2026, 2027] {
                let notice = try await OfficialNotice.fetch(year)
                let bytes = try await OfficialNotice.load(notice.source)
                let html = String(decoding: bytes, as: UTF8.self)
                for damaged in [html.replacingOccurrences(of: "共9天", with: "共8天"),
                                html.replacingOccurrences(of: "上班。", with: "另行上班。")] {
                    do {
                        _ = try OfficialNotice.parse(damaged, year: year, source: notice.source)
                        preconditionFailure("日期或补班句有歧义时应拒绝采用")
                    } catch NoticeError.format {}
                }
                let cal = China.calendar
                var date = China.date(year, 1, 1)
                while cal.component(.year, from: date) == year {
                    let p = cal.dateComponents([.year,.month,.day,.weekday], from: date)
                    let n = p.month! * 100 + p.day!
                    precondition(notice.daysOff.contains(n) == (China.kind(p) == .holiday))
                    precondition(notice.onDuty.contains(n) == (China.kind(p) == .makeup))
                    date = cal.date(byAdding: .day, value: 1, to: date)!
                }
                print("官网端到端核对通过",year,notice.daysOff.count,notice.onDuty.count,notice.source)
            }
        }
    }
}
