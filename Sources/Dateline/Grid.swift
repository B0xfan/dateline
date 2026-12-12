// The day and week grid, the month grid and the event details panel.
import SwiftUI
import AppKit
import DatelineCore

var hourH: CGFloat { Look.hourHeight }
let gutter: CGFloat = 52


struct TimeGrid: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject private var here = Here.shared

    var body: some View {
        let days = app.visibleDays
        let sun = WorkWeek.sun ? here.spot : nil  // Phase 5: sunrise and sunset under each day's name
        let wx = WeatherPrefs.on ? headerSpot() : nil  // Phase 8: the weather, on the same line
        let headH: CGFloat = sun == nil && wx == nil ? 44 : 62
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter)
                ForEach(days, id: \.self) { d in
                    let today = cal.isDate(d, inSameDayAs: app.now)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            // A narrow column stacks the day's name over its number.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 4) { dayName(d); dayNumber(d, today: today) }
                                VStack(alignment: .leading, spacing: 0) { dayName(d); dayNumber(d, today: today) }
                            }.layoutPriority(1)
                            Spacer(minLength: 0)
                        }
                        if sun != nil || wx != nil { SunRow(day: d, sun: sun, wxAt: wx) }
                    }
                    .padding(.horizontal, 8).frame(height: headH).frame(minWidth: 0, maxWidth: .infinity)
                    .overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) }
                    .contentShape(Rectangle()).onTapGesture { if app.mode == .week { app.open(day: d) } }
                }
            }
            .frame(height: headH)
            .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
            HStack(alignment: .top, spacing: 0) {
                Text("all-day").font(.ui(11)).foregroundStyle(Palette.text3).frame(width: gutter - 8, alignment: .trailing).padding(.trailing, 8).padding(.top, 8)
                ForEach(days, id: \.self) { d in
                    VStack(spacing: 0) {
                        ForEach(store.shown(on: d).filter(\.allDay)) { it in
                            let c = store.color(it)
                            HStack(spacing: 4) { Mark(showAs: it.showAs, color: c); Text(it.shownTitle).lineLimit(1) }
                                .font(.ui(12, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 4).fill(c.opacity(0.16)))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(c, lineWidth: app.selectedID == it.id ? 2 : 0))
                                .searchDim(app, it)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .onTapGesture { app.selectedID = it.id; app.panels.panelOpen = true }
                                .contextMenu { EventMenu(app: app, it: it) }
                                .eventAccess { app.selectedID = it.id; app.panels.panelOpen = true }
                        }
                    }
                    .padding(.vertical, 2).frame(minWidth: 0, maxWidth: .infinity, minHeight: 36, alignment: .topLeading).clipped()
                    .overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) }
                }
            }
            .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
            if days.contains(where: { d in app.calendarTodos.contains { taskRowDay($0, now: app.now) == d } }) { TaskRow(app: app, store: store, days: days) }
            ScrollViewReader { sv in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                ZStack(alignment: .topTrailing) {
                                    Color.clear
                                    if h > 0 { Text(hourText(h)).font(.ui(11)).foregroundStyle(Palette.text3).offset(x: -8, y: -7) }
                                }.frame(height: hourH).id(h)
                            }
                        }.frame(width: gutter)
                        ForEach(days, id: \.self) { d in
                            DayColumn(app: app, store: store, day: d, days: days, items: store.shown(on: d).filter { !$0.allDay })
                        }
                    }
                }
                // The time line sits mid-view on opening and each time Dateline comes back to the front (John 2026-11-05);
                // centring the current hour's row puts its half past mid-view, so the line is within half an hour of the middle.
                .onAppear { DispatchQueue.main.async { sv.scrollTo(cal.component(.hour, from: app.now), anchor: .center) } }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    if store.access != .sample { app.tick(Date()); store.reloadA4() }  // the 30 second clock may not have run yet after a sleep; a task changed in Obsidian shows at once
                    withAnimation(.easeInOut(duration: 0.3)) { sv.scrollTo(cal.component(.hour, from: app.now), anchor: .center) }
                }
            }
        }
        .background(Palette.win)
    }

    func dayName(_ d: Date) -> some View { Text(dateText(d, "EEE")).font(.ui(12)).foregroundStyle(Palette.text2).fixedSize() }
    @ViewBuilder func dayNumber(_ d: Date, today: Bool) -> some View {
        if today {
            Text(dateText(d, "d")).font(.ui(14, weight: .medium)).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(Circle().fill(Palette.now))
        } else { Text(dateText(d, "d")).font(.ui(18, weight: .medium)) }
    }
    func hourText(_ h: Int) -> String { h == 12 ? "Noon" : "\(h % 12 == 0 ? 12 : h % 12) \(h < 12 ? "AM" : "PM")" }
}

