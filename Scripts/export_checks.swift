import SwiftUI
import AVFoundation
import AppKit

/// Saves with every preset and reads back what came out.
@MainActor func go() {
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory); setvbuf(stdout, nil, _IONBF, 0)
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), dir = first.deletingLastPathComponent(); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func bytes(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
    func make(_ name: String, _ args: [String]) -> URL {
        let file = dir.appendingPathComponent(name), p = Process(); p.executableURL = URL(fileURLWithPath: Tools.find("ffmpeg")!)
        p.arguments = ["-y", "-v", "error"] + args + [file.path]; try! p.run(); p.waitUntilExit(); return file
    }
    struct Facts { var w = 0, h = 0, fps = 0.0, codec = "", seconds = 0.0, frames = 0, sound = 0, soundKind = "", even = true }
    func read(_ u: URL) async -> Facts {
        var f = Facts(); let a = AVURLAsset(url: u); guard let v = try? await a.loadTracks(withMediaType: .video).first else { return f }
        let size = try! await v.load(.naturalSize); f.w = Int(size.width); f.h = Int(size.height); f.fps = Double(try! await v.load(.nominalFrameRate)); f.seconds = try! await a.load(.duration).seconds
        func code(_ d: CMFormatDescription) -> String { let c = CMFormatDescriptionGetMediaSubType(d); return String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: c >> $0) }, encoding: .ascii)! }
        f.codec = code(try! await v.load(.formatDescriptions)[0])
        if let s = try! await a.loadTracks(withMediaType: .audio).first { let d = try! await s.load(.formatDescriptions)[0]; f.soundKind = code(d); f.sound = Int(CMAudioFormatDescriptionGetStreamBasicDescription(d)!.pointee.mChannelsPerFrame) }
        let r = try! AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); r.add(o); r.startReading(); var last = -1.0, steps: [Double] = []
        while let b = o.copyNextSampleBuffer() { let at = CMSampleBufferGetPresentationTimeStamp(b).seconds; if last >= 0 { steps.append(at - last) }; last = at; f.frames += 1 }
        f.even = (steps.max() ?? 0) - (steps.min() ?? 0) < 0.003; return f
    }
    Task { @MainActor in
        let app = AppState(), log = SessionLog(), t = app.trim; app.tab = 2; t.player.isMuted = true; t.log = log
        @MainActor func idle() async { while t.busy { try? await Task.sleep(nanoseconds: 30_000_000) } }
        @MainActor func open(_ u: URL) async -> TrimItem { t.add([u]); while (t.items.last?.duration ?? 0) == 0 { try? await Task.sleep(nanoseconds: 30_000_000) }; t.select(t.items.last!.id); return t.selected! }
        check("starts on Sharp 1080p", t.exportPreset == .sharp)
        let sound = ["-f", "lavfi", "-i", "sine=duration=2,aformat=channel_layouts=stereo"], h264 = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "256k", "-shortest"]
        let hd = make("hd.mp4", ["-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=60000/1001:duration=2"] + sound + h264)
        let item = await open(hd); item.setMarkers([.init(time: 1, color: nil, note: "Here")])
        for p in ExportPreset.all {
            if p == .ownSize { t.exportOwnMB = 1 }; t.choose(p); let plan = t.exportPlan(for: item); t.exportCopy(); await idle()
            guard let out = t.lastOutput, t.status.contains("aved") || bytes(out) > 0 else { check(p.name, false, t.status); continue }
            let f = await read(out); let codec: String
            switch p.codec { case .h264: codec = "avc1"; case .hevc: codec = "hvc1"; case .prores(let k): codec = ["apco", "apcs", "apcn"][k] }
            check(p.name, f.w == plan.width && f.h == plan.height && f.codec == codec && abs(f.fps - (plan.fps ?? 59.94)) < 0.3 && f.even && abs(f.seconds - 2) < 0.1 && f.sound == (plan.mono ? 1 : 2) && f.soundKind == (p.isProRes ? "lpcm" : "aac "),
                  "\(f.w)x\(f.h) \((f.fps * 100).rounded() / 100) fps \(f.codec) \(f.soundKind) \(f.sound)ch \(bytes(out) / 1000) KB, guessed \(Int(plan.bytes) / 1000)")
            let marks = (try? await AVURLAsset(url: out).loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["en"]).count) ?? 0
            if !p.isProRes { check("  web optimized, with its chapter", WebOptimize.isOptimized(out) && marks == 2) }
            if case .size(let most) = plan.rate { check("  stays under", Double(bytes(out)) <= most) }
        }
        check("remembers the last one", TrimModel().exportPreset.name == "ProRes Proxy")
        // Moving noise is the hardest thing to make small, so a limit has to be held on purpose.
        let noise = await open(make("noise.mp4", ["-f", "lavfi", "-i", "nullsrc=size=640x360:rate=30:duration=6,geq=random(1)*255:128:128"] + ["-f", "lavfi", "-i", "sine=duration=6"] + h264))
        for two in [true, false] {
            t.choose(.ownSize); t.exportOwnMB = 0.8; t.exportChanges.twoPass = two; t.exportCopy(); await idle(); let size = t.lastOutput.map(bytes) ?? 0
            check(two ? "two passes hold a hard limit" : "one pass too", size > 400_000 && size <= 800_000, "\(size / 1000) of 800 KB \(t.status)")
        }
        t.exportOwnMB = 0.1; noise.end = 6; check("an impossible size is refused first", t.exportPlan(for: noise).problem != nil, t.exportPlan(for: noise).text)
        // Changes
        t.select(item.id); t.choose(.sharp); t.exportChanges = ExportChanges(side: 640, fps: "15", quality: .smaller, sound: false); t.exportCopy(); await idle()
        var f = await read(t.lastOutput!); check("Customize", f.w == 640 && abs(f.fps - 15) < 0.1 && f.sound == 0, f)
        t.choose(.good); check("choosing a preset starts the changes over", t.exportChanges == ExportChanges())
        // Edits, in ProRes and with a size limit
        item.extras.freezes = [.init(at: 1, seconds: 1)]; item.turns = 1
        for p in ["ProRes LT", "Under 10 MB"] { t.choose(.named(p)!); t.exportCopy(); await idle(); f = await read(t.lastOutput!); check("\(p) with a freeze and turned", f.w < f.h && abs(f.seconds - 3) < 0.1 && f.even, f) }
        item.extras.freezes = []; item.turns = 0
        // 4K, planned and made
        let uhd = await open(make("uhd.mp4", ["-f", "lavfi", "-i", "testsrc2=size=3840x2160:rate=30:duration=0.6"] + h264)); check("no sound is seen", uhd.channels == 0)
        t.choose(.named("4K HEVC")!); t.exportCopy(); await idle(); f = await read(t.lastOutput!); check("4K HEVC in 4K", f.w == 3840 && f.h == 2160 && f.codec == "hvc1", f)
        // The box at the smallest window size
        t.select(item.id)
        let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 640).background(Color.white))
        let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 640), styleMask: [.titled], backing: .buffered, defer: false); w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        t.choose(.ownSize); t.exportOwnMB = 9.5; try? await Task.sleep(nanoseconds: 800_000_000); t.busy = true; t.progress = 0.4; try? await Task.sleep(nanoseconds: 700_000_000); t.busy = false; try? await Task.sleep(nanoseconds: 300_000_000)
        let menus = all(view).compactMap { $0 as? NSPopUpButton }; check("the menu offers every preset", menus.contains { m in ExportPreset.all.allSatisfy { m.itemTitles.contains($0.name) } }, menus.map(\.itemTitles).first { $0.contains("Sharp 1080p") } ?? [])
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
