import SwiftUI
import BackgroundTasks

@main struct ClockApp: App {
    @Environment(\.scenePhase) var phase
    @StateObject private var store = ClockStore.shared
    static let refreshID = "cn.alxie.zhishi.refresh"
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
    var body: some Scene {
        WindowGroup {
            ClockHome().environmentObject(store)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .environment(\.calendar, China.calendar)
                .environment(\.timeZone, China.zone)
                .tint(.pine)
                .task { await store.observeAuthorization() }
                .task(id: phase) {
                    if phase == .active {
                        await store.refresh()
                        await store.checkCalendar()
                    } else if phase == .background { Self.scheduleRefresh() }
                }
        }.backgroundTask(.appRefresh(Self.refreshID)) {
            await Self.scheduleRefresh()
            await ClockStore.shared.refresh()
            await ClockStore.shared.checkCalendar()
        }
    }
}

extension Color {
    static let pine = Color(red: 0.12, green: 0.39, blue: 0.36)
    static let warm = Color(red: 1, green: 0.71, blue: 0.48)
}

struct Dial: View {
    let date: Date
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(c.x, c.y) - 4
            func point(_ angle: Double, _ radius: Double) -> CGPoint {
                CGPoint(x: c.x + sin(angle) * radius, y: c.y - cos(angle) * radius)
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: Double) {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(color), style: .init(lineWidth: width, lineCap: .round))
            }
            for i in 0..<60 {
                let major = i.isMultiple(of: 5), angle = Double(i) * .pi / 30
                line(point(angle, r - (major ? 9 : 4)), point(angle, r), .white.opacity(major ? 0.65 : 0.25), major ? 2 : 1)
            }
            let parts = China.calendar.dateComponents([.hour, .minute], from: date)
            let minute = Double(parts.minute ?? 0)
            let hour = Double((parts.hour ?? 0) % 12) + minute / 60
            line(c, point(hour * .pi / 6, r*0.47), .white, 4)
            line(c, point(minute * .pi / 30, r*0.73), .warm, 3)
            ctx.fill(Path(ellipseIn: CGRect(x:c.x-3,y:c.y-3,width:6,height:6)), with: .color(.warm))
        }.accessibilityHidden(true)
    }
}

struct ClockHome: View {
    @EnvironmentObject var store: ClockStore
    @State private var editing: ClockRule?
    @State private var calendarOpen = false
    @Environment(\.openURL) var openURL
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("知时闹钟").font(.largeTitle.bold())
                        Spacer()
                        Button { calendarOpen = true } label: { Image(systemName: "calendar").font(.title3).padding(10) }
                            .accessibilityLabel("节假日日历")
                    }
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        let date = store.booked.values.compactMap { dates in dates.first { $0 > timeline.date } }.min()
                        VStack(alignment: .leading, spacing: 12) {
                            Label(date == nil ? "北京时间" : "下次响铃", systemImage: date == nil ? "clock" : "bell.fill")
                                .font(.subheadline.weight(.medium)).foregroundStyle(Color.warm)
                            Text(China.label(date ?? timeline.date, "HH:mm"))
                                .font(.system(size: 54, weight: .light, design: .rounded)).monospacedDigit()
                            Text(China.label(date ?? timeline.date, "M月d日 EEEE")).font(.callout)
                        }.foregroundStyle(.white).padding(22).frame(maxWidth: .infinity, alignment: .leading)
                         .background(alignment: .trailing) { Dial(date: date ?? timeline.date).frame(width: 115, height: 115).padding(.trailing, 14) }
                         .background(LinearGradient(colors: [Color(red: 0.06, green: 0.23, blue: 0.24), .pine], startPoint: .topLeading, endPoint: .bottomTrailing))
                         .clipShape(RoundedRectangle(cornerRadius: 26))
                    }
                    if let message = store.message {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(message, systemImage: "exclamationmark.circle").font(.callout)
                            Button(store.denied ? "前往系统设置" : "重试") {
                                if store.denied { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                                else { Task { await store.authorizeAndRefresh() } }
                            }
                        }
                    }
                    HStack {
                        Text("我的闹钟").font(.title3.bold())
                        Spacer()
                        Button { editing = ClockRule() } label: { Label("添加", systemImage: "plus").fontWeight(.semibold) }
                    }
                    if store.rules.isEmpty {
                        Button { editing = ClockRule() } label: {
                            VStack(spacing: 12) {
                                Image(systemName: "alarm").font(.system(size: 34, weight: .light))
                                Text("设置第一个闹钟").font(.headline)
                                Text("可按中国工作日响铃，自动跳过假期").font(.footnote).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 30)
                        }.buttonStyle(.plain).background(.background, in: RoundedRectangle(cornerRadius: 20))
                    }
                    ForEach(store.rules) { rule in
                        HStack {
                            Button { editing = rule } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(rule.timeText).font(.system(size: 35, weight: .medium, design: .rounded)).monospacedDigit()
                                    Text(rule.name + " · " + rule.summary).font(.subheadline)
                                    if rule.enabled {
                                        if rule.cycle == .once, store.booked[rule.id]?.isEmpty == false {
                                            Text("已排入系统闹钟").font(.caption).foregroundStyle(.secondary)
                                        } else if let dates = store.booked[rule.id], let first = dates.first, let last = dates.last {
                                            Text("下次 " + China.label(first, "M月d日 E") + " · 已排至 " + China.label(last, "yyyy/M/d"))
                                                .font(.caption).foregroundStyle(.secondary)
                                        } else { Text("暂无已排响铃").font(.caption).foregroundStyle(.secondary) }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                            Toggle("开启" + rule.name, isOn: Binding(get: { rule.enabled }, set: { on in
                                if on && rule.cycle == .once && rule.onceDate <= Date() {
                                    editing = rule
                                    return
                                }
                                var changed = rule; changed.enabled = on; store.save(changed)
                                Task { if on { await store.authorizeAndRefresh() } else { await store.refresh() } }
                            })).labelsHidden()
                        }.padding(18).background(.background, in: RoundedRectangle(cornerRadius: 20))
                    }
                }.padding(20)
            }.background(Color(.systemGroupedBackground))
             .sheet(item: $editing) { rule in RuleEditor(rule: rule, existing: store.rules.contains { $0.id == rule.id }) }
             .sheet(isPresented: $calendarOpen) { CalendarInfo() }
        }
    }
}