struct DayColumn: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject private var here = Here.shared
    let day: Date, days: [Date], items: [Item]
    @State private var drag: (id: String, dy: CGFloat, dx: CGFloat, stretch: Bool)?
    @State private var taskStretch: (id: String, dy: CGFloat)?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let timed = app.calendarTodos.filter { t in t.timed && !isOverdue(t, now: app.now) && !store.a4OnCalendar(t) && t.due.map { cal.isDate($0, inSameDayAs: day) } == true }
            let perPoint = 3600 / Double(hourH)  // seconds of day per point of height
            // An A4 task is as long as its timeEstimate (LifeWorld's Planner); a reminder keeps its half-hour chip.
            let tall = { (t: ToDo) -> CGFloat in t.a4.map { CGFloat($0.length) / 60 * hourH } ?? max(20, hourH / 2 - 2) }
            let lane = lanes(items + timed.map { taskSpan($0, at: $0.due!, length: Double(tall($0)) * perPoint) }, minLength: 18 * perPoint)
            ZStack(alignment: .topLeading) {
                OffHours(day: day)
                if WorkWeek.sun, let g = here.spot { SunHours(day: day, at: g, labels: day == days.first && w >= 70) }
                VStack(spacing: 0) { ForEach(0..<24, id: \.self) { _ in Palette.lineSoft.frame(height: 1).frame(maxHeight: hourH, alignment: .top) } }
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture(count: 2).onEnded { v in
                        let mins = Int(v.location.y / hourH * 60) / 30 * 30
                        app.dayDoubleClick(at: cal.date(byAdding: .minute, value: mins, to: day)!)
                    }.exclusively(before: SpatialTapGesture().onEnded { v in
                        app.selectedID = nil; app.panels.panelOpen = false
                        app.pasteSpot = (cal.date(byAdding: .minute, value: Int(v.location.y / hourH * 60) / 30 * 30, to: day)!, true)
                    }))
                    .contextMenu { PasteMenu(app: app, day: day) }
                // Phase 5: the drive there, as a striped block just before the event.
                ForEach(items.filter { app.drive[$0.id] != nil && !$0.noTravel && $0.start >= day }) { it in
                    let (l, n) = lane[it.id] ?? (0, 1), colW = (w - 4) / CGFloat(max(n, 1))
                    let m = app.drive[it.id]!, top = frame(it).y + 1, h = min(CGFloat(m) / 60 * hourH, top)  // an event just after midnight: the block stops at the day's top
                    TravelBlock(minutes: m, color: store.color(it))
                        .frame(width: colW - 2, height: h)
                        .offset(x: 2 + CGFloat(l) * colW, y: top - h)
                }
                ForEach(items) { it in
                    let (l, n) = lane[it.id] ?? (0, 1)
                    let f = frame(it)
                    let d = drag?.id == it.id ? drag : nil
                    let colW = (w - 4) / CGFloat(max(n, 1))
                    let stretchDY = d?.stretch == true ? d!.dy : 0
                    OnClock(clock: app.clock) { EventBlock(item: it, color: store.color(it), selected: app.selectedID == it.id, height: f.h + stretchDY, now: $0) }.searchDim(app, it, radius: 8)
                        .frame(width: colW - 2, height: max(18, f.h + stretchDY - 2))
                        .onTapGesture(count: 2) { app.selectedID = it.id; app.panels.panelOpen = true }
                        .onTapGesture { app.selectedID = it.id }
                        .contextMenu { EventMenu(app: app, it: it) }
                        .eventAccess { app.selectedID = it.id; app.panels.panelOpen = true }
                        .gesture(dragGesture(it, colWidth: w, stretch: false))
                        .overlay(alignment: .bottom) {
                            Color.clear.frame(height: 8).contentShape(Rectangle())
                                .onHover { ($0 ? NSCursor.resizeUpDown : NSCursor.arrow).set() }  // set, not push/pop: a redraw mid-hover cannot leave it stuck
                                .gesture(dragGesture(it, colWidth: w, stretch: true))
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if let d, d.stretch {  // the new end and length under the edge being pulled; gone on letting go
                                let n = DragMath.stretch(it, minutes: DragMath.minutes(dy: d.dy, hourH: hourH))
                                Text(timeText(n.end) + " · " + DragMath.length(n)).font(.ui(12)).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85)))
                                    .fixedSize().offset(x: -6, y: 26).allowsHitTesting(false)
                            }
                        }
                        .offset(x: 2 + CGFloat(l) * colW + (d?.stretch == false ? d!.dx : 0), y: f.y + 1 + (d?.stretch == false ? d!.dy : 0))
                        .zIndex(d != nil ? 2 : 1)
                }
                if cal.isDate(day, inSameDayAs: app.now) {
                    OnClock(clock: app.clock) { now in
                        ZStack(alignment: .leading) {
                            Palette.now.frame(height: 2)
                            Circle().fill(Palette.now).frame(width: 12, height: 12).offset(x: -5)
                        }.offset(y: CGFloat(now.timeIntervalSince(day) / 3600) * hourH - 1)
                    }.allowsHitTesting(false).zIndex(3)
                }
                // Reminders with a time on this day (not overdue: those sit in today's Tasks row).
                ForEach(timed) { t in
                    let (l, n) = lane["task:" + t.id] ?? (0, 1), colW = (w - 4) / CGFloat(max(n, 1))
                    let dy = taskStretch?.id == t.id ? taskStretch!.dy : 0
                    TaskBlock(app: app, store: store, task: t)
                        .frame(width: colW - 2, height: max(20, tall(t) + dy - 2))
                        .overlay(alignment: .bottom) {
                            if t.a4 != nil, !t.done { stretchHandle(t) }  // stretching writes the note's timeEstimate only
                        }
                        .offset(x: 2 + CGFloat(l) * colW, y: CGFloat(t.due!.timeIntervalSince(day) / 3600) * hourH + 1)
                        .zIndex(2)
                }
            }
            .newEventBubble(app: app, store: store, day: day, spot: CGRect(x: 0, y: CGFloat((app.bubble ?? day).timeIntervalSince(day) / 3600) * hourH, width: w, height: hourH / 2))
        }
        .frame(height: hourH * 24)
        .overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) }
        // Drag a task here from the task list or the Tasks row to give it this day and time (15-minute steps).
        .dropDestination(for: String.self) { ids, loc in
            guard let id = ids.first, id.hasPrefix("task:") else { return false }
            app.drop(taskID: String(id.dropFirst(5)), at: cal.date(byAdding: .minute, value: min(95, max(0, Int(loc.y / hourH * 4))) * 15, to: day)!)
            return true
        }
    }

    // An A4 task's bottom edge, in 15-minute steps; 15 minutes is the shortest.
    func stretchHandle(_ t: ToDo) -> some View {
        Color.clear.frame(height: 6).contentShape(Rectangle())
            .onHover { ($0 ? NSCursor.resizeUpDown : NSCursor.arrow).set() }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { v in let step = hourH / 4; taskStretch = (t.id, max(CGFloat(15 - (t.a4?.length ?? 30)) / 60 * hourH, (v.translation.height / step).rounded() * step)) }  // the preview stops at 15 minutes, as the save does
                .onEnded { v in
                    taskStretch = nil
                    let m = max(15, (t.a4?.length ?? 30) + DragMath.minutes(dy: v.translation.height, hourH: hourH))
                    var n = t; n.a4?.minutes = m
                    if m != t.a4?.length { app.saveTask(n) }
                })
    }

    func frame(_ it: Item) -> (y: CGFloat, h: CGFloat) {
        let s = max(it.start, day), e = min(it.end, addDays(day, 1))
        let y = CGFloat(s.timeIntervalSince(day) / 3600) * hourH
        return (y, max(CGFloat(e.timeIntervalSince(s) / 3600) * hourH, 18))
    }

    // Moving (whole block, also to another day in the week view) or stretching (bottom edge), in 15-minute steps.
    // Holding Option when you let go of a move drops a copy and leaves the event where it was.
    func dragGesture(_ it: Item, colWidth: CGFloat, stretch: Bool) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)  // global: the block moves under the pointer, so its local space would feed back and jitter
            .onChanged { v in
                guard store.calendar(it.calendarID)?.writable == true else { return }
                let step = hourH / 4
                drag = (it.id, (v.translation.height / step).rounded() * step, days.count > 1 ? (v.translation.width / colWidth).rounded() * colWidth : 0, stretch)
                app.selectedID = it.id
            }
            .onEnded { v in
                defer { drag = nil }
                guard store.calendar(it.calendarID)?.writable == true else { return }
                let mins = DragMath.minutes(dy: v.translation.height, hourH: hourH)
                let new: Item
                if stretch { new = DragMath.stretch(it, minutes: mins) }
                else { new = DragMath.move(it, minutes: mins, days: days.count > 1 ? dayShift(columns: Int((v.translation.width / colWidth).rounded()), from: day, in: days) : 0) }
                if new == it { return }
                if !stretch && NSEvent.modifierFlags.contains(.option) { app.copy(new) } else { app.save(new) }
            }
    }
}

