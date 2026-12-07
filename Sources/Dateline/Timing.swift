// --timing <file>: how long the slow calendar reads take on this Mac's real calendars. Only times and counts go in the file, never event text.
// Never asks for access (no permission box) and never starts the app: no window, no settings written, no sign-ins.
import Foundation
import AppKit
import SwiftUI
import DatelineCore

// --timing-ui: how long a window redraw takes on made-up calendars with 600 extra events, in a hidden window behind the desktop. Never touches real calendars or settings.
@MainActor func timingUI() -> Int32 {
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.finishLaunching()
    Here.shared.spot = tamarindo  // never the Mac's own location
    WeatherStore.sample = true  // made-up weather, never the network
    Look.reset(); WorkWeek.reset(); Alerts.reset(); Zones.reset(); MenuIcon.reset(); WeatherPrefs.reset()  // never the saved ones
    let store = Store(sample: true), app = AppState(store: store)
    app.taskPanel.openLists = []; app.sidebarOpen = true
    let start = cal.startOfDay(for: Date())
    for i in 0..<600 {  // spread over the months around today
        var p = Parsed(start: addDays(start, i % 200 - 100).addingTimeInterval(Double(i % 9 + 8) * 3600), end: addDays(start, i % 200 - 100).addingTimeInterval(Double(i % 9 + 9) * 3600))
        p.title = "Event \(i)"
        store.add(p, calendarID: "work")
    }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 800), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    w.contentViewController = NSHostingController(rootView: MainView(app: app, store: store, panels: app.panels))
    w.orderFrontRegardless()
    func settle(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func time(_ name: String, _ change: (Int) -> Void) {
        settle(0.5)
        var runs: [Double] = []
        for i in 0..<21 {
            let t = Date()
            change(i)
            CATransaction.flush(); RunLoop.main.run(mode: .default, before: Date()); w.contentView?.layoutSubtreeIfNeeded(); w.displayIfNeeded()
            runs.append(Date().timeIntervalSince(t) * 1000)
            settle()
        }
        print("\(name): \(Int(runs.sorted()[10])) ms (worst \(Int(runs.max()!)) ms)")
    }
    for m in [Mode.week, .month, .quarter, .year] {
        app.mode = m
        settle(0.5)
        app.addBox.focused = true  // with the preview card, as in real typing
        time("\(m.rawValue): one letter in the add box") { app.addText = String(repeating: "a", count: $0 + 1) }
        app.addText = ""; app.addBox.focused = false
        time("\(m.rawValue): clock tick") { app.now = app.now.addingTimeInterval(30 + Double($0)) }
        time("\(m.rawValue): step forward") { app.step($0 % 2 == 0 ? 1 : -1) }
    }
    w.close()
    return 0
}

