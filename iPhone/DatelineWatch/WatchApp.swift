// The Apple Watch app (approved watch mockups, John 2026-11-09): next up, today, details, the leave-now alert and add by voice.
// It runs the shared DatelineCore engine and reads the watch's own calendars and reminders, so it works with the phone in another room.
// The watch may not save to calendars or reminders, so ticks and new events go to the phone (WatchLink there) to save.
import SwiftUI
import Combine
import WatchConnectivity
import WidgetKit
import WatchKit
import DatelineCore

/// The link to the phone starts at launch, including the quiet launches iOS makes to hand over new drive times.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { return }  // the cloud pictures never link to a phone
        #endif
        Shared.group?.removeObject(forKey: "drive")  // shortcut: the old single set (before 2026-11-29); a no-op after, delete in 2027
        Phone.shared.start()
    }
}

@main
struct DatelineWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
    @StateObject private var app: WatchState = MainActor.assumeIsolated {
        #if DEBUG
        if let demo = WatchDemo.make() { return demo }  // debug builds only: sample calendars for the cloud pictures, never a real calendar
        #endif
        return WatchState(store: Store(sample: false), sample: false)
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { WatchRoot().environmentObject(app).environmentObject(app.store) }
            .onChange(of: phase) { if phase == .active { app.wake() } }
            .backgroundTask(.watchConnectivity) { await Phone.shared.drain() }  // drive times sent while Dateline was closed
    }
}

@MainActor
final class WatchState: ObservableObject {
    let store: Store
    let sample: Bool
    @Published var now: Date
    @Published var drive: [String: Int] = [:]  // minutes of driving before an event with a place
    @Published var ticked: [String: Bool] = [:]  // ticks sent to the phone, shown at once until Reminders agrees
    private var keep: Set<String> = []  // tasks ticked here today stay in the list, struck through, after Reminders has them
    @Published var page = 0  // 0 = Next up, 1 = Today
    @Published var path: [String] = []  // event ids open
    @Published var adding = false
    var addStart = ""  // pictures only: the add screen's spoken sentence
    var face: String?  // pictures only: "face" or "stack" draws the watch face pieces
    private let trips = Trips()
    private var clock: Timer?
    private var lastWake = Date.distantPast
    private var watching: AnyCancellable?
    private var pieces: AnyCancellable?
    private var shownNext: String?, shownLeft = -1
    private var fromPhone: Any?