struct EventBlock: View {
    let item: Item, color: Color, selected: Bool, height: CGFloat, now: Date
    var body: some View {
        // Phase 8: a Join button from 10 minutes before a call until it ends.
        let call = !item.allDay && now >= item.start.addingTimeInterval(-600) && now < item.end ? callLink(item) : nil
        let tint: AnyShapeStyle = switch item.showAs {
        case .busy: AnyShapeStyle(color.opacity(0.14))
        case .free: AnyShapeStyle(color.opacity(0.06))
        case .maybe: AnyShapeStyle(ImagePaint(image: stripes(color), scale: 1))
        }
        let time = timeText(item.start, short: true) + " to " + timeText(item.end, short: true)
        let meta = item.place.isEmpty ? time : time + " · " + item.place
        VStack(alignment: .leading, spacing: 1) {
            if height < 34 {
                HStack(spacing: 8) {
                    Mark(showAs: item.showAs, color: color)
                    Text(item.shownTitle).fontWeight(.semibold).lineLimit(1)
                    Text(meta).font(.ui(12)).foregroundStyle(Palette.text2).lineLimit(1)
                    Spacer(minLength: 0)
                    if let call { join(call) }  // a short event: in the line, not over the title
                }
            } else {
                HStack(spacing: 4) { Mark(showAs: item.showAs, color: color); Text(item.shownTitle).fontWeight(.semibold).lineLimit(height > 60 ? 2 : 1) }
                Text(meta).font(.ui(12)).foregroundStyle(Palette.text2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.ui(12))
        .padding(.leading, 8).padding(.trailing, 8).padding(.vertical, height < 34 ? 2 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.win))
        .background(RoundedRectangle(cornerRadius: 8).fill(tint).padding(0))
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6).fill(color).frame(width: 4) }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color, lineWidth: selected ? 2 : 0))
        .overlay(alignment: .topTrailing) {
            if let call, height >= 34 { join(call).padding(4) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    func join(_ call: Call) -> some View {
        Button { NSWorkspace.shared.open(call.url) } label: {
            Text("Join").font(.ui(11, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 8).frame(height: 16)
                .background(Capsule().fill(Palette.accent))
        }.buttonStyle(.plain).help("Join the \(call.service) call")
    }
}

// The diagonal stripes of a "Maybe" event, drawn once per colour.
@MainActor private var stripeCache: [Color: Image] = [:]
@MainActor func stripes(_ c: Color) -> Image {
    if let img = stripeCache[c] { return img }
    let r = ImageRenderer(content: Canvas { ctx, size in
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(c.opacity(0.06)))
        var p = Path()
        for x in stride(from: -12.0, through: 24, by: 12) { p.move(to: CGPoint(x: x, y: 12)); p.addLine(to: CGPoint(x: x + 12, y: 0)) }
        ctx.stroke(p, with: .color(c.opacity(0.14)), lineWidth: 4.2)
    }.frame(width: 12, height: 12))
    r.scale = 2
    let img = r.nsImage.map { Image(nsImage: $0) } ?? Image(systemName: "circle")
    stripeCache[c] = img
    return img
}

extension View {
    /// VoiceOver: an event reads as one button that opens its details, like a click (the search list does the same).
    func eventAccess(_ open: @escaping () -> Void) -> some View { accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() } }
}

