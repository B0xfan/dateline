// Entry. No argument (or only arguments macOS adds) = the app on the Mac's real calendars.
//   --sample            the app on made-up calendars, without asking for calendar access
//   --selftest          pure logic checks, no calendar access
//   --email-check <file.eml>  reads one email with Apple's on-device AI and prints the event it found
//   --email-add-check <files>  reads each .eml/.ics as the email inbox does and adds it to made-up calendars; one JSON line each, saves nothing
//   --assistant         started by Claude: passes its messages to the running app (Settings, Assistant)
//   --accounts-check <address>   the iCloud account code against scripts/caldav-standin.py (no settings, no passwords saved)
//   --a4-check <folder>  reads and edits every A4 task note in a COPY of the tasks folder (it changes the files it is given)
//   --a4-code <vault> <path> <day>  prints what is sent to A4's engine, for the sandbox test
//   --timing <file>   times the calendar reads on the real calendars, read only; run through `open` so the app's own permission applies
//   --read-stress <minutes> <file>  the window's background read beside the other reads made at once, on the real calendars, read only (exit 3 = a short read)
//   --timing-file <file.ics>  times reading and showing a subscribed calendar's file
//   --follow-check    changes each part of the split window state after a hidden window has drawn; the window must follow
//   --timing-ui       times window redraws on made-up calendars, in a hidden window
//   --key-check         reads one buyer key on stdin and prints its number, or "bad" (checks scripts/keys.js and the app agree)
//   --render <folder> [names]  draws the window on sample calendars to PNG files off-screen (no calendar access); names picks some of the main window pictures
//     with --late after the names, each picture's state is set after the window has drawn, so a screen that fails to follow it shows up against the normal picture
import SwiftUI
import AppKit
import DatelineCore

let args = CommandLine.arguments
if args.contains("--selftest") { exit(selftest()) }
if args.contains("--key-check") { let n = keySerial(readLine() ?? ""); print(n.map(String.init) ?? "bad"); exit(n == nil ? 1 : 0) }
if let i = args.firstIndex(of: "--a4-code"), i + 3 < args.count { print(a4EngineCode(vault: args[i + 1], path: args[i + 2], day: args[i + 3].isEmpty ? nil : args[i + 3])); exit(0) }  // what the engine is sent, for the sandbox test
if let i = args.firstIndex(of: "--a4-check"), i + 1 < args.count { exit(a4Check(args[i + 1], projects: i + 2 < args.count ? args[i + 2] : nil)) }
if let i = args.firstIndex(of: "--timing"), i + 1 < args.count { exit(MainActor.assumeIsolated { timingCheck(args[i + 1]) }) }
if let i = args.firstIndex(of: "--read-stress"), i + 2 < args.count { exit(MainActor.assumeIsolated { readStress(Double(args[i + 1]) ?? 1, args[i + 2]) }) }
if let i = args.firstIndex(of: "--timing-file"), i + 1 < args.count { exit(timingFile(args[i + 1])) }
if args.contains("--assistant") { exit(assistantRelay()) }
if let i = args.firstIndex(of: "--email-check"), i + 1 < args.count {  // reads one email file with the on-device AI and prints the draft; saves nothing
    Task { @MainActor in
        let m = readMail((try? Data(contentsOf: URL(fileURLWithPath: args[i + 1]))) ?? Data()), d = await readEvent(m, now: Date())
        print(m.subject, "|", d.title, "|", d.start.map { dateText($0, "EEE MMM d h:mm a") } ?? "no date", "to", d.end.map { dateText($0, "EEE MMM d h:mm a") } ?? "-", "|", d.place, "|", d.notes, "| unsure:", d.unsure, d.whenNote, d.problem, "| quotes:", d.quotes)
        exit(0)
    }
    dispatchMain()
}
if let i = args.firstIndex(of: "--email-add-check"), i + 1 < args.count {
    Task { @MainActor in exit(await emailAddCheck(Array(args[(i + 1)...]))) }
    dispatchMain()
}
if let i = args.firstIndex(of: "--accounts-check"), i + 1 < args.count {
    Task { @MainActor in exit(await accountsCheck(server: args[i + 1])) }
    dispatchMain()
}
if args.contains("--sample") { MainActor.assumeIsolated { WeatherStore.sample = true } }  // made-up weather, no network
if args.contains("--follow-check") { exit(MainActor.assumeIsolated { followCheck() }) }
if args.contains("--timing-ui") { exit(MainActor.assumeIsolated { timingUI() }) }
if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    exit(MainActor.assumeIsolated { renderAll(to: args[i + 1], only: i + 2 < args.count && !args[i + 2].hasPrefix("--") ? Set(args[i + 2].split(separator: ",").map(String.init)) : []) } ? 0 : 1)
}

final class Delegate: NSObject, NSApplicationDelegate {
    // Before launch ends, so a click on a leave alert that started the app is still handled.
    // Only inside the app bundle: the bare built program has no bundle and alerts would stop it.
    func applicationWillFinishLaunching(_ n: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false  // no tabs, so Show Tab Bar never claims Shift Command T (Go to Date)
        if Bundle.main.bundleIdentifier != nil { LeaveAlerts.shared.install() }
    }
    // Keeps running with the window closed, so quick add from any app still works; the Dock icon brings the window back.
    // Phase 8: the daily update check, only for the real app (never --sample).
    func applicationDidFinishLaunching(_ n: Notification) { if !CommandLine.arguments.contains("--sample") { Updater.shared.start() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    // An invite file opened with Dateline (double-click, Open With, a mail app's attachment). Held until the window is up when it started the app.
    @MainActor static var openFiles: (([URL]) -> Void)? { didSet { if let f = openFiles, !waiting.isEmpty { f(waiting); waiting = [] } } }
    @MainActor static var waiting: [URL] = []
    func application(_ application: NSApplication, open urls: [URL]) {
        let ics = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "ics" }
        if !ics.isEmpty { MainActor.assumeIsolated { if let f = Self.openFiles { f(ics) } else { Self.waiting += ics } } }
        // A click on a desktop widget (WidgetFeed.swift); held like the files when it started the app.
        let links = urls.filter { $0.scheme == "dateline" }
        MainActor.assumeIsolated { if let f = Self.openLinks { links.forEach(f) } else { Self.waitingLinks += links } }
    }
    @MainActor static var openLinks: ((URL) -> Void)? { didSet { if let f = openLinks { waitingLinks.forEach(f); waitingLinks = [] } } }
    @MainActor static var waitingLinks: [URL] = []
}

struct DatelineApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var app = AppState(store: Store(sample: CommandLine.arguments.contains("--sample")))
    var body: some Scene {
        Window("Dateline", id: "main") {
            MainView(app: app, store: app.store, panels: app.panels)
                .frame(minWidth: 980, minHeight: 600)
                .onAppear {
                    Look.apply(); app.startKeys()
                    Delegate.openFiles = { urls in  // each invite joins the From email list; a single one opens for review
                        let ids = urls.compactMap(app.emails.importFile)
                        app.openMain?()
                        if ids.count == 1 { app.panels.reviewing = ids[0] }
                    }
                    DispatchQueue.main.async { if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) { FullScreen.shared.adopt(w) } }  // the window is attached a moment after it appears
                }
        }
        .defaultSize(width: 1380, height: 800)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { AppCommands(app: app, store: app.store, panels: app.panels) }
        Settings { SettingsView(app: app) }
    }
}

UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])  // no Apple full screen menu item: View > Enter Full Screen is Dateline's own
DatelineApp.main()
