import SwiftUI
import AppKit
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    let app = AppState(), log = SessionLog(); app.tab = 2; app.trim.player.isMuted = true
    // The whole window at its smallest size, as VideoBossApp sets it.
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 640).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.add([URL(fileURLWithPath: CommandLine.arguments[1])])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func bar() -> NSView? { all(view).first { $0 is NSProgressIndicator && !$0.isHiddenOrHasHiddenAncestor } }
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let before = bar() == nil
        // A two-hour 1080p game: every recommended size must be usable.
        let long = TrimItem(url: URL(fileURLWithPath: "/game.mp4")); long.duration = 11202; long.end = 7017; long.width = 1920; long.height = 1080; long.fps = 29.97
        let plans = ExportPreset.all.filter { $0.limitMB == nil }.map { ExportPlan.make($0, ExportChanges(), ownMB: 0, for: long) }
        let usable = plans.count == 12 && plans.allSatisfy { $0.problem == nil }
        let huge = ExportPlan.make(.ownSize, ExportChanges(), ownMB: 60_000, for: long).problem != nil && ExportPlan.make(.named("Under 10 MB")!, ExportChanges(), ownMB: 0, for: long).problem != nil; for p in plans { print(p.preset.name, p.text) }
        t.busy = true; t.progress = 0.42; t.status = "Saving clip…"
        try? await Task.sleep(nanoseconds: 500_000_000)
        let frame = bar().map { $0.convert($0.bounds, to: view) }
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        let seen = frame.map { view.bounds.contains($0) } ?? false
        let good = before && seen && usable && huge
        print(good ? "PASS" : "FAIL", "hidden when idle:", before, "bar:", frame as Any); exit(good ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