struct MonthView: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject var query: SearchQuery  // busy days list the matches first
    var body: some View {
        // Own grid, not visibleDays: on a switch to Day this view can redraw once more with a 1-day list and crash.
        let grid = monthGrid(app.anchor)
        let weeks = grid.count / 7
        let month = cal.component(.month, from: app.anchor)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 36)
                ForEach(0..<7, id: \.self) { i in
                    Text(dateText(grid[i], "EEE")).font(.ui(11)).foregroundStyle(Palette.text3).frame(maxWidth: .infinity, alignment: .trailing).padding(8)
                }
            }.frame(height: 32).overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
            ForEach(0..<weeks, id: \.self) { w in
                HStack(spacing: 0) {
                    Text("\(weekNumber(grid[w * 7]))").font(.ui(11)).foregroundStyle(Palette.text3)
                        .frame(width: 36).frame(maxHeight: .infinity, alignment: .top).padding(.top, 8).background(Palette.lineSoft)
                    ForEach(0..<7, id: \.self) { i in
                        let d = grid[w * 7 + i]
                        cell(d, matchesFirst(store.shown(on: d), query.text), other: cal.component(.month, from: d) != month)
                    }
                }.frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) { Palette.lineSoft.frame(height: 1) }
            }
        }.background(Palette.win)
    }

    func cell(_ d: Date, _ list: [Item], other: Bool) -> some View {
        GeometryReader { g in
            let fit = max(0, Int((g.size.height - 26) / 17))
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    if cal.isDate(d, inSameDayAs: app.now) {
                        Text(dateText(d, "d")).font(.ui(12)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 1).background(Capsule().fill(Palette.now))
                    } else { Text(dateText(d, "d")).font(.ui(12)).foregroundStyle(other ? Palette.text3.opacity(0.6) : Palette.text2) }
                }.padding(.bottom, 4).contentShape(Rectangle()).onTapGesture { app.open(day: d) }
                let shown = list.count > fit ? Array(list.prefix(max(0, fit - 1))) : list
                ForEach(shown) { it in
                    let c = store.color(it)
                    HStack(spacing: 4) {
                        Mark(showAs: it.showAs, color: c)
                        if !it.allDay { Text(timeText(it.start, short: true)).foregroundStyle(Palette.text3) }
                        Text(it.shownTitle).foregroundStyle(Palette.text)
                    }
                    .font(.ui(11)).lineLimit(1).padding(.vertical, 1).frame(height: 16)
                    .background(app.selectedID == it.id ? c.opacity(0.16) : .clear)
                    .searchDim(app, it)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { app.selectedID = it.id; app.panels.panelOpen = true }
                    .onTapGesture { app.selectedID = it.id }
                    .contextMenu { EventMenu(app: app, it: it) }
                    .eventAccess { app.selectedID = it.id; app.panels.panelOpen = true }
                }
                if list.count > shown.count {
                    MoreButton(app: app, store: store, day: d, list: list, hidden: list.count - shown.count, size: 11)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.dayDoubleClick(at: cal.date(byAdding: .hour, value: 9, to: d)!) }
        .onTapGesture { app.pasteSpot = (d, false) }
        .contextMenu { PasteMenu(app: app, day: d) }
        .newEventBubble(app: app, store: store, day: d)
    }
}

// "N more" on a crowded month or quarter day: the whole day in a pop-up, so you stay on the month (James, 2026-11-04).
struct MoreButton: View {
    let app: AppState, store: Store  // not watched here: only the pop-up's list needs to redraw
    let day: Date, list: [Item], hidden: Int, size: CGFloat
    @State private var open = false

    var body: some View {
        Button { open = true } label: { Text("\(hidden) more").font(.ui(size)).foregroundStyle(Palette.text3).contentShape(Rectangle()) }
            .buttonStyle(.plain).help("Show all of this day's events")
            .popover(isPresented: $open, arrowEdge: .trailing) { MoreList(app: app, store: store, day: day, list: list) { open = false } }
    }
}

// The pop-up's list; on its own so the off-screen pictures can draw it.
struct MoreList: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    let day: Date, list: [Item], close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { close(); app.open(day: day) } label: { Text(dateText(day, "EEEE, MMMM d")).font(.ui(13, weight: .semibold)).foregroundStyle(Palette.text) }
                .buttonStyle(.plain).help("Open this day")
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(list) { it in
                        let c = store.color(it)
                        HStack(spacing: 6) {
                            Mark(showAs: it.showAs, color: c)
                            Text(it.allDay ? "all day" : timeText(it.start, short: true)).foregroundStyle(Palette.text3).fixedSize().frame(minWidth: 58, alignment: .leading)
                            Text(it.shownTitle).foregroundStyle(Palette.text)
                            Spacer(minLength: 0)
                        }
                        .font(.ui(12)).lineLimit(1).padding(.vertical, 3).padding(.horizontal, 6)
                        .background(app.selectedID == it.id ? c.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 4))
                        .searchDim(app, it)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { app.selectedID = it.id; app.panels.panelOpen = true; close() }
                        .onTapGesture { app.selectedID = it.id }
                        .contextMenu { EventMenu(app: app, it: it) }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                        .accessibilityAction { app.selectedID = it.id; app.panels.panelOpen = true; close() }
                    }
                }
            }.frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(width: 260)
    }
}

