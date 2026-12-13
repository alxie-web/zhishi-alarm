import SwiftUI

struct RuleEditor: View {
    @State var rule: ClockRule
    let existing: Bool
    @EnvironmentObject var store: ClockStore
    @Environment(\.dismiss) var dismiss
    @StateObject private var audio = Audition()
    @State private var showingMusic = false
    @State private var confirming = false
    @State private var repeatCycle = Cycle.work
    @State private var repeatSkipHoliday = true
    @State private var onceSkipHoliday = false
    @State private var saveProblem: String?

    private var dated: Binding<Bool> { Binding(get: { rule.cycle == .once }, set: { once in
        guard once != (rule.cycle == .once) else { return }
        if once {
            repeatCycle = rule.cycle
            repeatSkipHoliday = rule.skipHoliday
            rule.cycle = .once
            rule.skipHoliday = onceSkipHoliday
            let today = China.calendar.startOfDay(for: Date())
            if rule.anchor < today { rule.anchor = today }
        } else {
            onceSkipHoliday = rule.skipHoliday
            rule.cycle = repeatCycle
            rule.skipHoliday = repeatSkipHoliday
        }
    }) }
    private var time: Binding<Date> { Binding(get: {
        China.date(2026, 1, 1, rule.hour, rule.minute)
    }, set: { date in
        rule.hour = China.calendar.component(.hour, from: date)
        rule.minute = China.calendar.component(.minute, from: date)
    }) }
    private var maxDay: Int {
        rule.cycle == .yearly ? China.calendar.range(of: .day, in: .month, for: China.date(2028, rule.month, 1))!.count : 31
    }
    var body: some View {
        NavigationStack {
            let preview = rule.occurrences(after: Date(), count: 3)
            Form {
                Section {
                    Picker("闹钟类型", selection: dated) {
                        Text("循环闹钟").tag(false)
                        Text("指定日期").tag(true)
                    }.pickerStyle(.segmented)
                    if rule.cycle == .once {
                        DatePicker("响铃日期", selection: $rule.anchor, displayedComponents: .date)
                            .datePickerStyle(.compact).accessibilityIdentifier("alarmDate")
                    }
                    DatePicker("响铃时间", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity).frame(height: 118).clipped()
                    TextField("闹钟名称", text: $rule.name)
                } footer: { Text("所有闹钟按北京时间响铃。") }
                Section(rule.cycle == .once ? "指定日期选项" : "重复") {
                    if rule.cycle != .once {
                        Picker("循环方式", selection: $rule.cycle) {
                            ForEach(Cycle.allCases.filter { $0 != .once }) { Text($0.rawValue).tag($0) }
                        }
                    }
                    if rule.cycle == .weekly {
                        HStack(spacing: 2) {
                            ForEach(ClockRule.weekOrder, id: \.self) { day in
                                let isOn = rule.weekdays.contains(day)
                                Button {
                                    if isOn { rule.weekdays.remove(day) } else { rule.weekdays.insert(day) }
                                } label: {
                                    Text(ClockRule.weekNames[day]).font(.body.weight(.medium))
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .foregroundStyle(isOn ? .white : .primary)
                                        .background(isOn ? Color.pine : Color(.secondarySystemFill), in: Capsule())
                                }.buttonStyle(.plain).accessibilityLabel("周" + ClockRule.weekNames[day])
                                 .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                    }
                    if rule.cycle == .yearly {
                        Picker("月份", selection: $rule.month) {
                            ForEach(1...12, id: \.self) { Text("\($0)月").tag($0) }
                        }.onChange(of: rule.month) { _, _ in rule.day = min(rule.day, maxDay) }
                    }
                    if [.monthly, .yearly].contains(rule.cycle) {
                        Picker("日期", selection: $rule.day) {
                            ForEach(1...maxDay, id: \.self) { Text("\($0)日").tag($0) }
                        }
                    }
                    if rule.cycle == .work {
                        Label("放假停响，周末补班照常响", systemImage: "calendar.badge.checkmark").font(.subheadline).foregroundStyle(.secondary)
                    } else { Toggle("国务院放假期间停响", isOn: $rule.skipHoliday) }
                }
                Section("铃声") {
                    Button {
                        audio.stop()
                        showingMusic = true
                    } label: {
                        HStack {
                            LabeledContent("音乐", value: Chime.selected(rule.tone).title)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("openMusic")

                    if Chime.selected(rule.tone) != .system {
                        Button { if audio.playing { audio.stop() } else { audio.play(Chime.selected(rule.tone)) } } label: {
                            Label(audio.playing ? "停止试听" : "试听铃声", systemImage: audio.playing ? "stop.fill" : "play.fill")
                        }
                    }
                    if let error = audio.error { Text(error).font(.footnote) }
                }
                Section {
                    if preview.isEmpty {
                        Text(rule.cycle == .once ? (rule.onceProblem(at: Date()) ?? "请选择将来的响铃时间。") : rule.cycle == .weekly && rule.weekdays.isEmpty ? "请选择至少一个星期。" : "当前设置没有可排日期，请检查时间、放假设置或日历覆盖年份。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(preview, id: \.self) { date in
                            HStack {
                                Text(China.label(date, "yyyy年M月d日 E"))
                                Spacer()
                                let parts = China.calendar.dateComponents([.year, .month, .day, .weekday], from: date)
                                if China.kind(parts) == .makeup { Text("补班").foregroundStyle(.orange) }
                                Text(rule.timeText).monospacedDigit()
                            }.font(.subheadline)
                        }
                    }
                } header: { Text(rule.cycle == .once ? "仅响一次" : "响铃预览") } footer: {
                    if rule.cycle == .monthly || rule.cycle == .yearly { Text("遇到没有所选日期的月份或年份，自动跳过该次。") }
                }
                if existing { Button("删除闹钟", role: .destructive) { confirming = true } }
            }.navigationTitle(existing ? "编辑闹钟" : "添加闹钟").navigationBarTitleDisplayMode(.inline)
             .navigationDestination(isPresented: $showingMusic) {
                SoundLibrary(selected: $rule.tone, preview: audio)
             }
             .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if rule.cycle == .once, let problem = rule.onceProblem(at: Date()) {
                            saveProblem = problem
                            return
                        }
                        rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if rule.name.isEmpty { rule.name = "闹钟" }
                        rule.enabled = true
                        store.save(rule)
                        Task { await store.authorizeAndRefresh() }
                        dismiss()
                    }.disabled(preview.isEmpty)
                }
             }
        }.onDisappear { audio.stop() }
        .alert("请调整响铃日期或时间", isPresented: Binding(get: { saveProblem != nil }, set: { if !$0 { saveProblem = nil } })) {
            Button("好") { saveProblem = nil }
        } message: { Text(saveProblem ?? "") }
        .confirmationDialog("删除这个闹钟？", isPresented: $confirming, titleVisibility: .visible) {
            Button("删除", role: .destructive) { store.remove(rule); Task { await store.refresh() }; dismiss() }
        }
    }
}

struct CalendarInfo: View {
    @EnvironmentObject var store: ClockStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("国务院放假安排") {
                    ForEach(China.years.reversed(), id: \.self) { year in
                        if let url = China.downloaded[year]?.source ?? China.sources[year].flatMap(URL.init(string:)) {
                            Link(destination: url) {
                                HStack { Text(String(year) + " 年放假通知"); Spacer(); Image(systemName: "arrow.up.right") }
                            }
                        }
                    }
                }
                Section {
                    Text(store.calendarStatus).font(.subheadline)
                    Button { Task { await store.checkCalendar(force: true) } } label: {
                        HStack { Label("检查官方更新", systemImage: "arrow.clockwise"); if store.checking { Spacer(); ProgressView() } }
                    }.disabled(store.checking)
                } footer: {
                    Text("每年10月起检查下一年通知。iOS 允许后台刷新时会自动检查，打开 App 也会补查。依赖放假安排的闹钟只排入已收录年份。")
                }
                Section("系统响铃") {
                    Text("每次打开 App、关闭响铃或系统后台刷新时，会补排后续闹钟。首页显示每个闹钟实际已排至哪一天。")
                }
            }.navigationTitle("节假日日历").navigationBarTitleDisplayMode(.inline)
             .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
