import SwiftUI
import AppKit
import AVKit
import AVFoundation

/// Draws with real mouse events, then saves every kind of file and compares its frames with what the painter says should be there.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0)
    let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.set(300.0, forKey: "videoHeight"); UserDefaults.standard.removeObject(forKey: "drawFreeze")
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), dir = first.deletingLastPathComponent().appendingPathComponent("gray"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func make(_ name: String, _ size: String) -> URL {
        let u = dir.appendingPathComponent(name), p = Process(); p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        p.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "color=gray:size=\(size):rate=30000/1001:duration=8", "-f", "lavfi", "-i", "sine=duration=8", "-pix_fmt", "yuv420p", "-preset", "ultrafast", u.path]
        try! p.run(); p.waitUntilExit(); return u
    }
    let wide = make("wide.mp4", "640x360"), hd = make("hd.mp4", "1280x720"), tall = make("tall.mp4", "360x640")
    var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func pixels(_ i: CGImage) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: i.width * i.height * 4)
        CGContext(data: &b, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return b
    }
    /// Share of pixels that are clearly wrong, and the share the drawings should cover.
    func compare(_ got: CGImage, _ d: [Drawing], _ t: Double, _ picture: CGRect? = nil) -> (wrong: Double, drawn: Double) {
        let w = got.width, h = got.height, ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let r = picture ?? CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)); ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)); ctx.fill(r); let plain = pixels(ctx.makeImage()!)
        ctx.clip(to: r); ctx.translateBy(x: r.minX, y: r.minY); for x in d where x.shows(at: t) { DrawingPainter.paint(x, size: r.size, in: ctx) }
        let want = pixels(ctx.makeImage()!), a = pixels(got); var wrong = 0, drawn = 0
        for p in stride(from: 0, to: a.count, by: 4) {
            if (0..<3).contains(where: { abs(Int(a[p + $0]) - Int(want[p + $0])) > 75 }) { wrong += 1 }
            if (0..<3).contains(where: { abs(Int(plain[p + $0]) - Int(want[p + $0])) > 75 }) { drawn += 1 }
        }
        return (Double(wrong) / Double(w * h), Double(drawn) / Double(w * h))
    }
    func frame(_ u: URL, _ t: Double) async -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try! await g.image(at: CMTime(seconds: t, preferredTimescale: 60000)).image
    }
    /// `offset`: what to add to a time in the saved file to get the source time.
    func video(_ name: String, _ u: URL, _ d: [Drawing], _ times: [Double], offset: Double = 0, picture: CGRect? = nil) async {
        var worst = 0.0, drawn: [Double] = []
        for t in times { let c = compare(await frame(u, t), d, t + offset, picture); worst = max(worst, c.wrong / max(c.drawn, 0.002)); drawn.append((c.drawn * 1000).rounded() / 10) }
        check(name, worst < 0.3 && drawn.contains { $0 > 0.5 } && drawn.contains(0), "wrong vs drawn \((worst * 100).rounded())%, drawn % at each time \(drawn)")
    }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    let app = AppState(), log = SessionLog(); app.tab = 2
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 1100).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 1100), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([wide])
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func mouse(_ k: NSEvent.EventType, _ x: Double, _ y: Double) async {
        let c = all(view).first { $0 is DrawingCanvas.Canvas } as! DrawingCanvas.Canvas, r = c.picture
        let p = c.convert(NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height), to: nil)
        nsapp.postEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(0.03)
    }
    func drag(_ a: (Double, Double), _ b: (Double, Double)) async {
        await mouse(.leftMouseDown, a.0, a.1); for i in 1...4 { let k = Double(i) / 4; await mouse(.leftMouseDragged, a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k) }; await mouse(.leftMouseUp, b.0, b.1); await wait(0.1)
    }
    func key(_ code: UInt16, _ c: String, _ m: NSEvent.ModifierFlags = []) async {
        nsapp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false); await wait(0.1)
    }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }

    let old = Set(try! FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))
    Task { @MainActor in
        while (t.items.first?.duration ?? 0) == 0 { await wait(0.05) }; await wait(1.5)
        let item = t.items[0]; t.seek(2); await wait(0.2)
        t.drawingTool = .arrow; await wait(0.1); await drag((0.2, 0.2), (0.5, 0.6))
        let arrow = item.drawings.first; check("dragging draws an arrow", arrow.map { $0.kind == .arrow && near($0.x1, 0.2) && near($0.y1, 0.2) && near($0.x2, 0.5) && near($0.y2, 0.6) && near($0.start, 2) && $0.isHeld } ?? false, arrow as Any)
        guard !item.drawings.isEmpty else { print("canvas", (all(view).first { $0 is DrawingCanvas.Canvas } as? DrawingCanvas.Canvas).map { ($0.frame, $0.picture, $0.convert($0.bounds, to: nil)) } as Any, t.playhead); exit(1) }
        @MainActor func holds() -> [[Double]] { item.extras.freezes.map { [($0.at * 10).rounded() / 10, $0.seconds] } }
        check("it freezes that frame for three seconds", holds() == [[2, 3]] && near(item.savedLength, 11), holds())
        await key(6, "z", .command); check("one undo takes the arrow and its freeze", item.drawings.isEmpty && holds().isEmpty); t.drawingTool = .arrow; await wait(0.1); await drag((0.2, 0.2), (0.5, 0.6))
        t.change { $0.freezes[0].seconds = 5 }
        t.drawingTool = .circle; await mouse(.leftMouseDown, 0.8, 0.8); await mouse(.leftMouseUp, 0.8, 0.8); check("a click alone draws nothing", item.drawings.count == 1)
        t.pen.hex = Drawing.Ink.blue.hex; await drag((0.6, 0.1), (0.8, 0.4)); check("circle", item.drawings.count == 2 && item.drawings[1].kind == .circle && item.drawings[1].color == .blue)
        check("a second drawing keeps the length that was set", holds() == [[2, 5]], holds())
        t.drawingTool = nil; await drag((0.7, 0.25), (0.75, 0.35)); check("dragging one moves it", near(item.drawings[1].x1, 0.65) && near(item.drawings[1].y2, 0.5), item.drawings[1])
        await drag((0.85, 0.5), (0.95, 0.6)); check("its corner reshapes it", near(item.drawings[1].x2, 0.95) && near(item.drawings[1].x1, 0.65), item.drawings[1])
        await key(6, "z", .command); check("undo puts it back", near(item.drawings[1].x2, 0.85), item.drawings[1]); await key(51, "\u{7f}"); check("Delete removes the selected one", item.drawings.count == 1); await key(6, "z", .command); check("undo brings it back", item.drawings.count == 2)
        t.drawingTool = .text; await mouse(.leftMouseDown, 0.3, 0.85); await mouse(.leftMouseUp, 0.3, 0.85); await wait(0.4)
        check("clicking places text, ready to type", item.drawings.last?.kind == .text && t.drawingTool == nil && w.firstResponder is NSText, w.firstResponder as Any)
        for c in "jm" { await key(0, String(c)) }; await wait(0.2); check("typing goes into the words, not the editing keys", item.drawings.last?.text == "jm" || item.drawings.last?.text == "Textjm", item.drawings.last?.text ?? "")
        check("no marker was added by typing", item.markers.isEmpty); w.makeFirstResponder(nil); UserDefaults.standard.set(false, forKey: "panelShown"); await wait(0.2)   // it opened for the words
        item.drawings[2].text = "Help side\nrotates 🏀"; await wait(0.3)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))

        t.seek(6); await wait(0.2); t.drawingTool = .arrow; await wait(0.1); await drag((0.1, 0.1), (0.3, 0.3)); let late = item.drawings.last!.id
        check("another frame gets its own", holds() == [[2, 5], [6, 3]], holds()); t.changeDrawing(late) { $0.start = 6.5 }; check("the freeze moves with its drawing", holds() == [[2, 5], [6.5, 3]], holds())
        _ = t.removeDrawing(late); check("and goes with it", holds() == [[2, 5]], holds()); _ = t.removeDrawing(item.drawings[1].id); check("but stays while another drawing needs it", holds() == [[2, 5]]); _ = t.undoDrawing()
        TrimModel.drawFreeze = 0; t.seek(7); await wait(0.2); await drag((0.1, 0.1), (0.3, 0.3)); check("it can be switched off", item.drawings.count == 4 && holds() == [[2, 5]], holds()); _ = t.undoDrawing(); UserDefaults.standard.removeObject(forKey: "drawFreeze")
        // Drawings go when their freeze does
        check("every drawing ends with the freeze", item.drawings.allSatisfy { $0.isHeld }, item.drawings.map { $0.end - $0.start })
        t.moveFreeze(item.extras.freezes[0].id, to: 3); check("moving the freeze takes them along", holds() == [[3, 5]] && item.drawings.allSatisfy { near($0.start, 3) && $0.isHeld }, holds()); _ = t.undoDrawing(); check("and undo brings them back", holds() == [[2, 5]] && item.drawings.allSatisfy { near($0.start, 2) })
        t.change { $0.freezes = [] }; check("without a freeze they show for three seconds", item.drawings.allSatisfy { near($0.end - $0.start, 3) }); t.seek(2); t.addFreeze(3); check("adding one holds them again", item.drawings.allSatisfy { $0.isHeld } && holds() == [[2, 3]])
        item.extras.still = true   // whole from the first frame to the last; animation_checks covers the rest
        t.saveClip(); while t.busy { await wait(0.05) }; var there: [Double] = []; for s in [1.9, 2.05, 3.5, 4.95, 5.1, 6] { let got = await frame(t.lastOutput!, s); let c = compare(got, item.drawings, 2); there.append(c.drawn > 0.01 && c.wrong < c.drawn / 2 ? 1 : 0) }
        check("in the saved file they leave as the video moves on", there == [0, 1, 1, 1, 0, 0], there)
        t.exportCopy(); while t.busy { await wait(0.05) }; there = []; for s in [1.9, 2.1, 4.9, 5.15] { let got = await frame(t.lastOutput!, s); let c = compare(got, item.drawings, 2); there.append(c.wrong < c.drawn / 2 ? 1 : 0) }; check("in Export too", there == [0, 1, 1, 0], there)
        // In the window, also when the click lands while it plays
        let had = item.drawings.count; t.seek(1.5); await wait(0.3); t.togglePlay(); while t.frozen == nil { await wait(0.02) }; let up = item.drawings.filter { $0.shows(at: t.playhead) }.count; while t.frozen != nil { await wait(0.02) }; await wait(0.2)
        check("playing shows them during the freeze only", up == had && item.drawings.allSatisfy { !$0.shows(at: t.playhead) } && t.isPlaying, (up, t.playhead))
        while t.playhead < 3.5 { await wait(0.02) }; all(view).first { $0 is DrawingCanvas.Canvas }?.enclosingScrollView?.documentView?.scroll(.zero); await wait(0.1)   // compressing scrolled to the progress bar
        t.drawingTool = .arrow; await drag((0.1, 0.1), (0.3, 0.3)); await wait(0.4)
        check("one drawn while it plays stays on its frame", item.drawings.count == had + 1 && !t.isPlaying && item.drawings.last!.shows(at: t.playhead) && item.drawings.last!.isHeld, (item.drawings.last!.start, t.playhead)); _ = t.undoDrawing()
        t.drawingTool = nil; item.extras.freezes = []; for i in item.drawings.indices { item.drawings[i].end = 5 }; t.seek(2); await wait(0.2)   // the saved files below are compared without freezes

        // Every kind of saved file, with times on and around the edges. None covers the lower right, so a flip would show.
        @MainActor func idle() async { while t.busy { await wait(0.05) } }
        var d = [Drawing(kind: .arrow, x1: 0.1, y1: 0.1, x2: 0.45, y2: 0.55, start: 2, end: 4, color: .red, size: .large), Drawing(kind: .box, x1: 0.55, y1: 0.08, x2: 0.9, y2: 0.4, start: 2, end: 4, color: .yellow, size: .medium),
                 Drawing(kind: .circle, x1: 0.08, y1: 0.6, x2: 0.3, y2: 0.9, start: 2, end: 4, color: .green, size: .small), Drawing(kind: .text, x1: 0.68, y1: 0.55, x2: 0.68, y2: 0.55, start: 2, end: 4, color: .white, size: .medium, text: "Help side")]
        d[0].hex = "#C81E96"; d[0].custom = 22; d[0].angle = -12; d[1].angle = 25; d[2].angle = 60; d[2].custom = 9; d[3].custom = 90; d[3].angle = -20   // set in the panel
        item.drawings = d; item.start = 1; item.end = 6; let times = [0.9, 1.1, 2.5, 2.9, 3.1]
        t.saveClip(); await idle(); await video("Save clip", t.lastOutput!, d, times, offset: 1)
        let fps = try! await AVURLAsset(url: t.lastOutput!).loadTracks(withMediaType: .video)[0].load(.nominalFrameRate); check("keeps its frame rate", abs(fps - 29.97) < 0.02, fps)
        t.exportCopy(); await idle(); await video("Export", t.lastOutput!, d, times, offset: 1)
        item.markers = [3]; t.splitAtMarkers(); await idle(); let parts = t.lastOutputs
        check("split makes two", parts.count == 2); await video("Split, first part", parts[0], d, [0.5, 1.5], offset: 1); await video("Split, second part", parts[1], d, [0.5, 1.5], offset: 3); item.markers = []
        t.seek(3); await wait(0.2); t.saveFrame(); await idle()
        var c = compare(NSImage(contentsOf: t.lastOutput!)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, d, 3); check("Save frame", c.wrong < c.drawn * 0.1 && c.drawn > 0.005, c)
        t.sampling.fps = 1; t.exportFrames(); await idle()
        let stills = try! FileManager.default.contentsOfDirectory(at: t.lastOutput!, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }; var right = stills.count == 5
        for (i, s) in stills.enumerated() { c = compare(NSImage(contentsOf: s)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, d, 1 + Double(i)); right = right && c.wrong < 0.003 }; check("Export frames", right, stills.count)
        t.rotate(1); await wait(0.3); d = item.drawings; check("rotating carries drawings along", near(d[0].x1, 0.9) && near(d[0].y1, 0.1), d[0])
        t.saveClip(); await idle(); await video("rotated Save clip", t.lastOutput!, d, times, offset: 1); t.exportCopy(); await idle(); await video("rotated Export", t.lastOutput!, d, times, offset: 1); t.rotate(-1); d = item.drawings
        check("rotating back returns them", near(d[0].x1, 0.1) && near(d[0].y1, 0.1))
        // Second clip is a tall video inside a wide frame: its drawings belong on its own picture, not the black bars.
        try! await t.replaceTimeline([Segment(url: hd, start: 1, end: 3, drawings: d), Segment(url: tall, start: 1, end: 5, drawings: d)]); t.combine(); await idle()
        await video("Combine, first clip", t.lastOutput!, d, [0.5, 1.5], offset: 1); await video("Combine, a tall second clip", t.lastOutput!, d, [2.5, 3.5, 4.5, 5.5], offset: -1, picture: CGRect(x: 437, y: 0, width: 405, height: 720))
        let seen = NSBitmapImageRep(cgImage: await frame(t.lastOutput!, 3.5)); try! seen.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + ".tall.png"))
        let left = try! FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("VideoBossDrawings-\(ProcessInfo.processInfo.processIdentifier)-") && !old.contains($0)   /* suites share this folder */ }; check("no working files left behind", left.isEmpty, left)
        let file = dir.appendingPathComponent("P.videoboss"); try! t.save(to: file); let m = TrimModel(); try! await m.openProject(at: file)
        @MainActor func bare(_ x: [Drawing]) -> [Drawing] { x.map { var y = $0; y.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!; return y } }
        check("projects keep drawings", m.items.map { bare($0.drawings) } == [bare(d), bare(d)] && !m.hasUnsavedWork); m.items[0].drawings.removeLast(); check("removing one is a change", m.hasUnsavedWork)
        UserDefaults.standard.removeObject(forKey: "videoHeight"); print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
