import SwiftUI
import AppKit
import AVFoundation

/// Counts as the app in front without taking the screen: macOS gives clicks on an app behind another to its buttons only, and when
/// checks run side by side only one of them is really in front.
final class ActiveApp: NSApplication { override var isActive: Bool { true } }
final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

/// Zooms the timeline with its real buttons, then clicks, drags, scrolls and plays on it.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = ActiveApp.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.removeObject(forKey: "videoHeight")
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), long = first.deletingLastPathComponent().appendingPathComponent("long.mp4"), p = Process()
    p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")   // 40 minutes, like a game
    p.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=10:duration=2400", "-pix_fmt", "yuv420p", "-preset", "ultrafast", "-g", "20", long.path]; try! p.run(); p.waitUntilExit()
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 1000, height: 900).background(Color.white))
    let w = ActiveWindow(contentRect: NSRect(x: -5000, y: 0, width: 1000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([long]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func strip() -> NSRect { let s = all(view).first { $0 is SidewaysScroll.Catcher }!; return s.convert(s.bounds, to: nil) }
    func mouse(_ k: NSEvent.EventType, _ p: NSPoint) async { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(0.04) }
    func drag(_ a: NSPoint, _ b: NSPoint) async { await mouse(.leftMouseDown, a); for i in 1...5 { let k = Double(i) / 5; await mouse(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }; await mouse(.leftMouseUp, b); await wait(0.15) }
    func at(_ share: Double, _ up: Double = 0.5) -> NSPoint { let r = strip(); return NSPoint(x: r.minX + r.width * share, y: r.minY + r.height * up) }
    func press(_ plus: Bool) async { let r = strip(), q = NSPoint(x: r.minX + (plus ? 82 : 12), y: r.minY - 18); await mouse(.leftMouseDown, q); await mouse(.leftMouseUp, q); await wait(0.1) }
    func picture(_ name: String) { let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + name)) }
    Task { @MainActor in
        while t.items.first.map({ $0.thumbnails.isEmpty }) ?? true { await wait(0.05) }; await wait(0.5)
        let item = t.items[0]; t.seek(600); await wait(0.2); picture(".whole.png")
        await press(false); check("− does nothing on the whole video", item.zoom == 1)
        await press(true); check("+ doubles it, and the frame on screen stays put", item.zoom == 2 && abs((600 - item.viewStart) / item.viewSpan - 0.25) < 0.001, (item.zoom, item.viewStart))
        for _ in 0..<4 { await press(true) }; check("32×: 75 seconds in view", item.zoom == 32 && abs(item.viewSpan - 75) < 0.1 && item.inView(600), item.viewSpan)
        func key(_ c: String, _ code: UInt16, _ m: NSEvent.ModifierFlags = []) async { nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false); await wait(0.1) }
        var z: [Double] = []; for (c, code, m) in [("-", 27, []), ("=", 24, []), ("+", 24, .shift), ("-", 78, .numericPad), ("+", 69, .numericPad), ("-", 27, .command), ("[", 33, []), ("]", 30, [])] as [(String, UInt16, NSEvent.ModifierFlags)] { await key(c, code, m); z.append(item.zoom) }
        check("the - + and [ ] keys zoom, also on the number pad", z == [16, 32, 64, 32, 64, 32, 16, 32] && item.inView(600), z)
        t.seek(610); t.addMarker(); item.start = 590; item.end = 630; await wait(0.2); picture("")
        let note = all(view).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Add a note" }!; w.makeFirstResponder(note); await key("-", 27); await key("]", 30)
        check("but in a note they're typed", item.zoom == 32 && item.info(610).note == "-]", item.info(610).note)
        await mouse(.leftMouseDown, at(0.5)); await mouse(.leftMouseUp, at(0.5)); check("a click lands on the time shown there", abs(t.playhead - (item.viewStart + item.viewSpan / 2)) < 0.2, t.playhead)
        let r = strip(), edge = { (s: Double) in NSPoint(x: r.minX + r.width * (s - item.viewStart) / item.viewSpan, y: r.midY) }
        await drag(NSPoint(x: edge(590).x - 6, y: r.midY), edge(600)); check("the start handle drags closely", abs(item.start - 600) < 0.6, item.start)
        await drag(NSPoint(x: edge(630).x + 6, y: r.midY), edge(620)); check("the end handle too", abs(item.end - 620) < 0.6, item.end)
        let before = item.viewStart; let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -100, wheel3: 0)!
        let scr = w.convertPoint(toScreen: at(0.5)); cg.location = CGPoint(x: scr.x, y: NSScreen.screens[0].frame.height - scr.y)
        if let e = NSEvent(cgEvent: cg), e.window === w { nsapp.postEvent(e, atStart: false); await wait(0.2); check("scrolling sideways moves along", item.viewStart > before, item.viewStart - before) } else { print("note: a made-up scroll couldn't be aimed at the window, so scrolling isn't checked") }
        let bar = NSPoint(x: r.minX + 100 + (r.width - 100) / 2, y: r.minY - 18); await mouse(.leftMouseDown, bar); await mouse(.leftMouseUp, bar); await wait(0.1)
        check("the bar moves the view, not the video", abs(item.viewStart + item.viewSpan / 2 - 1200) < 60 && t.playhead < 700, (item.viewStart, t.playhead))
        t.goToMarker(1); t.seek(100); t.goToMarker(1); await wait(0.2); check("jumping to a marker brings it into view", item.inView(610) && abs(t.playhead - 610) < 0.1, item.viewStart)
        t.seek(1000); await wait(0.2); while item.canZoomIn { await press(true); if item.zoom > 5000 { break } }; check("closest shows a couple of seconds", item.zoom == 1024 && item.viewSpan > 2 && item.viewSpan < 2.5, item.viewSpan)
        t.shuttle(1); var seen = true; for _ in 0..<40 { await wait(0.1); if !item.inView(t.playhead) { seen = false } }; t.stopPlayback(); check("it follows while playing", seen && t.playhead > 1003, (t.playhead, item.viewStart)); await wait(0.6)
        picture(".close.png"); t.seek(2400); await wait(0.1); check("the very end", abs(item.viewEnd - 2400) < 0.2 && item.inView(t.playhead), item.viewEnd)
        for _ in 0..<12 { await press(false) }; check("− goes all the way back", item.zoom == 1 && item.viewStart == 0, item.zoom)
        check("zooming changed no edits", item.markers == [610] && abs(item.start - 600) < 0.6)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
