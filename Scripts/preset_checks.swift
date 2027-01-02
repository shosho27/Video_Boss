import AVFoundation
import AppKit

/// Renders with each preset from a normal 1080p video and from one that is already heavily compressed.
@MainActor func go() {
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), dir = first.deletingLastPathComponent()
    let t = TrimModel(); t.player.isMuted = true
    var bad = 0
    func check(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n); if !ok { bad += 1 } }
    func bytes(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
    func idle() async { while t.busy { try? await Task.sleep(nanoseconds: 50_000_000) } }
    Task { @MainActor in
        for (name, rate) in [("rich", "12M"), ("lean", "1300k")] {
            let file = dir.appendingPathComponent(name + ".mp4"), make = Process()
            make.executableURL = URL(fileURLWithPath: Tools.find("ffmpeg")!)
            make.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30000/1001:duration=10,noise=alls=12:allf=t", "-f", "lavfi", "-i", "sine=duration=10",
                              "-c:v", "libx264", "-preset", "veryfast", "-b:v", rate, "-maxrate", rate, "-bufsize", rate, "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "64k", file.path]
            try! make.run(); make.waitUntilExit()
            t.add([file]); while (t.items.last?.duration ?? 0) == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
            t.select(t.items.last!.id); let item = t.selected!; var sizes: [Int] = []
            for (preset, height) in zip([ExportPreset.small, .good, .sharp], [480, 720, 1080]) {
                t.choose(preset); let plan = t.exportPlan(for: item); t.exportCopy(); await idle()
                let out = t.lastOutput!, size = try! await AVURLAsset(url: out).loadTracks(withMediaType: .video)[0].load(.naturalSize)
                check("\(name) \(preset.name) is \(height)p and smaller than its source: \(bytes(out) / 1000) of \(bytes(file) / 1000) KB, guessed \(Int(plan.bytes) / 1000)", Int(size.height) == height && bytes(out) < bytes(file))
                sizes.append(bytes(out))
            }
            check("\(name) sizes go up with quality", sizes == sizes.sorted())
            t.choose(.good); t.saveClip(); await idle()
            let size = try! await AVURLAsset(url: t.lastOutput!).loadTracks(withMediaType: .video)[0].load(.naturalSize)
            check("\(name) Save clip keeps 1080p", Int(size.height) == 1080)
        }
        let game = TrimItem(url: first); game.duration = 11202; game.end = 7017.16; game.width = 1920; game.height = 1080; game.fps = 29.97; game.videoBPS = 1_335_000; game.soundBPS = 86_000
        @MainActor func guess(_ bps: Double) -> [Double] { game.videoBPS = bps; return [ExportPreset.small, .good, .sharp].map { ExportPlan.make($0, ExportChanges(), ownMB: 0, for: game).bytes / 1_000_000 } }
        let lean = guess(1_335_000), full = guess(0), rich = guess(20_000_000); print("two-hour game, MB:", lean, "from a better source:", rich)
        check("a squeezed source isn't made bigger", lean[2] < 1_421_000 * 7017 / 8 / 1_000_000 && lean == lean.sorted())
        check("a high-quality source keeps the full sizes", rich == full && full[1] > 1500)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    NSApplication.shared.run()
}
MainActor.assumeIsolated { go() }
