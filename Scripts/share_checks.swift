import SwiftUI
import AppKit
import AVFoundation
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    let app = AppState(), log = SessionLog(), fm = FileManager.default
    let a = URL(fileURLWithPath: CommandLine.arguments[1]), dir = a.deletingLastPathComponent()
    let b = dir.appendingPathComponent("second.mp4"), sound = dir.appendingPathComponent("show.m4a"), gone = dir.appendingPathComponent("gone.mp4")
    try! fm.copyItem(at: a, to: b); try! fm.copyItem(at: a, to: sound)
    var bad = 0
    func check(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n); if !ok { bad += 1 } }
    func pause(_ s: Double = 0.5) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func names(_ tab: Int) -> [String: [String]] { Dictionary(uniqueKeysWithValues: app.shared(except: tab).map { ($0.id, $0.files.map(\.lastPathComponent)) }) }
    app.trim.player.isMuted = true
    let view = NSHostingView(rootView: VStack(spacing: 0) {
        TranscriptView(model: app.transcript).frame(height: 420); Divider(); TrimView(model: app.trim).frame(height: 800)
    }.environmentObject(log).environmentObject(app).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 900, height: 1220), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim
    Task { @MainActor in
        await pause()
        check("nothing to share at first", app.shared(except: 1).isEmpty && app.shared(except: 2).isEmpty)
        app.remember(a, in: \.downloads); app.remember(gone, in: \.downloads)
        check("a download shows in both tabs, a missing file doesn't", names(1) == ["Downloaded": [a.lastPathComponent]] && names(2) == names(1))
        app.sendToTranscript(a); await pause(); check("download to Transcript", app.tab == 1 && app.transcript.source == a)
        app.sendToTrim(a); await pause(1.5); check("Transcript to Trim", app.tab == 2 && t.selected?.url == a && t.selected!.duration > 0)
        t.selected!.start = 2; t.selected!.end = 5
        app.sendToTrim(b); await pause(1.5); check("a second video is the one shown", t.selected?.url == b && t.items.count == 2)
        app.sendToTrim(a); await pause(); check("sending one again shows it and keeps its trim", t.selected?.url == a && t.items.count == 2 && t.selected!.start == 2 && t.selected!.end == 5)
        t.seek(3); app.sendToTrim(a); await pause(); check("the playhead stays put if it's already showing", abs(t.playhead - 3) < 0.05)
        check("Trim's videos show in Transcript once each", names(1) == ["Downloaded": [a.lastPathComponent], "In Trim & Prepare": ["second.mp4"]])
        app.sendToTranscript(sound); await pause()
        check("audio isn't offered for trimming", !AppState.canTrim(sound) && names(2)["In Transcript"] == nil && AppState.canTrim(a) && !AppState.canTrim(dir))
        app.sendToTranscript(b); await pause(); check("Transcript's video shows in Trim", names(2)["In Transcript"] == ["second.mp4"])
        t.saveClip(); for _ in 0..<100 where t.busy { await pause(0.1) }; await pause()
        check("a saved clip can go to Transcript", names(1)["Saved clips"]?.count == 1 && t.lastOutput.map { $0 == app.clips.first } == true)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
