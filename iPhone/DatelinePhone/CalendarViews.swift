// The calendar tab: header, the list (the main screen), the 3 day week and the day view with their hour grid
// (approved mockups "Week (3 days)", "Day" and the 2026-11-05 main calendar screen).
import SwiftUI
import DatelineCore

struct CalendarTab: View {
    @EnvironmentObject var app: PhoneState
    @Environment(\.verticalSizeClass) private var vsc
    var body: some View {
        NavigationStack(path: $app.path) {
            VStack(spacing: 0) {
                CalHeader()
                FilterStrip()
                Group {
                    switch app.mode {
                    case .list: AgendaView()
                    case .day: DayView()
                    case .week: WeekView()
                    case .month: MonthView()
                    case .quarter: QuarterView()
                    case .year: YearView()
                    }
                }
                // Swipe left or right for the next or last days; under the header only, so the list's week strip pages on its own.
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                    let x = v.translation.width
                    if abs(x) > 80 && abs(x) > abs(v.translation.height) * 2 && Date() > app.dragUntil { app.step(x < 0 ? 1 : -1) }
                })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(T.bg)
            .onChange(of: vsc, initial: true) { app.sideways = vsc == .compact && PhoneDelegate.turns }
            .toolbar(app.sideways ? .hidden : .visible, for: .tabBar)  // turned sideways the hours need the height
            .navigationTitle("Calendar")  // the details screen's back button (2026-11-06 design)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { DetailsView(id: $0) }
        }
    }
}

/// The top of the calendar (2026-11-06 design): Today, the title, search and add; the List, Day, Week, Month switch;
/// on the list, the month and calendar set over the week strip.
struct CalHeader: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store

    var body: some View {
        if app.wide { PadCalHeader() } else { phone }
    }

    private var phone: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {  // side by side, so a long title at large text never runs under the buttons
                Button("Today") { app.goToday() }
                    .font(.body.weight(.semibold)).foregroundStyle(T.tint).padding(.horizontal, 8).frame(minHeight: 44).fixedSize()
                Button { jumping = true } label: {  // tap the title to go to a date (approved mockup 2026-11-17)
                    HStack(spacing: 5) {
                        Text(title).font(.headline).foregroundStyle(T.text).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(T.tint)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .layoutPriority(1).accessibilityAddTraits(.isHeader).accessibilityHint("Go to a date")
                EmailButton()
                Button { app.searching = true } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 44) }
                    .accessibilityLabel("Search")
                Button { app.adding = "" } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .accessibilityLabel("Add an event or task")
            }
            .font(.title3).foregroundStyle(T.tint).buttonStyle(.plain)
            .padding(.horizontal, 8).frame(minHeight: 52)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)  // like Apple's own top bars: they stop growing before the screen runs out
            // The quarter and year views have no segment of their own (they open from the month), so none is lit while they show.
            Picker("View", selection: $app.mode) {
                ForEach([PhoneState.Mode.list, .day, .week, .month], id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 9)
            if app.mode == .list {
                HStack(spacing: 8) {
                    Text(dateText(app.listDay ?? app.anchor, "MMMM yyyy")).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    SetMenu()
                }
                .padding(.leading, 20).padding(.trailing, 12)
                WeekStrip()
            }
        }
        .background(T.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 0.5) }
        .sheet(isPresented: $jumping) { GoToDate(day: app.anchor) { app.anchor = cal.startOfDay(for: $0) } }
    }

    @State private var jumping = false

    private var title: String {
        let a = app.anchor, last = app.days.last!
        switch app.mode {
        case .list: return "Schedule"
        case .day: return dateText(a, "EEEE, MMM d")
        case .week: let f = app.days[0]; return dateText(f, "MMM d") + " to " + dateText(last, cal.isDate(f, equalTo: last, toGranularity: .month) ? "d" : "MMM d")
        case .month: return dateText(a, "MMMM yyyy")
        case .quarter: let q = quarterStart(a); return dateText(q, "MMM") + " to " + dateText(cal.date(byAdding: .month, value: 2, to: q)!, "MMM yyyy")
        case .year: return dateText(a, "yyyy")
        }
    }
}

/// The envelope with how many events were found in emails; opens the first. Hidden when there are none.
struct EmailButton: View {
    @EnvironmentObject var app: PhoneState
    var body: some View {
        if !app.emails.isEmpty {
            Button { app.email = app.emails.first } label: {
                Image(systemName: "envelope").frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        Text("\(app.emails.count)").font(.caption2.bold()).foregroundStyle(.white)
                            .frame(minWidth: 16, minHeight: 16).background(T.tint, in: Capsule()).offset(x: -3, y: 5)
                    }
            }
            .accessibilityLabel("From email, \(app.emails.count) new")
        }
    }
}

/// "All calendars ⌄": switches the calendar set.
struct SetMenu: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let s = store.activeSet
        Menu {
            Button("All calendars") { store.use(nil) }
            ForEach(store.sets) { set in Button(set.name) { store.use(set) } }
        } label: {
            HStack(spacing: 5) {
                Text(s?.name ?? "All calendars").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(T.tint)
            .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Calendar set: \(s?.name ?? "All calendars")")
    }
}

