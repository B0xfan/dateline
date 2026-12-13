// The iPhone app (approved phone mockups, John 2026-11-04). Every non-screen part comes from DatelineCore, shared with the Mac.
import SwiftUI
import UIKit
import UserNotifications
import DatelineCore

/// The phone stays upright, except Week, which turns sideways to show the whole week (John 2026-11-06). The iPad turns every way.
final class PhoneDelegate: NSObject, UIApplicationDelegate {
    static var turns = false
    static let pad = UIDevice.current.userInterfaceIdiom == .pad
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.pad ? .all : Self.turns ? .allButUpsideDown : .portrait }
}

/// "iPhone" or "iPad", for every text that names the device Dateline runs on.
let thisDevice = PhoneDelegate.pad ? "iPad" : "iPhone"

@main
struct DatelineApp: App {
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) private var delegate
    @StateObject private var app: PhoneState

    init() {
        let made: PhoneState = MainActor.assumeIsolated {
            License.shared.watchStore()  // Apple's purchases: new, restored, refunded (never in the checks and pictures)
            #if DEBUG
            if let demo = Demo.make() { return demo }  // debug builds only: sample calendars for the checks and pictures, never a real calendar
            #endif
            let real = PhoneState(store: Store(sample: false), today: Date(), sample: false)
            WatchLink.shared.start(real)  // saves the watch's ticks and spoken events
            PhoneWidgetFeed.shared.attach(real)  // the Home Screen widgets' copy, and their ticks
            return real
        }
        _app = StateObject(wrappedValue: made)
    }

    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { RootView().environmentObject(app).environmentObject(app.store) }
            .backgroundTask(.appRefresh(DriveRefresh.id)) { await DriveRefresh.run() }
            .onChange(of: phase) {
                // the pictures and checks never touch the real icon or ask; on leaving too, in case midnight passed with Dateline open
                if !app.sample, phase == .active { Task { await DateBadge.update(ask: true) } }
                if !app.sample, phase == .background { Task { await DateBadge.setToday() } }  // only the number: no re-plan while iOS may suspend us mid-way
                if phase == .active { app.store.refreshSubs(); app.planTravel() }  // subscribed calendars whose update time has come (the Mac checks every 5 minutes)
                if !app.sample, phase == .active { PhoneWidgetFeed.shared.takeTicks() }  // ticks made in a widget while Dateline was closed
                if !app.sample, phase == .active {  // forwarded emails are picked up on opening (John 2026-11-21)
                    Forward.shared.deliver = { [app] mails in
                        let kept = mails.filter(PhoneState.keepForwarded)  // on disk before the server deletes its copy
                        Task { await app.readKeptForwarded() }
                        return kept.map(\.id)
                    }
                    Task { await app.readKeptForwarded() }  // any left from a read cut short last time
                    Task { await Forward.shared.refresh() }
                }
            }
    }
}

