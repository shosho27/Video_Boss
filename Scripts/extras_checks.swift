import SwiftUI
import AppKit
import AVKit
import AVFoundation
import PDFKit

/// Freezes, voiceovers, captions, GIF, MP3 and contact sheets, measured in the saved files. In the test video each frame's
/// brightness is its number, and the video hums at 440 Hz while the voiceover hums at 1000 Hz.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    UserDefaults.standard.removeObject(forKey: "videoHeight")
    let dir = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("extras"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func run(_ tool: String, _ args: [String]) -> String {
        let p = Process(), e = Pipe(); p.executableURL = tool.hasPrefix("/") ? URL(fileURLWithPath: tool) : Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(tool)"); p.arguments = args; p.standardError = e
        try! p.run(); let d = e.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
    }
    let a = dir.appendingPathComponent("a.mp4"), voice = dir.appendingPathComponent("voice.m4a"), talk = dir.appendingPathComponent("talk.mp4"), quietOne = dir.appendingPathComponent("quiet.mp4")
    _ = run("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "nullsrc=s=640x360:r=30:d=6,geq=lum='20+N':cb=128:cr=128", "-f", "lavfi", "-i", "sine=frequency=440:duration=6", "-pix_fmt", "yuv420p", "-crf", "10", "-c:a", "aac", "-b:a", "192k", a.path])
    _ = run("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=1000:duration=2", "-c:a", "aac", voice.path])
    _ = run("ffmpeg", ["-y", "-v", "error", "-i", a.path, "-an", "-c", "copy", quietOne.path])
    _ = run("/usr/bin/say", ["-o", dir.appendingPathComponent("s.aiff").path, "The quick brown fox jumps over the lazy dog."])
    _ = run("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "color=gray:size=320x180:rate=30:duration=7", "-itsoffset", "2", "-i", dir.appendingPathComponent("s.aiff").path, "-pix_fmt", "yuv420p", "-af", "aresample=async=1:first_pts=0", talk.path])
    var bad = 0; func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func image(_ u: URL, _ t: Double) async -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try! await g.image(at: CMTime(seconds: t, preferredTimescale: 60000)).image
    }
    /// Raw brightness at a spot, straight from the decoder, so 20 + the frame's number.
    func frames(_ u: URL) async -> [(t: Double, n: Int)] {
        let asset = AVURLAsset(url: u), track = try! await asset.loadTracks(withMediaType: .video)[0], r = try! AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); r.add(o); r.startReading(); var out: [(Double, Int)] = []
        while let s = o.copyNextSampleBuffer() { guard let b = CMSampleBufferGetImageBuffer(s) else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly)
            let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), h = CVPixelBufferGetHeight(b), w = CVPixelBufferGetWidth(b)
            out.append((CMSampleBufferGetPresentationTimeStamp(s).seconds, Int(p[row * (h / 8) + w / 8]) - 20)); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        return out
    }
    func near(_ f: [(t: Double, n: Int)], _ t: Double) -> Int { f.last { $0.t <= t + 0.001 }?.n ?? -99 }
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
    let view = NSHostingView(rootView: ContentView().environmentObject(log).environmentObject(app).frame(width: 820, height: 1500).background(Color.white))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 820, height: 1500), styleMask: [.titled], backing: .buffered, defer: false); w.appearance = NSAppearance(named: .aqua); w.contentView = view; w.orderBack(nil)
    let t = app.trim; t.player.isMuted = true; t.add([a])
    Task { @MainActor in
        while (t.items.first?.duration ?? 0) == 0 || t.items[0].thumbnails.isEmpty { await wait(0.05) }
        @MainActor func idle() async { while t.busy { await wait(0.05) } }
        let item = t.items[0]; item.start = 1; item.end = 5
        t.saveClip(); await idle(); let hum = await tone(t.lastOutput!)(440, 1)
        // A freeze of frame 90, chosen partway through that frame
        t.seek(3.02); t.addFreeze(2); check("the clip gets longer", abs(item.savedLength - 6) < 0.01); t.saveClip(); await idle()
        var f = await frames(t.lastOutput!); let held = f.filter { $0.n == 90 }.count
        check("freezes on the right frame and carries on", abs(near(f, 1.9) - 87) < 2 && near(f, 2.2) == 90 && near(f, 3.9) == 90 && abs(near(f, 4.5) - 104) < 2, [1.9, 2.2, 3.9, 4.5].map { near(f, $0) })
        check("no other frame gets into the freeze", (60...63).contains(held) && zip(f, f.dropFirst()).allSatisfy { $1.n >= $0.n && $1.n - $0.n < 3 }, held); check("length", await abs(length(t.lastOutput!) - 6) < 0.06, await length(t.lastOutput!))
        var s = await tone(t.lastOutput!); check("silent while frozen", s(440, 1) > hum * 0.8 && s(440, 3) < hum * 0.01 && s(440, 5) > hum * 0.8, [1, 3, 5].map { s(440, $0) })
        t.change { $0.freezes.append(Freeze(at: 1, seconds: 0.5)); $0.freezes.append(Freeze(at: 4.99, seconds: 1)) }; t.saveClip(); await idle(); f = await frames(t.lastOutput!)
        check("freezes at the very start and end", await abs(length(t.lastOutput!) - 7.5) < 0.08 && near(f, 0.4) == 30 && near(f, 7.4) == 149, (await length(t.lastOutput!), near(f, 0.4), near(f, 7.4))); _ = t.undoDrawing(); check("undo takes them away", item.extras.freezes.count == 1)

        // Voiceover from 2.5 s, so it plays from 1.5 s in the clip, through the freeze, to 3.5 s
        t.addVoice(voice, length: try! await TrimModel.soundLength(voice), at: 2.5, to: item); t.saveClip(); await idle(); s = await tone(t.lastOutput!); let spoke = s(1000, 1.8)
        check("voiceover plays when it should, through the freeze", s(1000, 1.3) < spoke * 0.02 && s(1000, 3) > spoke * 0.8 && s(1000, 3.3) > spoke * 0.8 && s(1000, 3.8) < spoke * 0.02 && spoke > 0.02, [1.3, 1.8, 3, 3.3, 3.8].map { s(1000, $0) })
        check("the video gets quieter under it", abs(s(440, 1.75) / hum - 0.2) < 0.04 && s(440, 1) > hum * 0.8 && s(440, 5) > hum * 0.8, [1, 1.75, 5].map { s(440, $0) / hum })
        let before = t.lastOutput!
        t.compress(); await idle(); s = await tone(t.lastOutput!); f = await frames(t.lastOutput!); check("Compress MP4 keeps both", near(f, 3) == 90 && s(1000, 3) > spoke * 0.4 && s(440, 3) < hum * 0.02, (near(f, 3), s(1000, 3))); check("and its length", await abs(length(t.lastOutput!) - 6) < 0.1)
        t.change { $0.sound = .mute }; t.saveMP3(); await idle(); s = await tone(t.lastOutput!); check("MP3, with the video muted under the voice", t.lastOutput!.pathExtension == "mp3" && s(440, 1.75) < hum * 0.01 && s(440, 1) > hum * 0.7 && s(1000, 3) > spoke * 0.7, t.status); check("MP3 length", await abs(length(t.lastOutput!) - 6) < 0.1, await length(t.lastOutput!))
        t.change { $0.sound = .keep }; item.start = 3.5; t.saveClip(); await idle(); s = await tone(t.lastOutput!); check("a voice that finished before the clip stays out", s(1000, 0.3) < spoke * 0.02 && s(440, 0.3) > hum * 0.8)
        item.start = 2.8; t.saveClip(); await idle(); s = await tone(t.lastOutput!); check("a clip that starts mid-sentence keeps the rest", s(1000, 0.1) > spoke * 0.7 && s(1000, 1.5) > spoke * 0.7 && s(1000, 1.95) < spoke * 0.05, [0.1, 1.5, 1.95].map { s(1000, $0) }); item.start = 1
        // Drawings, captions, chapters and the turn all move with the freeze
        item.drawings = [Drawing(kind: .box, x1: 0.3, y1: 0.3, x2: 0.7, y2: 0.7, start: 3.02, end: 3.2, color: .yellow, size: .large)]
        item.extras.captions = [Caption(start: 3.5, end: 4.5, text: "Watch the weak side")]; item.setMarkers([.init(time: 4, color: nil, note: "After")]); item.extras.sound = .lower
        func yellow(_ i: CGImage) -> Int { let b = NSBitmapImageRep(cgImage: i); var n = 0; for y in stride(from: 0, to: i.height, by: 2) { for x in stride(from: 0, to: i.width, by: 2) { let c = b.colorAt(x: x, y: y)!; if c.redComponent > 0.7 && c.greenComponent > 0.6 && c.blueComponent < 0.4 { n += 1 } } }; return n }
        func white(_ i: CGImage) -> Int { let b = NSBitmapImageRep(cgImage: i); var n = 0; for y in stride(from: i.height * 3 / 4, to: i.height, by: 1) { for x in stride(from: 0, to: i.width, by: 1) { if b.colorAt(x: x, y: y)!.brightnessComponent < 0.25 { n += 1 } } }; return n }
        t.saveClip(); await idle(); var box: [Int] = [], words: [Int] = []; for x in [1.9, 2.1, 3.9, 4.1, 4.4] { box.append(yellow(await image(t.lastOutput!, x))) }; for x in [4.3, 4.6, 5.4, 5.6] { words.append(white(await image(t.lastOutput!, x))) }
        check("a drawing shows through the freeze", box[0] == 0 && box[1] > 100 && box[2] > 100 && box[3] > 100 && box[4] == 0, box); check("the caption shows at its words", words[0] < 20 && words[1] > 500 && words[2] > 500 && words[3] < 20, words)
        let ch = try! await AVURLAsset(url: t.lastOutput!).loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["en"]).map { ($0.timeRange.start.seconds * 10).rounded() / 10 }; check("chapters move too", ch == [0, 5], ch)
        try! NSBitmapImageRep(cgImage: await image(t.lastOutput!, 5)).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + ".caption.png"))
        t.splitAtMarkers(); await idle(); let parts = t.lastOutputs; let (one, two) = (await length(parts[0]), await length(parts.last!)); check("split parts", parts.count == 2 && abs(one - 5) < 0.06 && abs(two - 1) < 0.06, (one, two))
        t.rotate(1); t.saveClip(); await idle(); let turned = await image(t.lastOutput!, 3); check("rotated, still frozen and drawn", turned.width == 360 && yellow(turned) > 100); t.rotate(-1)
        t.saveGIF(); await idle(); let gif = run("ffmpeg", ["-i", t.lastOutput!.path]); check("GIF", t.lastOutput!.pathExtension == "gif" && gif.contains("480x270") && gif.contains("Duration: 00:00:06.0"), t.status)
        let src = CGImageSourceCreateWithURL(t.lastOutput! as CFURL, nil)!, props = CGImageSourceCopyProperties(src, nil) as! [String: Any], n = CGImageSourceGetCount(src); check("it loops, and shows the drawing", ((props["{GIF}"] as? [String: Any])?["LoopCount"] as? Int) == 0 && yellow(CGImageSourceCreateImageAtIndex(src, n / 2, nil)!) > 50, n)
        t.saveContactSheet(); await idle(); var pdf = PDFDocument(url: t.lastOutput!)!; check("contact sheet of 12", pdf.pageCount == 1 && pdf.string!.contains("a.mp4") && pdf.string!.contains("0:01.1"), pdf.string!.prefix(60))
        let sheet = pdf.page(at: 0)!.thumbnail(of: NSSize(width: 1584, height: 1224), for: .mediaBox); try! NSBitmapImageRep(data: sheet.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + ".sheet.png"))
        t.sheetMarkers = true; t.saveContactSheet(); await idle(); pdf = PDFDocument(url: t.lastOutput!)!; check("one per marker, with its note", pdf.string!.contains("After"), pdf.string!); t.sheetMarkers = false
        t.sheetCount = 48; t.saveContactSheet(); await idle(); pdf = PDFDocument(url: t.lastOutput!)!; let bytes = try! Data(contentsOf: t.lastOutput!).count; check("more pages when needed", pdf.pageCount == 4 && bytes < 6_000_000, (pdf.pageCount, bytes))
        t.seek(3.6); await wait(0.3); let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))

        // Watching it in the window
        item.extras.freezes[0].seconds = 1; t.seek(2.6); await wait(0.2); let went = Date(); t.togglePlay(); var froze: Double?, on: Double?
        while Date().timeIntervalSince(went) < 4, on == nil { if t.frozen != nil, froze == nil { froze = Date().timeIntervalSince(went) }; if froze != nil, t.frozen == nil { on = Date().timeIntervalSince(went) }; await wait(0.01) }
        check("the window freezes and carries on", froze.map { $0 > 0.3 && $0 < 0.9 } ?? false && on.map { abs($0 - froze! - 1) < 0.15 } ?? false, (froze as Any, on as Any)); await wait(0.4); check("it plays on from there", t.playhead > 3.1 && t.isPlaying, t.playhead)
        t.togglePlay(); t.seek(2.9); await wait(0.1); t.togglePlay(); await wait(0.6); check("pausing mid-freeze stays put", t.frozen != nil); t.togglePlay(); await wait(1.2); check("until played again", t.frozen == nil && !t.isPlaying && abs(t.playhead - 3.02) < 0.05, t.playhead)

        // Projects, files that go missing, captions from a file and from speech
        let p = dir.appendingPathComponent("P.videoboss"); try! t.save(to: p); let moved = dir.appendingPathComponent("moved.m4a"); try! FileManager.default.moveItem(at: voice, to: moved)
        let m = TrimModel(); m.player.isMuted = true; try! await m.openProject(at: p); var e = m.items[0].extras.plain; let found = e.voices.first?.url.lastPathComponent; e.voices[0].path = item.extras.voices[0].path
        check("projects keep them, and find a renamed voiceover", e == item.extras.plain && found == "moved.m4a", found ?? ""); t.saveClip(); await idle(); check("a missing voiceover is named", t.status.contains("voice.m4a") && t.status.hasPrefix("Failed"), t.status)
        let list = CaptionFile.parse("1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>One</i>\r\nTwo\r\n\r\n2\n00:01:00.000 --> 00:01:02.000 align:left\nThree\n"); check("SRT files", list.map(\.text) == ["One\nTwo", "Three"] && list[0].start == 1.5 && list[1].end == 62 && CaptionFile.parse(CaptionFile.write(list)).map(\.start) == [1.5, 60], list.map(\.text))
        let long = CaptionFile.short([Caption(start: 0, end: 10, text: String(repeating: "word ", count: 50))]); check("long captions are cut up", long.count == 3 && long.allSatisfy { $0.text.count <= 90 } && long.last!.end > 9.99, long.map(\.text.count))
        t.add([talk]); let spoken = t.items[1]; while spoken.duration == 0 { await wait(0.05) }; t.select(spoken.id); spoken.start = 1; t.makeCaptions(); await idle(); let said = spoken.extras.captions
        check("captions from speech, at the right time", said.map(\.text).joined(separator: " ").lowercased().contains("fox") && said.first.map { $0.start >= 1 && $0.start < 3 } ?? false && (said.last?.end ?? 0) > 3.5, (t.status, said.map { ($0.start, $0.end, $0.text) }))
        t.items[0].extras.voices = []; t.combine(); await idle(); check("Combine", await abs(length(t.lastOutput!) - (t.items[0].savedLength + spoken.savedLength)) < 0.15 && t.lastOutput!.lastPathComponent.contains("combined"), t.status)
        t.remove(t.items[0].id); t.add([quietOne]); while t.items[1].duration == 0 { await wait(0.05) }; t.select(t.items[1].id); t.saveMP3(); await idle(); check("no sound is said plainly", t.status.contains("no sound"), t.status)
        t.items[1].extras.freezes = [Freeze(at: 2, seconds: 1)]; t.saveClip(); await idle(); check("a silent video freezes too", await abs(length(t.lastOutput!) - 7) < 0.06, t.status)
        let left = try! FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { n in ["VideoBossRender", "VideoBossColors", "VideoBossSpeech"].contains { n.hasPrefix($0) } }; check("no working files left behind", left.isEmpty, left); _ = before
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