/// The list screen's week: day names, the date, and a coloured dot per calendar with events. Tap a day to start the list there.
/// The weeks sit side by side and follow the finger, settling one week at a time (John 2026-11-06: a steady flow, not jumps).
struct WeekStrip: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    @State private var week: Int?  // the week showing, counted from this week
    private static let reach = 520  // ten years each way; the row is lazy, so far weeks cost nothing

    var body: some View {
        let base = startOfWeek(app.today)
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(-Self.reach...Self.reach, id: \.self) { w in row(addDays(base, 7 * w)).containerRelativeFrame(.horizontal) }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging).scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)  // only as tall as one week's row
        .scrollPosition(id: $week)
        .onAppear { week = index(shown, base) }
        .onChange(of: base) { week = index(shown, base) }
        .onChange(of: shown) { let w = index(shown, base); if week != w { withAnimation(.smooth) { week = w } } }  // Today, a tap elsewhere or the list scrolling glides there too
        .onChange(of: week) {  // settled on another week: the list starts on the same weekday there
            guard let w = week, w != index(shown, base) else { return }
            let weekday = cal.dateComponents([.day], from: startOfWeek(app.anchor), to: app.anchor).day ?? 0
            app.anchor = addDays(base, 7 * w + weekday)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)  // seven days across: like Apple's own week strip, it stops growing before the numbers clip
    }

    private var shown: Date { app.listDay ?? app.anchor }  // the day the list is on

    private func index(_ d: Date, _ base: Date) -> Int {
        min(Self.reach, max(-Self.reach, Int(((cal.dateComponents([.day], from: base, to: startOfWeek(d)).day ?? 0)) / 7)))
    }

    private func row(_ first: Date) -> some View {
        HStack(spacing: 0) {
            ForEach((0..<7).map { addDays(first, $0) }, id: \.self) { d in
                let today = cal.isDate(d, inSameDayAs: app.today), picked = cal.isDate(d, inSameDayAs: shown)
                Button { app.anchor = d } label: {
                    VStack(spacing: 4) {
                        Text(dateText(d, "EEE").uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(T.text2).lineLimit(1).minimumScaleFactor(0.7)
                        Text(dateText(d, "d")).font(.title3.weight(today ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.6).frame(width: 34, height: 34)
                            .foregroundStyle(today ? .white : picked ? T.tint : T.text)
                            .background(today ? T.accent : picked ? T.tint.opacity(0.14) : .clear, in: Circle())
                        HStack(spacing: 3) { ForEach(Array(dots(d).enumerated()), id: \.offset) { Dot(color: $0.element, size: 5) } }.frame(height: 5)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dateText(d, "EEEE, MMMM d") + (today ? ", today" : "") + (dots(d).isEmpty ? "" : ", has events"))
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 10)
    }

    /// Up to three colours of the day's events, in order, each once.
    private func dots(_ d: Date) -> [Color] {
        store.shown(on: d).map { store.color($0) }.reduce(into: [Color]()) { if !$0.contains($1) { $0.append($1) } }.prefix(3).map { $0 }
    }
}

/// One line of the list: an event or a task.
enum AgendaRow: Identifiable {
    case event(Item), task(ToDo)
    var id: String { switch self { case .event(let it): "e" + it.id; case .task(let t): "t" + t.id } }
}

/// A day's list: overdue tasks, then tasks with no time, then events and timed tasks by their time.
@MainActor func agendaRows(_ store: Store, _ d: Date, now: Date) -> [AgendaRow] {
    let day = cal.startOfDay(for: d)
    let timed = store.todos.filter { $0.timed && !isOverdue($0, now: now) && !store.hiddenLists.contains($0.listID) && $0.due.map { cal.isDate($0, inSameDayAs: d) } == true }
    func key(_ r: AgendaRow) -> Double {
        switch r {
        case .event(let it): max(0, it.start.timeIntervalSince(day))
        case .task(let t): isOverdue(t, now: now) ? -2 : t.timed ? t.due!.timeIntervalSince(day) : -1
        }
    }
    let rows = (dayTasks(store, d, now: now) + timed).map(AgendaRow.task) + store.shown(on: d).filter { !$0.allDay }.map(AgendaRow.event)
    return rows.enumerated().sorted { (key($0.element), $0.offset) < (key($1.element), $1.offset) }.map(\.element)
}

/// The main screen: one running list grouped by day, from the day picked in the week strip.
struct AgendaView: View {
    static let span = 14  // days the list runs; past the first two, days with nothing on them are left out
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    @State private var top: Date?  // the day scrolled to the top
    var body: some View {
        let days = (0..<Self.span).map { i -> (day: Date, rows: [AgendaRow], allDay: [Item]) in
            let d = addDays(app.anchor, i)
            return (d, agendaRows(store, d, now: app.today), store.shown(on: d).filter(\.allDay))
        }.enumerated().filter { $0.offset < 2 || !$0.element.rows.isEmpty || !$0.element.allDay.isEmpty }.map(\.element)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(days, id: \.day) { d in AgendaDay(day: d.day, rows: d.rows, allDay: d.allDay) }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 20)
        }
        .scrollPosition(id: $top)
        .onChange(of: top) { if let top, !cal.isDate(top, inSameDayAs: app.listDay ?? app.anchor) { app.listDay = top } }
        .onChange(of: app.anchor) { top = app.anchor }
        .onChange(of: app.listDay) { if app.listDay == nil { top = app.anchor } }  // a new start day (even the same one, as Today): back to the top
        .onAppear { if app.demoScroll { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { top = days[days.count / 2].day } } }
        .safeAreaInset(edge: .top, spacing: 0) { SnoozedCard().padding(.horizontal, 16).padding(.bottom, 4) }  // above the list, so picking a day never scrolls it away
        .background(T.grouped)
    }
}

/// Approved mockup 2026-12-09: the snoozed time to leave alerts, over the list, only while there are some.
struct SnoozedCard: View {
    @EnvironmentObject var app: PhoneState
    @ObservedObject private var snoozes = Snoozes.shared
    var body: some View {
        let waiting = snoozes.waiting(app.today)
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Snoozed").font(.headline); Spacer(); Text("\(waiting.count)").foregroundStyle(T.text2) }
                ForEach(waiting) { s in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).foregroundStyle(T.text)
                            Text("back at " + timeText(s.until)).font(.subheadline).foregroundStyle(T.text2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                        Button("Stop") { snoozes.stop(s.id) }.buttonStyle(.bordered).frame(minHeight: 44).accessibilityLabel("Stop snooze for \(s.title)")
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 12)
            .background(T.card, in: RoundedRectangle(cornerRadius: 12))
            .padding(.top, 12)
        }
    }
}