// --follow-check: the split state only redraws the screens that watch it, so each part is changed after a hidden window has drawn and the window must follow. Made-up calendars, no screen capture, saves nothing.
@MainActor func followCheck() -> Int32 {
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.finishLaunching()
    let today = cal.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 9, minute: 41))!  // a fixed Monday: on a Sunday the sample week is not the week shown
    sampleToday = today
    Here.shared.spot = tamarindo
    WeatherStore.sample = true
    Look.reset(); WorkWeek.reset(); Alerts.reset(); Zones.reset(); MenuIcon.reset(); WeatherPrefs.reset()
    let store = Store(sample: true), app = AppState(store: store, today: today)
    app.mode = .week
    func window<V: View>(_ view: V) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 800), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []  // otherwise the window shrinks to its smallest size and a side panel has nowhere to slide
        host.sceneBridgingOptions = [.toolbars, .title]  // as the pictures do: without it there is no toolbar, and the add box lives there at full width
        w.toolbarStyle = .unified
        w.contentViewController = host
        w.setContentSize(NSSize(width: 1380, height: 800))
        w.orderFrontRegardless()
        return w
    }
    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(1.5)) }
    func fields(_ v: NSView?) -> [NSTextField] { guard let v else { return [] }; return (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(fields) }
    var fails = 0
    func expect(_ ok: Bool, _ what: String) { print((ok ? "ok: " : "FAIL: ") + what); if !ok { fails += 1 } }
    let w = window(MainView(app: app, store: store, panels: app.panels))
    settle()
    func values() -> [String] { fields(w.contentView?.superview).map(\.stringValue) }  // the superview takes in the toolbar

    app.selectedID = store.items.first { $0.title == "Write proposal" }?.id
    expect(app.selectedID != nil, "the sample event is in the week shown")
    app.panels.panelOpen = true
    // Being in the window is not being seen: the panel slides in, so its title must end up inside the window.
    func titleEdge() -> CGFloat? { fields(w.contentView).first { $0.stringValue == "Write proposal" }.map { $0.convert($0.bounds, to: nil).maxX } }
    let began = Date()
    while Date().timeIntervalSince(began) < 8, (titleEdge() ?? .infinity) > w.frame.width - 1 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    print("details panel in view after \(String(format: "%.2f", Date().timeIntervalSince(began))) s, title edge \(titleEdge() ?? -1) of \(w.frame.width)")
    settle()
    expect(values().contains("Write proposal"), "event details open")
    expect((titleEdge() ?? .infinity) <= w.frame.width, "event details slide fully into the window")
    // John 2026-11-07: a click in the event's Notes box did not put the cursor there.
    func notesView(_ v: NSView?) -> NotesTextView? { guard let v else { return nil }; return (v as? NotesTextView) ?? v.subviews.lazy.compactMap(notesView).first }
    if let n = notesView(w.contentView), let scroll = n.enclosingScrollView {
        scroll.scrollToVisible(scroll.bounds); settle()  // the panel scrolls down to the box, as a person would
        let box = scroll.convert(scroll.bounds, to: nil), spot = NSPoint(x: box.midX, y: box.minY + 20)  // low in the box, under any text
        let hit = w.contentView?.superview?.hitTest(w.contentView!.superview!.convert(spot, from: nil))
        expect(hit === n, "a click in the Notes box lands on the notes (hit \(hit.map { String(describing: type(of: $0)) } ?? "nothing"), box \(box))")
        w.makeKey()
        func mouse(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        NSApp.postEvent(mouse(.leftMouseUp), atStart: false)  // queued first: the text view's click loop waits for the release
        w.sendEvent(mouse(.leftMouseDown))
        settle()
        expect(w.firstResponder === n, "a click in the Notes box puts the cursor there")
        w.makeFirstResponder(nil); settle()
    } else { expect(false, "the Notes box is in the event details") }
    app.panels.panelOpen = false; settle()
    expect(!values().contains("Write proposal"), "event details close")
    app.panels.tasksOpen = true; settle()
    app.taskPanel.text = "From the check"; settle()
    expect(values().contains("From the check"), "the task list opens and shows its own text")
    app.taskPanel.text = ""
    app.panels.openTaskID = store.todos.first { $0.title == "Call the plumber" }?.id; settle()
    expect(values().contains("Call the plumber"), "a task's details open from the task list")
    app.panels.openTaskID = nil
    app.panels.tasksOpen = false; settle()  // with a side panel open the add box folds into the toolbar's >> menu
    for (name, open, shut) in [("shortcuts", { app.panels.showShortcuts = true }, { app.panels.showShortcuts = false }),
                               ("map", { app.panels.mapOpen = true }, { app.panels.mapOpen = false }),
                               ("subscribe", { app.panels.subscribing = true }, { app.panels.subscribing = false })] {
        open(); settle()
        expect(w.attachedSheet != nil, "the \(name) sheet opens")
        shut(); settle()
        expect(w.attachedSheet == nil, "the \(name) sheet closes")
    }
    app.addBox.text = "Lunch"; settle()
    if !values().contains("Lunch") { print("in the window: \(values())") }
    expect(values().contains("Lunch"), "the add box shows its text")
    app.addBox.text = ""
    // John 2026-11-04: typing in the add box showed no "What I understood" card, and Delete on a picked event did nothing.
    w.identifier = NSUserInterfaceItemIdentifier("main-check")
    w.makeKey()
    let addField = fields(w.contentView?.superview).first { $0.placeholderString == AddBox.placeholder }
    expect(addField != nil, "the add box is in the toolbar")
    if let addField { w.makeFirstResponder(addField) }
    settle()
    (w.firstResponder as? NSTextView)?.insertText("Lunch tomorrow 1pm", replacementRange: NSRange(location: NSNotFound, length: 0))
    settle()
    expect(app.addBox.focused && !app.addBox.text.isEmpty, "typing in the add box shows the What I understood card")
    app.addBox.text = ""; settle()
    app.selectedID = store.items.first { $0.title == "Write proposal" }?.id; settle()  // a click on an event picks it; the add box may still hold the cursor
    let del = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
    expect(app.key(del) && app.panels.confirmDelete != nil, "Delete on a picked event asks to delete it")
    app.panels.confirmDelete = nil; app.selectedID = nil; settle()
    if let addField { w.makeFirstResponder(addField) }; settle()  // the cursor in the empty add box, nothing typed
    app.selectedID = store.items.first { $0.title == "Write proposal" }?.id; settle()
    expect(app.key(del) && app.panels.confirmDelete != nil, "Delete on a picked event works after clicking the empty add box")
    app.panels.confirmDelete = nil; app.selectedID = nil; settle()
    w.close()
    let q = window(QuickAddView(app: app, store: store, quick: app.quick))
    settle()
    app.quick.text = "Quick one"; settle()
    expect(fields(q.contentView).map(\.stringValue).contains("Quick one"), "quick add shows its text")
    q.close()
    // John 2026-11-07: Apple's full screen gave Dateline a desktop of its own, so Control-Up showed Desktop 1. Full screen must stay on the window's desktop.
    let f = window(Text("full screen")), before = f.frame
    FullScreen.shared.adopt(f)
    expect(f.collectionBehavior.contains(.fullScreenNone) && !f.collectionBehavior.contains(.fullScreenPrimary), "the main window never takes Apple's full screen")
    expect(f.standardWindowButton(.zoomButton)?.target === FullScreen.shared, "the green button fills the screen on this desktop")
    FullScreen.shared.toggle(f)
    // macOS keeps a window below the menu bar while it shows; this hidden check is never the front app, so the menu bar stays and the window fills the rest
    expect(FullScreen.shared.on && f.frame == (f.screen ?? NSScreen.main)?.visibleFrame && !f.styleMask.contains(.fullScreen), "full screen fills the screen without a desktop of its own")
    FullScreen.shared.toggle(f)
    expect(!FullScreen.shared.on && f.frame == before && NSApp.presentationOptions.isEmpty, "leaving full screen puts the window back")
    FullScreen.shared.toggle(f)
    let full = f.frame
    // John's son 2026-12-07: closing the full screen alert with Esc left the window smaller, with the menu bar and Dock showing.
    FullAlert.shared = FullAlert(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
    f.setFrame(before, display: true)  // anything while the alert covers the screen is the alert's app switch
    FullAlert.shared?.dismiss(); settle()
    f.setFrame(NSRect(x: full.minX, y: full.minY, width: full.width - 80, height: full.height), display: true)  // the Dock coming back, late
    settle()
    expect(FullScreen.shared.on && FullScreen.shared.pushed, "the menu bar or Dock nudging the window after the alert doesn't end full screen")
    NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    expect(FullScreen.shared.on && f.frame == full && !NSApp.presentationOptions.isEmpty, "full screen comes back once Dateline is in front")
    f.setFrame(before, display: true)  // as tiling from the green button's menu does
    expect(!FullScreen.shared.on && NSApp.presentationOptions.isEmpty, "moving or tiling the window ends full screen")
    FullScreen.shared.toggle(f)
    f.close()
    expect(!FullScreen.shared.on && f.frame == before, "closing in full screen puts the normal size back first, so it is the one saved")
    print(fails == 0 ? "follow-check: all passed" : "follow-check: \(fails) failed")
    return fails == 0 ? 0 : 1
}