    init(store: Store, sample: Bool, now: Date = Date()) {
        self.store = store; self.sample = sample; self.now = now
        load()
        guard !sample else { return }
        LeaveAlerts.shared.install()  // the leave alert's Directions button
        Here.shared.start()
        Phone.shared.start()
        fromPhone = NotificationCenter.default.addObserver(forName: Phone.driveCame, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mergeDrive(reload: false) }  // the link already asked the face to redraw
        }
        // Reminders read back: a tick it now agrees with is no longer the watch's to show (a later change on the phone or Mac wins).
        watching = store.$todos.sink { [weak self] list in
            guard let self, !self.ticked.isEmpty else { return }
            let agree = Set(list.filter { self.ticked[$0.id] == $0.done }.map(\.id))
            if !agree.isEmpty { self.ticked = self.ticked.filter { !agree.contains($0.key) } }
        }
        // The face pieces read again when what they show changes here: the next event or the tasks left today.
        pieces = store.$items.combineLatest(store.$todos).debounce(for: .seconds(2), scheduler: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let next = pickNext(self.coming, at: self.now).map { "\($0.id) \($0.start) \($0.end) \($0.title)" }, left = openToday(self.store.todos, at: Date()).count
            if next != self.shownNext || left != self.shownLeft { self.shownNext = next; self.shownLeft = left; WidgetCenter.shared.reloadAllTimelines() }
        }
        // The countdowns move on each minute; the calendars follow their own change notice, the rest is read again every 5 minutes.
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in self.now = Date(); if self.now.timeIntervalSince(self.lastWake) >= 300 { self.wake() } }
        }
    }

    /// Back on the wrist, and every 5 minutes while open: reminders, location and drive times are read again.
    /// Drive times only: the phone plans the leave alerts and iOS shows them here, so there is one alert per event.
    func wake() {
        guard !sample else { return }
        now = Date(); lastWake = now
        load(); store.reloadReminders()
        Here.shared.refresh()
        let soon = tripList(store.between(now, now.addingTimeInterval(86400)), now: now)
        Task { _ = await trips.run(soon, all: soon, store: store, alerts: false) { m in
            Shared.save(own: soon.reduce(into: [:]) { o, it in
                if let c = self.trips.checked(it.id) { o[it.id] = [Double(c.minutes ?? -1), c.basis.timeIntervalSince1970] }
            })
            self.mergeDrive(reload: true)
        } }
    }

    /// The newer of the watch's and the iPhone's drive time for each event.
    func mergeDrive(reload: Bool) {
        let m = Shared.drive(for: store.items)
        guard drive != m else { return }
        let before = drive; drive = m
        // only the Next piece shows a leave time; ask again only when the one shown moved (the reload budget is small)
        if reload, let it = pickNext(coming, at: now), before[it.id] != m[it.id] { WidgetCenter.shared.reloadTimelines(ofKind: "next") }
    }

    /// The engine reads only the days asked for: yesterday (late tasks' days are not needed) to tomorrow.
    private func load() { store.show(from: addDays(cal.startOfDay(for: now), -1), to: addDays(cal.startOfDay(for: now), 2)) }

    /// Today's timed events not yet over, soonest first; all-day ones are left to the Today list.
    var coming: [Item] { store.shown(on: now).filter { !$0.allDay && $0.end > now }.sorted { $0.start < $1.start } }
    var today: [Item] { store.shown(on: now).sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) } }
    /// Late tasks, then today's, as on the phone; a task ticked here stays until the phone has saved it.
    var tasks: [ToDo] {
        store.todos.filter { [.overdue, .today].contains(taskGroup($0, now: now)) && (!$0.done || ticked[$0.id] != nil || keep.contains($0.id)) }
            .sorted { (isOverdue($0, now: now) ? 0 : 1, $0.due ?? now) < (isOverdue($1, now: now) ? 0 : 1, $1.due ?? now) }
    }
    func isDone(_ t: ToDo) -> Bool { ticked[t.id] ?? t.done }
    func item(_ id: String) -> Item? { store.items.first { $0.id == id } }  // the days load() read

    func tick(_ t: ToDo) {
        let done = !isDone(t)
        ticked[t.id] = done; keep.insert(t.id)
        guard !sample else { return }
        Phone.shared.send(["tick": t.id, "done": done], queue: true) { err in if err != nil { self.ticked[t.id] = nil } }  // not saved: back as it was
    }

    /// The spoken sentence goes to the phone, which reads it the same way and saves it in the right calendar.
    func add(_ text: String, reply: @escaping (String?) -> Void) {
        guard !sample else { return reply(nil) }
        Phone.shared.send(["add": text], queue: false, reply: reply)
    }
}

