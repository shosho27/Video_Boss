import SwiftUI
import AppKit
import AVFoundation

/// Counts as the app in front without taking the screen: macOS gives clicks on an app behind another to its buttons only, and when
/// checks run side by side only one of them is really in front.
final class ActiveApp: NSApplication { override var isActive: Bool { true } }
final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

/// Drags freezes and bands on the timeline with the mouse, and compares it with the saved video.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = ActiveApp.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.removeObject(forKey: "videoHeight")
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), long = first.deletingLastPathComponent().appendingPathComponent("long.mp4"), p = Process()
    p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")   // 10 minutes
    p.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=10:duration=600", "-pix_fmt", "yuv420p", "-preset", "ultrafast", "-g", "20", long.path]; try! p.run(); p.waitUntilExit()
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 1000, height: 900).background(Color.white))
    let w = ActiveWindow(contentRect: NSRect(x: -5000, y: 0, width: 1000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([first]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func strip() -> NSRect { let s = all(view).first { $0 is SidewaysScroll.Catcher }!; return s.convert(s.bounds, to: nil) }
    func mouse(_ k: NSEvent.EventType, _ p: NSPoint) async { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(0.04) }
    func drag(_ a: NSPoint, _ b: NSPoint) async { await mouse(.leftMouseDown, a); for i in 1...5 { let k = Double(i) / 5; await mouse(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }; await mouse(.leftMouseUp, b); await wait(0.15) }
    func at(_ share: Double, _ up: Double = 0.5) -> NSPoint { let r = strip(); return NSPoint(x: r.minX + r.width * share, y: r.minY + r.height * up) }
    func press(_ plus: Bool) async { let r = strip(), q = NSPoint(x: r.minX + (plus ? 78 : 12), y: r.maxY + 20); await mouse(.leftMouseDown, q); await mouse(.leftMouseUp, q); await wait(0.1) }
    func picture(_ name: String) { let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + name)) }
    func click(_ p: NSPoint) async { await mouse(.leftMouseDown, p); await mouse(.leftMouseUp, p); await wait(0.15) }
    /// The point on the timeline at a played time, in the video row or on a band's line.
    func spot(_ p: Double, lane: Int? = nil) -> NSPoint {
        let i = t.selected!, r = strip(), top = EditTimeline.height(i) - EditTimeline.video
        return NSPoint(x: r.minX + r.width * (p - i.viewStart) / i.viewSpan, y: lane.map { r.maxY + top - Double($0) * EditTimeline.lane - 9 } ?? r.midY)
    }
    func near(_ a: Double, _ b: Double, _ by: Double = 0.12) -> Bool { abs(a - b) < by }
    Task { @MainActor in
        while t.items.first.map({ $0.thumbnails.isEmpty }) ?? true { await wait(0.05) }; await wait(0.3)
        let item = t.items[0], d = item.duration
        @MainActor func draw(_ k: Drawing.Kind, at s: Double) { t.seek(s); t.addDrawing(Drawing(kind: k, x1: 0.2, y1: 0.2, x2: 0.6, y2: 0.6, start: s, end: min(d, s + 3), text: k == .text ? "Help side" : "")) }
        @MainActor func lane(_ k: Int) -> Int { Band.all(item.marks).first { $0.id == item.drawings[k].id }!.lane }
        @MainActor func span(_ k: Int) -> (from: Double, to: Double) { item.marks.span(item.drawings[k]) }
        check("nothing drawn: just the video row", EditTimeline.height(item) == EditTimeline.video)
        // The arrow fix: drawn without a freeze first, then one is made by the text
        let freeze = TrimModel.drawFreeze; TrimModel.drawFreeze = 0; draw(.arrow, at: 2); draw(.arrow, at: 2); TrimModel.drawFreeze = freeze
        check("without freezes an arrow shows for three seconds", item.extras.freezes.isEmpty && near(span(0).to - span(0).from, 3))
        draw(.text, at: 2); check("a freeze made later holds the arrows already there", item.drawings.allSatisfy { $0.isHeld }); draw(.circle, at: 7); draw(.box, at: 7); await wait(0.3); picture(""); await click(NSPoint(x: 120, y: 200))   // a window's very first click only wakes it up
        check("each kind has its row, two arrows at once get a line each", Set((0..<5).map(lane)).count == 5 && lane(2) < lane(4) && lane(4) < lane(3) && lane(3) < lane(0), (0..<5).map(lane))
        check("bands are as wide as their freeze", near(span(0).from, 2) && near(span(0).to, 5) && near(span(3).from, 10) && near(span(3).to, 13), (span(0), span(3)))
        check("the timeline is as long as the saved video", near(item.marks.length, d + 6, 0.001) && near(item.savedLength, d + 6, 0.001), item.marks.length)
        var bad2: [Double] = []; for k in 0...200 { let s = d * Double(k) / 200; if !near(item.marks.source(item.marks.place(s)), s, 1e-6) { bad2.append(s) } }; check("times go there and back", bad2.isEmpty, bad2)
        // Freezes
        let undo = item.past.count, f = { (k: Int) in item.extras.freezes[k] }, two = item.viewSpan / strip().width
        await drag(NSPoint(x: spot(5).x - 4, y: spot(5).y), NSPoint(x: spot(7).x - 4, y: spot(5).y)); check("dragging a freeze's edge makes it longer", near(f(0).seconds, 5, 0.15), f(0).seconds)
        check("its bands go along, and what follows moves over", near(span(0).to, 2 + f(0).seconds, 0.01) && near(span(3).from, 7 + f(0).seconds, 0.01), (span(0), span(3)))
        check("one undo for the whole drag", item.past.count == undo + 1); _ = t.undoDrawing(); check("and it brings the length back", f(0).seconds == 3)
        await drag(spot(3.5), spot(4.5)); check("dragging the middle moves it with its drawings", near(f(0).at, 3) && item.drawings[0...2].allSatisfy { near($0.start, f(0).at, 0.001) && $0.isHeld }, f(0).at); _ = t.undoDrawing(); await wait(0.25)
        await click(spot(11)); check("clicking a freeze jumps to its frame", near(t.playhead, 7, 0.01), t.playhead)
        // Bands
        await click(spot(3.5, lane: lane(0))); check("clicking a band selects it", t.selectedDrawing == item.drawings[0].id && near(t.playhead, 2, 0.01))
        await drag(NSPoint(x: spot(5).x - 4, y: spot(5, lane: lane(0)).y), NSPoint(x: spot(6.5).x - 4, y: spot(5, lane: lane(0)).y))
        check("dragging a band's end keeps it up after the freeze", near(span(0).to, 6.5) && near(item.drawings[0].end, 3.5) && item.drawings[1].isHeld, item.drawings[0].end)
        await drag(NSPoint(x: spot(6.5).x - 4, y: spot(5, lane: lane(0)).y), NSPoint(x: spot(4).x, y: spot(5, lane: lane(0)).y)); check("and back to the freeze", item.drawings[0].isHeld)
        await drag(spot(3.5, lane: lane(1)), NSPoint(x: spot(11.5).x + 2, y: spot(3.5, lane: lane(1)).y)); check("a band snaps onto another freeze", near(item.drawings[1].start, 7, 0.001) && item.drawings[1].isHeld, item.drawings[1].start); _ = t.undoDrawing(); await wait(0.25)
        await drag(spot(3.5, lane: lane(1)), spot(7, lane: lane(1))); check("away from freezes it shows for three seconds", near(item.drawings[1].start, 2.5, 0.2) && near(item.drawings[1].end - item.drawings[1].start, 3, 0.01) && item.extras.freezes.count == 2, item.drawings[1].start); _ = t.undoDrawing(); await wait(0.25)
        // Three bugs found in review
        do {
            let was = (item.drawings, item.extras); item.drawings = []; item.extras = Extras(); item.extras.freezes = [Freeze(at: 5, seconds: 3)]
            t.seek(5.01); t.addDrawing(Drawing(kind: .box, x1: 0.1, y1: 0.1, x2: 0.5, y2: 0.5, start: 5.01, end: 8.01))
            check("one drawn just after the frozen frame still shows on it", item.drawings[0].shows(at: 5) && item.drawings[0].start == 5 && item.extras.freezes.count == 1, item.drawings[0].start)
            t.seek(4.5); t.togglePlay(); while t.frozen == nil { await wait(0.02) }; check("also while it plays", item.drawings.contains { $0.shows(at: t.playhead) }, t.playhead); t.stopPlayback()
            var m = Marks(drawings: [Drawing(kind: .arrow, x1: 0, y1: 0, x2: 1, y2: 1, start: 1, end: 4)], extras: Extras(), duration: 10); m.extras.freezes = [Freeze(at: 9, seconds: 3)]
            m.moveDrawing(m.drawings[0].id, by: 8.05, snap: 0.2); check("dropped on a late freeze it stays there, cut short at the end", m.drawings[0].start == 9 && m.drawings[0].end == 10, (m.drawings[0].start, m.drawings[0].end))
            do {   // two freezes 25 ms apart: everything goes by the nearest one
                let box = { (s: Double) in Drawing(kind: .box, x1: 0.1, y1: 0.1, x2: 0.5, y2: 0.5, start: s, end: s + 3) }, pair = [Freeze(at: 5, seconds: 3, auto: true), Freeze(at: 5.025, seconds: 2, auto: true)]
                for (s, want) in [(5.010, 5.0), (5.016, 5.025), (5.0, 5.0), (5.025, 5.025), (5.04, 5.025)] {
                    item.drawings = []; item.extras = Extras(); item.extras.freezes = pair; t.addDrawing(box(s))
                    check("drawn at \(s) between two close freezes it gets the nearest", item.drawings[0].start == want && item.drawings[0].isHeld && item.extras.freezes.count == 2, item.drawings[0].start)
                    check("reopening a project picks the same", Marks.snapped([box(s)], to: pair.reversed())[0].start == want)
                    for f in pair {
                        var a = item.marks; a.moveFreeze(f.id, to: 8); check("moving the freeze at \(f.at) takes only its own", a.drawings[0].start == (f.at == want ? 8 : want), a.drawings[0].start)
                        var b = Marks(drawings: [box(s)], extras: item.extras, duration: d); b.moveFreeze(f.id, to: 8); check("also one that never snapped", b.drawings[0].start == (f.at == want ? 8 : want), b.drawings[0].start)
                    }
                    _ = t.removeDrawing(item.drawings[0].id); check("removing it takes the nearest freeze along", item.extras.freezes.map(\.at) == [want == 5 ? 5.025 : 5], item.extras.freezes.map(\.at))
                }
                item.drawings = [box(5), box(5.025)]; item.drawings[0].end = 5 + Drawing.held; item.drawings[1].end = 5.025 + Drawing.held; item.extras.freezes = pair
                _ = t.removeDrawing(item.drawings[0].id); check("with one on each, each keeps its own", item.extras.freezes.map(\.at) == [5.025] && item.drawings.map(\.start) == [5.025], item.extras.freezes.map(\.at))
            }
            m.drawings[0].start = 1; m.drawings[0].end = 4; m.moveDrawing(m.drawings[0].id, by: 7.5, snap: 0.2); check("elsewhere near the end it keeps its length", m.drawings[0].start == 7 && m.drawings[0].end == 10, m.drawings[0].start)
            item.extras = Extras(); item.drawings = []; item.extras.voices = [Voice(path: long.path, start: 1, length: 2)]; await wait(0.2)
            await drag(spot(2, lane: 0), NSPoint(x: strip().maxX - 1, y: spot(2, lane: 0).y)); check("a voiceover dragged to the end still plays in full", near(item.extras.voices[0].start, d - 2, 0.02), item.extras.voices[0].start)
            m = item.marks; m.moveVoice(m.extras.voices[0].id, toPlace: d); check("a typed time can't pass the end either", near(m.extras.voices[0].start, d - 2, 0.02))
            item.drawings = was.0; item.extras = was.1; await wait(0.2)
        }
        // Trimming with freezes in the way
        t.seek(1); let r = strip(); await drag(NSPoint(x: r.maxX + 5, y: r.midY), spot(14)); check("the end handle lands on the right moment", near(item.end, 8), item.end)
        await drag(NSPoint(x: r.minX - 5, y: r.midY), spot(1)); check("the start handle too", near(item.start, 1), item.start)
        // The white line, and the saved file
        t.togglePlay(); var line: [Double] = [], still = 0; let began = Date()
        while Date().timeIntervalSince(began) < 5.2 { await wait(0.05); line.append(t.position); if t.frozen != nil { still += 1 } }; t.stopPlayback()
        check("the white line keeps moving through a freeze", still > 40 && near(line.last!, item.start + 5.1, 0.5) && zip(line, line.dropFirst()).allSatisfy { $1 >= $0 - 0.03 && $1 - $0 < 0.4 }, (line.last!, still))
        t.saveClip(); while t.busy { await wait(0.05) }
        let out = try! await AVURLAsset(url: t.lastOutput!).load(.duration).seconds; check("the saved file is as long as the timeline says", near(out, item.marks.place(item.end) - item.marks.place(item.start), 0.15), out)
        // A long video, zoomed out
        t.add([long]); while t.items.count < 2 || t.items[1].thumbnails.isEmpty { await wait(0.05) }; let l = t.items[1]; t.select(l.id); await wait(0.3)
        for s in [100.0, 104, 109, 400] { t.seek(s); t.addDrawing(Drawing(kind: .arrow, x1: 0.2, y1: 0.2, x2: 0.6, y2: 0.6, start: s, end: s + 3)) }; await wait(0.3); picture(".long.png")
        let fl = EditTimeline.flags(l.marks, l, strip().width); check("narrow freezes get flags, close ones share one", fl.map(\.freezes.count) == [3, 1], fl.map(\.freezes.count))
        // Measured in the picture: the arrow, its freeze's flag and the freeze in the video are equally wide, however far zoomed out
        @MainActor func drawn() -> [Double] {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); let s = Double(rep.pixelsWide) / view.bounds.width, p = l.marks.place(400), mid = spot(p + 1.5, lane: 0), r = strip()
            return [mid.y - 6.5, r.maxY + 4, r.midY + 25].map { up in   // below the symbols
                let y = Int((view.bounds.height - up) * s); func c(_ x: Int) -> [Double] { rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB).map { [$0.redComponent, $0.greenComponent, $0.blueComponent] } ?? [0, 0, 0] }
                let m = Int(mid.x * s), own = c(m), warm = own[0] > own[2] + 0.1, same = { (x: Int) -> Bool in let q = c(x); return warm ? q[0] > q[2] + 0.1 : zip(q, own).allSatisfy { abs($0 - $1) < 0.08 } }
                var a = m, b = m; while a > 0, same(a - 1) { a -= 1 }; while b < rep.pixelsWide - 1, same(b + 1) { b += 1 }; return Double(b - a + 1) / s
            }
        }
        t.seek(0); while l.zoom > 1 { l.zoomTimeline(false, around: 400) }; var widths: [[Double]] = []
        while 3 / l.viewSpan * strip().width < 29, widths.count < 8 { t.selectedDrawing = nil; t.selectedFreeze = nil; await wait(0.25); widths.append([max(4, 3 / l.viewSpan * strip().width)] + drawn()); if widths.count == 3 { picture(".same.png") }; l.zoomTimeline(true, around: 400) }
        check("zoomed out, the arrow, its flag and the freeze are equally wide", widths.count >= 2 && widths.allSatisfy { z in z.allSatisfy { abs($0 - z[0]) <= 1.6 } }, widths.map { $0.map { ($0 * 10).rounded() / 10 } })
        while l.zoom > 1 { l.zoomTimeline(false, around: 400) }; await wait(0.2)
        @MainActor func flag(_ k: Int) -> NSPoint { let q = EditTimeline.flags(l.marks, l, strip().width)[k]; return NSPoint(x: strip().minX + q.x + 8, y: strip().maxY + 11) }
        await click(flag(1)); let wide = 3 / l.viewSpan * strip().width; check("clicking a flag zooms in until the freeze can be dragged", l.zoom > 1 && wide >= 80 && l.inView(400) && near(t.playhead, 400, 0.01), (l.zoom, wide)); await wait(0.5); picture(".flag.png")
        await drag(NSPoint(x: spot(l.marks.place(400) + 3).x - 4, y: strip().midY), NSPoint(x: spot(l.marks.place(400) + 5).x - 4, y: strip().midY)); check("and there it drags", near(l.extras.freezes[3].seconds, 5, 0.15), l.extras.freezes[3].seconds)
        while l.zoom > 1 { l.zoomTimeline(false, around: t.position) }; await wait(0.2); await click(flag(0)); check("a shared flag shows all of its freezes", l.zoom > 1 && [100.0, 104, 109].allSatisfy(l.inView), l.zoom)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); _ = two; exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