/// "Today  Tuesday, November 3" over the day's card; the two parts stack when large text leaves no room.
struct AgendaDay: View {
    @EnvironmentObject var app: PhoneState
    let day: Date
    let rows: [AgendaRow]
    let allDay: [Item]
    var body: some View {
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: app.today), to: day).day ?? 99
        let name = Text(n == 0 ? "Today" : n == 1 ? "Tomorrow" : dateText(day, "EEEE")).font(.headline).foregroundColor(n == 0 ? T.accent : T.text)
        let sub = Text(dateText(day, n == 0 || n == 1 ? "EEEE, MMMM d" : "MMMM d")).font(.subheadline).foregroundColor(T.text2)
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 7) { name; sub }
                VStack(alignment: .leading, spacing: 2) { name; sub }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            DayCard(day: day, rows: rows, allDay: allDay)
        }
        .padding(.top, 12)
    }
}

/// A day's events and tasks as rows in one rounded card: its colour, then the time above its name and place.
struct DayCard: View {
    @EnvironmentObject var app: PhoneState
    let day: Date
    let rows: [AgendaRow]
    let allDay: [Item]

    var body: some View {
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: app.today), to: day).day ?? 99
        let next: String? = n == 0 ? rows.lazy.compactMap { if case .event(let it) = $0, it.start > app.today { it.id } else { nil } }.first : nil  // rows run in time order
        VStack(spacing: 0) {  // compact like Fantastical (John 2026-11-08): no dividers, the time sits above the title
            if rows.isEmpty && allDay.isEmpty {
                Text("Nothing planned").font(.subheadline).foregroundStyle(T.text2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(minHeight: 44)
            }
            ForEach(allDay.map(AgendaRow.event) + rows, id: \.id) { r in
                switch r {
                case .event(let it): AgendaEvent(it: it, day: day, next: it.id == next)
                case .task(let t): AgendaTask(t: t)
                }
            }
        }
        .padding(.vertical, 4)
        .background(T.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The small line above a list row's title: its time on the left, a countdown or leave-by on the right.
struct TimeLine: View {
    let text: String
    var color = T.text2
    var tag: (String, Color)? = nil
    var body: some View {
        HStack(spacing: 8) {
            Text(text).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if let tag { Text(tag.0).foregroundStyle(tag.1).lineLimit(1).fixedSize() }
        }
        .font(.caption.weight(.medium))
    }
}

struct AgendaEvent: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    let it: Item
    let day: Date
    let next: Bool
    var body: some View {
        let past = it.end <= app.today
        let leave = app.drive[it.id].map { it.start.addingTimeInterval(-Double($0) * 60) }.flatMap { $0 > app.today ? $0 : nil }
        let time = it.allDay ? "all-day"
            : it.start >= day ? timeText(it.start, short: true) + " – " + timeText(it.end, short: true)
            : cal.isDate(it.end, inSameDayAs: day) ? "until " + timeText(it.end, short: true) : "all-day"  // a timed event running across several days
        let tag: (String, Color)? = leave.map { ("Leave \(dateText($0, "h:mm"))", .orange) } ?? (next ? ("in " + span(it.start.timeIntervalSince(app.today)), T.tint) : nil)
        Button { app.open(it) } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(store.color(it)).frame(width: 4).frame(maxHeight: .infinity)
                    .frame(width: 12, alignment: .leading)  // same column as a task's circle, so titles line up
                VStack(alignment: .leading, spacing: 1) {
                    TimeLine(text: time, tag: tag)
                    Text(it.shownTitle).font(.body).foregroundStyle(T.text).lineLimit(3)
                    if !it.place.isEmpty { Text(it.place).font(.caption).foregroundStyle(T.text2).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)  // the colour bar runs the row's height
            .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44)
            .opacity(past ? 0.45 : 1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .filterDim(it, radius: 8)
    }
}

struct AgendaTask: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    let t: ToDo
    @ScaledMetric(relativeTo: .body) private var ringTop: CGFloat = 21  // beside the title at every text size
    var body: some View {
        let late = isOverdue(t, now: app.today), c = late ? T.late : store.taskList(t.listID)?.color ?? T.tint
        Button { app.toggle(t) } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle().strokeBorder(c, lineWidth: 1.8).background(Circle().fill(t.done ? c : .clear)).frame(width: 12, height: 12).padding(.top, ringTop)
                VStack(alignment: .leading, spacing: 1) {
                    TimeLine(text: late ? "overdue" : t.timed ? timeText(t.due!, short: true) : "anytime", color: late ? T.late : T.text2)
                    Text(t.title).font(.body).strikethrough(t.done).foregroundStyle(t.done ? T.text2 : T.text).lineLimit(3)
                    if late, let d = t.due { Text("From \(shortDay(d, now: app.today))").font(.caption).foregroundStyle(T.late) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.done ? "\(t.title), done" : "Finish \(t.title)")
        .modifier(TaskDrag(t: t))
        .opacity(app.filter.isEmpty ? 1 : 0.22)  // tasks aren't searched, so the filter fades them with the other non-matches
    }
}

/// Hold an open task and drag it onto an hour to give it that day and time (as on the Mac).
struct TaskDrag: ViewModifier {
    let t: ToDo
    func body(content: Content) -> some View {
        if t.done { content } else { content.draggable("task:" + t.id) { Text(t.title).font(.callout.weight(.semibold)).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) } }
    }
}

/// A task on the calendar: tap the ring to finish it.
struct TaskChip: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    let t: ToDo
    var size: CGFloat = 10
    var body: some View {
        let late = isOverdue(t, now: app.today), c = store.taskList(t.listID)?.color ?? T.tint
        Button { app.toggle(t) } label: {
            HStack(spacing: size < 12 ? 4 : 8) {
                Circle().strokeBorder(late ? T.late : c, lineWidth: 1.5).background(Circle().fill(t.done ? c : .clear)).frame(width: size, height: size)
                Text(t.title).lineLimit(1).strikethrough(t.done)
                if late && size >= 12, let d = t.due { Text("from \(shortDay(d, now: app.today))").font(.caption) }
            }
            .foregroundStyle(late ? T.late : t.done ? T.text2 : T.text)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.done ? "\(t.title), done" : "Finish \(t.title)")
        .modifier(TaskDrag(t: t))
        .opacity(app.filter.isEmpty ? 1 : 0.22)  // tasks aren't searched, so the filter fades them with the other non-matches
    }
}

