import AVFoundation
import AppKit

/// Saves videos with markers every way the window can, then reads the chapters back with Apple's own reader.
@MainActor func go() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let file = URL(fileURLWithPath: CommandLine.arguments[1]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func read(_ u: URL) async -> [String] {
        let asset = AVURLAsset(url: u)
        guard let groups = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["en"]) else { return ["unreadable"] }
        var out: [String] = []
        for g in groups { out.append("\((g.timeRange.start.seconds * 10).rounded() / 10) " + ((try? await g.items.first?.load(.stringValue)) as? String ?? "?")) }
        return out
    }
    /// Frames, length and sound, so adding chapters is known to leave the video itself alone.
    func facts(_ u: URL) async -> (Int, Double, Int) {
        let asset = AVURLAsset(url: u), track = try! await asset.loadTracks(withMediaType: .video)[0], sound = try! await asset.loadTracks(withMediaType: .audio)
        let reader = try! AVAssetReader(asset: asset), out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); reader.add(out); reader.startReading()
        var n = 0; while let b = out.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(b) }
        return (n, (try! await asset.load(.duration)).seconds, sound.count)
    }
    Task { @MainActor in
        let t = TrimModel(); t.player.isMuted = true; t.add([file]); while (t.items.first?.duration ?? 0) == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
        let item = t.items[0]; @MainActor func idle() async { while t.busy { try? await Task.sleep(nanoseconds: 50_000_000) } }
        item.start = 2; item.end = 10
        t.saveClip(); await idle(); let plain = await facts(t.lastOutput!); let none = await read(t.lastOutput!); check("web optimized", WebOptimize.isOptimized(t.lastOutput!)); check("no markers, no chapters", none.isEmpty, none)
        item.setMarkers([.init(time: 1, color: nil, note: "Before the trim"), .init(time: 4, color: "Red", note: "Fast break = \"and 1\" 🏀"), .init(time: 7, color: nil, note: nil)])
        let want = ["0.0 Chapter 1", "2.0 Fast break = \"and 1\" 🏀", "5.0 Chapter 3"]
        t.saveClip(); await idle(); var got = await read(t.lastOutput!); check("Save clip", got == want, got); check("still web optimized", WebOptimize.isOptimized(t.lastOutput!), (try? WebOptimize.boxes(t.lastOutput!).map(\.type)) ?? [])
        let with = await facts(t.lastOutput!); check("picture and sound are unchanged", with.0 == plain.0 && abs(with.1 - plain.1) < 0.05 && with.2 == plain.2, "\(plain) \(with)")
        t.exportCopy(); await idle(); got = await read(t.lastOutput!); check("Export", got == want, got); check("Export too", WebOptimize.isOptimized(t.lastOutput!))
        item.turns = 1; t.saveClip(); await idle(); got = await read(t.lastOutput!); check("a rotated clip", got == want, got); item.turns = 0
        item.start = 0; item.end = item.duration; item.turns = 1; var stuck = false; setvbuf(stdout, nil, _IONBF, 0)
        for _ in 0..<8 where !stuck { let began = Date(); t.saveClip(); while t.busy && Date().timeIntervalSince(began) < 25 { try? await Task.sleep(nanoseconds: 50_000_000) }; stuck = t.busy }   // a stalled one never ends; on a busy Mac one can take 9 seconds
        check("a whole rotated video never stalls, 8 times", !stuck, t.status); if stuck { print("1 FAILED"); exit(1) }; item.turns = 0
        try! await t.replaceTimeline([Segment(url: file, start: 2, end: 6, markers: item.savedMarkers), Segment(url: file, start: 0, end: 3)])
        t.combine(); await idle(); got = await read(t.lastOutput!); check("Combine", got == ["0.0 t", "2.0 Fast break = \"and 1\" 🏀", "4.0 t"], got); check("Combine too", WebOptimize.isOptimized(t.lastOutput!))
        let folder = try! FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).filter { $0.hasPrefix(".VideoBoss") }; check("no working files left behind", folder.isEmpty, folder)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    NSApplication.shared.run()
}
MainActor.assumeIsolated { go() }
