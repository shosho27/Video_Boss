import SwiftUI
import AppKit
import AVKit

/// Drags the handle under the video with real mouse events.
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.removeObject(forKey: "videoHeight")
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 1000, height: 900).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 1000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([URL(fileURLWithPath: CommandLine.arguments[1])])
    var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func video() -> NSRect { let v = all(view).first { $0 is AVPlayerView }!; return v.convert(v.bounds, to: nil) }   // window coordinates, y up
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func mouse(_ k: NSEvent.EventType, _ p: NSPoint, _ clicks: Int = 1) async {
        nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!, atStart: false)
        await wait(0.04)
    }
    func drag(_ dy: Double) async {
        let p = NSPoint(x: video().midX, y: video().minY - 8)
        await mouse(.leftMouseDown, p); for i in 1...8 { await mouse(.leftMouseDragged, NSPoint(x: p.x, y: p.y - dy * Double(i) / 8)) }
        await mouse(.leftMouseUp, NSPoint(x: p.x, y: p.y - dy)); await wait(0.3)
    }
    Task { @MainActor in
        await wait(2.5)
        let fit = video().height
        check("starts fitted to the window", fit >= 140, fit)
        await drag(150); let big = video().height; check("pulling down makes it bigger", abs(big - fit - 150) < 4, big)
        await drag(-80); check("pushing up makes it smaller", abs(video().height - big + 80) < 4, video().height)
        await drag(2000); let most = video()
        check("the biggest size keeps the handle on screen", most.minY > 16 && most.height > big, most)
        t.busy = true; t.progress = 0.4; await wait(0.8)
        let bar = all(view).first { $0 is NSProgressIndicator && !$0.isHiddenOrHasHiddenAncestor }.map { $0.convert($0.bounds, to: view) }
        check("a render scrolls its progress bar into view", bar.map { view.bounds.contains($0) } ?? false, bar as Any)
        t.busy = false; await drag(-2000)
        UserDefaults.standard.set(300.0, forKey: "videoHeight"); await wait(0.4); check("the size is remembered", abs(video().height - 300) < 1, video().height)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        let scroller = all(view).compactMap { $0 as? NSScrollView }.first { $0.documentView.map { d in all(d).contains { $0 is AVPlayerView } } ?? false }
        scroller?.documentView?.scroll(.zero); await wait(0.3)
        let p = NSPoint(x: video().midX, y: video().minY - 8)
        for n in 1...2 { await mouse(.leftMouseDown, p, n); await mouse(.leftMouseUp, p, n) }
        await wait(0.5); check("double-click fits it again", abs(video().height - fit) < 2, video().height)
        UserDefaults.standard.removeObject(forKey: "videoHeight")
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