/// An all-day event as a small coloured label.
struct AllDayChip: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    let it: Item
    var body: some View {
        Button { app.open(it) } label: {
            Text(it.shownTitle).font(.caption.weight(.semibold)).lineLimit(1).foregroundStyle(T.text)
                .padding(.horizontal, 5).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
                .background(store.color(it).opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .filterDim(it)
    }
}

struct WeekView: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    @ObservedObject private var weather = WeatherStore.shared  // the iPad's day headers show the forecast
    @ScaledMetric(relativeTo: .caption2) private var gutterRaw: CGFloat = 44
    private var gutter: CGFloat { min(gutterRaw, 80) }  // grows with the phone's text size, capped so three days still fit

    var body: some View {
        let days = app.days
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { d in
                    let today = cal.isDate(d, inSameDayAs: app.today)
                    VStack(spacing: 2) {
                        if app.wide {  // iPad (approved pictures 2026-11-18): "Mon 26", then "31° · 5:32"
                            HStack(spacing: 4) {
                                Text(dateText(d, "EEE")).foregroundStyle(T.text2)
                                Text(dateText(d, "d")).font(.headline).frame(minWidth: 28, minHeight: 28)
                                    .foregroundStyle(today ? .white : T.text).background(today ? T.accent : .clear, in: Circle())
                            }
                            let wx = [app.wx(d).map { degrees($0.hi) }, app.sun(d).map { dateText($0.set, "h:mm") }].compactMap { $0 }
                            if !wx.isEmpty { Text(wx.joined(separator: " · ")).font(.caption).foregroundStyle(T.text2).lineLimit(1).minimumScaleFactor(0.8) }
                        } else {
                            Text(dateText(d, "EEE")).font(.caption).foregroundStyle(T.text2)
                            Text(dateText(d, "d")).font(.headline).frame(width: 30, height: 30)
                                .foregroundStyle(today ? .white : T.text).background(today ? T.accent : .clear, in: Circle())
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 10).padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
            HStack(alignment: .top, spacing: 0) {
                Text("tasks").font(.caption2).foregroundStyle(T.text2).lineLimit(1).minimumScaleFactor(0.6).padding(.leading, 6).padding(.top, 6).frame(width: gutter, alignment: .leading)
                ForEach(days, id: \.self) { d in
                    VStack(alignment: .leading, spacing: 3) {
                        let open = dayTasks(store, d, now: app.today).filter { !$0.done }
                        ForEach(open.prefix(2)) { TaskChip(t: $0).font(.caption) }
                        if open.count > 2 {
                            Button("+\(open.count - 2) more") { app.tab = .tasks }.font(.caption).foregroundStyle(T.text2).buttonStyle(.plain)
                        }
                        ForEach(store.shown(on: d).filter(\.allDay)) { AllDayChip(it: $0) }
                    }
                    .padding(.horizontal, 3).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
            HourGrid(days: days, wide: false)
        }
    }
}

/// The tasks shown on a day's tasks row: due that day without a time, and anything overdue on today.
@MainActor func dayTasks(_ store: Store, _ d: Date, now: Date) -> [ToDo] {
    store.todos.filter { !store.hiddenLists.contains($0.listID) && taskRowDay($0, now: now) == cal.startOfDay(for: d) }
        .sorted { ($0.done ? 1 : 0, $0.title) < ($1.done ? 1 : 0, $1.title) }
}

/// The day (2026-11-06 design): the date with how many events and the weather, the all-day row, then the hours.
struct DayView: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    @ObservedObject private var weather = WeatherStore.shared
    @ScaledMetric(relativeTo: .caption2) private var gutterRaw: CGFloat = 44
    private var gutter: CGFloat { min(gutterRaw, 80) }  // lines up with the hour labels

    var body: some View {
        let d = app.anchor, items = store.shown(on: d), tasks = dayTasks(store, d, now: app.today), allDay = items.filter(\.allDay)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                // The iPad's title row already shows the date (John 2026-11-19), so only the summary stays there.
                if !app.wide { Text(dateText(d, "EEEE, MMMM d")).font(.title2.bold()).lineLimit(2).accessibilityAddTraits(.isHeader) }
                Text(summary(d, count: items.count)).font(.footnote).foregroundStyle(T.text2)
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
            if !tasks.isEmpty || !allDay.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day").font(.caption2).foregroundStyle(T.text2).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: gutter).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tasks) { TaskChip(t: $0, size: 14).font(.subheadline) }
                        ForEach(allDay) { AllDayChip(it: $0) }
                    }
                    .padding(.vertical, 6).padding(.trailing, 8)
                }
                .frame(minHeight: 39, alignment: .top)
                .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 0.5) }
            }
            Rectangle().fill(T.line).frame(height: 0.5)
            HourGrid(days: [d], wide: true)
        }
    }

    /// "3 events · 68° and sunny · sunset 5:31"
    private func summary(_ d: Date, count: Int) -> String {
        [count == 0 ? "No events" : count == 1 ? "1 event" : "\(count) events",
         app.wx(d).map { "\(degrees($0.hi)) and \(wxLook($0.code).words.lowercased())" },
         app.sun(d).map { "sunset \(dateText($0.set, "h:mm"))" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The scrolling hours with the events, drive times, timed tasks and the now line.
struct HourGrid: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var away = false
    @GestureState private var held: DragLive? = nil  // iOS 17: the event held in a finger now; it clears itself when the finger lifts or the touch is cancelled
    @State private var pressed: DragLive? = nil  // iOS 18 and later: the same, from HoldDrag
    let days: [Date]
    let wide: Bool
    private var hourH: CGFloat { Look.hourHeight }  // Hour height and How packed, as on the Mac (redraws on app.look)
    @ScaledMetric(relativeTo: .caption2) private var gutterRaw: CGFloat = 44
    private var gutter: CGFloat { min(gutterRaw, 80) }  // same as the week's day headers

    var body: some View {
        ScrollViewReader { sv in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { h in
                            ZStack(alignment: .topLeading) {  // the line sits 8 below the row's top, so a row scrolled to the top keeps its label
                                Rectangle().fill(T.line).frame(height: 1).offset(y: 8)
                                Text(h == 12 ? "Noon" : minuteText(h * 60, short: true)).font(.caption2).foregroundStyle(T.text2).lineLimit(1).minimumScaleFactor(0.6)
                                    .frame(maxWidth: gutter - 8, alignment: .leading)
                                    .padding(.trailing, 2).background(T.bg).offset(x: 6, y: 1)
                            }
                            .frame(height: hourH, alignment: .top).id(h)
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(days, id: \.self) { d in column(d).zIndex(live?.day == d ? 1 : 0) }
                    }
                    .padding(.leading, wide ? gutter + 8 : gutter).padding(.top, 8)
                }
                .padding(.bottom, 8)
            }
            .scrollDisabled(holding != nil)
            .onChange(of: holding?.id) {
                if holding != nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); app.dragUntil = .distantFuture }
                else { app.dragUntil = Date().addingTimeInterval(0.4) }
            }
            .onChange(of: holding?.minutes) { if holding != nil { UISelectionFeedbackGenerator().selectionChanged() } }
            // Like the Mac: the current hour's row sits mid-view on opening and each time the app comes back to the front.
            .onAppear { DispatchQueue.main.async { centre(sv) } }
            .onChange(of: app.anchor) { centre(sv) }
            .onChange(of: scenePhase) {
                if scenePhase == .background { away = true }  // a pulled-down Control Center only reaches .inactive: no jump back
                else if scenePhase == .active && away {
                    away = false
                    if !app.sample { app.today = Date() }  // the minute clock may not have run yet after a sleep
                    centre(sv)
                }
            }
        }
    }

    private func centre(_ sv: ScrollViewProxy) { sv.scrollTo(cal.component(.hour, from: app.today), anchor: .center) }

    private func y(_ t: Date, _ day: Date) -> CGFloat {
        let m = min(1440, max(0, t.timeIntervalSince(day) / 60))
        return CGFloat(m) / 60 * hourH
    }

    private var holding: DragLive? { held ?? pressed }
    private var live: DragLive? { holding ?? app.demoDrag }

    /// The event as it would be saved if the finger lifted now.
    private func lifted(_ it: Item, _ l: DragLive, column: Date) -> Item {
        if l.stretch { return DragMath.stretch(it, minutes: l.minutes) }
        return DragMath.move(it, minutes: l.minutes, days: shift(l, from: column))
    }

    /// Whole days over, from the column it started in; it stays inside the days on screen.
    private func shift(_ l: DragLive, from day: Date) -> Int {
        guard !l.stretch, let i = days.firstIndex(of: day) else { return 0 }
        return dayShift(columns: min(max(l.columns, -i), days.count - 1 - i), from: day, in: days)
    }

    private func column(_ day: Date) -> some View {
        let list = store.shown(on: day).filter { !$0.allDay }
        let ln = lanes(list)
        let timed = store.todos.filter { $0.timed && !$0.done && !store.hiddenLists.contains($0.listID) && $0.due.map { cal.isDate($0, inSameDayAs: day) } == true }
        return GeometryReader { g in ZStack(alignment: .topLeading) {
            OffHours(day: day)
            // A tap on an empty time starts a new event there (events and tasks sit above and take their own taps).
            Color.clear.contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { v in app.addStart = DragMath.slot(on: day, y: v.location.y, hourH: hourH); app.adding = "" })
                .accessibilityHidden(true)
            ForEach(list) { it in
                let pos = ln[it.id] ?? (0, 1)
                let w = g.size.width / CGFloat(max(pos.1, 1))
                let top = y(it.start, day)
                let l = live?.id == it.id ? live : nil
                let shown = l.map { lifted(it, $0, column: day) } ?? it
                let cols = l.map { l in l.stretch ? 0 : days.firstIndex(of: day).map { i in min(max(l.columns, -i), days.count - 1 - i) } ?? 0 } ?? 0
                if let m = app.drive[it.id], top > 0, l == nil {
                    let h = CGFloat(m) / 60 * hourH
                    DriveBlock(minutes: m, color: store.color(it)).frame(width: w - 4, height: min(h, top)).offset(x: CGFloat(pos.0) * w + 2, y: top - min(h, top) - 2)
                }
                let h0 = max(22, y(it.end, day) - top - 2)
                let h = l == nil ? h0 : max(22, CGFloat(shown.end.timeIntervalSince(shown.start)) / 3600 * hourH - 2)
                let writable = store.calendar(it.calendarID)?.writable == true
                EventBlock(it: shown, wide: wide, lifted: l != nil)
                    .frame(width: w - 4, height: h)
                    .modifier(Holdable(grid: self, it: it, column: day, width: g.size.width, stretch: false, on: writable))
                    .overlay(alignment: .bottom) {
                        if writable {
                            Color.clear.frame(height: min(22, h0 / 2)).contentShape(Rectangle())
                                .onTapGesture { app.open(it) }
                                .modifier(Holdable(grid: self, it: it, column: day, width: g.size.width, stretch: true, on: true))
                                .accessibilityHidden(true)
                        }
                    }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in app.say("This calendar is read only.") }, including: writable ? .none : .all)
                    .accessibilityAction(named: "Move 15 minutes later") { if writable { _ = app.change(DragMath.move(it, minutes: 15), from: it, "Moved") } }
                    .accessibilityAction(named: "Move 15 minutes earlier") { if writable { _ = app.change(DragMath.move(it, minutes: -15), from: it, "Moved") } }
                    .overlay(alignment: top < 44 ? .bottom : .top) { if l != nil { HoldPill(it: shown, stretch: l?.stretch == true).offset(y: top < 44 ? 30 : -30) } }
                    .offset(x: CGFloat(pos.0) * w + 2 + CGFloat(cols) * g.size.width, y: top + (l.map { $0.stretch ? 0 : CGFloat($0.minutes) / 60 * hourH } ?? 0))
                    .zIndex(l != nil ? 2 : 0)
            }
            ForEach(timed) { t in
                TimedTask(t: t, color: store.taskList(t.listID)?.color ?? T.tint)
                    .frame(width: g.size.width - 4, height: hourH / 2 + 6).offset(x: 2, y: y(t.due!, day))
            }
            if cal.isDate(day, inSameDayAs: app.today) {
                let top = y(app.today, day)
                Rectangle().fill(T.accent).frame(width: g.size.width + 4, height: 2).offset(x: -4, y: top)
                Circle().fill(T.accent).frame(width: 10, height: 10).offset(x: -5, y: top - 4)
            }
        } }
        .frame(height: 24 * hourH)
        .overlay(alignment: .leading) { Rectangle().fill(T.line).frame(width: 1) }
        // A task dragged here from the tasks row (or a timed task moved) gets this day and time, in 15 minute steps as on the Mac.
        .dropDestination(for: String.self) { ids, loc in
            guard let id = ids.first, id.hasPrefix("task:") else { return false }
            return app.drop(taskID: String(id.dropFirst(5)), at: cal.date(byAdding: .minute, value: min(95, max(0, Int(loc.y / hourH * 4))) * 15, to: day)!)
        }
    }

    /// iOS 18 and later hold with HoldDrag: there SwiftUI's own hold-then-drag stops a quick swipe that starts on an event from scrolling the day (John's video 2026-11-12).
    private struct Holdable: ViewModifier {
        let grid: HourGrid, it: Item, column: Date, width: CGFloat, stretch: Bool, on: Bool
        func body(content: Content) -> some View {
            if !on { content }
            else if #available(iOS 18.0, *) {
                let live = { (d: CGSize) in DragLive(id: it.id, day: column, stretch: stretch, minutes: DragMath.minutes(dy: d.height, hourH: grid.hourH), columns: Int((d.width / width).rounded())) }
                content.gesture(HoldDrag { grid.pressed = $0.map(live) } lifted: { grid.drop(it, live($0), column: column) })
                    .onDisappear { if grid.pressed?.id == it.id && grid.pressed?.stretch == stretch { grid.pressed = nil } }  // a sync removed the held event: never leave the day frozen
            } else { content.gesture(grid.hold(it, column: column, width: width, stretch: stretch)) }
        }
    }

    /// The finger lifted: save the event where it was let go.
    private func drop(_ it: Item, _ l: DragLive, column: Date) {
        let new = lifted(it, l, column: column)
        guard new != it else { return }
        if let f = app.change(new, from: it, l.stretch ? "Changed the length of" : "Moved") { if store.trialOver { app.showUnlock = true } else { app.problem = f.message } }
    }

    /// Press and hold, then drag: moves the event (anywhere on it) or changes its length (its bottom edge). 15 minute steps.
    private func hold(_ it: Item, column: Date, width: CGFloat, stretch: Bool) -> some Gesture {
        func live(_ v: SequenceGesture<LongPressGesture, DragGesture>.Value) -> DragLive? {
            guard case .second(true, let d?) = v else { return nil }
            return DragLive(id: it.id, day: column, stretch: stretch, minutes: DragMath.minutes(dy: d.translation.height, hourH: hourH), columns: Int((d.translation.width / width).rounded()))
        }
        return LongPressGesture(minimumDuration: 0.35).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($held) { v, state, _ in if let l = live(v) { state = l } }
            .onEnded { v in if let l = live(v) { drop(it, l, column: column) } }
    }
}