/// Today's date as the number on the app icon, as Fantastical and BusyCal do (John 2026-11-06). iOS lets no app redraw its own icon,
/// so a quiet notification at each midnight (a number only: no banner, no sound) moves the number on while Dateline is closed.
@MainActor enum DateBadge {
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "dateBadge") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "dateBadge") }
    }
    // shortcut: 30 midnights ahead (iOS holds 64 waiting); a phone that doesn't open Dateline for a month keeps the last number.
    static let ahead = 30
    private static var turn = 0  // the newest update wins: an older one still running stops at its next step
    /// iOS has badges off for Dateline (false while it hasn't asked yet).
    /// Pass nil to ask only whether Dateline's notifications are off as a whole (leave alerts: John 2026-11-19 saw "off" with everything on).
    static func isBlocked(_ k: KeyPath<UNNotificationSettings, UNNotificationSetting>? = \.badgeSetting) async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        if s.authorizationStatus == .denied { return true }
        guard let k, s.authorizationStatus != .notDetermined else { return false }
        return s[keyPath: k] != .enabled
    }
    /// Today's number only, for leaving the app: the waiting midnights stay as they are.
    static func setToday() async {
        guard on, !(await isBlocked()) else { return }
        try? await UNUserNotificationCenter.current().setBadgeCount(Calendar.autoupdatingCurrent.component(.day, from: Date()))
    }
    /// Sets today's number and the next midnights'. Returns false only when iOS has badges off for Dateline (not while it hasn't asked yet).
    @discardableResult static func update(ask: Bool) async -> Bool {
        turn += 1; let me = turn
        let c = UNUserNotificationCenter.current(), cal = Calendar.autoupdatingCurrent  // follows the phone's time zone on a trip
        c.removePendingNotificationRequests(withIdentifiers: (1...ahead).map { "date-badge-\($0)" })
        guard on else { try? await c.setBadgeCount(0); return true }
        let s = await c.notificationSettings()
        if s.authorizationStatus == .notDetermined {
            guard ask else { return true }
            // one ask for everything: iOS never asks twice, so the leave alerts' banner and sound are asked for here too
            guard (try? await c.requestAuthorization(options: [.badge, .alert, .sound])) == true else { return false }
        } else if s.authorizationStatus == .denied || s.badgeSetting != .enabled { return false }
        guard turn == me, on else { return true }
        let today = cal.startOfDay(for: Date())
        try? await c.setBadgeCount(cal.component(.day, from: today))
        for i in 1...ahead {
            guard turn == me, on else { return true }
            let day = cal.date(byAdding: .day, value: i, to: today)!
            let n = UNMutableNotificationContent()
            n.badge = NSNumber(value: cal.component(.day, from: day))
            let at = UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: day), repeats: false)
            try? await c.add(UNNotificationRequest(identifier: "date-badge-\(i)", content: n, trigger: at))
        }
        return true
    }
}

struct Toast: Identifiable { let id = UUID(); var text: String }

/// What the screens share: which tab and view are showing, the day in view, and the open sheets.
@MainActor
final class PhoneState: ObservableObject {
    enum Mode: String, CaseIterable { case list = "List", day = "Day", week = "Week", month = "Month", quarter = "Quarter", year = "Year" }
    enum Tab: String, CaseIterable {
        case calendar = "Calendar", tasks = "Tasks", places = "Places", settings = "Settings"
    }

