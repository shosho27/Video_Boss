import SwiftUI
import AppKit
import AVFoundation

/// Finds the cuts in a made-up video whose cuts are known to the frame, then splits at them.
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 640).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true
    let plain = URL(fileURLWithPath: CommandLine.arguments[1]), dir = plain.deletingLastPathComponent()
    var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func idle() async { while t.busy { try? await Task.sleep(nanoseconds: 30_000_000) } }
    func open(_ u: URL) async -> TrimItem {
        t.add([u]); while (t.items.last?.duration ?? 0) == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
        t.select(t.items.last!.id); return t.selected!
    }
    func same(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.002 } }
    /// The middle colour of the first or last frame that ffmpeg decodes.
    func colour(_ u: URL, last: Bool) -> [Int] {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: Tools.find("ffmpeg")!); p.standardOutput = out
        p.arguments = ["-v", "error", "-i", u.path, "-vf", "crop=iw/2:ih/2,scale=1:1:flags=area", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
        try! p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (last ? d.suffix(3) : d.prefix(3)).map { Int($0) }
    }
    func close(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 40 } }
    Task { @MainActor in
        for (rate, fps) in [("30000/1001", 30000.0 / 1001), ("24000/1001", 24000.0 / 1001)] {
            let file = dir.appendingPathComponent("cuts \(Int(fps)).mp4"), colours = [[200, 30, 30], [30, 180, 40], [40, 50, 210], [220, 210, 60]], frames = [70, 95, 61, 80]
            let p = Process(); p.executableURL = URL(fileURLWithPath: Tools.find("ffmpeg")!)
            var args = ["-y", "-v", "error"]
            for (c, n) in zip(colours, frames) { args += ["-f", "lavfi", "-i", "color=c=0x\(c.map { String(format: "%02X", $0) }.joined()):size=640x360:rate=\(rate):duration=10,trim=end_frame=\(n),noise=alls=10:allf=t"] }
            args += ["-f", "lavfi", "-i", "sine=duration=15", "-filter_complex", "[0][1][2][3]concat=n=4:v=1[v]", "-map", "[v]", "-map", "4:a", "-shortest", "-pix_fmt", "yuv420p", file.path]
            p.arguments = args; try! p.run(); p.waitUntilExit()
            let cuts = [70.0, 165, 226].map { $0 / fps }
            let item = await open(file)
            item.markers = [1.0]; t.findScenes(.normal); check("shows progress while scanning", t.busy); await idle()
            check("\(rate): finds every cut to the frame, keeps my marker", same(item.markers, [1.0] + cuts), item.markers)
            t.findScenes(.more); check("changing the sensitivity doesn't scan again or double up", !t.busy && same(item.markers, [1.0] + cuts))
            item.start = 40.5 / fps; item.end = 200.2 / fps; t.findScenes(.normal); await idle()
            check("only looks inside the trimmed range", same(item.markers, [1.0, cuts[0], cuts[1]]), item.markers)
            item.start = 0; item.end = item.duration; t.clearMarkers(); t.findScenes(.normal); await idle(); t.splitAtMarkers(); await idle()
            let parts = t.lastOutputs
            check("splits into one file per scene", parts.count == 4, t.status)
            for (i, part) in parts.enumerated() {
                let first = colour(part, last: false), last = colour(part, last: true)
                check("part \(i + 1) has only its own scene", close(first, colours[i]) && close(last, colours[i]), "\(first) \(last)")
            }
        }
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        let one = await open(plain); t.findScenes(.normal); await idle()
        check("a continuous shot gets no markers", one.markers.isEmpty, t.status)
        one.sceneScan = nil; t.findScenes(.normal); t.cancel(); await idle()
        check("Cancel stops it", t.status == "Cancelled." && one.markers.isEmpty && one.sceneScan == nil, t.status)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("VideoBossScenes-") } ?? []
        check("no scan files left behind", left.isEmpty, left)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