/// Press and hold, then drag, as UIKit's long press: a finger that moves before the hold is up fails it and stays a scroll.
@available(iOS 18.0, *)
struct HoldDrag: UIGestureRecognizerRepresentable {
    let moved: (CGSize?) -> Void  // finger travel since the hold began; nil when it ends or is cancelled
    let lifted: (CGSize) -> Void  // the finger lifted after this travel
    final class Coordinator { var start: CGPoint? }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.35
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let p = g.location(in: g.view?.window)  // window space: the block moves under the finger, so its own space would jitter
        if g.state == .began { context.coordinator.start = p }
        guard let s = context.coordinator.start else { return moved(nil) }  // never saw this hold begin: ignore it rather than jump the event
        let d = CGSize(width: p.x - s.x, height: p.y - s.y)
        switch g.state {
        case .began, .changed: moved(d)
        case .ended: moved(nil); context.coordinator.start = nil; lifted(d)
        default: moved(nil); context.coordinator.start = nil  // cancelled or failed: nothing is saved
        }
    }
}

/// An event held in a finger: which one, how far (in 15 minute steps and whole columns), and whether the bottom edge is being pulled.
struct DragLive: Equatable {
    var id: String
    var day: Date
    var stretch: Bool
    var minutes: Int
    var columns: Int
}

