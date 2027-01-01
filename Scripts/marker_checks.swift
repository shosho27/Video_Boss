import SwiftUI
import AppKit
import AVKit

/// Types a note with real key presses, and checks that colors and notes stay with their markers.
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 900).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([URL(fileURLWithPath: CommandLine.arguments[1])])
    var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func notes() -> [NSTextField] { all(view).compactMap { $0 as? NSTextField }.filter { $0.placeholderString == "Add a note" } }
    Task { @MainActor in
        await wait(2.5)
        let item = t.selected!
        for s in [2.0, 5.0, 8.0] { t.seek(s); await wait(0.2); t.addMarker() }
        await wait(0.4); check("one note box per marker", notes().count == 3, notes().count)
        let m = item.markers[1]
        if let box = notes().sorted(by: { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY }).dropFirst().first {
            w.makeFirstResponder(box)
            for (c, code) in [("j", 38), ("m", 46), (" ", 49), ("o", 31), ("k", 40)] as [(String, UInt16)] {
                nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false)
                await wait(0.15)
            }
        }
        check("typing goes into the note, not the editing keys", item.info(m).note == "jm ok" && item.markers.count == 3 && t.player.rate == 0 && item.end == item.duration, item.info(m))
        w.makeFirstResponder(nil)
        item.setInfo(m) { $0.color = .red }; item.setInfo(item.markers[2]) { $0.color = .green; $0.note = "Fast break" }
        typealias R = ChapterSidebar; var rows = R.rows(item)
        check("the chapter list has every note, like the saved file", rows.map(\.title) == ["Chapter 1", "Chapter 2", "jm ok", "Fast break"] && rows.map(\.title) == t.chapters([item]).map(\.title) && rows.map(\.time) == [0] + item.markers, rows.map(\.title))
        item.start = item.markers[0]; item.end = 7; rows = R.rows(item)
        check("trimming takes chapters out of the saved file", rows.map(\.used) == [true, true, false] && rows.filter(\.used).map(\.title) == t.chapters([item]).map(\.title), rows.map(\.title)); item.start = 0; item.end = item.duration
        item.setInfo(item.markers[0]) { $0.note = "Can we take away the middle before they get into the paint?" }; t.seek(5.5); await wait(0.5)
        let shot = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: shot); try! shot.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + ".chapters.png")); item.setInfo(item.markers[0]) { $0.note = "" }
        // A found marker with a note survives a new search; a plain one is replaced.
        item.sceneMarkers = [item.markers[0], m]; item.sceneScan = SceneScan(start: item.start, end: item.end, cuts: [SceneCut(time: 10, score: 40)])
        t.findScenes(.normal); await wait(0.3)
        check("a new search keeps markers with notes", item.markers.count == 3 && item.markers.contains(m) && item.markers.contains(10) && item.info(m).note == "jm ok", item.markers)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        t.removeMarker(m); check("removing a marker removes its note", item.info(m).isPlain && item.markers.count == 2)
        t.clearMarkers(); check("Clear removes them all", item.markers.isEmpty && item.markerInfo.isEmpty)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