/// The link to the phone. A message when the phone is near, otherwise a queued transfer that arrives when it is.
final class Phone: NSObject, WCSessionDelegate {
    static let shared = Phone()
    static let driveCame = Notification.Name("driveCame")
    private var waiting: [[String: Any]] = []  // queued before the link was up; sent once it is (main thread only)
    private var started = false
    func start() {
        guard WCSession.isSupported(), !started else { return }
        started = true; WCSession.default.delegate = self; WCSession.default.activate()
    }
    /// A quiet launch to hand over what the phone sent: the link must be up and stay so until it is all in (at most 10 seconds).
    @MainActor func drain() async {
        start()
        let s = WCSession.default
        var tries = 0
        while tries < 20, s.activationState != .activated || s.hasContentPending { tries += 1; try? await Task.sleep(for: .milliseconds(500)) }
    }
    /// The iPhone's newest drive times: kept for the face pieces, which redraw only when a minute changed (their reload budget is small).
    private func take(_ m: [String: Any]) {
        guard let d = m["drive"] as? [String: [Double]] else { return }
        DispatchQueue.main.async {
            let minutes = { (x: [String: [Double]]) in x.mapValues { $0.first ?? 0 } }
            let changed = minutes(d) != minutes(Shared.phone)
            Shared.save(phone: d)
            if changed { WidgetCenter.shared.reloadTimelines(ofKind: "next") }
            NotificationCenter.default.post(name: Self.driveCame, object: nil)
        }
    }
    func session(_ s: WCSession, didReceiveApplicationContext c: [String: Any]) { take(c) }
    func session(_ s: WCSession, didReceiveUserInfo u: [String: Any]) { take(u) }
    /// `reply` gets nil when saved (or queued for later), else an error message. Only `queue` messages wait for a phone out of reach:
    /// a failed send may still have arrived, which is harmless for a tick but would add an event twice.
    func send(_ m: [String: Any], queue: Bool, reply: ((String?) -> Void)? = nil) {
        let s = WCSession.default, away = "Couldn't reach your iPhone. Try again near it."
        let done: (String?) -> Void = { r in DispatchQueue.main.async { reply?(r) } }
        guard s.activationState == .activated, s.isReachable else {
            if queue { if s.activationState == .activated { s.transferUserInfo(m) } else { waiting.append(m) } }
            return done(queue ? nil : away)
        }
        s.sendMessage(m, replyHandler: { done($0["error"] as? String) }, errorHandler: { _ in if queue { s.transferUserInfo(m) }; done(queue ? nil : away) })
    }
    func session(_ s: WCSession, activationDidCompleteWith st: WCSessionActivationState, error: Error?) {
        guard st == .activated else { return }
        take(s.receivedApplicationContext)
        DispatchQueue.main.async { self.waiting.forEach { s.transferUserInfo($0) }; self.waiting = [] }
    }
}

/// "Fri, Oct 30" in the engine's time zone (the pictures pin Costa Rica; the runner is on UTC).
func dayText(_ d: Date, month: Bool = true) -> String {
    var f = month ? Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day() : Date.FormatStyle.dateTime.weekday(.abbreviated).day()
    f.timeZone = cal.timeZone
    return d.formatted(f)
}

/// "in 2 h 21 min", "in 5 min", "now".
func countdown(to d: Date, from now: Date) -> String {
    let m = Int((d.timeIntervalSince(now) / 60).rounded(.up))
    guard m > 0 else { return "now" }
    return m < 60 ? "in \(m) min" : m % 60 == 0 ? "in \(m / 60) h" : "in \(m / 60) h \(m % 60) min"
}

#if DEBUG
// `--sample -demo <screen>` opens one screen on the sample calendars for the cloud pictures. Never asks for calendars,
// reminders or location and never writes saved settings.
@MainActor
enum WatchDemo {
    static let args = ProcessInfo.processInfo.arguments
    /// The phone pictures' "today": Monday Oct 26, 2026, 9:41 in Costa Rica.
    static var today: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 9, minute: 41))! }

    static func make() -> WatchState? {
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
        cal.timeZone = TimeZone(identifier: "America/Costa_Rica")!
        sampleToday = today
        let app = WatchState(store: Store(sample: true), sample: true, now: today)
        for it in app.store.between(addDays(today, -1), addDays(today, 2)) where it.geo != nil { app.drive[it.id] = 25 }  // made-up drive times, never Apple Maps
        switch args[i + 1] {
        case "today": app.page = 1
        case "today-ticked": app.page = 1; if let t = app.tasks.first { app.ticked[t.id] = true }
        // the first sample event today or tomorrow with a place on the map, and with a video call
        case "details": if let it = soon(app).first(where: { $0.geo != nil }) { app.path = [it.id] }
        case "details-call": if let it = soon(app).first(where: { callLink($0) != nil }) { app.path = [it.id] }
        case "add": app.page = 1; app.addStart = "Dinner with Ana Friday 7pm at Casa Luna"; app.adding = true
        case "face", "stack": app.face = args[i + 1]
        default: break  // "next"
        }
        return app
    }
    static func soon(_ app: WatchState) -> [Item] { app.store.between(today, addDays(cal.startOfDay(for: today), 2)).sorted { $0.start < $1.start } }
}
#endif