    let store: Store
    let sample: Bool  // sample calendars: tests and pictures
    @Published var today: Date
    @Published var mode: Mode = .list { didSet { listDay = nil; monthPick = nil; reload(); turnRule(); if !autoMode { listBeforeWide = false; if !sample { UserDefaults.standard.set(mode.rawValue, forKey: "mode") } } } }  // the list is the main screen (approved mockup, John 2026-11-05); a view picked by hand stays when the iPad narrows
    // Settings > Week: the view Dateline opens on; "" = where you left it (John 2026-11-06).
    static var openOn: String { get { UserDefaults.standard.string(forKey: "openOn") ?? "" } set { UserDefaults.standard.set(newValue, forKey: "openOn") } }
    @Published var anchor: Date { didSet { listDay = nil; monthPick = nil; reload() } }
    @Published var monthPick: Date?  // the day tapped in the month view
    @Published var listDay: Date?  // the day at the top of the list as it scrolls; the month title and week strip follow it (John 2026-11-06)
    @Published var tab: Tab = .calendar { didSet { turnRule() } }
    @Published var sideways = false { didSet { if sideways != oldValue { reload() } } }  // the phone is turned (only Week allows it)
    // The iPad at full width (approved pictures 2026-11-18): the calendar column, tabs on top, and the Mac's 3, 5 or 7 day week. No list there, so it opens on Week.
    // The switch to Week is not saved, so Settings > Open on and the phone-width list are kept; narrowing goes back to the list.
    @Published var wide = false {
        didSet {
            guard wide != oldValue else { return }
            autoMode = true; defer { autoMode = false }
            if wide && mode == .list { listBeforeWide = true; mode = .week }
            else if !wide && listBeforeWide { listBeforeWide = false; if mode == .week { mode = .list } else { reload() } }
            else { reload() }
        }
    }
    private var autoMode = false, listBeforeWide = false
    /// Calendar groups folded shut in the iPad's calendar column, as in the Mac sidebar (James 2026-11-05); kept on this device.
    @Published var folded = Set(UserDefaults.standard.stringArray(forKey: "foldedGroups") ?? []) { didSet { if !sample { UserDefaults.standard.set(folded.sorted(), forKey: "foldedGroups") } } }
    @Published var weekDays: Int = { let d = UserDefaults.standard.integer(forKey: "weekDays"); return [3, 5, 7].contains(d) ? d : 7 }() {
        didSet { if !sample { UserDefaults.standard.set(weekDays, forKey: "weekDays") }; reload() }
    }
    @Published var column = true  // iPad: the calendar column shows (portrait hides it until its button is tapped)
    @Published var portrait = false  // iPad held upright: Today moves down beside the dates, the set picker up into the top bar
    @Published var path: [String] = []  // event ids open on the calendar tab
    @Published var adding: String?  // the add sheet's starting text; nil = closed
    @Published var email: EmailFind?
    @Published var searching = false
    @Published var filter = ""  // search text the calendar dims by ("Show in calendar"); "" = off
    var searchStart = ""  // pictures only: the search box's starting text
    @Published var showUnlock = false
    @Published var settingsPath: [String] = []  // the settings pages open, e.g. ["accounts", "iCloud"]
    @Published var look = 0  // bumped when a Look choice changes here or arrives from the Mac, so the screens redraw in it
    var unlockNext = false  // an add refused by the ended trial: the unlock screen opens once the add sheet has closed
    @Published var problem: String?
    @Published var drive: [String: Int] = [:]  // minutes of driving before an event with a place (planTravel; the sample's are made up)
    private let trips = Trips()
    @Published var emails: [EmailFind] = []  // events found in emails opened in Dateline
    @Published var pickingEmail = false  // the Files picker for an email file
    private var readingEmail = false
    var emailNext = false  // "From an email file" on the add sheet: the picker opens once the sheet has closed
    var opened: [String: Item] = [:]  // events opened from outside the days in view (the map)
    var demoWidgets = false
    var demoScroll = false  // pictures only: the list scrolls halfway down, as a finger would
    var demoEdit = false  // pictures only: open the event's edit sheet
    var demoPlace: String?  // pictures only: a place typed into the edit sheet, so its Apple Maps suggestions show
    var demoDrag: DragLive?  // pictures only: an event held mid-drag
    var demoSideways = false  // pictures only: the iPad's sideways layout, drawn turned (the simulator can't turn an iPad)
    var demoHold = false  // pictures only: the Undo banner stays up
    @Published var addStart: Date?  // a tap on an empty time: the add sheet starts there
    /// The day the screen is on, where a new event with no typed day lands (James 2026-11-17): the list's top day, the day or week view's anchor day, the month's tapped day.
    var shownDay: Date? {
        switch mode {
        case .list: return listDay ?? anchor
        case .day, .week: return anchor
        case .month: return monthPick ?? (cal.isDate(today, equalTo: anchor, toGranularity: .month) ? cal.startOfDay(for: today) : cal.startOfDay(for: anchor))
        default: return nil
        }
    }
    @Published var toast: Toast?  // the Undo banner
    @Published var dragUntil = Date.distantPast  // the day-to-day swipe stays quiet while an event is held and for a moment after
    let undo = UndoStack()
    var demoTask: String?  // pictures only: which task sheet the Tasks tab opens (edit, edit-place, new, lists)

