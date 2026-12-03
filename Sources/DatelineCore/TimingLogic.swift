// --timing <file>: how long the slow calendar reads take on this Mac's real calendars. Only times and counts go in the file, never event text.
// Never asks for access (no permission box) and never starts the app: no window, no settings written, no sign-ins.
import Foundation
import SwiftUI

@MainActor public func timingCheck(_ path: String) -> Int32 {
    guard AppleCalendar.hasEventAccess else {
        try? "no calendar access for this copy, nothing timed\n".write(toFile: path, atomically: true, encoding: .utf8)
        return 2
    }
    let source = AppleCalendar(), today = cal.startOfDay(for: Date())
    var out = ""
    func time(_ name: String, _ a: Date, _ b: Date) {
        var runs: [Double] = [], count = 0
        for _ in 0..<5 {
            let t = Date()
            count = source.events(from: a, to: b).count
            runs.append(Date().timeIntervalSince(t) * 1000)
        }
        out += "\(name): \(Int(runs.sorted()[2])) ms (\(count) events; worst \(Int(runs.max()!)) ms)\n"
    }
    time("Week step, the days shown", addDays(today, -1), addDays(today, 9))
    time("Coming up, 120 days", addDays(today, -1), addDays(today, 120))
    let y = cal.dateInterval(of: .year, for: today)!
    time("Year view, whole year", addDays(y.start, -1), addDays(y.end, 2))
    time("Quick add past events, one year", addDays(today, -365), today)
    // The window's two reads of the same days must agree (2026-12-02: the background one returned nothing). Only checks reads at launch.
    func perCalendar(_ items: [Item]) -> [String: Set<String>] { Dictionary(grouping: items, by: \.calendarID).mapValues { Set($0.map(\.id)) } }
    let a = addDays(today, -1), b = addDays(today, 9), sem = DispatchSemaphore(value: 0), deadline = Date().addingTimeInterval(60)
    nonisolated(unsafe) var bg: [Item]? = nil
    Task { bg = await source.eventsInBackground(from: a, to: b); sem.signal() }
    while sem.wait(timeout: .now()) == .timedOut, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    let main = source.events(from: a, to: b)
    let same = bg.map { perCalendar($0) == perCalendar(main) } ?? false
    out += "Main read: \(main.count) events. Background read: " + (bg.map { "\($0.count) events, " + (same ? "same events" : "DIFFERENT events") } ?? "no answer in 60 s") + "\n"
    return (try? out.write(toFile: path, atomically: true, encoding: .utf8)) == nil ? 1 : same ? 0 : 3
}

// --timing-file <file.ics>: how long a subscribed calendar's file takes to read and to show. Saves nothing.
public func timingFile(_ path: String) -> Int32 {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { print("Can't read \(path)"); return 1 }
    func ms(_ work: () -> Int) -> String {
        var runs: [Double] = [], n = 0
        for _ in 0..<5 { let t = Date(); n = work(); runs.append(Date().timeIntervalSince(t) * 1000) }
        return "\(Int(runs.sorted()[2])) ms (\(n))"
    }
    let events = parseICS(text), s = Sub(url: "", name: "timing", color: 0), today = cal.startOfDay(for: Date())
    print("Read the file:", ms { parseICS(text).count })
    print("Show a week:", ms { subItems(s, events, from: today, to: addDays(today, 9)).count })
    print("Show 120 days:", ms { subItems(s, events, from: today, to: addDays(today, 120)).count })
    print("Show a year:", ms { subItems(s, events, from: today, to: addDays(today, 365)).count })
    return 0
}


// --read-stress <minutes> <file>: the window's background read beside the other reads Dateline makes at the same time (A4's two-year read, the main thread's),
// on the real calendars, read only. Writes counts only, and a line for each background read that did not match the main thread's.
@MainActor public func readStress(_ minutes: Double, _ path: String) -> Int32 {
    guard AppleCalendar.hasEventAccess else { try? "no calendar access\n".write(toFile: path, atomically: true, encoding: .utf8); return 2 }
    let source = AppleCalendar()
    source.shownElsewhere = { account, calDAV in account == "iCloud" && calDAV }  // as on John's Mac: iCloud is a Dateline account
    let end = Date().addingTimeInterval(minutes * 60)
    var rounds = 0, bad = 0, out = ""
    func ids(_ items: [Item]) -> [String: Int] { Dictionary(grouping: items, by: \.calendarID).mapValues(\.count) }
    while Date() < end {
        let today = cal.startOfDay(for: Date()), a = addDays(today, -1), b = addDays(today, 9)
        nonisolated(unsafe) var w: [Item]? = nil, y: [Item]? = nil
        let done = DispatchSemaphore(value: 0)
        Task { w = await source.eventsInBackground(from: a, to: b); done.signal() }
        Task { y = await source.eventsInBackground(from: addDays(today, -60), to: addDays(today, 730)); done.signal() }
        var got = 0
        let stop = Date().addingTimeInterval(60)
        while got < 2, Date() < stop {
            _ = source.events(from: a, to: b)  // the main thread reads too meanwhile (coming up, quick add)
            if done.wait(timeout: .now()) == .success { got += 1 }
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        let main = source.events(from: a, to: b)
        rounds += 1
        if got < 2 { bad += 1; out += "\(dateText(Date(), "HH:mm:ss")) a background read gave no answer in 60 s\n" }
        else if ids(w!) != ids(main) { bad += 1; out += "\(dateText(Date(), "HH:mm:ss")) background \(w!.count) events in \(ids(w!).count) calendars, main \(main.count) in \(ids(main).count)\n" }
    }
    out += "\(rounds) rounds, \(bad) short\n"
    try? out.write(toFile: path, atomically: true, encoding: .utf8)
    return bad == 0 ? 0 : 3
}
