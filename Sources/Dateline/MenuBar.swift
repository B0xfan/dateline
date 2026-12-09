// Phase 6 (approved mockup, 2026-10-28): the menu bar icon and its menu of today's events and tasks. Saved on this Mac.
import SwiftUI
import AppKit
import DatelineCore

enum MenuIcon {
    static let shows = ["Calendar icon with today's date", "Day and date", "Week number", "What's next"]
    private static let d = UserDefaults.standard
    static var on = d.object(forKey: "menuIcon") as? Bool ?? true { didSet { if Look.saves { d.set(on, forKey: "menuIcon") } } }
    static var show = d.object(forKey: "menuShows") as? Int ?? 0 { didSet { if Look.saves { d.set(show, forKey: "menuShows") } } }
    static func reset() { Look.saves = false; on = true; show = 3 }
}

// The words next to the icon. "What's next": the next event today, shortened; nil when the day is clear (the icon alone).
func menuWords(_ show: Int, now: Date, today: [Item]) -> String? {
    switch show {
    case 1: return dateText(now, "EEE d")
    case 2: return "W\(weekNumber(now))"
    case 3:
        guard let n = today.filter({ !$0.allDay && $0.start > now }).min(by: { $0.start < $1.start }) else { return nil }
        let t = n.title.count > 18 ? String(n.title.prefix(17)).trimmingCharacters(in: .whitespaces) + "…" : n.title
        return "\(t) in \(span((n.start.timeIntervalSince(now) / 60).rounded(.up) * 60))"
    default: return nil
    }
}

// The events the menu lists for a day: any that touch it (a trip shows on each of its days), first to last.
func menuEvents(_ items: [Item], day: Date, keep: (Item) -> Bool) -> [Item] {
    let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
    return items.filter { $0.start < next && ($0.start >= day || $0.end > day) && keep($0) }.sorted { $0.start < $1.start }
}

// The tasks the menu lists for a day: today also lists overdue ones, another day only those due that day.
// A4 tasks that show on the calendar as events stay out (except overdue ones, on today).
func menuTasks(_ todos: [ToDo], day: Date, now: Date, onCalendar: (ToDo) -> Bool) -> [ToDo] {
    let isToday = cal.isDate(day, inSameDayAs: now)
    return todos.filter { t in
        !t.done && (!onCalendar(t) || (isToday && isOverdue(t, now: now)))
            && t.due.map { isToday ? cal.startOfDay(for: $0) <= cal.startOfDay(for: now) : cal.isDate($0, inSameDayAs: day) } == true
    }
}

// Calendar outline with the day's number, drawn as a template so it follows the menu bar's light or dark.
func dateIcon(_ day: Int) -> NSImage {
    let img = NSImage(size: NSSize(width: 17, height: 16), flipped: true) { _ in
        let r = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.5, width: 15, height: 13.5), xRadius: 3, yRadius: 3)
        r.lineWidth = 1.4; NSColor.black.setStroke(); r.stroke()
        NSBezierPath.fill(NSRect(x: 1, y: 1.5, width: 15, height: 3))
        let s = "\(day)" as NSString, a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5, weight: .bold), .foregroundColor: NSColor.black]
        let w = s.size(withAttributes: a)
        s.draw(at: NSPoint(x: 8.5 - w.width / 2, y: 4.3), withAttributes: a)
        return true
    }
    img.isTemplate = true
    return img
}

// Quick add's shortcut the Mac way: "Control Option Space" is ⌃⌥Space.
func keySymbols(_ name: String) -> String {
    name.split(separator: " ").map { ["Control": "⌃", "Option": "⌥", "Shift": "⇧", "Command": "⌘"][String($0)] ?? String($0) }.joined()
}

@MainActor
final class MenuBar: NSObject {
    static let shared = MenuBar()
    private var item: NSStatusItem?
    private let pop = NSPopover()
    private weak var app: AppState?

