// What the window is showing and every action on it: views, the add box, selection, undo and the keyboard (B25).
import SwiftUI
import Intents
import AppKit
import DatelineCore

enum Mode: String, CaseIterable { case day = "Day", week = "Week", month = "Month", quarter = "Quarter", year = "Year" }

// Each of these changes often and few views show it. Apart from AppState, a typed letter, a clock tick or an opened panel doesn't redraw the whole window.
@MainActor final class AddText: ObservableObject {
    @Published var text = ""
    @Published var focused = false
    @Published var calendarID: String?
    @Published var focusAsks = 0  // bumped to put the cursor in the add box
}
@MainActor final class Clock: ObservableObject { @Published var now = Date() }

// What's open around the calendar. MainView, the menus and a task's highlight draw from it; the rest just open and close things.
@MainActor final class Panels: ObservableObject {
    let query = SearchQuery()  // the search text alone, so every event watches it without redrawing on the panels' other changes
    @Published var panelOpen = false { didSet { if panelOpen { openTaskID = nil } } }
    // Phase 4 tasks: the task list (R) and one task's details share the right side with the event details.
    @Published var tasksOpen = false { didSet { if tasksOpen { openTaskID = nil; panelOpen = false; search = "" } } }
    @Published var openTaskID: String? { didSet { if openTaskID != nil { panelOpen = false } } }
    @Published var showShortcuts = false
    @Published var search = "" { didSet { if !search.isEmpty && tasksOpen { tasksOpen = false }; query.text = search.trimmingCharacters(in: .whitespaces) } }  // the toolbar's event search; its results take the right side from the task list, below an open event or task
    @Published var searchPick: String?  // the result shown in the calendar
    @Published var searching = false  // the search field has the cursor (Command F)
    @Published var searchSubmits = 0  // Return in the search field
    @Published var mapOpen = false  // Phase 5: the map of all places (P)
    @Published var subscribing = false  // Phase 7: the Subscribe window
    @Published var reviewing: String?  // the email open in the review window
    @Published var editingSet: CalSet?  // the set editor is open on this (a new one when it is not in the list yet)
    @Published var confirmDelete: Item?
    @Published var jumping = false  // Go to Date (Shift Command T)
    @Published var toast: AppState.Toast?
}

// The task list's own controls.
@MainActor final class TaskPanel: ObservableObject {
    @Published var text = ""
    @Published var filter: String?
    @Published var showDone = false
    @Published var hideNoDate = false
    // Reminders lists left unfolded in the task list's No date part; kept across restarts.
    @Published var openLists = Set(UserDefaults.standard.stringArray(forKey: "openTaskLists") ?? []) { didSet { if Look.saves { UserDefaults.standard.set(Array(openLists), forKey: "openTaskLists") } } }
}

// Redraws only what it wraps when `object` changes.
struct Watching<O: ObservableObject, V: View>: View {
    @ObservedObject var object: O
    @ViewBuilder let content: (O) -> V
    var body: some View { content(object) }
}

// For what shows the time of day: redraws on each clock tick, without its surroundings.
struct OnClock<V: View>: View {
    @ObservedObject var clock: Clock
    @ViewBuilder let content: (Date) -> V
    var body: some View { content(clock.now) }
}