/// The time it would have, above a held event.
struct HoldPill: View {
    let it: Item, stretch: Bool
    var body: some View {
        Text("\(dateText(it.start, "EEE")) \(timeText(it.start, short: true)) to \(timeText(it.end, short: true))" + (stretch ? " · " + DragMath.length(it) : ""))
            .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 4).background(T.tint, in: Capsule())
    }
}

struct EventBlock: View {
    @EnvironmentObject var app: PhoneState
    @EnvironmentObject var store: Store
    let it: Item
    let wide: Bool
    var lifted = false  // held in a finger: raised, with a grip at the bottom edge
    var body: some View {
        let c = store.color(it)
        VStack(alignment: .leading, spacing: 0) {
            Text(it.shownTitle).fontWeight(.semibold).lineLimit(wide ? 1 : 3).minimumScaleFactor(wide ? 1 : 0.8)
            Text(wide ? ([timeText(it.start, short: true) + " to " + timeText(it.end, short: true)] + (it.place.isEmpty ? [] : [it.place])).joined(separator: " · ") : timeText(it.start, short: true))
                .foregroundStyle(wide ? T.text2 : T.text).lineLimit(1)
        }
        .font(wide ? .subheadline : .caption).foregroundStyle(T.text)
        .padding(.leading, wide ? 10 : 6).padding(.trailing, 4).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(lifted ? c.opacity(0.35) : c.opacity(0.18))
        .background(lifted ? T.bg : .clear)
        .overlay(alignment: .leading) { Rectangle().fill(c).frame(width: wide ? 4 : 3) }
        .overlay(alignment: .bottom) { if lifted { Capsule().fill(c).frame(width: 28, height: 4).padding(.bottom, 3) } }
        .clipShape(RoundedRectangle(cornerRadius: wide ? 8 : 6))
        .filterDim(it, radius: wide ? 8 : 6)
        .shadow(color: .black.opacity(lifted ? 0.28 : 0), radius: 8, y: 3)
        .scaleEffect(lifted ? 1.03 : 1)
        .contentShape(Rectangle())
        .onTapGesture { app.open(it) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The drive before an event: a striped block of its length.
struct DriveBlock: View {
    let minutes: Int
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x: CGFloat = -size.height
            while x < size.width { p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0)); x += 10 }
            ctx.stroke(p, with: .color(color.opacity(0.22)), lineWidth: 5)
        }
        .overlay(alignment: .leading) { Text("\(minutes) min drive").font(.caption2).foregroundStyle(T.text).padding(.leading, 6).lineLimit(1) }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }
}