    // On launch and after every Settings change. Off: the icon leaves the menu bar.
    func update(_ app: AppState) {
        self.app = app
        guard MenuIcon.on else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item?.button?.target = self
            item?.button?.action = #selector(click)
            pop.behavior = .transient
        }
        let now = Date()
        let words = menuWords(MenuIcon.show, now: now, today: today(app, now))
        guard let b = item?.button else { return }
        b.image = MenuIcon.show == 0 || MenuIcon.show == 3 ? dateIcon(cal.component(.day, from: now)) : nil
        b.imagePosition = .imageLeading
        b.title = words.map { b.image == nil ? $0 : " " + $0 } ?? ""
    }

    func today(_ app: AppState, _ now: Date) -> [Item] {
        app.store.soon.filter { !app.store.hidden.contains($0.calendarID) && cal.isDate($0.start, inSameDayAs: now) }.sorted { $0.start < $1.start }
    }

    @objc private func click() {
        guard let app, let b = item?.button else { return }
        if pop.isShown { pop.performClose(nil); return }
        pop.contentViewController = NSHostingController(rootView: MenuDrop(app: app, store: app.store, now: Date()) { [weak self] in self?.pop.performClose(nil) })
        pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
    }
}

// The menu under the icon (the mockup's dropdown). The small month on top (approved mockup 2026-11-28) picks the day the list shows.
struct MenuDrop: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject private var snoozes = Snoozes.shared
    let now: Date
    let close: () -> Void
    @State private var day: Date  // the day the list shows; each opening starts on today
    @State private var month: Date  // first day of the small month on show
    @State private var events: [Item]  // the day's events, read when the day or the calendars change, never while drawing

    init(app: AppState, store: Store, now: Date, start: Date? = nil, close: @escaping () -> Void) {
        self.app = app; self.store = store; self.now = now; self.close = close
        let d = cal.startOfDay(for: start ?? now)  // start: another day, for the pictures
        _day = State(initialValue: d)
        _month = State(initialValue: Self.monthOf(d))
        _events = State(initialValue: Self.read(store, d))
    }

    static func monthOf(_ d: Date) -> Date { cal.dateInterval(of: .month, for: d)?.start ?? d }
    // Every day the same rule: no hidden calendars, no sunrise or moon lines, no time blocks.
    static func read(_ store: Store, _ day: Date) -> [Item] {
        menuEvents(store.between(day, cal.date(byAdding: .day, value: 1, to: day) ?? day), day: day) {
            !store.hidden.contains($0.calendarID) && store.sub($0.calendarID)?.kind == nil && !isBlocks($0.calendarID)
        }
    }

    var body: some View {
        let isToday = cal.isDate(day, inSameDayAs: now)
        let tasks = menuTasks(app.calendarTodos, day: day, now: now) { app.store.a4OnCalendar($0) }
        VStack(alignment: .leading, spacing: 0) {
            MonthGrid(month: $month, selected: day, today: now, cell: 26) { d in
                day = cal.startOfDay(for: d)
                if !cal.isDate(d, equalTo: month, toGranularity: .month) { month = Self.monthOf(d) }
            }
            .padding(.horizontal, 4)
            Palette.line.frame(height: 1).padding(.horizontal, 4).padding(.vertical, 4)
            let waiting = snoozes.waiting(now)  // approved mockup 2026-12-09: only while something is snoozed
            if !waiting.isEmpty {
                HStack { Text("Snoozed").fontWeight(.semibold); Spacer(); Text("\(waiting.count)").foregroundStyle(Palette.text3) }
                    .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 4)
                ForEach(waiting) { s in
                    HStack(spacing: 8) {
                        Circle().fill(store.soon.first { $0.id == s.id }.map(store.color) ?? Palette.accent).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(s.title).lineLimit(1)
                            Text("back at " + timeText(s.until)).font(.ui(12)).foregroundStyle(Palette.text2)
                        }
                        Spacer(minLength: 6)
                        if !s.leave, let it = store.soon.first(where: { $0.id == s.id }) { small("Show now") { close(); snoozes.stop(s.id); FullAlert.show([it], app: app) } }  // asked for: shown even in a Focus
                        small(nil) { snoozes.stop(s.id) }.help("Stop this snooze").accessibilityLabel("Stop this snooze")
                    }.padding(.horizontal, 8).padding(.vertical, 4)
                }
                Palette.line.frame(height: 1).padding(.horizontal, 4).padding(.vertical, 4)
            }
            HStack {
                Text((isToday ? "Today · " : "") + dateText(day, "EEE MMM d")).fontWeight(.semibold)
                Spacer()
                if isToday { Text("Week \(weekNumber(now))").foregroundStyle(Palette.text3) } else {
                    Button("Back to today") { day = cal.startOfDay(for: now); month = Self.monthOf(now) }
                        .buttonStyle(.plain).font(.ui(12)).foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 8)
            if events.isEmpty && tasks.isEmpty { Text(isToday ? "Nothing on today" : "Nothing on this day").foregroundStyle(Palette.text3).padding(.horizontal, 8).padding(.vertical, 4) }
            ForEach(events) { it in
                row(Circle().fill(store.color(it)), it.shownTitle, it.allDay ? "all day" : timeText(it.start)) { close(); app.openEvent(it) }
            }
            ForEach(tasks) { t in
                row(Circle().strokeBorder(store.taskList(t.listID)?.color ?? Palette.accent, lineWidth: 1.5), t.title, "task") {
                    close(); app.openMain?(); NSApp.activate(); app.panels.openTaskID = t.id
                }
            }
            Palette.line.frame(height: 1).padding(.horizontal, 4).padding(.vertical, 4)
            command("Quick add…", keySymbols(app.quick.name)) { close(); QuickPanel.toggle(app) }
            command("Open Dateline", nil) { close(); app.openMain?(); NSApp.activate() }
        }
        .font(.ui(13)).foregroundStyle(Palette.text)
        .padding(8).frame(width: 300)
        .onChange(of: day) { events = Self.read(store, day) }
        .onChange(of: store.revision) { events = Self.read(store, day) }
    }

    func row<S: View>(_ mark: S, _ title: String, _ when: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 8) {
                mark.frame(width: 8, height: 8)
                Text(title).lineLimit(1)
                Spacer(minLength: 6)
                Text(when).foregroundStyle(Palette.text3).monospacedDigit()
            }.padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(MenuRowStyle())
    }

    // Show now, or the cross that stops a snooze.
    func small(_ t: String?, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Group { if let t { Text(t).padding(.horizontal, 10) } else { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text2).frame(width: 26) } }
                .font(.ui(12)).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.field)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func command(_ t: String, _ key: String?, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack { Text(t); Spacer(); if let key { Text(key).font(.ui(11)).foregroundStyle(Palette.text2) } }
                .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(MenuRowStyle())
    }
}

