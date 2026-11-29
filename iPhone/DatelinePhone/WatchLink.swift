// The phone side of the watch link: the watch may not save to calendars or reminders, so it sends ticks and spoken events here to save.
import Foundation
import Combine
import WatchConnectivity
import BackgroundTasks
import DatelineCore

@MainActor
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    private weak var app: PhoneState?
    var state: PhoneState? { app }
    // shortcut: a tick for a task deleted meanwhile waits here until the app quits; a handful at most.
    private var ticks: [String: Bool] = [:]  // ticks for tasks not read from Reminders yet (the app was woken in the background)
    private var watching: AnyCancellable?

    func start(_ app: PhoneState) {
        guard !app.sample, WCSession.isSupported() else { return }
        self.app = app
        watching = app.store.$todos.sink { [weak self] _ in DispatchQueue.main.async { self?.applyTicks() } }  // after each Reminders read
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The drive times just asked, to the watch by trip key (its event ids differ from the phone's), so its face shows them
    /// with neither app open. The newest set always waits for the watch app; a face with a Dateline piece is woken
    /// only when a minute changed (iOS allows about 50 a day).
    private var sent: [String: Double] = [:]
    func sendDrive(_ m: [String: Int], items: [Item], trips: Trips) {
        let s = WCSession.default
        guard app != nil, s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        var out: [String: [Double]] = [:]
        for it in items { if let k = it.tripKey, let v = m[it.id], let at = trips.checked(it.id) { out[k] = [Double(v), at.timeIntervalSince1970] } }
        try? s.updateApplicationContext(["drive": out])
        let minutes = out.mapValues { $0[0] }
        guard minutes != sent else { return }
        sent = minutes
        if s.isComplicationEnabled, s.remainingComplicationUserInfoTransfers > 0 { s.transferCurrentComplicationUserInfo(["drive": out]) }
    }

    /// Returns the error message to show on the watch, or nil when saved.
    private func handle(_ m: [String: Any]) -> String? {
        guard let app else { return "Open Dateline on your iPhone once." }
        if let id = m["tick"] as? String, let done = m["done"] as? Bool {
            ticks[id] = done
            return applyTicks()
        }
        if let text = m["add"] as? String {
            let p = parseSentence(text, now: Date())
            if case .failure(let f) = app.add(p) { return f.message }  // same as an add on the phone: its calendar choice, Undo and "Added" note
        }
        return nil
    }

    @discardableResult private func applyTicks() -> String? {
        guard let store = app?.store else { return nil }
        var problem: String?
        for (id, done) in ticks {
            guard var t = store.todos.first(where: { $0.id == id }) else { continue }
            ticks[id] = nil
            if t.done != done { t.done = done; problem = store.updateTask(t)?.message ?? problem }
        }
        return problem
    }

    nonisolated func session(_ s: WCSession, didReceiveMessage m: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in replyHandler(handle(m).map { ["error": $0] } ?? [:]) }
    }
    nonisolated func session(_ s: WCSession, didReceiveUserInfo u: [String: Any]) { Task { @MainActor in _ = handle(u) } }
    nonisolated func session(_ s: WCSession, activationDidCompleteWith st: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ s: WCSession) {}
    nonisolated func sessionDidDeactivate(_ s: WCSession) { s.activate() }  // a new watch was paired
}

/// iOS wakes Dateline now and then to ask the drive times again, re-plan the leave alerts and pass the minutes to the watch,
/// so the leave time on the wrist is not the morning's when neither app was opened (John 2026-11-29).
@MainActor enum DriveRefresh {
    static let id = "com.johnhesch.dateline.drive"

    /// The next wake: 3 hours before the soonest trip, then inside its last hour (the planner asks again there, for traffic).
    /// shortcut: iOS picks the real moment (often later, rarer on a phone that is seldom used); the leave alert itself is always planned.
    static func schedule(_ trips: [Item], now: Date = Date()) {
        let at = next(trips, now: now)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = at
        try? BGTaskScheduler.shared.submit(r)
    }

    static func next(_ trips: [Item], now: Date) -> Date {
        let soonest = now.addingTimeInterval(15 * 60)
        let moments = trips.flatMap { [$0.start.addingTimeInterval(-3 * 3600), $0.start.addingTimeInterval(-55 * 60)] }.filter { $0 >= soonest }
        return moments.min() ?? now.addingTimeInterval(4 * 3600)  // no trip coming: look again later for new ones
    }

    static func run() async {
        guard let app = WatchLink.shared.state else { return }
        app.store.refreshSoon()  // a quiet launch has not read the coming events yet
        await app.planTravelNow()
    }

    #if DEBUG
    static func selftest(_ check: (Bool, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func trip(_ h: Double, uid: String = "") -> Item { Item(id: "t", calendarID: "", title: "", start: now.addingTimeInterval(h * 3600), end: now.addingTimeInterval(h * 3600 + 3600), allDay: false, place: "", notes: "", showAs: .busy, uid: uid) }
        check(next([], now: now) == now.addingTimeInterval(4 * 3600), "drive re-check: no trip, look again in 4 hours")
        check(next([trip(5)], now: now) == now.addingTimeInterval(2 * 3600), "drive re-check: 3 hours before a trip")
        check(next([trip(2)], now: now) == now.addingTimeInterval(2 * 3600 - 55 * 60), "drive re-check: again inside its last hour")
        check(next([trip(0.5)], now: now) == now.addingTimeInterval(4 * 3600), "drive re-check: too close to wake for")
        check(trip(1).tripKey == nil && trip(1, uid: "A").tripKey != trip(2, uid: "A").tripKey, "a repeat's trip key holds its start; none without a calendar id")
    }
    #endif
}
