// Phase 6 (approved mockups, 2026-10-28): the full screen alert and the alert sounds. Saved on this Mac.
import SwiftUI
import UserNotifications
#if canImport(AppKit)
import AppKit
#endif

public enum Alerts {
    private static let d = UserDefaults.standard
    public static let leads = ["When it starts", "1 min before", "5 min before"], leadMinutes = [0, 1, 5]
    public static let kinds = [("events", "Events", "Glass"), ("tasks", "Tasks", "Pop"), ("leave", "Time to leave", "Submarine"), ("full", "Full screen", "Hero")]
    // The Mac's own sounds, so nothing is downloaded.
    public static let sounds = ["No sound"] + ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? [])
        .map { ($0 as NSString).deletingPathExtension }.sorted()

    public static var full = d.object(forKey: "fullAlert") as? Bool ?? true { didSet { save(full, "fullAlert") } }
    public static var lead = d.object(forKey: "fullLead") as? Int ?? 0 { didSet { save(lead, "fullLead") } }
    public static let whichEvents = ["All events", "Only video calls"]
    public static var callsOnly = d.bool(forKey: "fullCallsOnly") { didSet { save(callsOnly, "fullCallsOnly") } }  // John 2026-11-14: only events with a Zoom, Meet or Teams link
    // nil until the first change: then only calendars called Work are on.
    public static var fullCalendars = (d.array(forKey: "fullCalendars") as? [String]).map(Set.init) { didSet { save(Array(fullCalendars ?? []), "fullCalendars") } }
    public static var sound = d.dictionary(forKey: "alertSounds") as? [String: String] ?? [:] { didSet { save(sound, "alertSounds") } }

    private static func save(_ v: Any, _ key: String) { if Look.saves { d.set(v, forKey: key) } }
    public static func reloadSounds() { sound = d.dictionary(forKey: "alertSounds") as? [String: String] ?? [:] }  // after the other device's choice arrived (step 2 sync)

    public static func covers(_ c: CalInfo) -> Bool { fullCalendars?.contains(c.id) ?? (c.title.caseInsensitiveCompare("Work") == .orderedSame) }
    public static func soundName(_ kind: String) -> String { sound[kind] ?? kinds.first { $0.0 == kind }!.2 }

    public static func play(_ kind: String) { play(name: soundName(kind)) }
    public static func play(name: String) {
        #if os(macOS)  // the iPhone gets its sounds from notifications
        guard name != "No sound", let s = NSSound(named: NSSound.Name(name)) else { return }
        s.stop(); s.play()
        #endif
    }

    // The mockup's choices, for the off-screen pictures and the self-checks; never saved.
    public static func reset() { Look.saves = false; full = true; lead = 0; callsOnly = false; fullCalendars = nil; sound = [:] }
}

// Events whose full screen alert time (start minus `lead` minutes) falls after `from`, up to `to`.
public func fullScreenDue(_ items: [Item], from: Date, to: Date, lead: Int, callsOnly: Bool = false, covers: (String) -> Bool) -> [Item] {
    items.filter { it in
        let t = it.start.addingTimeInterval(-Double(lead * 60))
        return !it.allDay && t > from && t <= to && covers(it.calendarID) && (!callsOnly || callLink(it) != nil)
    }.sorted { $0.start < $1.start }
}

public func anyIn(_ dates: [Date], from: Date, to: Date) -> Bool { dates.contains { $0 > from && $0 <= to } }

// "STARTING NOW", "IN 5 MIN", "STARTED 5 MIN AGO" (after a snooze).
public func startWord(_ start: Date, now: Date) -> String {
    let s = start.timeIntervalSince(now)
    if abs(s) < 30 { return "STARTING NOW" }
    return s > 0 ? "IN \(span((s / 60).rounded(.up) * 60).uppercased())" : "STARTED \(span(-s).uppercased()) AGO"
}


// Approved mockup 2026-12-09: every snoozed alert, so the menu bar, the full screen alert and the iPhone can list them. Kept on this device, so a snooze survives quitting Dateline.
public struct Snooze: Codable, Identifiable, Equatable {
    public var id: String  // the event's id (full screen alert) or the leave alert's notification id
    public var title: String
    public var until: Date
    public var leave = false  // a time to leave alert, brought back by a notification rather than the full screen alert
    public init(id: String, title: String, until: Date, leave: Bool = false) { self.id = id; self.title = title; self.until = until; self.leave = leave }
}

@MainActor public final class Snoozes: ObservableObject {
    public static let shared = Snoozes()
    public static let minutes = [1, 5, 10, 15, 30]
    private let d = UserDefaults.standard
    @Published public private(set) var list: [Snooze] {
        didSet { if Look.saves, let v = try? JSONEncoder().encode(list) { d.set(v, forKey: "snoozes") } }
    }
    init() { list = (d.data(forKey: "snoozes").flatMap { try? JSONDecoder().decode([Snooze].self, from: $0) } ?? []).filter { $0.until > Date().addingTimeInterval(-86400) } }

    public func add(_ s: Snooze) { list = (list.filter { $0.id != s.id } + [s]).sorted { $0.until < $1.until } }
    public func stop(_ id: String) {
        if list.contains(where: { $0.id == id && $0.leave }), Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id]) }
        list.removeAll { $0.id == id }
        stopped.insert(id)
    }
    public private(set) var stopped = Set<String>()  // so a stopped leave snooze plays no sound later
    // The full screen snoozes due by `now`, taken off the list. Ones more than 2 minutes late (the Mac was asleep or Dateline was closed) are dropped, as alerts are.
    public func due(_ now: Date) -> [Snooze] {
        let gone = list.filter { $0.leave ? $0.until <= now.addingTimeInterval(-60) : $0.until <= now }  // a leave snooze stays a minute, for its sound
        guard !gone.isEmpty else { return [] }
        list.removeAll { g in gone.contains { $0.id == g.id } }
        return gone.filter { !$0.leave && $0.until > now.addingTimeInterval(-120) }
    }
    public func waiting(_ now: Date) -> [Snooze] { list.filter { $0.until > now } }
    public func reset(_ l: [Snooze] = []) { Look.saves = false; list = l.sorted { $0.until < $1.until } }  // the pictures and self-checks; never saved, as Look.saves is off then
}