// The event panel on the right (approved event details mockup). Changes save when you leave a field.
struct DetailPanel: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @State var item: Item
    @FocusState private var field: String?
    @State private var notesEditing = false
    // The alert menu's Custom… box.
    @State private var customOpen = false
    @State private var customAt = 0
    @State private var customN = 10
    @State private var customUnit = 1
    @AppStorage("attachHintOff") private var attachHintOff = false  // "Not now" on the attachments hint

    var body: some View {
        let c = store.calendar(item.calendarID)
        let locked = c?.writable != true
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("EVENT").font(.ui(11, weight: .semibold)).foregroundStyle(Palette.text3)
                    Spacer()
                    Button { commit(); app.panels.panelOpen = false } label: { Image(systemName: "xmark").font(.ui(11, weight: .semibold)) }.accessibilityLabel("Close").help("Close").buttonStyle(.plain).foregroundStyle(Palette.text3)
                }.padding(.bottom, 8)
                TextField("Title", text: $item.title, axis: .vertical).textFieldStyle(.plain).font(.ui(17, weight: .semibold))
                    .focused($field, equals: "title").onSubmit { commit() }
                    .disabled(locked)  // an invite's title is the sender's; an edit there would also block saving its emoji and tags
                HStack(spacing: 8) {
                    Text("Calendar").foregroundStyle(Palette.text3).frame(width: 64, alignment: .leading)
                    Menu {
                        ForEach(store.calendars.filter(\.writable)) { k in Button(k.title + "  (" + k.account + ")") { item.calendarID = k.id; commit() } }
                    } label: {
                        HStack(spacing: 8) { Circle().fill(c?.color ?? .gray).frame(width: 8, height: 8); Text(c?.title ?? ""); Text(c?.account ?? "").foregroundStyle(Palette.text3) }
                    }.menuStyle(.borderlessButton).fixedSize().disabled(locked)
                }.padding(.top, 12)
                // Phase 3: kept by Dateline on this Mac, so they work on invites and read-only calendars too.
                row("Emoji") { EmojiRow(app: app, store: store, item: $item, commit: commit) }
                row("Color") { ColorRow(store: store, item: $item, commit: commit) }
                HStack(alignment: .top, spacing: 8) {
                    Text("Tags").foregroundStyle(Palette.text3).frame(width: 64, alignment: .leading).padding(.top, 4)
                    TagsRow(store: store, item: $item, commit: commit)
                }.padding(.top, 8).zIndex(1)
                Text("Tags, emoji and the event color are kept by Dateline on this Mac. They don't show on your phone or in Apple Calendar.")
                    .font(.ui(11)).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                section("WHEN")
                Toggle("All day", isOn: Binding(get: { item.allDay }, set: { v in
                    item.allDay = v
                    if v { item.start = cal.startOfDay(for: item.start); item.end = addDays(item.start, 1) }
                    else { item.start = cal.date(byAdding: .hour, value: 9, to: cal.startOfDay(for: item.start))!; item.end = item.start.addingTimeInterval(3600) }
                    commit()
                })).toggleStyle(.switch).controlSize(.small)
                row("Date") {
                    DatePicker("", selection: Binding(get: { item.start }, set: { v in
                        let len = item.end.timeIntervalSince(item.start)
                        let t = cal.dateComponents([.hour, .minute], from: item.start)
                        item.start = cal.date(byAdding: t, to: cal.startOfDay(for: v))!; item.end = item.start.addingTimeInterval(len); commit()
                    }), displayedComponents: .date).labelsHidden().datePickerStyle(.field)
                }
                if !item.allDay {
                    row("Time") {
                        HStack(spacing: 8) {
                            DatePicker("", selection: Binding(get: { item.start }, set: { v in
                                let len = item.end.timeIntervalSince(item.start); item.start = v; item.end = v.addingTimeInterval(len); commit()
                            }), displayedComponents: .hourAndMinute).labelsHidden()
                            Text("to").foregroundStyle(Palette.text3)
                            DatePicker("", selection: Binding(get: { item.end }, set: { v in
                                item.end = max(v, item.start.addingTimeInterval(5 * 60)); commit()
                            }), displayedComponents: .hourAndMinute).labelsHidden()
                        }
                    }
                    Text(lengthText).font(.ui(12)).foregroundStyle(Palette.text3).padding(.leading, 72)
                }
                if !isBlocks(item.calendarID) { RepeatRows(app: app, store: store, item: item, locked: locked) }  // the Planner's time blocks don't repeat
                alertRows.disabled(locked)
                section("SHOW AS")
                Seg(options: ShowAs.allCases.map(\.rawValue), selected: item.showAs.rawValue) { item.showAs = ShowAs(rawValue: $0)!; commit() }
                section("PLACE")
                if locked { Text(item.place.isEmpty ? "No place" : "📍 " + item.place).foregroundStyle(item.place.isEmpty ? Palette.text3 : Palette.text) }
                else { PlaceField(item: $item, field: $field, commit: commit).zIndex(2) }
                if let g = item.geo {
                    SmallMap(geo: g, name: item.place, color: store.color(item), from: mapFrom).padding(.top, 8)
                    WxAtPlace(geo: g, start: item.start, allDay: item.allDay)
                    if !item.allDay { travel }
                }
                if isAcc(item.calendarID) || (!locked && !attachHintOff && macAccountKind(c?.account ?? "") != nil) {
                    section("ATTACHMENTS")
                    AttachmentsBox(store: store, item: item)
                }
                section("VIDEO CALL")
                videoCall(callLink(item), locked)
                section("NOTES")
                NotesBox(item: $item, editing: $notesEditing, locked: locked, commit: commit)
                Text(locked ? "This calendar is read only." : "Changes save when you leave a field. Command Z undoes.")
                    .font(.ui(12)).foregroundStyle(Palette.text3).padding(.top, 12)
                HStack {  // James 2026-12-12: with only Delete here, closing looked like it threw the new event away
                    if !locked { Button("Delete event") { commit(); app.panels.confirmDelete = app.selected }.buttonStyle(.plain).foregroundStyle(Palette.now) }
                    Spacer()
                    Button("Done") { commit(); app.panels.panelOpen = false }.buttonStyle(.borderedProminent).help("Save and close")
                }.padding(.top, 12)
            }
            .padding(16)
        }
        .background(Palette.win)
        .onChange(of: field) { _, _ in commit() }
        .onDisappear { commit() }
        .onChange(of: store.items) { _, list in
            // Someone else (Apple Calendar, a drag in the grid, undo) changed it while the panel was open.
            if field == nil, !notesEditing, let fresh = list.first(where: { $0.id == item.id }), fresh != item { item = fresh }
        }
    }

    // Phase 8: the call found in the event, or a box to paste one (making a new meeting needs the sign-ins, still to come).
    @ViewBuilder func videoCall(_ call: Call?, _ locked: Bool) -> some View {
        if let call {
            HStack(spacing: 8) {
                Text(call.service).fontWeight(.medium)
                Text((call.url.host ?? "") + call.url.path).foregroundStyle(Palette.text3).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(call.url.absoluteString, forType: .string) }
                Button("Join") { NSWorkspace.shared.open(call.url) }.buttonStyle(.borderedProminent)
            }.controlSize(.small)
            if !locked, callLink(in: [item.link]) != nil {
                Button("Remove link") { item.link = ""; commit() }.buttonStyle(.plain).font(.ui(12)).foregroundStyle(Palette.text3).padding(.top, 4)
            }
        } else if locked {
            Text("No video call").foregroundStyle(Palette.text3)
        } else {
            TextField("Paste a Zoom, Meet or Teams link…", text: $item.link).textFieldStyle(.roundedBorder)
                .focused($field, equals: "link").onSubmit { commit() }
        }
    }

    // "2.4 km from you": how far the place is from where the Mac is now.
    var mapFrom: (String, Geo)? { Here.shared.spot.map { ("you", $0) } }

    // Phase 5: drive time, where it starts and the leave alert.
    @ViewBuilder var travel: some View {
        section("TRAVEL")
        row("Travel time", w: 80) {
            Menu {
                Button("Drive time from Apple Maps") { item.noTravel = false; commit() }
                Button("No travel time") { item.noTravel = true; commit() }
            } label: {
                Text(item.noTravel ? "None" : app.drive[item.id].map { "🚗 \($0) min drive" } ?? (item.start > Date() ? "🚗 Drive time from Apple Maps" : "🚗 Only for coming events"))
            }.menuStyle(.borderlessButton).fixedSize()
        }
        if !item.noTravel {
            row("From", w: 80) {
                Menu { ForEach(From.allCases, id: \.self) { f in Button(f.label) { item.from = f; commit() } } } label: { Text(item.from.label) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            row("Leave alert", w: 80) {
                Seg(options: ["On", "Off"], selected: item.leave ?? WorkWeek.leave ? "On" : "Off", small: true) { v in item.leave = v == "On"; commit() }
            }
            Text("Drive time comes from Apple Maps and is checked again an hour before, so traffic is counted. \"From\" can also be Home, Work, or the place of the event before.")
                .font(.ui(11)).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    var lengthText: String {
        let m = Int(item.end.timeIntervalSince(item.start) / 60)
        let h = m / 60, r = m % 60
        return [h > 0 ? "\(h) hour" + (h == 1 ? "" : "s") : nil, r > 0 ? "\(r) min" : nil].compactMap { $0 }.joined(separator: " ")
    }

    func commit() {
        let extrasOnly = store.items.first { $0.id == item.id }.map { sameInCalendar($0, item) } ?? false
        guard extrasOnly || store.calendar(item.calendarID)?.writable == true else { return }
        if store.trialOver, let saved = store.items.first(where: { $0.id == item.id }) {
            if saved != item { item = saved; app.error = License.endedMessage }
            return
        }
        app.save(item)
    }

    // Alerts (approved mockups 2026-11-10, 2026-11-17): up to five can be added (more set elsewhere stay), saved on the event so they also ring on the phone and in Apple Calendar.
    var alertRows: some View {
        let mins = alertMinutes(item)
        let google = store.accCal(item.calendarID)?.0.kind == "google"  // Google takes only alerts before the start
        let choices = (item.allDay ? allDayAlertChoices : alertChoices).filter { !(google && $0 < 0) }
        func pick(_ act: @escaping (Int) -> Void) -> some View {
            ForEach(choices, id: \.self) { m in Button(alertText(m, allDay: item.allDay)) { act(m) } }
        }
        func custom(_ i: Int) -> some View {
            Group { if !item.allDay { Divider(); Button("Custom…") { customAt = i; customOpen = true } } }
        }
        let add = Menu { pick { setAlerts(mins + [$0]) }; custom(mins.count) } label: { Text("+ Add alert").foregroundStyle(Color.accentColor) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(mins.enumerated()), id: \.offset) { i, m in
                row(i == 0 ? "Alert" : "") {
                    Menu { pick { v in var all = mins; all[i] = v; setAlerts(all) }; custom(i) } label: { Text(alertText(m, allDay: item.allDay)) }
                        .menuStyle(.borderlessButton).fixedSize().frame(maxWidth: .infinity, alignment: .leading)  // keeps every ✕ at the right edge
                    Button { var all = mins; all.remove(at: i); setAlerts(all) } label: { Image(systemName: "xmark").font(.ui(10, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.text3).accessibilityLabel("Remove alert").help("Remove alert")
                }
            }
            if mins.isEmpty { row("Alert") { add } } else if mins.count < maxAlerts { add.padding(.leading, 72).padding(.top, 6) }
        }
        .popover(isPresented: $customOpen, arrowEdge: .leading) {
            HStack(spacing: 8) {
                TextField("", value: $customN, format: .number).frame(width: 48).textFieldStyle(.roundedBorder)
                Picker("", selection: $customUnit) { Text("minutes").tag(1); Text("hours").tag(60); Text("days").tag(1440) }.labelsHidden().fixedSize()
                Text("before").foregroundStyle(Palette.text3)
                Button("Set") {
                    var all = mins; let v = min(max(0, customN) * customUnit, google ? 40320 : 525_600)  // Google takes at most 4 weeks
                    if customAt < all.count { all[customAt] = v } else { all.append(v) }
                    setAlerts(all); customOpen = false
                }.keyboardShortcut(.defaultAction)
            }.padding(12)
        }
    }

    func setAlerts(_ mins: [Int]) {
        var seen = Set<Int>()
        item.alerts = mins.filter { seen.insert($0).inserted }.map { item.start.addingTimeInterval(-Double($0 * 60)) }
        commit()
    }

    func section(_ t: String) -> some View {
        Text(t).font(.ui(11, weight: .semibold)).foregroundStyle(Palette.text3).padding(.top, 16).padding(.bottom, 4)
    }

    func row<V: View>(_ k: String, w: CGFloat = 64, @ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: 8) { Text(k).foregroundStyle(Palette.text3).frame(width: w, alignment: .leading); v(); Spacer(minLength: 0) }.padding(.top, 8)
    }
}

// The quarter view (approved Phase 2 mockup): three months side by side, with event names.
struct QuarterView: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject var query: SearchQuery  // busy days list the matches first
    var body: some View {
        let q = quarterStart(app.anchor)
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                if i > 0 { Palette.line.frame(width: 1) }
                month(cal.date(byAdding: .month, value: i, to: q)!)
            }
        }.background(Palette.win)
    }

    func month(_ first: Date) -> some View {
        // Own grid from the anchor, as in MonthView, so a switch to another view cannot redraw this with the wrong days.
        let grid = monthGrid(first), m = cal.component(.month, from: first)
        return VStack(alignment: .leading, spacing: 0) {
            Text(dateText(first, "MMMM")).font(.ui(13, weight: .semibold))
                .foregroundStyle(cal.isDate(first, equalTo: app.now, toGranularity: .month) ? Palette.now : Palette.text)
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4)
                .contentShape(Rectangle()).onTapGesture { app.anchor = first; app.mode = .month }
            GeometryReader { g in
                HStack(spacing: 0) {
                    Color.clear.frame(width: 24, height: 1)
                    // One form for the whole row: a day too thin for "Wed" gets single letters.
                    ForEach(0..<7, id: \.self) { i in Text(dateText(grid[i], (g.size.width - 24) / 7 < 24 ? "EEEEE" : "EEE")).font(.ui(10)).foregroundStyle(Palette.text3).lineLimit(1).frame(maxWidth: .infinity) }
                }
            }.frame(height: 14).padding(.top, 2).padding(.bottom, 4).overlay(alignment: .bottom) { Palette.lineSoft.frame(height: 1) }
            ForEach(0..<grid.count / 7, id: \.self) { w in
                HStack(spacing: 0) {
                    Text("\(weekNumber(grid[w * 7]))").font(.ui(10)).foregroundStyle(Palette.text3)
                        .frame(width: 24).frame(maxHeight: .infinity, alignment: .top).padding(.top, 4).background(Palette.lineSoft)
                    ForEach(0..<7, id: \.self) { i in
                        let d = grid[w * 7 + i]
                        if cal.component(.month, from: d) == m { cell(d, matchesFirst(store.shown(on: d), query.text)) }
                        else { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) } }
                    }
                }.frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) { Palette.lineSoft.frame(height: 1) }
            }
        }.frame(maxWidth: .infinity)
    }

    func cell(_ d: Date, _ list: [Item]) -> some View {
        GeometryReader { g in
            let fit = max(0, Int((g.size.height - 24) / 16))
            // Three months beside a side panel: too thin for words, so a number and dots, as in the year view.
            if g.size.width < 30 {
                VStack(spacing: 2) {
                    Text(dateText(d, "d")).font(.ui(10)).lineLimit(1).fixedSize()
                        .foregroundStyle(cal.isDate(d, inSameDayAs: app.now) ? Palette.now : Palette.text2)
                    let q = query.text
                    HStack(spacing: 1) { ForEach((q.isEmpty ? list : list.filter { searchMatches($0, q) }).prefix(2)) { Circle().fill(store.color($0)).frame(width: 4, height: 4) } }
                }.frame(maxWidth: .infinity).padding(.top, 4).contentShape(Rectangle()).onTapGesture { app.open(day: d) }
            } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Text(dateText(d, "d")).font(.ui(11))
                        .foregroundStyle(cal.isDate(d, inSameDayAs: app.now) ? .white : Palette.text2)
                        .padding(.horizontal, cal.isDate(d, inSameDayAs: app.now) ? 5 : 0)
                        .background { if cal.isDate(d, inSameDayAs: app.now) { Capsule().fill(Palette.now) } }
                }.padding(.bottom, 2).contentShape(Rectangle()).onTapGesture { app.open(day: d) }
                let shown = list.count > fit ? Array(list.prefix(max(0, fit - 1))) : list
                ForEach(shown) { it in
                    let c = store.color(it)
                    HStack(spacing: 4) { Mark(showAs: it.showAs, color: c, size: 6); Text(it.shownTitle) }
                        .font(.ui(10)).lineLimit(1).frame(height: 16)
                        .background(app.selectedID == it.id ? c.opacity(0.16) : .clear)
                        .searchDim(app, it)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { app.selectedID = it.id; app.panels.panelOpen = true }
                        .onTapGesture { app.selectedID = it.id }
                        .eventAccess { app.selectedID = it.id; app.panels.panelOpen = true }
                }
                if list.count > shown.count {
                    MoreButton(app: app, store: store, day: d, list: list, hidden: list.count - shown.count, size: 10)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 4).padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .leading) { Palette.lineSoft.frame(width: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.dayDoubleClick(at: cal.date(byAdding: .hour, value: 9, to: d)!) }
        .onTapGesture { app.pasteSpot = (d, false) }
        .contextMenu { PasteMenu(app: app, day: d) }
        .newEventBubble(app: app, store: store, day: d)
    }
}