@MainActor
final class AppState: ObservableObject {
    let store: Store
    let addBox = AddText(), clock = Clock(), panels = Panels(), taskPanel = TaskPanel(), quick = QuickBox()
    @Published var mode: Mode = Mode(rawValue: AppState.openOn) ?? Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .day { didSet { if store.access != .sample { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }; reload() } }
    @Published var days: Int = { let d = UserDefaults.standard.integer(forKey: "weekDays"); return [3, 5, 7].contains(d) ? d : 7 }() { didSet { if Look.saves { UserDefaults.standard.set(days, forKey: "weekDays") }; reload() } }
    @Published var anchor: Date { didSet { reload(); if Look.saves && store.access != .sample { UserDefaults.standard.set(anchor, forKey: "anchor"); UserDefaults.standard.set(Date(), forKey: "anchorSaved") } } }
    @Published var clip: Item?  // the event Copy took, for Paste
    var pasteSpot: (day: Date, time: Bool)?  // the empty spot last clicked: an hour (time) or a whole day
    @Published var selectedID: String? { didSet { if selectedID != nil { addBox.focused = false; dropAddCursor() } } }  // a click on an event leaves the add box, so Delete reaches the event
    // The calendars sidebar on the left, hidden with the toolbar's first button or S (John 2026-10-28); kept across restarts.
    @Published var sidebarOpen = UserDefaults.standard.object(forKey: "sidebarOpen") as? Bool ?? true { didSet { if Look.saves { UserDefaults.standard.set(sidebarOpen, forKey: "sidebarOpen") } } }
    var addText: String { get { addBox.text } set { addBox.text = newValue } }
    // Sidebar groups (accounts, Reminders lists) folded shut with a click on the heading, so Coming up fits (James 2026-11-05); kept across restarts.
    @Published var foldedGroups = Set(UserDefaults.standard.stringArray(forKey: "foldedGroups") ?? []) { didSet { if Look.saves && store.access != .sample { UserDefaults.standard.set(foldedGroups.sorted(), forKey: "foldedGroups") } } }
    @Published var bubble: Date?  // the start of a new event being filled in, in a bubble at its day (James 2026-11-05)
    // Settings > Week: the view Dateline starts on; "" = where you left it (John 2026-11-06).
    static var openOn: String { get { UserDefaults.standard.string(forKey: "openOn") ?? "" } set { UserDefaults.standard.set(newValue, forKey: "openOn") } }
    // Settings > Week: what a double-click on an empty spot in a day opens. Off: the side panel, as before.
    static var dayBubble: Bool { get { UserDefaults.standard.bool(forKey: "dayBubble") } set { UserDefaults.standard.set(newValue, forKey: "dayBubble") } }
    @Published var drive: [String: Int] = [:]  // Phase 5: minutes of driving before each coming event with a place
    let trips = Trips()
    private var travelTimer: Timer?
    var alertCheck = Date()  // Phase 6: alerts are checked from here on
    private var alertTimer: Timer?
    var openMain: (() -> Void)?  // brings the main window back, also after it was closed
    let emails: EmailInbox  // Phase 9: forwarded emails waiting to become events
    @Published var look = 0  // bumped when a Look setting changes, to redraw everything
    private var lookSync: Any?  // step 2: a Look choice synced from the iPhone
    private var activeRead: Any?
    @Published var error: String?
    // A new day changes what most views draw (today's mark, overdue tasks), so it redraws everything; a tick within the day doesn't.
    var now: Date {
        get { clock.now }
        set { if !cal.isDate(newValue, inSameDayAs: clock.now) { objectWillChange.send() }; clock.now = newValue; License.shared.tick(newValue) }
    }
    @Published private var undoStack: [() -> Failure?] = []  // published: the Undo menu item greys out from it
    private var monitor: Any?
    private var timer: Timer?, ticks = 0

    struct Toast: Equatable { let text: String; let calendar: String; let id = UUID() }

