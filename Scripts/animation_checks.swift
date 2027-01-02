import SwiftUI
import AppKit
import AVFoundation

final class ActiveApp: NSApplication { override var isActive: Bool { true } }
final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

/// Drawings coming in and going away: the curves, each style's look, the playing preview and every kind of saved video; and typing words on the picture.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = ActiveApp.shared; nsapp.setActivationPolicy(.accessory); UserDefaults.standard.removeObject(forKey: "videoHeight")
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), gray = first.deletingLastPathComponent().appendingPathComponent("gray.mp4"), p = Process()
    p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
    p.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "color=gray:size=640x360:rate=30:duration=6", "-pix_fmt", "yuv420p", "-preset", "ultrafast", gray.path]; try! p.run(); p.waitUntilExit()
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white))
    let w = ActiveWindow(contentRect: NSRect(x: -5000, y: 0, width: 1200, height: 900), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([gray]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func canvas() -> DrawingCanvas.Canvas { all(view).first { $0 is DrawingCanvas.Canvas } as! DrawingCanvas.Canvas }
    func post(_ k: NSEvent.EventType, _ p: NSPoint, _ n: Int = 1) async { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!, atStart: false); await wait(0.03) }
    func spot(_ x: Double, _ y: Double) -> NSPoint { let c = canvas(), r = c.picture; return c.convert(NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height), to: nil) }
    func click(_ p: NSPoint, times: Int = 1) async { for n in 1...times { await post(.leftMouseDown, p, n); await post(.leftMouseUp, p, n) }; await wait(0.25) }
    func drag(_ a: NSPoint, _ b: NSPoint) async { await post(.leftMouseDown, a); for i in 1...6 { let k = Double(i) / 6; await post(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }; await post(.leftMouseUp, b); await wait(0.2) }
    func key(_ code: UInt16, _ c: String, _ m: NSEvent.ModifierFlags = []) async { nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false); await wait(0.1) }
    func picture(_ name: String) { let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + name)) }
    func near(_ a: Double, _ b: Double, _ by: Double = 0.01) -> Bool { abs(a - b) < by }
    let size = CGSize(width: 640, height: 360)
    func pixels(_ i: CGImage) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: i.width * i.height * 4)
        CGContext(data: &b, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return b
    }
    /// What the painter says a gray picture should look like with this on it.
    func want(_ list: [(Drawing, Look)]) -> [UInt8] {
        let ctx = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 2560, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size)); ctx.translateBy(x: 0, y: 360); ctx.scaleBy(x: 1, y: -1)
        for (d, l) in list { DrawingPainter.paint(d, l, size: size, in: ctx) }; return pixels(ctx.makeImage()!)
    }
    func differ(_ a: [UInt8], _ b: [UInt8], _ by: Int = 75) -> Int { stride(from: 0, to: a.count, by: 4).filter { p in (0..<3).contains { abs(Int(a[p + $0]) - Int(b[p + $0])) > by } }.count }
    func frame(_ u: URL, _ s: Double) async -> [UInt8] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; return pixels(try! await g.image(at: CMTime(seconds: s, preferredTimescale: 60000)).image)
    }
    func make(_ k: Drawing.Kind, _ a: Motion?, _ b: Motion?) -> Drawing {
        var d = Drawing(kind: k, x1: 0.3, y1: 0.3, x2: 0.7, y2: 0.7, start: 1, end: 3, text: k == .text ? "Help side" : ""); if k == .text { d.x1 = 0.5; d.y1 = 0.5 }; d.enter = a; d.leave = b; return d
    }
    Task { @MainActor in
        while t.items.first.map({ $0.thumbnails.isEmpty }) ?? true { await wait(0.05) }; await wait(0.3); let item = t.items[0], none = want([])
        // Curves
        for s in Motion.Style.allCases { for e in Motion.Ease.allCases {
            let m = Motion(style: s, ease: e), v = (0...200).map { m.value(Double($0) / 200) }, up = zip(v, v.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 }, jump = zip(v, v.dropFirst()).map { abs($1 - $0) }.max()!
            check("\(s.rawValue), \(e.label): starts at 0, ends at 1, no jumps", near(v[0], 0, 1e-9) && near(v[200], 1, 1e-9) && jump < 0.04 && (s == .overshoot ? v.max()! > 1.03 && v.max()! < 1.1 : s == .bounce ? v.max()! <= 1 + 1e-9 && !up : up), (v.max()!, jump))
        } }
        let gentle = Motion(); check("ease in and out is slow at both ends", gentle.value(0.1) < 0.05 && gentle.value(0.9) > 0.95)
        // Looks
        for k in Drawing.Kind.allCases {
            let d = make(k, nil, nil), full = want([(d, .full)]), ink = [0, 0.2, 0.4, 0.6, 0.8, 1].map { differ(want([(d, Look(style: .draw, done: $0))]), none, 40) }
            check("\(k.rawValue) is drawn bit by bit, from nothing to all of it", ink[0] == 0 && zip(ink, ink.dropFirst()).allSatisfy { $0 < $1 } && differ(want([(d, Look(style: .draw, done: 1))]), full) == 0, ink)
            check("\(k.rawValue) fades evenly", differ(want([(d, Look(style: .fade, done: 0.01))]), none, 10) == 0 && differ(want([(d, Look(style: .fade, done: 0.99))]), full, 10) == 0)
            for s in Motion.Side.allCases { check("\(k.rawValue) slides in from outside, \(s.rawValue)", differ(want([(d, Look(style: .slide, side: s, done: 0.0001))]), none) < 12 && differ(want([(d, Look(style: .slide, side: s, done: 1))]), full) == 0) }
        }
        var d = make(.box, Motion(seconds: 3), Motion(seconds: 1)); var r = d.ramps(2); check("too short a time is shared", near(r.enter, 1.5) && near(r.leave, 0.5), r); r = d.ramps(6); check("enough time is kept", r.enter == 3 && r.leave == 1)
        d.enter = Motion(seconds: 99); d.leave = Motion(style: .bounce); d = d.checked; check("odd values in a file are put right", d.enter?.seconds == 5 && d.leave?.style == .slide)
        // Saved files, without and with a freeze, against what each moment should look like
        @MainActor func idle() async { while t.busy { await wait(0.05) } }
        @MainActor func matches(_ name: String, _ u: URL, _ times: [Double], clip: Double = 0) async {
            let m = item.marks; var worst = 0.0, looks: [Look] = [], each: [Int] = []
            for s in times {
                let at = m.place(clip) + (floor(s * 30 + 1e-6)) / 30, now = item.extras.shown(item.drawings).compactMap { d -> (Drawing, Look)? in let z = m.span(d); return at >= z.from - 0.001 && at < z.to - 0.001 ? (d, d.look(after: at - z.from, of: z.to - z.from)) : nil }
                let w = want(now), a = differ(await frame(u, s), w), b = max(150, differ(w, none)); worst = max(worst, Double(a) / Double(b)); each.append(Int(100 * Double(a) / Double(b))); looks += now.map(\.1)
            }
            check(name, worst < 0.3, "worst \((worst * 100).rounded())%, moving in \(looks.filter { $0 != .full }.count) of \(looks.count) looks, % wrong at each time \(each)")
        }
        item.drawings = [make(.arrow, Motion(seconds: 0.8), Motion(style: .slide, side: .bottom, seconds: 0.5)), make(.text, Motion(style: .overshoot, side: .left, seconds: 0.8), Motion(style: .fade, seconds: 0.5))]
        let times = [0.5, 1.1, 1.3, 1.5, 1.7, 2.2, 2.6, 2.8, 2.95, 3.2]
        t.saveClip(); await idle(); await matches("Save clip", t.lastOutput!, times); t.exportCopy(); await idle(); await matches("Export", t.lastOutput!, times)
        item.start = 1.5; t.saveClip(); await idle(); await matches("a clip that starts halfway in", t.lastOutput!, [0.05, 0.25, 1.2, 1.4], clip: 1.5); item.start = 0
        item.extras.freezes = [Freeze(at: 1, seconds: 3)]; for i in 0...1 { item.drawings[i].end = 1 + Drawing.held }
        let long = [0.9, 1.1, 1.4, 1.7, 2.5, 3.7, 3.9, 4.1]; t.saveClip(); await idle(); await matches("during a freeze", t.lastOutput!, long)
        t.saveGIF(); await idle(); check("GIF is made", t.lastOutput?.pathExtension == "gif")
        item.extras.still = true; t.saveClip(); await idle(); await matches("switched off for the video", t.lastOutput!, [1.05, 2.5, 3.9]); item.extras.still = false
        t.seek(1); await wait(0.2); t.saveFrame(); await idle(); let shot = pixels(NSImage(contentsOf: t.lastOutput!)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        check("a saved frame has all of it", Double(differ(shot, want(item.drawings.map { ($0, .full) }))) < 0.1 * Double(differ(shot, none)))
        // The preview
        check("paused, everything is there", canvas().looks().count == 2 && canvas().looks().allSatisfy { $0.1 == .full })
        t.seek(0.7); await wait(0.3); t.togglePlay(); while t.frozen == nil { await wait(0.002) }; let began = ProcessInfo.processInfo.systemUptime; var seen: [(Double, Double)] = []
        while t.frozen != nil { if let l = canvas().looks().first?.1 { seen.append((ProcessInfo.processInfo.systemUptime - began, l.done)) }; await wait(0.008) }; t.stopPlayback()
        let coming = seen.filter { $0.0 < 0.8 }, off = coming.map { abs($0.1 - Motion().value($0.0 / 0.8)) }.max() ?? 9; check("playing draws it in on time, smoothly", Set(coming.map(\.1)).count > 30 && off < 0.08, (Set(coming.map(\.1)).count, off))
        check("and it goes away again before the freeze ends", (seen.last?.1 ?? 1) < 0.15, seen.last as Any)
        // Panel, undo, ramps
        t.selectedDrawing = item.drawings[0].id; t.seek(1); await wait(0.3); picture("")
        let past = item.past.count; t.tuneDrawing(item.drawings[0].id, "enter") { $0.enter?.style = .bounce }; check("a change can be undone", item.past.count == past + 1 && t.undoDrawing() && item.drawings[0].enter?.style == .draw)
        @MainActor func strip() -> NSRect { let s = all(view).first { $0 is SidewaysScroll.Catcher }!; return s.convert(s.bounds, to: nil) }
        @MainActor func ramp(_ s: Double) -> NSPoint { let b = Band.all(item.marks).first { $0.id == item.drawings[0].id }!, q = strip(), top = EditTimeline.height(item) - EditTimeline.video; return NSPoint(x: q.minX + q.width * (b.from + s - item.viewStart) / item.viewSpan, y: q.maxY + top - Double(b.lane) * EditTimeline.lane - 6) }
        await click(NSPoint(x: 120, y: 200)); t.selectedDrawing = item.drawings[0].id; await wait(0.2); let held = item.extras
        await drag(ramp(0.8), ramp(1.4)); check("dragging the ramp makes it come in slower", near(item.drawings[0].enter!.seconds, 1.4, 0.08) && item.extras == held, item.drawings[0].enter!.seconds); _ = t.undoDrawing(); check("one undo", item.drawings[0].enter?.seconds == 0.8)
        await drag(ramp(2.5), ramp(2.0)); check("and the other one go away slower", near(item.drawings[0].leave!.seconds, 1, 0.08), item.drawings[0].leave!.seconds)
        await drag(ramp(0.8), ramp(2.9)); check("they never overlap", item.drawings[0].enter!.seconds + item.drawings[0].leave!.seconds <= 3.001, item.drawings[0].enter!.seconds)
        // New drawings and projects
        check("new ones are drawn on and off", t.pen.motion == Motions() && Pen().motion.enter == Motion()); t.pen.motion = Motions(enter: Motion(style: .fade, seconds: 1), leave: nil); check("the last choice is remembered", Motions.kept == t.pen.motion, Motions.kept); t.pen.motion = Motions()
        let file = first.deletingLastPathComponent().appendingPathComponent("P.videoboss"); item.extras.still = true; try! t.save(to: file); let m = TrimModel(); try! await m.openProject(at: file)
        check("projects keep it", m.items[0].drawings.map(\.enter) == item.drawings.map(\.enter) && m.items[0].drawings.map(\.leave) == item.drawings.map(\.leave) && m.items[0].extras.still); item.extras.still = false
        // Words on the picture
        t.selectedDrawing = nil; item.drawings = [make(.text, nil, nil)]; item.extras.freezes = []; t.seek(1.5); await wait(0.3); let words = { item.drawings.first?.text ?? "gone" }, steps = item.past.count
        @MainActor func box() -> NSTextView? { canvas().subviews.compactMap { $0 as? NSTextView }.first }
        await click(spot(0.5, 0.5)); check("one click only selects it", t.selectedDrawing == item.drawings[0].id && box() == nil)
        await click(spot(0.5, 0.5), times: 2); check("a double-click opens its words, all selected", box() != nil && w.firstResponder === box() && box()!.selectedRange().length == 9, w.firstResponder as Any)
        for c in "jm" { await key(0, String(c)) }; await key(36, "\r"); await key(0, "l"); await wait(0.2); picture(".words.png"); check("typing shows at once, and Return makes a line", words() == "jm\nl" && item.markers.isEmpty && !t.isPlaying, words())
        let shown = DrawingPainter.frame(item.drawings[0], canvas().picture.size); check("the box fits its words", near(box()!.frame.width, shown.width + 2, 1) && near(box()!.frame.height, shown.height, 1), box()!.frame)
        w.firstResponder?.undoManager?.undo(); await wait(0.1);   /* what the Edit menu does */ check("⌘Z while typing undoes typing", box() != nil && words() != "jm\nl", [words()]); await key(0, "x")
        await key(53, "\u{1b}"); check("Esc closes it", box() == nil && !(w.firstResponder is NSText) && !item.drawings.isEmpty); let after = words()
        check("one undo for all of it", item.past.count == steps + 1 && t.undoDrawing() && words() == "Help side", (after, words(), item.past.count - steps))
        canvas().enclosingScrollView?.documentView?.scroll(.zero); await wait(0.1)   // rendering scrolled to the progress bar
        await click(spot(0.5, 0.5), times: 2); await key(0, "a"); await click(spot(0.05, 0.05)); check("a click elsewhere keeps the words", box() == nil && words() == "a", words())
        await click(spot(0.5, 0.5), times: 2); await key(51, "\u{7f}"); await click(spot(0.05, 0.05)); check("left empty, it goes", item.drawings.isEmpty); _ = t.undoDrawing(); check("and undo brings it back with its words", words() == "a", words())
        await click(spot(0.5, 0.5), times: 2); let typing = box() != nil; t.togglePlay(); await wait(0.4); check("playing closes it", typing && box() == nil); t.stopPlayback()
        do {   // another clip comes up while typing
            let here = t.selectedID!, other = TrimItem(url: item.url); other.duration = item.duration; other.width = item.width; other.height = item.height; other.end = item.end; other.fps = item.fps; t.items.append(other)
            item.drawings = [make(.text, nil, nil)]; t.seek(1.5); await wait(0.3); var n = item.past.count
            await click(spot(0.5, 0.5)); await click(spot(0.5, 0.5), times: 2); await key(0, "z"); let open = box() != nil; t.select(other.id)
            check("another clip closes it, with one undo step in the first", open && box() == nil && words() == "z" && item.past.count == n + 1 && other.past.isEmpty && other.drawings.isEmpty, (open, words(), item.past.count - n, other.past.count))
            await wait(0.2); t.select(here); await wait(0.3); check("which brings the words back", t.undoDrawing() && words() == "Help side", words())
            t.seek(1.5); await wait(0.3); n = item.past.count; await click(spot(0.5, 0.5)); await click(spot(0.5, 0.5), times: 2); await key(51, "\u{7f}"); t.select(other.id); await wait(0.2)
            check("left empty, it goes from the first clip", item.drawings.isEmpty && item.past.count == n + 1 && other.past.isEmpty, (item.drawings.count, item.past.count - n)); t.select(here); await wait(0.2); check("and undo brings it back", t.undoDrawing() && words() == "Help side", words())
            t.seek(1.5); await wait(0.3); n = item.past.count; await click(spot(0.5, 0.5)); await click(spot(0.5, 0.5), times: 2); await key(0, "q"); canvas().item = other; canvas().place(); await wait(0.2)
            check("even if only the canvas switched", box() == nil && words() == "q" && item.past.count == n + 1 && other.past.isEmpty, (words(), item.past.count - n)); canvas().item = item; t.items.removeLast(); await wait(0.2)
        }
        t.seek(4); await wait(0.2); t.drawingTool = .text; await wait(0.1); await click(spot(0.3, 0.3)); await key(0, "n"); await key(53, "\u{1b}"); check("a new text is typed right where it's placed", item.drawings.last?.text == "n" && item.drawings.last?.enter == Motion(), item.drawings.last?.text ?? "")
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