/// A task with a time, in the grid: a dashed box. Tap to finish it.
struct TimedTask: View {
    @EnvironmentObject var app: PhoneState
    let t: ToDo
    let color: Color
    var body: some View {
        Button { app.toggle(t) } label: {
            (Text(timeText(t.due!, short: true) + " ") + Text(t.title).fontWeight(.semibold))
                .font(.caption).foregroundStyle(T.text).lineLimit(2)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Finish \(t.title), \(timeText(t.due!, short: true))")
        .modifier(TaskDrag(t: t))
        .opacity(app.filter.isEmpty ? 1 : 0.22)  // tasks aren't searched, so the filter fades them with the other non-matches
    }
}

/// Like the Mac: days off in light grey, and (when on in Settings) light stripes over the hours outside work. Behind a full 24-hour column.
struct OffHours: View {
    let day: Date
    // The settings are copied in, so a change in Settings redraws this.
    private let off: Bool, stripe = WorkWeek.stripe, from = WorkWeek.from, to = WorkWeek.to
    init(day: Date) { self.day = day; off = !WorkWeek.isWorkDay(day) }
    var body: some View {
        Canvas { c, size in
            let perMin = size.height / 1440
            if off { c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(T.bg2.opacity(0.6))); return }
            guard stripe else { return }
            for (a, b) in [(0, from), (to, 1440)] where b > a {
                let r = CGRect(x: 0, y: CGFloat(a) * perMin, width: size.width, height: CGFloat(b - a) * perMin)
                c.drawLayer { l in
                    l.clip(to: Path(r))
                    var p = Path()
                    for x in stride(from: -r.height, to: r.width, by: 9) {
                        p.move(to: CGPoint(x: x, y: r.maxY)); p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
                    }
                    l.stroke(p, with: .color(T.bg2), lineWidth: 3)
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Go to date: Apple's month picker; Go jumps the view in use to the picked day.
struct GoToDate: View {
    @State var day: Date
    let go: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            DatePicker("Date", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                .tint(T.tint).padding(.horizontal, 16)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("Go to date").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Go") { go(day); dismiss() }.bold() }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