    init(store: Store, today: Date = Date()) {
        self.store = store
        emails = EmailInbox(sample: store.access == .sample)
        // Back to the date you were on, that same day; a new day opens on today, the view stays.
        let saved = store.access == .sample || !Look.saves ? nil : UserDefaults.standard.object(forKey: "anchorSaved") as? Date
        anchor = cal.startOfDay(for: saved.map { cal.isDate($0, inSameDayAs: today) } == true ? UserDefaults.standard.object(forKey: "anchor") as? Date ?? today : today)  // saved in another time zone, it isn't midnight here
        store.onError = { [weak self] in self?.error = $0 }
        activeRead = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cameBack() } }
        lookSync = NotificationCenter.default.addObserver(forName: Look.synced, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look += 1 } }
        now = today
        reload()
        if store.access != .sample { Assistant.shared.attach(self); WidgetFeed.shared.attach(self) }  // here, not when the window opens: Dateline also runs with its window closed
    }

    // The days the day or week view shows. Week views start on the day you are on, today unless you moved (John 2026-10-30). A 5 day week then skips days off.
    var visibleDays: [Date] {
        switch mode {
        case .day: return [anchor]
        case .week:
            let work = workDaysFromAnchor(1)
            if days == 5 && !work.isEmpty { return [anchor] + work.dropLast() }
            return (0..<(days == 3 ? 3 : 7)).map { addDays(anchor, $0) }  // no working days ticked: the 5 day week shows all 7
        case .month: return monthGrid(anchor)
        case .quarter:
            let q = quarterStart(anchor), a = startOfWeek(q), b = monthGrid(cal.date(byAdding: .month, value: 2, to: q)!).last!
            return (0...cal.dateComponents([.day], from: a, to: b).day!).map { addDays(a, $0) }
        case .year: let y = cal.dateInterval(of: .year, for: anchor)!; return (0..<cal.range(of: .day, in: .year, for: anchor)!.count).map { addDays(y.start, $0) }
        }
    }

    // The working days in the 7 days after (or, going back, before) the anchor, nearest first, so one of each.
    private func workDaysFromAnchor(_ direction: Int) -> [Date] { (1...7).map { addDays(anchor, direction * $0) }.filter(WorkWeek.isWorkDay) }

    var title: String {
        switch mode {
        case .day: return dateText(anchor, "EEEE, MMMM d, yyyy")
        case .week:
            let d = visibleDays, a = d.first!, b = d.last!
            if a == b { return dateText(a, "EEEE, MMMM d, yyyy") }  // one working day
            if cal.isDate(a, equalTo: b, toGranularity: .month) { return dateText(a, "MMMM d") + " to " + dateText(b, "d, yyyy") }
            return dateText(a, "MMM d") + " to " + dateText(b, "MMM d, yyyy")
        case .month: return dateText(anchor, "MMMM yyyy")
        case .quarter: let q = quarterStart(anchor); return dateText(q, "MMMM") + " to " + dateText(cal.date(byAdding: .month, value: 2, to: q)!, "MMMM yyyy")
        case .year: return dateText(anchor, "yyyy")
        }
    }

    // For a narrow window: no year, short month names.
    var shortTitle: String {
        switch mode {
        case .day: return dateText(anchor, "EEE, MMM d")
        case .week: let d = visibleDays; return d.count == 1 ? dateText(d[0], "EEE, MMM d") : dateText(d.first!, "MMM d") + " to " + dateText(d.last!, "MMM d")
        case .month: return dateText(anchor, "MMM yyyy")
        case .quarter: let q = quarterStart(anchor); return dateText(q, "MMM") + " to " + dateText(cal.date(byAdding: .month, value: 2, to: q)!, "MMM yyyy")
        case .year: return dateText(anchor, "yyyy")
        }
    }

    var weekLabel: String {
        let d = visibleDays
        let a = weekNumber(d.first!), b = weekNumber(mode == .month ? addDays(d.last!, -1) : d.last!)
        return a == b ? "Week \(a)" : "Weeks \(a) to \(b)"
    }

    // `changed`: after Dateline itself saved a change, so the menu bar, search and coming up follow too.
    func reload(changed: Bool = false) {
        let d = visibleDays
        store.show(from: addDays(d.first!, -1), to: addDays(d.last!, 2), changed: changed)
    }

    var shownItems: [Item] { store.items.filter { !store.hidden.contains($0.calendarID) } }
    var selected: Item? { selectedID.flatMap { id in store.items.first { $0.id == id } } }
    var openTask: ToDo? { panels.openTaskID.flatMap { id in store.todos.first { $0.id == id } } }
    var sideOpen: Bool { panels.panelOpen || panels.tasksOpen || panels.openTaskID != nil }
    func closeSide() { panels.panelOpen = false; panels.tasksOpen = false; panels.openTaskID = nil; panels.search = "" }
    // Always has words: a toolbar subtitle that comes and goes changes the bar's height.
    var subtitle: String {
        let shown = store.calendars.allSatisfy { !store.hidden.contains($0.id) } ? "All calendars" : store.activeSet.map { $0.name + " set" } ?? "Some calendars"
        return ((mode == .year ? [] : [weekLabel]) + [shown]).joined(separator: " · ")
    }
    func newSet() { openMain?(); panels.editingSet = CalSet(name: "", calendars: store.calendars.map(\.id).filter { !store.hidden.contains($0) }) }
    var canUndo: Bool { !undoStack.isEmpty }
    // Tasks in lists that are ticked in the sidebar: for the list (done ones only with "Show done") and for the calendar (ticked ones stay, struck through).
    var calendarTodos: [ToDo] { store.todos.filter { !store.hiddenLists.contains($0.listID) } }
    var shownTodos: [ToDo] { calendarTodos.filter { taskPanel.showDone || !$0.done } }

    func step(_ n: Int) {
        switch mode {
        case .day: anchor = addDays(anchor, n)
        case .week:
            if days == 5, let next = workDaysFromAnchor(n).last { anchor = next }  // a whole page of working days, none skipped
            else { anchor = addDays(anchor, n * (days == 3 ? 3 : 7)) }
        case .month: anchor = cal.date(byAdding: .month, value: n, to: cal.date(from: cal.dateComponents([.year, .month], from: anchor))!)!
        case .quarter: anchor = cal.date(byAdding: .month, value: 3 * n, to: quarterStart(anchor))!
        case .year: anchor = cal.date(byAdding: .year, value: n, to: cal.dateInterval(of: .year, for: anchor)!.start)!
        }
    }

    // Command 1 = all calendars, Command 2 to 9 = the sets in list order.
    func pickSet(_ n: Int) {
        if n == 1 { store.use(nil) } else if store.sets.indices.contains(n - 2) { store.use(store.sets[n - 2]) } else { NSSound.beep() }
    }

    // Back in front: a new day first, then the days shown read again. Year and quarter views stay in the background: a year's read on the main thread froze the window.
    // shortcut: year and quarter keep the background read, so they can still come back short; read them on the main thread too if that is ever seen.
    func cameBack() {
        guard store.access == .granted else { return }  // at launch access is still being settled, and its own read follows
        let was = anchor
        tick(Date())
        if anchor != was { return }  // a new day: moving the view just read it
        if mode == .year || mode == .quarter { store.refetch() } else { store.rereadNow() }
    }

    func goToday() { anchor = cal.startOfDay(for: Date()) }

    // Past midnight, a view on today moves on with it, even if the app stayed open or the Mac slept for days. A view you paged elsewhere stays.
    func tick(_ date: Date) {
        let newDay = !cal.isDate(date, inSameDayAs: now)
        if newDay, anchor == cal.startOfDay(for: now) { anchor = cal.startOfDay(for: date) }
        now = date
        if newDay { store.refreshSoon() }  // "coming up" counts from today, and moving the view no longer rereads it
    }

    func open(day: Date) { anchor = cal.startOfDay(for: day); mode = .day }

    // MARK: changes, each one undoable with Command Z

    // In Day view a sentence with no day lands on the day shown, as on the phone's + (James 2026-11-17).
    var preview: Parsed { parseSentence(addText, now: Date(), shownDay: mode == .day ? anchor : nil) }
    var addCalendar: CalInfo? { calendar(for: preview, pick: nil).0 }

    var quickPreview: Parsed { let p = parseSentence(quick.text, now: Date()); return quick.pick.map { applying($0, to: p) } ?? p }
    var quickSuggestions: [Item] { quick.pick == nil ? suggestions(parseSentence(quick.text, now: Date()).title, in: store.past()) : [] }

    // The calendar a new event goes to, and why: a typed /code, then the picked past event, then the menu choice, then the Mac's default.
    func calendar(for p: Parsed, pick: Item?) -> (CalInfo?, String) {
        let writable = store.calendars.filter(\.writable)
        if let code = p.calendarCode {
            if let c = matchCalendar(code, in: writable, hidden: store.hidden) { return (c, "(from /\(code))") }
            return (calendar(for: Parsed(start: p.start, end: p.end), pick: pick).0, "(no calendar matches /\(code))")
        }
        if let pick, let c = store.calendar(pick.calendarID), c.writable { return (c, "(from past event)") }
        if addBox.calendarID == nil, let s = store.activeSet, let c = writable.first(where: { $0.id == s.defaultCalendar }) { return (c, "(\(s.name) set)") }
        let c = store.calendar(addBox.calendarID ?? store.defaultCalendarID ?? "") ?? writable.first
        return (c, c?.id == store.defaultCalendarID ? "(your default)" : "")
    }

    // Undo for something that isn't a calendar change (an email thrown away).
    func onUndo(_ f: @escaping () -> Void) { undoStack.append { f(); return nil } }

    // Something more for the last Undo to put back, once its own undo worked.
    func alsoOnUndo(_ f: @escaping () -> Void) {
        guard let u = undoStack.popLast() else { return }
        undoStack.append { let r = u(); if r == nil { f() }; return r }
    }

    // Saves a new event and shows it selected. Nil when it could not be saved (the error is shown).
    @discardableResult
    func add(_ p: Parsed, calendar: CalInfo?) -> Item? {
        switch store.add(p, calendarID: calendar?.id) {
        case .failure(let f): error = f.message; return nil
        case .success(let it):
            undoStack.append { [weak self] in self?.store.delete(it, series: true) }
            if p.repeats == nil { locate(it) }  // a spot saved on a new series would split off its first one
            if !visibleDays.contains(where: { cal.isDate($0, inSameDayAs: it.start) }) { anchor = cal.startOfDay(for: it.start) }  // a double-click on a shown day never moves the view
            reload(changed: true)
            selectedID = store.items.first { $0.id == it.id }?.id ?? store.items.first { $0.title == it.title && $0.start == it.start }?.id ?? it.id
            return it
        }
    }

    // Return in the add box. `edit`: Tab, which adds it and opens its details.
    func commitAdd(edit: Bool = false) {
        guard !addText.trimmingCharacters(in: .whitespaces).isEmpty, add(preview, calendar: addCalendar) != nil else { return }
        addText = ""; addBox.focused = false
        panels.panelOpen = edit
    }

    // Takes the cursor out of the add box only: the toolbar's focus switch does not always let go of it.
    func dropAddCursor() {
        for w in NSApp?.windows ?? [] where w.identifier?.rawValue.hasPrefix("main") == true {  // no NSApp in --selftest
            if let f = (w.firstResponder as? NSTextView)?.delegate as? NSTextField, f.placeholderString == AddBox.placeholder { w.makeFirstResponder(nil) }
        }
    }

    // Puts the cursor in the add box, through AppKit: SwiftUI's focus switch for the toolbar field could go stale, and then N did nothing.
    func takeAddCursor() {
        func field(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.placeholderString == AddBox.placeholder ? $0 : nil } ?? v.subviews.lazy.compactMap(field).first }
        for w in NSApp?.windows ?? [] where w.identifier?.rawValue.hasPrefix("main") == true {
            if let f = (w.contentView?.superview).flatMap(field) { w.makeFirstResponder(f); return }  // the superview holds the toolbar too
        }
    }

    // Return in the quick add box.
    func commitQuick() {
        guard !quick.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard add(quickPreview, calendar: calendar(for: quickPreview, pick: quick.pick).0) != nil else { quick.error = error; error = nil; return }
        quick.text = ""; quick.error = nil
        QuickPanel.shared?.orderOut(nil)
    }

    // Option drag: `it` is the moved copy; the original stays where it was.
    func copy(_ it: Item) {
        guard let c = store.duplicate(it) else { error = store.trialOver ? License.endedMessage : "Couldn't copy the event."; return }
        undoStack.append { [weak self] in self?.store.delete(c) }
        selectedID = store.items.first { $0.id != it.id && $0.title == c.title && $0.start == c.start }?.id ?? c.id  // never the original
    }

    // A double-click on an empty spot in a day.
    func dayDoubleClick(at start: Date) {
        if AppState.dayBubble { selectedID = nil; panels.panelOpen = false; bubble = start } else { newEvent(at: start) }
    }

    func newEvent(at start: Date) {
        var p = Parsed(start: start, end: start.addingTimeInterval(3600)); p.title = "New event"
        guard add(p, calendar: calendar(for: p, pick: nil).0) != nil else { return }  // add reads the days again, so the event and its panel show at once
        panels.panelOpen = true
    }

    func save(_ new: Item) {
        guard let old = store.items.first(where: { $0.id == new.id }) else { return }
        var new = new
        if new.geo == nil, new.place == old.place { new.geo = old.geo }  // the panel's copy predates the lookup below; same place keeps its spot
        guard old != new else { return }
        if let f = store.update(new) { error = f.message; return }
        let moved = new.calendarID != old.calendarID
        if moved { new.id = follow(new) }  // a move can give it a new identifier: the panel, the place lookup and undo all use the new one
        undoStack.append { [weak self] in
            guard let self else { return nil }
            var back = old; back.id = new.id
            if let f = self.store.update(back) { return f }
            if moved { _ = self.follow(back) }
            return nil
        }
        if new.place != old.place { locate(new) }
    }

    // After a calendar move: reads the days now and returns the event's current identifier; an open panel follows it.
    private func follow(_ it: Item) -> String {
        reload(changed: true)
        let now = store.items.first { $0.id == it.id }?.id ?? store.items.first { $0.calendarID == it.calendarID && $0.title == it.title && $0.start == it.start }?.id ?? it.id
        if selectedID == it.id { selectedID = now }
        return now
    }

    // The emoji to every event with the same name (approved picture); Edit > Undo puts back each one's own emoji.
    func emojiToAll(_ same: [Item], _ e: String) -> Bool {
        if let f = store.saveEmoji(same.map { var x = $0; x.emoji = e; return x }) { error = f.message; return false }
        undoStack.append { [weak self] in self?.store.saveEmoji(same) }
        return true
    }

    // A typed place gets its spot from Apple Maps after it saves (the shared Store.findSpot).
    private func locate(_ it: Item) { Task { if let f = await store.findSpot(it) { error = f.message } } }

    func delete(_ it: Item) {
        if let f = store.delete(it) { error = f.message; return }
        if selectedID == it.id { selectedID = nil; panels.panelOpen = false }
        undoStack.append { [weak self] in
            guard let self, let back = self.store.restore(it) else { return Failure("Couldn't put the event back.") }
            self.selectedID = back.id
            return nil
        }
        undoToast(it.title, store.calendar(it.calendarID)?.title ?? "")
    }

    // The "Deleted … Undo" note, gone after 6 seconds.
    private func undoToast(_ text: String, _ calendar: String) {
        panels.toast = Toast(text: text, calendar: calendar)
        let t = panels.toast
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.panels.toast == t { self?.panels.toast = nil } }
    }

    // MARK: tasks

    // Deletes a Reminders task, with the same Undo note as an event (approved before/after 7N9DV48Nb2imamZS91VDxA, John 2026-11-06).
    // An A4 task lives in the vault and keeps its own Done tick.
    func deleteTask(_ t: ToDo) {
        guard t.a4 == nil else { error = "A4 tasks are ticked done, not deleted, in Dateline."; return }
        if let f = store.deleteTask(t) { error = f.message; return }
        if panels.openTaskID == t.id { panels.openTaskID = nil }
        undoStack.append { [weak self] in
            guard let self else { return nil }
            if case .failure(let f) = self.store.addTask(t, listID: t.listID) { return Failure("Couldn't put the task back: \(f.message)") }
            return nil
        }
        undoToast(t.title, store.taskList(t.listID)?.title ?? "Reminders")
    }

    func saveTask(_ new: ToDo) {
        guard let old = store.todos.first(where: { $0.id == new.id }), old != new else { return }
        if new.a4?.repeating == true, new.done != old.done {
            // The engine's tick is a toggle, and undo is offered only once it worked.
            if let f = store.a4Tick(old, then: { [weak self] in self?.undoStack.append { [weak self] in self?.store.a4Tick(old) } }) { error = f.message }
            return
        }
        if let f = store.updateTask(new) { error = f.message; return }
        undoStack.append { [weak self] in self?.store.updateTask(old) }
    }

    func toggle(_ t: ToDo) { var n = t; n.done.toggle(); saveTask(n) }

    // Return in the task list's add box: "Call the bank Friday 3pm" is due Friday at 3; no day or time means no due date.
    func commitTask() {
        let text = taskPanel.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        let p = parseSentence(text, now: Date())
        // shortcut: with a day or time, the parser's title plus "at <place>" is kept, so short codes like /List are dropped; keep the whole text when that bites.
        let title = !p.dateGiven || p.title.isEmpty ? text : p.place.isEmpty ? p.title : "\(p.title) at \(p.place)"
        var t = ToDo(id: "", listID: "", title: title)
        if p.dateGiven { t.due = p.allDay ? cal.startOfDay(for: p.start) : p.start; t.timed = !p.allDay }
        switch store.addTask(t, listID: taskPanel.filter) {
        case .failure(let f): error = f.message
        case .success(let added):
            taskPanel.text = ""; undoStack.append { [weak self] in self?.store.deleteTask(added) }
            if added.due == nil { taskPanel.openLists.insert(added.listID) }  // so a new no-date task is not hidden in a folded list
        }
    }

    // A task dropped on the day grid takes that day and time.
    func drop(taskID: String, at time: Date) {
        guard let t = store.todos.first(where: { $0.id == taskID }) else { return }
        saveTask(dropped(t, at: time))
    }

    func undo() {
        guard let u = undoStack.popLast() else { NSSound.beep(); return }
        panels.toast = nil
        if let f = u() { error = f.message }
    }

    // Option Up / Down: 15 minutes earlier or later.
    func nudge(_ minutes: Int) {
        guard var it = selected, !it.allDay, store.calendar(it.calendarID)?.writable == true else { return }
        let len = it.end.timeIntervalSince(it.start)
        it.start = snapped(it.start, by: minutes); it.end = it.start.addingTimeInterval(len)
        save(it)
    }

    // Up / Down: the previous or next event on screen, by start time.
    func selectNext(_ dir: Int) {
        let d = visibleDays
        let list = shownItems.filter { it in d.contains { it.end > $0 && it.start < addDays($0, 1) } }  // a 5 day week can skip days off
        guard !list.isEmpty else { return }
        if let i = list.firstIndex(where: { $0.id == selectedID }) {
            selectedID = list[max(0, min(list.count - 1, i + dir))].id
        } else {
            selectedID = (dir > 0 ? list.first(where: { $0.end > Date() }) ?? list.first : list.last)!.id
        }
    }

    // MARK: keyboard

    func startKeys() {
        guard monitor == nil else { return }  // the window can appear again after being closed
        registerQuick()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in
            guard let self else { return }
            self.tick(Date()); MenuBar.shared.update(self)
            // A4's notes every 2 minutes, not every 30 seconds (each read opens every task note); coming back to Dateline reads them at once.
            self.ticks += 1; if self.ticks % 4 == 0 { self.store.reloadA4() }
        } }
        timer?.tolerance = 5  // slack lets the Mac bundle wake-ups
        if store.access != .sample { Here.shared.start() }
        travelTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in Here.shared.refresh(); self?.planTravel(); self?.store.refreshSubs(); self?.store.refreshAccounts() } }
        travelTimer?.tolerance = 30
        alertTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkAlerts() } }
        alertTimer?.tolerance = 2
        if store.access != .sample, INFocusStatusCenter.default.authorizationStatus == .notDetermined { INFocusStatusCenter.default.requestAuthorization { _ in } }  // asks once, so a Focus can keep the full screen alert away
        MenuBar.shared.update(self)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.key(e) ? nil : e
        }
    }

    // Returns true when the key was used. Letters are left alone while typing in a field.
    func key(_ e: NSEvent) -> Bool {
        if quick.recordingKey || EventKeys.shared.recording != nil { return false }
        if e.window is QuickPanel { return quickKey(e) }
        if e.keyCode == 53 && panels.showShortcuts { panels.showShortcuts = false; return true }  // Esc on the shortcut list, which is its own window
        // The map is its own window too: Esc or a plain P closes it.
        if panels.mapOpen, e.keyCode == 53 || (e.charactersIgnoringModifiers == "p" && e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty) { panels.mapOpen = false; return true }
        if e.window?.identifier?.rawValue.hasPrefix("main") != true { return false }  // Settings, or the main window is closed
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let responder = e.window?.firstResponder  // the window the key came from
        let typing = responder is NSText || responder is NSDatePicker
        if e.keyCode == 48, addBox.focused, mods.isEmpty || mods == .shift { commitAdd(edit: true); return true }  // Tab in the add box
        if mods == .command && e.charactersIgnoringModifiers == "z" && !typing { undo(); return true }
        if e.keyCode == 53 {  // Escape
            if panels.showShortcuts { panels.showShortcuts = false; return true }
            if panels.confirmDelete != nil { panels.confirmDelete = nil; return true }
            if addBox.focused || !addText.isEmpty { addText = ""; addBox.focused = false; dropAddCursor(); return true }
            if panels.panelOpen { panels.panelOpen = false; NSApp.keyWindow?.makeFirstResponder(nil); return true }
            if panels.openTaskID != nil { panels.openTaskID = nil; NSApp.keyWindow?.makeFirstResponder(nil); return true }
            if !panels.search.isEmpty && (!typing || panels.searching) { panels.search = ""; panels.searching = false; return true }  // not while typing in another field
            if panels.tasksOpen { panels.tasksOpen = false; return true }
            if selectedID != nil { selectedID = nil; return true }
            return false
        }
        if mods == .command && e.charactersIgnoringModifiers == "f" && !typing { panels.searching = true; return true }  // here, not as a menu key: in a text field Command F stays the Mac's own Find
        if typing || panels.confirmDelete != nil || panels.showShortcuts || panels.mapOpen || error != nil { return false }
        if mods == .command, let n = Int(e.charactersIgnoringModifiers ?? ""), (1...9).contains(n) { pickSet(n); return true }
        if let a = EventKeys.shared.action(for: e) { return runEventKey(a) }
        if !panels.search.isEmpty, responder is NSTableView, [125, 126].contains(e.keyCode) { return false }  // arrows move through the search results
        switch (e.keyCode, mods) {
        case (123, []): step(-1); return true
        case (124, []): step(1); return true
        case (126, []): selectNext(-1); return true
        case (125, []): selectNext(1); return true
        case (126, .option): nudge(-15); return true
        case (125, .option): nudge(15); return true
        case (36, []), (76, []): if selectedID != nil { panels.panelOpen = true; return true }; return false
        case (51, []), (117, []):
            if let s = selected { panels.confirmDelete = s; return true }
            if let t = openTask, t.a4 == nil { deleteTask(t); return true }
            return false
        default: break
        }
        guard mods.subtracting(.shift).isEmpty else { return false }
        switch e.charactersIgnoringModifiers {
        case "n": addBox.focusAsks += 1
        case "t": goToday()
        case "r": panels.tasksOpen.toggle()
        case "p": panels.mapOpen = true
        case "s": sidebarOpen.toggle()
        case "1": mode = .day
        case "2": mode = .week
        case "3": mode = .month
        case "4": mode = .quarter
        case "5": mode = .year
        case "?", "/": panels.showShortcuts.toggle()
        default: return false
        }
        return true
    }

    // Keys in the quick add box: Esc closes, Tab uses the highlighted past event, Up / Down move between past events.
    func quickKey(_ e: NSEvent) -> Bool {
        let list = quickSuggestions
        switch e.keyCode {
        case 53: QuickPanel.shared?.orderOut(nil)
        case 48: if list.indices.contains(quick.sel) { quick.pick = list[quick.sel] }
        case 125, 126: if !list.isEmpty { quick.sel = (quick.sel + (e.keyCode == 125 ? 1 : list.count - 1)) % list.count }
        default: return false
        }
        return true
    }
}