    init(store: Store, today: Date, sample: Bool) {
        self.store = store; self.today = today; self.sample = sample
        anchor = cal.startOfDay(for: today)
        if sample { weekDays = 7; folded = [] }  // checks and pictures never follow a saved day count or folds
        if !sample {  // the pictures always start on the list
            mode = Mode(rawValue: Self.openOn) ?? Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .list
            turnRule()
        }
        reload()
    }

    /// The days the day and week views show: one, three from the anchor (the phone's week), or the whole week when turned sideways.
    var days: [Date] {
        if mode == .week && wide {  // as on the Mac: from the day you are on; a 5 day week skips days off
            let work = workDays(1)
            if weekDays == 5 && !work.isEmpty { return [anchor] + work.dropLast() }
            return (0..<(weekDays == 3 ? 3 : 7)).map { addDays(anchor, $0) }  // no working days ticked: the 5 day week shows all 7
        }
        if mode == .week && sideways { let s = startOfWeek(anchor); return (0..<7).map { addDays(s, $0) } }
        return (0..<(mode == .day ? 1 : 3)).map { addDays(anchor, $0) }
    }

    /// The working days in the 7 days after (or, going back, before) the anchor, nearest first (the Mac's workDaysFromAnchor).
    private func workDays(_ direction: Int) -> [Date] { (1...7).map { addDays(anchor, direction * $0) }.filter(WorkWeek.isWorkDay) }

