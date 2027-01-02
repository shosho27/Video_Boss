import SwiftUI
import AppKit
import AVFoundation

/// Counts as the app in front without taking the screen: macOS gives clicks on an app behind another to its buttons only, and when
/// checks run side by side only one of them is really in front.
final class ActiveApp: NSApplication { override var isActive: Bool { true } }
final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }

/// Cuts, pieces taken out and gaps: on the timeline, while playing, and measured frame by frame in every kind of saved file.
/// In the test video each frame's brightness is its number, and it hums at 440 Hz.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = ActiveApp.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.removeObject(forKey: "videoHeight")
    let dir = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("razor"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func run(_ tool: String, _ args: [String]) -> String {
        let p = Process(), e = Pipe(); p.executableURL = tool.hasPrefix("/") ? URL(fileURLWithPath: tool) : Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(tool)"); p.arguments = args; p.standardError = e
        try! p.run(); let d = e.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
    }
    let a = dir.appendingPathComponent("a.mp4")
    _ = run("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "nullsrc=s=640x360:r=30:d=6,geq=lum='20+N':cb=128:cr=128", "-f", "lavfi", "-i", "sine=frequency=440:duration=6", "-pix_fmt", "yuv420p", "-crf", "10", "-c:a", "aac", "-b:a", "192k", a.path])
    var bad = 0; func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    /// Raw brightness at a spot, straight from the decoder, so 20 + the frame's number.
    func frames(_ u: URL) async -> [(t: Double, n: Int)] {
        let asset = AVURLAsset(url: u), track = try! await asset.loadTracks(withMediaType: .video)[0], r = try! AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); r.add(o); r.startReading(); var out: [(Double, Int)] = []
        while let s = o.copyNextSampleBuffer() { guard let b = CMSampleBufferGetImageBuffer(s) else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly)
            let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), h = CVPixelBufferGetHeight(b), w = CVPixelBufferGetWidth(b)
            out.append((CMSampleBufferGetPresentationTimeStamp(s).seconds, Int(p[row * (h / 8) + w / 8]) - 20)); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        return out
    }
    /// Loudness of one pitch in a tenth of a second.
    func tone(_ u: URL) async -> (Double, Double) -> Double {
        let raw = dir.appendingPathComponent(UUID().uuidString + ".raw"); _ = run("ffmpeg", ["-y", "-v", "error", "-i", u.path, "-ac", "1", "-ar", "16000", "-f", "s16le", raw.path])
        let d = try! Data(contentsOf: raw); let s = d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        return { hz, t in
            let from = Int((t - 0.05) * 16000); guard from >= 0, from + 1600 <= s.count else { return -1 }; var re = 0.0, im = 0.0
            for i in 0..<1600 { let v = Double(s[from + i]) / 32768, w = 2 * .pi * hz * Double(i) / 16000; re += v * cos(w); im += v * sin(w) }
            return 2 * (re * re + im * im).squareRoot() / 1600
        }
    }
    func length(_ u: URL) async -> Double { (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0 }

    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 1000, height: 900).background(Color.white))
    let w = ActiveWindow(contentRect: NSRect(x: -5000, y: 0, width: 1000, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([a])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func strip() -> NSRect { let s = all(view).first { $0 is SidewaysScroll.Catcher }!; return s.convert(s.bounds, to: nil) }
    func mouse(_ k: NSEvent.EventType, _ p: NSPoint) async { nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(0.04) }
    func drag(_ a: NSPoint, _ b: NSPoint) async { await mouse(.leftMouseDown, a); for i in 1...5 { let k = Double(i) / 5; await mouse(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }; await mouse(.leftMouseUp, b); await wait(0.15) }
    func picture(_ name: String) { let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + name)) }
    func click(_ p: NSPoint) async { await mouse(.leftMouseDown, p); await mouse(.leftMouseUp, p); await wait(0.15) }
    /// The point on the timeline at a played time, in the video row or on a band's line.
    func spot(_ p: Double, lane: Int? = nil) -> NSPoint {
        let i = t.selected!, r = strip(), top = EditTimeline.height(i) - EditTimeline.video
        return NSPoint(x: r.minX + r.width * (p - i.viewStart) / i.viewSpan, y: lane.map { r.maxY + top - Double($0) * EditTimeline.lane - 9 } ?? r.midY)
    }
    func key(_ c: UInt16, _ s: String, _ f: NSEvent.ModifierFlags = []) async { nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c)!, atStart: false); await wait(0.08) }
    func near(_ a: Double, _ b: Double, _ by: Double = 0.02) -> Bool { abs(a - b) < by }
    Task { @MainActor in
        while t.items.first.map({ $0.thumbnails.isEmpty }) ?? true { await wait(0.05) }; await wait(0.3); await click(NSPoint(x: 120, y: 200))
        let item = t.items[0], d = item.duration
        @MainActor func save() async -> [(t: Double, n: Int)] { t.saveClip(); while t.busy { await wait(0.03) }; guard let o = t.lastOutput else { return [] }; return await frames(o) }
        func jumps(_ f: [(t: Double, n: Int)]) -> [[Int]] { zip(f, f.dropFirst()).filter { $1.n - $0.n > 2 || $1.n < $0.n }.map { [$0.n, $1.n] } }
        @MainActor func clean() { item.drawings = []; item.extras = Extras(); item.markers = []; item.start = 0; item.end = d; t.selectedPiece = nil; t.lastCut = nil; t.razor = false }
        @MainActor func out(_ from: Double, _ to: Double, _ gap: Bool = false) { item.extras.removed.append(Cutout(from: from, to: to, gap: gap)); item.extras.tidyCuts() }
        // Keys
        t.seek(2); await key(40, "k", .command); check("⌘K cuts at the frame on screen", item.extras.cuts == [2] && t.selectedPiece == nil && !t.isPlaying, item.extras.cuts)
        t.seek(3); await key(40, "k", .command); check("after two cuts the piece between is selected", t.chosenPiece == VideoPiece(from: 2, to: 3, gap: false), t.selectedPiece as Any); await wait(0.1); picture("")
        await key(51, "\u{7f}"); check("Delete takes it out and closes the gap", item.extras.removed.map { [$0.from, $0.to] } == [[2, 3]] && !item.extras.removed[0].gap && item.extras.cuts.isEmpty && near(item.savedLength, d - 1) && t.selectedPiece == nil, item.extras)
        check("the timeline is shorter and the line sits at the cut", near(item.marks.length, d - 1) && near(t.playhead, 3, 0.001), t.playhead)
        var off: [Double] = []; for k in 0...200 { let p = item.marks.length * Double(k) / 200; if !near(item.marks.place(item.marks.source(p)), p, 1e-6) { off.append(p) } }; check("places go there and back", off.isEmpty, off)
        check("nowhere on the timeline is the part that's gone", (0...500).allSatisfy { let s = item.marks.source(item.marks.length * Double($0) / 500); return s < 2 || s >= 3 })
        await key(6, "z", .command); check("⌘Z brings it back, still cut", item.extras.removed.isEmpty && item.extras.cuts == [2, 3] && near(item.savedLength, d), item.extras)
        t.selectPiece(at: 2.5); await key(51, "\u{7f}", .option); check("Option-Delete leaves a gap", item.extras.removed.map(\.gap) == [true] && near(item.savedLength, d) && near(item.marks.length, d)); await wait(0.1); picture(".gap.png")
        t.selectPiece(at: 2.5); check("the gap can be selected", t.chosenPiece?.gap == true); t.seek(2.5); t.addMarker(); t.addFreeze(1); check("no marker or freeze on a gap", item.markers.isEmpty && item.extras.freezes.isEmpty); t.selectPiece(at: 2.5); await key(51, "\u{7f}"); check("and Delete closes it", item.extras.removed.map(\.gap) == [false] && near(item.savedLength, d - 1))
        // Razor tool
        clean(); await wait(0.2); await key(8, "c"); check("C picks the razor", t.razor); await click(spot(1.5)); check("a click on the timeline cuts there", item.extras.cuts.count == 1 && near(item.extras.cuts[0], 1.5, 0.05) && near(item.extras.cuts[0] * 30, (item.extras.cuts[0] * 30).rounded(), 0.001), item.extras.cuts)
        await click(spot(4)); check("a second click selects what's between", item.extras.cuts.count == 2 && t.chosenPiece.map { near($0.to, 4, 0.05) && near($0.from, 1.5, 0.05) } == true, t.selectedPiece as Any); await key(9, "v"); check("V puts it away", !t.razor)
        await key(8, "c"); await key(53, "\u{1b}"); check("so does Esc", !t.razor && t.selectedPiece == nil); await key(8, "c"); t.drawingTool = .arrow; check("a drawing tool too", !t.razor); t.drawingTool = nil
        await click(spot(5)); check("without it a click selects a piece", t.chosenPiece.map { near($0.from, 4, 0.05) && near($0.to, d) } == true && item.extras.cuts.count == 2, t.selectedPiece as Any)
        await key(51, "\u{7f}"); check("the back can go", near(item.savedLength, 4, 0.05)); await click(spot(0.5)); await key(117, "\u{f728}"); check("and the front", near(item.savedLength, 2.5, 0.05), item.savedLength)
        await click(spot(1)); await key(51, "\u{7f}"); check("but not all of it", near(item.savedLength, 2.5, 0.05), item.savedLength); let whole = item.extras.removed
        t.heal(at: whole[0].from > 0 ? whole[0].from : whole[0].to); check("a cut's menu brings a part back", item.extras.removed.count == whole.count - 1)
        clean(); t.cut(at: 2); let once = item.extras; t.cut(at: 2.01); check("no slivers", item.extras == once); t.cut(at: d); check("nor at the end", item.extras == once); t.drawingTool = nil
        t.seek(4); t.addDrawing(Drawing(kind: .box, x1: 0.3, y1: 0.3, x2: 0.6, y2: 0.6, start: 4, end: 6)); t.selectedPiece = nil; t.selectedDrawing = item.drawings[0].id; await key(51, "\u{7f}"); check("Delete still removes a selected drawing first", item.drawings.isEmpty && item.extras.removed.isEmpty)

        for (one, two) in [(1.0, 5.0), (5.0, 1.0)] {   // an older cut in between
            clean(); item.extras.cuts = [3]; t.cut(at: one); t.cut(at: two); check("cutting at \(one) and \(two) around an older cut selects nothing", item.extras.cuts == [1, 3, 5] && t.selectedPiece == nil, t.selectedPiece as Any)
            t.cut(at: two == 5 ? 4 : 2); check("the next cut still can", t.chosenPiece == (two == 5 ? VideoPiece(from: 4, to: 5, gap: false) : VideoPiece(from: 1, to: 2, gap: false)), t.selectedPiece as Any)
        }

        // Saved files, frame by frame
        clean(); let hum = { () async -> Double in _ = await save(); return await tone(t.lastOutput!)(440, 1) }, loud = await hum()
        out(2, 3); var f = await save(); check("saved without it, no frame too many or few", f.count == 150 && jumps(f) == [[59, 90]] && f.first?.n == 0 && f.last?.n == 179, (f.count, jumps(f))); check("as long as it says", await near(length(t.lastOutput!), item.savedLength, 0.05), await length(t.lastOutput!))
        var s = await tone(t.lastOutput!); check("and the sound goes on", s(440, 1.5) > loud * 0.8 && s(440, 2.5) > loud * 0.8, [1.5, 2.5].map { s(440, $0) })
        t.compress(); while t.busy { await wait(0.03) }; f = await frames(t.lastOutput!); check("Compress MP4 too", abs(f.count - 150) < 3 && jumps(f).contains { abs($0[0] - 59) < 5 && abs($0[1] - 90) < 5 }, (f.count, jumps(f)))
        t.saveMP3(); while t.busy { await wait(0.03) }; check("MP3 too", await near(length(t.lastOutput!), d - 1, 0.1), (t.status, await length(t.lastOutput!)))
        out(0, 1); out(5, d); f = await save(); check("front, middle and back at once", f.count == 90 && jumps(f) == [[59, 90]] && f.first?.n == 30 && f.last?.n == 149, (f.count, jumps(f), f.first as Any, f.last as Any))
        item.start = 1.5; item.end = 4; f = await save(); check("with the clip trimmed as well", f.count == 45 && jumps(f) == [[59, 90]] && f.first?.n == 45 && f.last?.n == 119, (f.count, jumps(f)))
        item.start = 2.5; f = await save(); check("trimmed to start inside it", f.count == 30 && f.first?.n == 90, (f.count, f.first as Any))
        clean(); out(2, 3, true); f = await save(); let black = f.filter { $0.n < 0 }; check("a gap is black, for exactly its time", f.count == 180 && black.count == 30 && near(black[0].t, 2) && f.last?.n == 179, (f.count, black.count)); s = await tone(t.lastOutput!); check("and silent", s(440, 1.5) > loud * 0.8 && s(440, 2.5) < loud * 0.02 && s(440, 3.5) > loud * 0.8, [1.5, 2.5, 3.5].map { s(440, $0) })
        // With freezes, drawings, markers
        clean(); out(1, 2); item.extras.freezes = [Freeze(at: 1.5, seconds: 2), Freeze(at: 3, seconds: 1), Freeze(at: 2, seconds: 0.5)].sorted { $0.at < $1.at }; f = await save()
        check("freezes stay with their frames, and one that was cut out is gone", f.filter { $0.n == 90 }.count == 31 && f.filter { $0.n == 60 }.count == 16 && !f.contains { $0.n == 45 } && near(item.savedLength, d - 1 + 1.5) && abs(f.count - 195) < 2, (f.count, f.filter { $0.n == 90 }.count, f.filter { $0.n == 60 }.count, item.savedLength))
        s = await tone(t.lastOutput!); check("sound stops and starts with the freezes", s(440, 0.8) > loud * 0.8 && s(440, 1.25) < loud * 0.02 && s(440, 2) > loud * 0.8 && s(440, 3) < loud * 0.02 && s(440, 6.3) > loud * 0.8, [0.8, 1.25, 2, 3, 6.3].map { s(440, $0) })
        off = []; for k in 0...400 { let p = item.marks.length * Double(k) / 400, back = item.marks.place(item.marks.source(p)); if back > p + 1e-6 || p - back > 2 + 1e-6 { off.append(p) } }; check("places work with freezes too", off.isEmpty && near(item.marks.length, item.savedLength, 1e-6), off)
        clean(); item.extras.still = true; out(2, 3); item.drawings = [Drawing(kind: .box, x1: 0.05, y1: 0.05, x2: 0.3, y2: 0.3, start: 3.5, end: 4.5, color: .red), Drawing(kind: .arrow, x1: 0.1, y1: 0.1, x2: 0.3, y2: 0.3, start: 2.2, end: 2.8)]
        check("a drawing on it is out of sight", item.liveDrawings.count == 1 && Band.all(item.marks).filter { $0.id == item.drawings[1].id }.isEmpty); _ = await save()
        @MainActor func red(_ at: Double) async -> Bool { let g = AVAssetImageGenerator(asset: AVURLAsset(url: t.lastOutput!)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; let i = NSBitmapImageRep(cgImage: try! await g.image(at: CMTime(seconds: at, preferredTimescale: 60000)).image); return (20..<220).contains { x in let c = i.colorAt(x: x, y: 60)!; return c.redComponent > c.blueComponent + 0.3 } }
        var seen: [Bool] = []; for p in [1.9, 2.1, 2.45, 2.55, 3.45, 3.55] { seen.append(await red(p)) }; check("drawings move up with their frames", seen == [false, false, false, true, true, false], seen)
        item.markers = [1, 2.5, 4]; check("so do markers and chapters", item.liveMarkers == [1, 4] && item.splitRanges.count == 3); let c = Chapters.list([(0, item.savedLength, "a", item.liveMarkers.map { ($0 + item.extras.added(from: 0, to: $0), "") })]); check("chapter times", c.map(\.start) == [0, 1, 3], c.map(\.start))
        t.splitAtMarkers(); while t.busy { await wait(0.03) }; var parts: [Int] = []; for o in t.lastOutputs { parts.append(await frames(o).count) }; check("Split at markers", parts.sorted() == [30, 60, 60], parts)
        for (marks, a, b, gap, count) in [([2.0, 4.0], 2.05, 4.0, false, 2), ([2, 4], 2, 3.95, false, 2), ([0.5, 4], 0.05, 0.5, false, 2), ([2, 5.5], 5.5, 5.95, false, 2), ([2, 4], 2, 4, true, 2), ([2, 4], 2.5, 3.5, false, 3)] {   // little or nothing left between two markers
            clean(); item.extras.still = true; item.markers = marks; out(a, b, gap); let all = await save().map(\.n); t.splitAtMarkers(); while t.busy { await wait(0.03) }
            var joined: [Int] = []; for o in t.lastOutputs { joined += await frames(o).map(\.n) }
            check("split at \(marks) without \(a) to \(b) keeps every frame", t.lastOutputs.count == count && joined.count == all.count && zip(joined, all).allSatisfy { abs($0 - $1) < 2 }, (t.lastOutputs.count, joined.count, all.count))
        }
        clean(); out(2, 3)
        t.sampling.fps = 2; check("frames to export skip it", t.frameTimes(item) == [0, 0.5, 1, 1.5, 3, 3.5, 4, 4.5, 5, 5.5], t.frameTimes(item)); t.exportFrames(); while t.busy { await wait(0.03) }; check("and that many are saved", (try? FileManager.default.contentsOfDirectory(atPath: t.lastOutput!.path).count) == 10)
        check("contact sheet pictures skip it", item.extras.spread(20, from: 0, to: d).allSatisfy { $0 < 2 || $0 >= 3 })
        // Playing
        clean(); out(2, 3); t.seek(2.5); check("the line can't be put on it", near(t.playhead, 3, 0.001), t.playhead); t.seek(3); await wait(0.3); t.step(-1); check("stepping back goes over it", t.playhead < 2 && t.playhead > 1.9, t.playhead); await wait(0.2); t.step(1); check("and forward", near(t.playhead, 3, 0.04), t.playhead); await wait(0.2); t.step(-10); check("ten at a time too", near(t.playhead, 5 / 3, 0.02), t.playhead); await wait(0.2); t.step(10); check("both ways", near(t.playhead, 3, 0.02), t.playhead)
        t.seek(1.5); await wait(0.3); var spots: [Double] = []; let began = Date(); t.togglePlay(); while Date().timeIntervalSince(began) < 1.6 { spots.append(t.player.currentTime().seconds); await wait(0.01) }; t.stopPlayback()
        check("playing jumps over it", spots.filter { $0 > 2.08 && $0 < 2.99 }.isEmpty && (spots.last ?? 0) > 3.4, (spots.filter { $0 > 2 && $0 < 3 }, spots.last as Any))
        t.seek(3.3); await wait(0.3); t.shuttle(-1); spots = []; let back = Date(); while Date().timeIntervalSince(back) < 2 { spots.append(t.player.currentTime().seconds); await wait(0.01) }; t.stopPlayback(); check("backward as well", spots.filter { $0 > 2.05 && $0 < 2.9 }.count < 3 && (spots.min() ?? 9) < 1.9, (spots.filter { $0 > 2.05 && $0 < 2.9 }, spots.min() as Any))
        clean(); out(5, d); t.seek(4.6); await wait(0.3); t.togglePlay(); await wait(1.2); check("with the back gone it stops there", !t.isPlaying && t.playhead <= 5.01, t.playhead); t.togglePlay(); await wait(0.3); check("and starts over", t.playhead < 1 && t.isPlaying, t.playhead); t.stopPlayback()
        clean(); out(0, 1); t.seek(0); check("with the front gone it starts after it", near(t.playhead, 1, 0.001), t.playhead)
        clean(); out(2, 3, true); t.seek(1.7); await wait(0.3); t.togglePlay(); await wait(0.8); check("a gap plays silent", t.playhead > 2 && t.playhead < 3 && t.player.volume == 0, (t.playhead, t.player.volume)); await wait(0.9); check("and the sound comes back", t.playhead > 3 && t.player.volume == 1, (t.playhead, t.player.volume)); t.stopPlayback()
        // Projects
        out(4, 4.5); item.extras.cuts = [1]; let file = dir.appendingPathComponent("P.videoboss"); try! t.save(to: file); let m = TrimModel(); try! await m.openProject(at: file); check("projects keep it", m.items[0].extras.cuts == [1] && m.items[0].extras.removed.map { [$0.from, $0.to, $0.gap ? 1 : 0] } == [[2, 3, 1], [4, 4.5, 0]], m.items[0].extras)
        var e = Extras(); e.removed = [Cutout(from: 3, to: 4, gap: false), Cutout(from: 1, to: 2, gap: false), Cutout(from: 2, to: 3.5, gap: false), Cutout(from: 9, to: 8, gap: true)]; e.cuts = [2, 5, 5, -1]; e.tidyCuts(); check("overlaps are joined", e.removed.map { [$0.from, $0.to] } == [[1, 4]] && e.cuts == [5], e)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