// The row under the pointer is highlighted, like a Mac menu.
struct MenuRowStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background(RoundedRectangle(cornerRadius: 8).fill(hover || c.isPressed ? Palette.accentSoft : .clear)).onHover { hover = $0 }
    }
}

// The Menu bar tab in Settings.
struct MenuBarSettings: View {
    @ObservedObject var app: AppState
    @State private var on = MenuIcon.on
    @State private var show = MenuIcon.show

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Show Dateline in the menu bar", isOn: Binding(get: { on }, set: { on = $0; MenuIcon.on = $0; MenuBar.shared.update(app) })).toggleStyle(.switch).controlSize(.small)
            VStack(spacing: 8) {
                ForEach(MenuIcon.shows.indices, id: \.self) { i in
                    let picked = i == show
                    Button { show = i; MenuIcon.show = i; MenuBar.shared.update(app) } label: {
                        HStack(spacing: 12) {
                            Circle().strokeBorder(picked ? Palette.accent : Palette.text3, lineWidth: picked ? 4 : 1.5).frame(width: 16, height: 16)
                            Text(MenuIcon.shows[i])
                            Spacer()
                            OnClock(clock: app.clock) { chip(i, $0) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(picked ? Palette.accentSoft : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? Palette.accent : Palette.line))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.disabled(!on).opacity(on ? 1 : 0.5)
            Text("\u{201C}What's next\u{201D} shows the next event today, or the icon alone when the day is clear. Long names are shortened so the menu bar stays tidy.")
                .font(.system(size: 12)).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 24).padding(.vertical, 20).frame(width: 620)
    }

    // A sample of what the menu bar shows.
    func chip(_ i: Int, _ now: Date) -> some View {
        let words = i == 3 ? (menuWords(3, now: now, today: MenuBar.shared.today(app, now)) ?? "") : menuWords(i, now: now, today: [])
        return HStack(spacing: 4) {
            if i == 0 || i == 3 { Image(nsImage: dateIcon(cal.component(.day, from: now))).renderingMode(.template) }
            if let words, !words.isEmpty { Text(words) }
        }
        .font(.system(size: 12)).foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.13))
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.87, green: 0.89, blue: 0.92)))
    }
}
