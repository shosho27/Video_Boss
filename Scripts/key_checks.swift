import SwiftUI
import AppKit
import AVFoundation
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: TrimView(model: app.trim).environmentObject(log).environmentObject(app).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 900, height: 860), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let m = app.trim; m.player.isMuted = true; m.add([URL(fileURLWithPath: CommandLine.arguments[1])])
    var bad = 0
    func check(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n, "t=\(m.player.currentTime().seconds) rate=\(m.player.rate) in=\(m.selected!.start) out=\(m.selected!.end)"); if !ok { bad += 1 } }
    func key(_ c: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = [], rep: Bool = false) async {
        nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: rep, keyCode: code)!, atStart: false)
        try? await Task.sleep(nanoseconds: 250_000_000)
    }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }
    let t = { m.player.currentTime().seconds }
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let f = 1 / m.selected!.fps, r = String(UnicodeScalar(NSRightArrowFunctionKey)!), l = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        m.seek(2); try? await Task.sleep(nanoseconds: 300_000_000); let a = t()
        await key(r, 124); check("right is one frame", near(t(), a + f)); check("playhead follows", near(m.playhead, t()))
        await key(l, 123); check("left is one frame", near(t(), a))
        await key(r, 124, .shift); check("shift right is ten", near(t(), a + 10 * f))
        await key(l, 123, .shift); check("shift left is ten", near(t(), a))
        for _ in 0..<5 { nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: r, charactersIgnoringModifiers: r, isARepeat: true, keyCode: 124)!, atStart: false) }
        try? await Task.sleep(nanoseconds: 400_000_000); check("held arrow moves frame by frame", near(t(), a + 5 * f))
        await key("i", 34); check("I sets in", near(m.selected!.start, a + 5 * f))
        await key("l", 37); check("L plays", m.player.rate == 1)
        await key("l", 37, rep: true); check("holding L stays 1x", m.player.rate == 1)
        await key("l", 37); check("L again is 2x", m.player.rate == 2 && t() > a + 5 * f)
        await key("k", 40); check("K pauses", m.player.rate == 0)
        let n = m.selected!.markers.count; await key("m", 46); check("M adds a marker at the frame on screen", m.selected!.markers.count == n + 1 && m.selected!.markers.contains { near($0, t()) })
        let b = t(); await key("o", 31); check("O keeps the frame on screen", near(m.selected!.end, b + f))
        await key("l", 37); try? await Task.sleep(nanoseconds: 400_000_000); check("L runs past the out point", m.player.rate == 1 && t() > m.selected!.end)
        let c = t(); await key("j", 38); try? await Task.sleep(nanoseconds: 500_000_000); check("J plays backward", m.player.rate == -1 && t() < c)
        await key("j", 38); check("J again is -2x", m.player.rate == -2); await key("k", 40)
        m.seek(m.selected!.end + 1); try? await Task.sleep(nanoseconds: 300_000_000); await key("i", 34)
        check("I after out moves out to the end", near(m.selected!.end, m.selected!.duration) && near(m.selected!.start, t()))
        m.seek(1); try? await Task.sleep(nanoseconds: 300_000_000); await key("o", 31); check("O before in moves in to the start", m.selected!.start == 0 && near(m.selected!.end, t() + f))
        m.seek(0); try? await Task.sleep(nanoseconds: 300_000_000); await key(l, 123); check("stops at the first frame", t() >= 0 && t() < f)
        await key("l", 37, .command); check("Command-L is left alone", m.player.rate == 0)
        app.tab = 0; try? await Task.sleep(nanoseconds: 200_000_000); await key("l", 37); check("other tabs ignore the keys", m.player.rate == 0); app.tab = 2; try? await Task.sleep(nanoseconds: 400_000_000)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 50, height: 20)); view.addSubview(field); w.makeFirstResponder(field)
        try? await Task.sleep(nanoseconds: 200_000_000); await key("l", 37); check("typing in a field is left alone", m.player.rate == 0); w.makeFirstResponder(nil); field.removeFromSuperview()
        w.makeFirstResponder(nil); let box = NSTextField(frame: NSRect(x: 0, y: 0, width: 50, height: 20)); view.addSubview(box); w.makeFirstResponder(box)
        func click(_ p: NSPoint) async { for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }; try? await Task.sleep(nanoseconds: 300_000_000) }
        check("a field has the keyboard", w.firstResponder is NSText)
        await click(NSPoint(x: 600, y: 700)); check("clicking the video frees it", !(w.firstResponder is NSText))
        await key("l", 37); check("then L plays", m.player.rate == 1); await key("k", 40)
        w.makeFirstResponder(box); app.tab = 0; try? await Task.sleep(nanoseconds: 200_000_000); app.tab = 2; try? await Task.sleep(nanoseconds: 300_000_000)
        check("opening the tab frees it", !(w.firstResponder is NSText)); box.removeFromSuperview()
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        m.clearMarkers(); m.selected!.markers = [2.02, 5, 8]; m.seek(0); try? await Task.sleep(nanoseconds: 300_000_000)
        await key(down, 125); check("down goes to the next marker", near(m.playhead, 2.02) && abs(t() - 2.02) < 0.02)
        await key(down, 125); await key(down, 125); check("and the ones after", near(m.playhead, 8)); await key(down, 125); check("down stays at the last", near(m.playhead, 8))
        await key(up, 126); check("up goes back one", near(m.playhead, 5)); await key(up, 126); await key(up, 126); check("up stays at the first", near(m.playhead, 2.02))
        m.seek(7); try? await Task.sleep(nanoseconds: 200_000_000); await key("l", 37); await key(up, 126); check("it keeps playing", m.player.rate == 1 && t() > 4.9 && t() < 6)
        await key(up, 126); check("up again goes back two while playing", t() > 2 && t() < 3); await key("k", 40)
        w.makeFirstResponder(nil); let note = NSTextField(frame: NSRect(x: 0, y: 0, width: 50, height: 20)); view.addSubview(note); w.makeFirstResponder(note); let at = t()
        await key(down, 125); check("not while typing", near(t(), at)); w.makeFirstResponder(nil); note.removeFromSuperview()
        m.seek(3); await key("j", 38); await key("j", 38)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