// The year view (approved year view mockup): twelve small months, a dot for each calendar with something that day.
struct YearView: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: Store
    @ObservedObject var query: SearchQuery  // busy days list the matches first
    var body: some View {
        let year = cal.dateInterval(of: .year, for: app.anchor)!
        let q = query.text  // while searching, dots for matches only
        let dots = dayCalendars(q.isEmpty ? app.shownItems : app.shownItems.filter { searchMatches($0, q) }, in: year)
        GeometryReader { g in
            // Up to four across, as approved; a month under 150 points wide runs its two-digit days together.
            let across = max(1, min(4, Int((g.size.width - 28) / 178)))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: across), alignment: .leading, spacing: 24) {
                    ForEach(0..<12, id: \.self) { m in month(cal.date(byAdding: .month, value: m, to: year.start)!, dots) }
                }.padding(.horizontal, 28).padding(.vertical, 20)
            }
        }.background(Palette.win)
    }

    func month(_ first: Date, _ dots: [Date: [String]]) -> some View {
        let grid = monthGrid(first), m = cal.component(.month, from: first)
        return VStack(alignment: .leading, spacing: 8) {
            Text(dateText(first, "MMMM")).font(.ui(13, weight: .semibold))
                .foregroundStyle(cal.isDate(first, equalTo: app.now, toGranularity: .month) ? Palette.now : Palette.text)
                .contentShape(Rectangle()).onTapGesture { app.anchor = first; app.mode = .month }
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 24, height: 1)
                    ForEach(0..<7, id: \.self) { i in Text(dateText(grid[i], "EEEEE")).font(.ui(10)).foregroundStyle(Palette.text3).frame(maxWidth: .infinity) }
                }.padding(.bottom, 1)
                ForEach(0..<grid.count / 7, id: \.self) { w in
                    HStack(spacing: 0) {
                        Text("\(weekNumber(grid[w * 7]))").font(.ui(10)).foregroundStyle(Palette.text3).padding(.top, 4).frame(width: 24, height: 24, alignment: .top)
                        ForEach(0..<7, id: \.self) { i in
                            let d = grid[w * 7 + i]
                            if cal.component(.month, from: d) == m { day(d, dots[d] ?? []) } else { Color.clear.frame(maxWidth: .infinity).frame(height: 24) }
                        }
                    }
                }
            }
        }
    }

    func day(_ d: Date, _ cals: [String]) -> some View {
        let today = cal.isDate(d, inSameDayAs: app.now)
        return VStack(spacing: 2) {
            Text(dateText(d, "d")).font(.ui(11))
                .foregroundStyle(today ? .white : cal.isDateInWeekend(d) ? Palette.text3 : Palette.text2)
                .padding(.horizontal, today ? 5 : 0)
                .background { if today { Capsule().fill(Palette.now) } }
            HStack(spacing: 2) {
                ForEach(cals.prefix(3), id: \.self) { Circle().fill(store.calendar($0)?.color ?? .gray).frame(width: 4, height: 4) }
            }.frame(height: 4)
        }
        .padding(.top, 4).frame(maxWidth: .infinity).frame(height: 24, alignment: .top)
        .opacity(!today && d < cal.startOfDay(for: app.now) ? 0.55 : 1)
        .contentShape(Rectangle()).onTapGesture { app.open(day: d) }
        .help(dateText(d, "EEEE, MMMM d"))
    }
}