    /// Lets the phone turn only while Week shows; leaving Week turns it back upright.
    private func turnRule() {
        guard !PhoneDelegate.pad else { return }  // the iPad always turns
        let turns = tab == .calendar && mode == .week
        guard turns != PhoneDelegate.turns else { return }
        PhoneDelegate.turns = turns
        for case let s as UIWindowScene in UIApplication.shared.connectedScenes {
            s.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if !turns { s.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        }
    }

    private var range: (Date, Date) {
        switch mode {
        case .list: return (startOfWeek(anchor), addDays(anchor, AgendaView.span))  // the week strip and the list's days
        case .day, .week: return (days[0], addDays(days[days.count - 1], 1))
        case .month: let g = monthGrid(anchor); return (g.first!, addDays(g.last!, 1))
        case .quarter: let q = quarterStart(anchor); return (monthGrid(q).first!, addDays(monthGrid(cal.date(byAdding: .month, value: 2, to: q)!).last!, 1))
        case .year: let y = cal.dateInterval(of: .year, for: anchor)!; return (y.start, y.end)
        }
    }

    func lookChanged() { look += 1 }

    func reload() { let r = range; store.show(from: addDays(r.0, -7), to: addDays(r.1, 7)) }

    func step(_ n: Int) {
        switch mode {
        case .list: anchor = addDays(anchor, 7 * n)
        case .day: anchor = addDays(anchor, n)
        case .week where wide: if weekDays == 5, let next = workDays(n).last { anchor = next } else { anchor = addDays(anchor, n * (weekDays == 3 ? 3 : 7)) }  // a whole page of working days, none skipped
        case .week: anchor = addDays(anchor, (sideways ? 7 : 3) * n)
        case .month: anchor = cal.date(byAdding: .month, value: n, to: anchor)!
        case .quarter: anchor = cal.date(byAdding: .month, value: 3 * n, to: quarterStart(anchor))!
        case .year: anchor = cal.date(byAdding: .year, value: n, to: anchor)!
        }
    }

    func goToday() { anchor = cal.startOfDay(for: today) }

    func open(_ it: Item) { opened[it.id] = it; path.append(it.id) }
    func item(_ id: String) -> Item? {
        let now = store.resolve(id)  // a calendar move or an undone delete gives the event a new identifier
        return store.items.first { $0.id == now } ?? (now == id ? opened[id] : nil)  // a copy opened before the move would put it back
    }

    /// After a sheet closes: the unlock screen, when the ended trial refused what the sheet tried.
    func sheetClosed() { addStart = nil; if unlockNext { unlockNext = false; showUnlock = true }; if emailNext { emailNext = false; pickingEmail = true } }

    /// An email file opened in Dateline (from Files, "Open in", or the add sheet): read on the phone with Apple Intelligence,
    /// as on the Mac, then shown in the email sheet to check before adding. Nothing leaves the phone.
    func readEmail(_ url: URL) async {
        guard !readingEmail else { problem = "Dateline is still reading the last email. Try again in a moment."; return }  // one at a time, as on the Mac
        readingEmail = true; defer { readingEmail = false }
        say("Reading the email…"); defer { if toast?.text == "Reading the email…" { toast = nil } }  // cleared on every way out, failures too
        let read = await Self.openedFile(url)
        await readMailData(read.0, read.1)
    }

    /// Forwarded emails picked up from add@dateline.app wait here until read, so closing Dateline mid-read loses none (the Mac keeps them the same way).
    nonisolated static let forwardFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Forwarded", isDirectory: true)

    nonisolated static func keepForwarded(_ m: Forward.Waiting) -> Bool { m.save(in: forwardFolder) }

    private var readingForwarded = false, forwardedAgain = false
    /// Reads the saved forwarded emails one after another exactly like an opened email file. A file goes once it is read, or when
    /// it can never be (no email inside, no date); one cut short by a failed AI read waits for the next opening.
    func readKeptForwarded() async {
        guard !readingForwarded else { forwardedAgain = true; return }  // the run in progress lists the folder again when it ends
        readingForwarded = true; defer { readingForwarded = false }
        var tried = Set<URL>()
        repeat {
            forwardedAgain = false
            let files = ((try? FileManager.default.contentsOfDirectory(at: Self.forwardFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .filter { $0.pathExtension == "eml" && !tried.contains($0) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for f in files {
                tried.insert(f)
                while readingEmail { try? await Task.sleep(for: .seconds(1)) }
                readingEmail = true
                let d = try? Data(contentsOf: f)
                let done = await readMailData(d?.count ?? 0, d)
                readingEmail = false
                if done { try? FileManager.default.removeItem(at: f) }
            }
        } while forwardedAgain
    }

    /// False only when reading failed in a way that may work next time (the AI read), so a saved forwarded email is kept for then.
    @discardableResult private func readMailData(_ size: Int, _ data: Data?) async -> Bool {
        let read = (size, data)
        guard let m = await Task.detached(operation: { read.1.map(readMail) }).value else { problem = read.0 >= 30_000_000 ? "This email is too big to read (over 30 MB)." : "Dateline couldn't open that email file."; return true }
        let d = await readEvent(m, now: today)
        guard d.problem.isEmpty, let s = d.start else { problem = d.problem.isEmpty ? "Dateline couldn't find a date in that email." : d.problem; return d.problem.isEmpty }
        let f = EmailFind(from: m.fromName.isEmpty ? m.subject : m.fromName, quote: d.quotes.first ?? m.subject,
                          parsed: Parsed(title: d.title, start: s, end: d.end ?? s.addingTimeInterval(3600), allDay: d.allDay, place: d.place, lengthGiven: true, dateGiven: true, notes: d.notes), unsure: d.unsure, whenNote: d.whenNote)
        show(f)
        return true
    }

    /// An invite file (.ics) opened with Dateline: no AI, the invite already says what, when and where (the Mac reads it the same way).
    func readInviteFile(_ url: URL) async {
        let read = await Self.openedFile(url)
        guard let text = read.1.map({ String(decoding: $0, as: UTF8.self) }) else { problem = "Dateline couldn't open that invite."; return }
        guard let inv = inviteFind(text) else { problem = "This invite has no event to add. It may be a cancellation."; return }
        show(EmailFind(from: inv.0.fromName.isEmpty ? "the invite" : inv.0.fromName, quote: inv.0.subject, parsed: inv.1, unsure: inv.2.unsure, whenNote: inv.2.whenNote, invite: true))
    }

    /// Off the main thread: a big file takes a moment. A copy iOS made for Dateline (its Inbox folder) is removed once read.
    nonisolated static func openedFile(_ url: URL) async -> (Int, Data?) {
        await Task.detached { () -> (Int, Data?) in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let data = size < 30_000_000 ? try? Data(contentsOf: url) : nil
            let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox").standardizedFileURL.path + "/"
            if url.standardizedFileURL.path.hasPrefix(inbox) { try? FileManager.default.removeItem(at: url) }  // only Dateline's own copy, never the user's file
            return (size, data)
        }.value
    }

    private func show(_ f: EmailFind) {
        emails.insert(f, at: 0)
        // Opens over the calendar; an add or search sheet closes first. If another sheet is up, the envelope at the top keeps it.
        adding = nil; searching = false
        if email == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in if self?.email == nil { self?.email = f } } }
    }

    /// Where a new event goes: a typed /code, else the shown set's calendar, else the phone's default (as on the Mac).
    func calendarFor(_ p: Parsed, pick: String? = nil) -> CalInfo? {
        let writable = store.calendars.filter(\.writable)
        if let code = p.calendarCode, let c = matchCalendar(code, in: writable, hidden: store.hidden) { return c }  // a typed /code beats the menu
        if let pick, let c = writable.first(where: { $0.id == pick }) { return c }
        if let s = store.activeSet, let c = writable.first(where: { $0.id == s.defaultCalendar }) { return c }
        return writable.first { $0.id == store.defaultCalendarID } ?? writable.first
    }

    @discardableResult
    func add(_ p: Parsed, emoji: String = "", pick: String? = nil) -> Result<Item, Failure> {
        var r = store.add(p, calendarID: calendarFor(p, pick: pick)?.id)
        if case .success(var it) = r, !emoji.isEmpty {
            it.emoji = emoji
            if store.update(it) == nil { r = .success(it) }
        }
        if case .success(let it) = r {
            undo.push { [weak self] in self?.store.delete(it, series: true) }  // like the Mac: a repeating one goes whole
            say("Added \(it.shownTitle)")
            if p.repeats == nil { Task { if let f = await store.findSpot(it) { problem = f.message } } }  // a typed place gets its map spot, as on the Mac; never a new series (it would split)
        }
        return r
    }

    /// Drive times for the next 7 days' events with a place, from Apple Maps, and their leave alerts (the Mac's planTravel, same shared planner).
    /// The minutes go on to the watch, and the next background re-check is booked (DriveRefresh).
    func planTravel() { Task { await planTravelNow() } }

    func planTravelNow() async {
        guard store.access == .granted else { return }  // the pictures keep their made-up 25 minutes
        let all = store.soon.filter { !store.hidden.contains($0.calendarID) }, list = tripList(all, now: Date())
        DriveRefresh.schedule(list)  // first: iOS may end a background wake before Apple Maps has answered
        let again = await trips.run(list, all: all, store: store) { m in
            if self.drive != m { self.drive = m }
            WatchLink.shared.sendDrive(items: list, trips: self.trips)
        }
        if again { await planTravelNow() }
    }
    var travelBusy: Bool { trips.busy }

    /// A saved change to an event (drag, stretch, edit): Undo puts `old` back.
    @discardableResult
    func change(_ new: Item, from old: Item, _ what: String) -> Failure? {
        if let f = store.update(new) { return f }
        undo.push { [weak self] in self?.store.update(old) }
        say("\(what) \(old.shownTitle)")
        return nil
    }

    /// Duplicate: `it` is the edited copy (its own day and calendar); the original stays.
    @discardableResult
    func duplicate(_ it: Item) -> Failure? {
        guard let c = store.duplicate(it) else { return Failure(store.trialOver ? License.endedMessage : "Couldn't copy the event.") }
        undo.push { [weak self] in self?.store.delete(c) }
        say("Added \(c.shownTitle)")
        return nil
    }

    /// Deletes one event; Undo puts it back as a copy. (A whole series has no undo, as on the Mac.)
    @discardableResult
    func delete(_ it: Item, series: Bool) -> Failure? {
        if let f = store.delete(it, series: series) { return f }
        guard !series else { return nil }
        undo.push { [weak self] in self?.store.restore(it) == nil ? Failure("Couldn't put the event back.") : nil }
        say("Deleted \(it.shownTitle)")
        return nil
    }

    func say(_ text: String) {
        let t = Toast(text: text)
        toast = t
        UIAccessibility.post(notification: .announcement, argument: text)
        guard !demoHold else { return }
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); if toast?.id == t.id { toast = nil } }
    }

    /// The Undo button and shake to undo.
    func undoLast() {
        toast = nil
        if let f = undo.undo() { problem = f.message }
    }

    func toggle(_ t: ToDo) { var n = t; n.done.toggle(); save(n) }

    /// Left swipe on a task: the same time, `days` after today.
    func moveTask(_ t: ToDo, days: Int) {
        var n = t
        let day = addDays(cal.startOfDay(for: today), days)
        n.due = t.due.map { t.timed ? sameClock($0, on: day) : day } ?? day
        save(n)
    }

    /// A task dropped on an hour (as on the Mac): it gets that day and time. A repeating A4 task's time belongs to its rule, so it takes only the day.
    @discardableResult func drop(taskID: String, at time: Date) -> Bool {
        guard let t = store.todos.first(where: { $0.id == taskID }) else { return false }
        let n = dropped(t, at: time)
        guard n != t else { return false }
        if let f = store.updateTask(n) { if store.trialOver { showUnlock = true } else { problem = f.message }; return false }
        undo.push { [weak self] in self?.store.updateTask(t) }
        say("Moved \(t.title) to \(n.timed ? timeText(n.due!) : dateText(n.due!, "EEEE, MMM d"))")
        return true
    }

    private func save(_ t: ToDo) { if let f = store.updateTask(t) { problem = f.message } }

    /// The Mac's quick-add rules for a task: a day or time in the sentence becomes its due date.
    func addTask(_ text: String, listID: String? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let p = parseSentence(text, now: today)
        let title = !p.dateGiven || p.title.isEmpty ? text : p.place.isEmpty ? p.title : "\(p.title) at \(p.place)"
        var t = ToDo(id: "", listID: "", title: title)
        if p.dateGiven { t.due = p.allDay ? cal.startOfDay(for: p.start) : p.start; t.timed = !p.allDay }
        if case .failure(let f) = store.addTask(t, listID: listID) { problem = f.message }
    }

    // Weather and sun for a day header, where Settings says (the town, else where the phone is).
    func wx(_ d: Date) -> WxDay? { WeatherPrefs.on ? headerSpot().flatMap { WeatherStore.shared.forecast($0)?.days[wxDayKey(d)] } : nil }
    func sun(_ d: Date) -> (rise: Date, set: Date)? { WorkWeek.sun ? headerSpot().flatMap { sunTimes(d, at: $0) } : nil }
}

/// An event read out of an email file opened in Dateline.
struct EmailFind: Identifiable {
    let id = UUID()
    var from: String, quote: String
    var parsed: Parsed, emoji = "", alert = ""
    var unsure: [String] = [], whenNote = ""  // what the email reader guessed, shown in orange
    var invite = false  // from an invite file, not read by the AI
}

/// An invite's text as the email sheet's sender and event. Pure, so the phone check covers it.
func inviteFind(_ text: String) -> (Mail, Parsed, Draft)? {
    guard let r = readInvite(text), let s = r.1.start else { return nil }
    let d = r.1
    return (r.0, Parsed(title: d.title, start: s, end: d.end ?? s.addingTimeInterval(3600), allDay: d.allDay, place: d.place, lengthGiven: true, dateGiven: true, notes: d.notes), d)
}
