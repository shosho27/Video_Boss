import SwiftUI
import AppKit
import AVFoundation

final class ActiveApp: NSApplication { override var isActive: Bool { true } }
final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

/// Uses the floating panel with real clicks, drags and typing, then looks for the result in saved files.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = ActiveApp.shared; nsapp.setActivationPolicy(.accessory)
    let store = UserDefaults.standard; store.removeObject(forKey: "videoHeight")
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white))
    let w = ActiveWindow(contentRect: NSRect(x: -5000, y: 0, width: 1200, height: 900), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([URL(fileURLWithPath: CommandLine.arguments[1])]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func post(_ k: NSEvent.EventType, _ p: NSPoint) { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
    func click(_ p: NSPoint) async { post(.leftMouseDown, p); post(.leftMouseUp, p); await wait(0.2) }
    func drag(_ a: NSPoint, _ b: NSPoint) async { post(.leftMouseDown, a); await wait(0.03); for i in 1...6 { let k = Double(i) / 6; post(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)); await wait(0.03) }; post(.leftMouseUp, b); await wait(0.25) }
    func key(_ code: UInt16, _ c: String, _ m: NSEvent.ModifierFlags = []) async { nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false); await wait(0.15) }
    func picture(_ name: String) { let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + name)) }
    /// The panel in window coordinates: the wall behind it is as large as it is.
    func panel() -> NSRect? { all(view).first { String(describing: Swift.type(of: $0)) == "Wall" }.map { $0.convert($0.bounds, to: nil) } }
    func sorted<V: NSView>(_ k: V.Type) -> [V] { guard let p = panel() else { return [] }; return all(view).compactMap { $0 as? V }.filter { !$0.isHiddenOrHasHiddenAncestor && p.contains(NSPoint(x: $0.convert($0.bounds, to: nil).midX, y: $0.convert($0.bounds, to: nil).midY)) }.sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY } }
    func box(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
    /// Clicks a slider's track, then sends the run of values a drag would: sliders take made-up clicks but not made-up drags.
    func slide(_ n: Int, _ from: Double, _ to: Double) async {
        let s = sorted(NSSlider.self)[n], r = box(s); await click(NSPoint(x: r.minX + 8 + (r.width - 16) * from, y: r.midY))
        for i in 1...5 { s.doubleValue = from + (to - from) * Double(i) / 5; s.sendAction(s.action, to: s.target); await wait(0.04) }; await wait(0.2)
    }
    func type(_ n: Int, _ s: String) async { let f = sorted(NSTextField.self).filter(\.isEditable)[n]; w.makeFirstResponder(f); await wait(0.1); f.currentEditor()?.selectAll(nil); (f.currentEditor() as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.1); await key(36, "\r"); await wait(0.15) }
    func swatch(_ i: Int, top: Double = 0) async { let p = panel()!; await click(NSPoint(x: p.minX + 22 + 27 * Double(i % 10), y: p.maxY - 57 - 27 * Double(i / 10) - top)) }
    Task { @MainActor in
        while t.items.first.map({ $0.thumbnails.isEmpty }) ?? true { await wait(0.05) }; await wait(0.4)
        let item = t.items[0]; await click(NSPoint(x: 120, y: 200))
        guard let p0 = panel() else { print("no panel"); exit(1) }
        check("it starts docked at the right edge, beside the video", abs(p0.maxX - 1200) < 1 && p0.width == 300 && all(view).compactMap { $0 as? DrawingCanvas.Canvas }.allSatisfy { box($0).maxX <= p0.minX + 1 }, p0)
        await key(4, "h"); check("H hides it", panel() == nil); await key(4, "h"); check("H shows it", panel() != nil)
        // Before drawing: what the next one gets
        await swatch(3); check("clicking a color sets it for the next drawing", t.pen.hex == Palette.shared.colors[3], t.pen.hex)
        @MainActor func draw(_ k: Drawing.Kind, at s: Double) { t.seek(s); var d = Drawing(kind: k, x1: 0.2, y1: 0.3, x2: 0.5, y2: 0.6, start: s, end: s + 3, text: k == .text ? "Help side" : ""); d.paint(t.pen.hex); d.custom = k == .text ? t.pen.text : t.pen.line; t.addDrawing(d) }
        await type(0, "18"); check("so does a typed thickness", t.pen.line == 18, t.pen)
        draw(.box, at: 2); await wait(0.3); let d = { item.drawings[0] }
        check("it starts with them", d().paintHex == Palette.shared.colors[3] && d().points == 18, d())
        // The selected drawing
        picture("")
        let past = item.past.count; await slide(0, 0.5, 0.8); check("the thickness slider changes it", d().points > 42 && d().points < 54, d().points); check("one undo for the whole slide", item.past.count == past + 1, item.past.count - past)
        await key(6, "z", .command); guard !item.drawings.isEmpty else { print("FAIL undo took the drawing"); exit(1) }; check("and it brings the size back", d().points == 18, d().points)
        await type(0, "500"); check("a number past the end stops there", d().points == 60, d().points); await type(0, "abc"); check("letters change nothing", d().points == 60); await type(0, "12,4"); check("a comma works", d().points == 12, d().points)
        await type(1, "45"); check("rotation by number", d().angle == 45, d().angle as Any); await slide(1, 0.7, 0.25); check("and by slider", (d().angle ?? 0) < -70 && (d().angle ?? 0) > -110, d().angle as Any); await type(1, "0"); check("zero is not turned", d().angle == nil)
        await type(3, "5"); check("freeze length by number", item.extras.freezes[0].seconds == 5, item.extras.freezes)
        await type(4, "2"); check("staying after the freeze", abs(d().end - d().start - 2) < 0.01 && !d().isHeld, d().end); await type(4, "0"); check("and not staying", d().isHeld)
        // Palette
        await swatch(5); check("a click recolors it", d().paintHex == Palette.shared.colors[5] && d().hex == nil && t.pen.hex == d().paintHex, d())
        if let well = sorted(NSColorWell.self).first {
            for c in [NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1), NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)] { well.color = c; well.sendAction(well.action, to: well.target) }   // no time to redraw in between
            await wait(0.3); check("changing a swatch changes the palette and the drawing", Palette.shared.colors[5] == "#336699" && d().hex == "#336699" && Palette.shared.colors.count == Palette.first.count, Palette.shared.colors)
            check("and is remembered", store.stringArray(forKey: "palette")?[5] == "#336699")
        } else { check("there is a color well", false) }
        // Turned the right way, and all of it inside its picture
        func lit(_ d: Drawing) -> (x: Double, y: Double, n: Int, edge: Bool) { let (i, r) = try! DrawingPainter.image(d, size: CGSize(width: 400, height: 400))!, b = NSBitmapImageRep(cgImage: i); var x = 0.0, y = 0.0, n = 0, edge = false, all255 = 0.0
            for a in 0..<i.width { for c in 0..<i.height { let full = Double(b.colorAt(x: a, y: c)?.alphaComponent ?? 0); all255 += full; guard full > 0.5 else { continue }; x += Double(a) + r.minX; y += Double(c) + r.minY; n += 1; if a == 0 || c == 0 || a == i.width - 1 || c == i.height - 1 { edge = true } } }; return (x / Double(n), y / Double(n), Int(all255), edge) }
        var a = Drawing(kind: .arrow, x1: 0.3, y1: 0.5, x2: 0.7, y2: 0.5, start: 0, end: 1); a.custom = 30; let flat = lit(a); a.angle = 90; let down = lit(a); a.angle = 37; let odd = lit(a)
        check("an arrow to the right turned 90° points down", flat.x > 205 && abs(flat.y - 200) < 2 && down.y > 205 && abs(down.x - 200) < 2, (flat, down)); check("nothing is cut off", abs(flat.n - odd.n) < flat.n / 30 && !odd.edge, (flat.n, odd.n))
        // A turned one under the mouse: its ends are where they're drawn, and the other end stays put
        let cv = all(view).first { $0 is DrawingCanvas.Canvas } as! DrawingCanvas.Canvas
        t.selectedDrawing = nil; item.drawings[0].angle = 30; item.drawings[0].custom = 6; await wait(0.2); let pic = { @MainActor in cv.picture.size }
        @MainActor func end(_ second: Bool) -> CGPoint { let d = item.drawings[0], s = pic(); return DrawingPainter.turn(CGPoint(x: (second ? d.x2 : d.x1) * s.width, y: (second ? d.y2 : d.y1) * s.height), around: DrawingPainter.middle(d, s), by: d.angle ?? 0) }
        @MainActor func there(_ q: CGPoint) -> NSPoint { cv.convert(NSPoint(x: q.x + cv.picture.minX, y: q.y + cv.picture.minY), to: nil) }
        await click(there(DrawingPainter.middle(item.drawings[0], pic()))); check("clicking a turned one selects it", t.selectedDrawing == item.drawings[0].id)
        let one = end(false), two = end(true); await drag(there(two), there(CGPoint(x: two.x + 30, y: two.y + 20))); let one2 = end(false), two2 = end(true)
        check("dragging its end leaves the other in place", hypot(one2.x - one.x, one2.y - one.y) < 1.5 && hypot(two2.x - two.x - 30, two2.y - two.y - 20) < 1.5, (one, one2, two, two2))
        // Lists and freezes
        t.markers5(); await wait(0.3); check("markers show their list", store.string(forKey: "panelList") == "Markers" && sorted(NSTextField.self).contains { $0.placeholderString == "Add a note" })
        t.selectedDrawing = nil; t.selectedFreeze = item.extras.freezes[0].id; await wait(0.3); picture(".freeze.png"); await type(0, "7"); check("a selected freeze has its length here", item.extras.freezes[0].seconds == 7, item.extras.freezes)
        draw(.text, at: 6); await wait(0.3); check("selecting a drawing lets go of the freeze", t.selectedFreeze == nil); await type(0, "Wing"); check("words change in the panel", item.drawings.last?.text == "Wing", item.drawings.last!.text)
        t.selectedDrawing = nil; await key(51, "\u{7f}"); check("Delete with nothing selected removes nothing", item.drawings.count == 2 && item.extras.freezes.count == 2)
        t.selectedFreeze = item.extras.freezes[1].id; await key(51, "\u{7f}"); check("Delete removes a selected freeze", item.extras.freezes.count == 1); _ = t.undoDrawing()
        // Undo takes back one thing at a time
        func undo() async { w.makeFirstResponder(nil); await key(6, "z", .command) }
        let word = item.drawings.count - 1; t.selectedDrawing = item.drawings[word].id; await wait(0.3); t.use("#FF3B30"); await type(0, "Corner"); check("words typed after a color", item.drawings[word].text == "Corner" && item.drawings[word].paintHex == "#FF3B30")
        await undo(); check("undo takes back the words and keeps the color", item.drawings[word].text == "Wing" && item.drawings[word].paintHex == "#FF3B30", item.drawings[word]); await undo(); check("then the color", item.drawings[word].paintHex == "#336699")
        let b = item.drawings[0]; t.selectedDrawing = b.id; t.seek(b.start); await wait(0.3); t.tuneDrawing(b.id, "angle") { $0.angle = 40 }; await wait(0.05)
        let c0 = DrawingPainter.middle(item.drawings[0], pic()); post(.leftMouseDown, there(c0)); for i in 1...3 { post(.leftMouseDragged, there(CGPoint(x: c0.x + 10 * Double(i), y: c0.y))) }; post(.leftMouseUp, there(CGPoint(x: c0.x + 30, y: c0.y))); await wait(0.25)
        let moved = item.drawings[0].x1; t.tuneDrawing(b.id, "angle") { $0.angle = 80 }; check("turned, dragged and turned again at once", moved > b.x1 + 0.01 && item.drawings[0].angle == 80, moved)
        await undo(); check("undo takes back the second turn only", item.drawings[0].angle == 40 && item.drawings[0].x1 == moved, item.drawings[0]); await undo(); check("then the drag", item.drawings[0].angle == 40 && abs(item.drawings[0].x1 - b.x1) < 1e-9); await undo(); check("then the first turn", item.drawings[0].angle == b.angle)
        t.change { $0.captions = [Caption(start: 1, end: 2, text: "One")] }; store.set("Captions", forKey: "panelList"); await wait(0.3)
        if let f = sorted(NSTextField.self).first(where: { $0.stringValue == "One" }) { w.makeFirstResponder(f); await wait(0.1); f.currentEditor()?.selectAll(nil); (f.currentEditor() as? NSTextView)?.insertText("Two", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.1) }
        let typed = item.extras.captions.first?.text; await undo(); check("a caption's words are undone without the caption", typed == "Two" && item.extras.captions.first?.text == "One", (typed as Any, item.extras.captions)); await undo()
        // A start typed just off a freeze, for a drawing that stays longer than it
        let kept = (item.drawings, item.extras); item.extras = Extras(); item.extras.freezes = [Freeze(at: 5, seconds: 2)]
        var near = Drawing(kind: .box, x1: 0.2, y1: 0.2, x2: 0.8, y2: 0.8, start: 4, end: 7); near.hex = "#FF00FF"; near.custom = 60; item.drawings = [near]; t.selectedDrawing = near.id; await wait(0.3)
        let starts = sorted(NSTextField.self).filter(\.isEditable).firstIndex { $0.stringValue == "0:04.0" }!; await type(starts, "0:05.01")
        check("a start just off a freeze goes onto it", item.drawings[0].start == 5 && item.drawings[0].end == 7, item.drawings[0]); check("so it shows on the frozen frame", item.drawings[0].shows(at: 5))
        func pink(_ i: CGImage) -> Bool { let c = NSBitmapImageRep(cgImage: i).colorAt(x: i.width / 5, y: i.height / 2)!.usingColorSpace(.sRGB)!; return c.redComponent > 0.7 && c.greenComponent < 0.35 && c.blueComponent > 0.7 }
        func seen(_ url: URL) async -> [Bool] { let g = AVAssetImageGenerator(asset: AVURLAsset(url: url)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; var out: [Bool] = []; for s in [4.8, 5.2, 6.8, 8.5, 9.3] { out.append(pink(try! await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image)) }; return out }
        let when = [false, true, true, true, false]
        t.seek(4.6); await wait(0.3); t.togglePlay(); while t.frozen == nil { await wait(0.02) }; await wait(0.3); let shot = cv.bitmapImageRepForCachingDisplay(in: cv.bounds)!; cv.cacheDisplay(in: cv.bounds, to: shot); let px = shot.colorAt(x: Int((cv.picture.minX + cv.picture.width / 5) * Double(shot.pixelsWide) / cv.bounds.width), y: shot.pixelsHigh / 2)
        check("the preview has it during the freeze", (px?.alphaComponent ?? 0) > 0.9 && (px?.redComponent ?? 0) > 0.8 && (px?.greenComponent ?? 1) < 0.4, px as Any); t.stopPlayback()
        t.saveClip(); while t.busy { await wait(0.05) }; var got = await seen(t.lastOutput!); check("and the saved clip", got == when, got)
        t.compress(); while t.busy { await wait(0.05) }; got = await seen(t.lastOutput!); check("and Compress MP4", got == when, got)
        (item.drawings, item.extras) = kept; t.selectedDrawing = nil; cv.enclosingScrollView?.documentView?.scroll(.zero); await wait(0.3)
        // Floating
        let p1 = panel()!, grip = { (p: NSRect) in NSPoint(x: p.minX + 150, y: p.maxY - 17) }; await drag(grip(p1), NSPoint(x: grip(p1).x - 300, y: grip(p1).y - 60)); let p2 = panel()!
        check("one drag pulls it out", store.bool(forKey: "panelDocked") == false && abs(p2.minX - p1.minX + 300) < 6 && abs(p2.maxY - p1.maxY + 60) < 6, (p1, p2)); picture(".float.png")
        let n = item.drawings.count; t.drawingTool = .box; await wait(0.1); await drag(NSPoint(x: p2.minX + 6, y: p2.midY), NSPoint(x: p2.minX + 8, y: p2.midY - 60)); check("drawing doesn't go through it", item.drawings.count == n, item.drawings.count); t.drawingTool = nil
        await drag(grip(p2), NSPoint(x: 100, y: 1500)); let p3 = panel()!; check("it stays inside the window", view.frame.contains(p3.insetBy(dx: 1, dy: 1)) || p3.minX >= 0, p3)
        w.setContentSize(NSSize(width: 820, height: 640)); await wait(0.4); let p4 = panel()!; check("also after the window gets smaller", p4.minX >= -1 && p4.maxX <= 821 && p4.minY >= -1, p4)
        store.set(true, forKey: "panelDocked"); await wait(0.3); check("with no room to dock it floats", panel()!.height < 600, panel()!); picture(".small.png")
        w.setContentSize(NSSize(width: 1200, height: 900)); await wait(0.4); check("and docks once there is", abs(panel()!.maxX - 1200) < 1 && panel()!.height > 600, panel()!)
        store.set(false, forKey: "panelDocked"); await wait(0.3); let p5 = panel()!; await drag(grip(p5), NSPoint(x: 1195, y: 600)); check("dragging it to the right edge docks it", store.bool(forKey: "panelDocked"))
        // Kept in projects
        item.drawings[0].hex = "#123456"; item.drawings[0].custom = 33; item.drawings[0].angle = -15; let file = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("P.videoboss"); try! t.save(to: file)
        let m = TrimModel(); try! await m.openProject(at: file); let back = m.items[0].drawings[0]; check("projects keep color, size and rotation", back.hex == "#123456" && back.custom == 33 && back.angle == -15 && !m.hasUnsavedWork, back)
        var text = try! String(contentsOf: file, encoding: .utf8); text = text.replacingOccurrences(of: "#123456", with: "nonsense").replacingOccurrences(of: "-15", with: "-9000"); try! text.write(to: file, atomically: true, encoding: .utf8)
        let m2 = TrimModel(); try! await m2.openProject(at: file); let odd2 = m2.items[0].drawings[0]; check("nonsense in a file is ignored", odd2.hex == nil && odd2.angle == nil && odd2.custom == 33, odd2)
        // The folder button on a loaded video. Its file is moved away first, so this says so and no Finder window opens
        let here = item.url, gone = here.deletingLastPathComponent().appendingPathComponent("moved.mp4"); try! FileManager.default.moveItem(at: here, to: gone); t.status = ""
        if let r = all(view).first(where: { $0 is NSTableRowView }).map(box) { picture(".row.png"); for x in [20.0, 26, 32] where t.status.isEmpty { await click(NSPoint(x: r.maxX - x, y: r.midY)) } }
        check("the folder button looks for the video's own file", t.status.hasPrefix("t.mp4 isn't at"), t.status)
        store.removeObject(forKey: "videoHeight"); print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
extension TrimModel { func markers5() { seek(4); playhead = 4; addMarker() } }
MainActor.assumeIsolated { go() }
