import SwiftUI
import AppKit

/// Saves a project and opens it in a fresh editor, also after the videos have moved or gone.
@MainActor func go() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let first = URL(fileURLWithPath: CommandLine.arguments[1]), fm = FileManager.default
    let dir = first.deletingLastPathComponent().appendingPathComponent("videos"); try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let a = dir.appendingPathComponent("a.mp4"), b = dir.appendingPathComponent("b.mp4"), file = dir.deletingLastPathComponent().appendingPathComponent("Game.videoboss")
    try! fm.copyItem(at: first, to: a); try! fm.copyItem(at: first, to: b)
    var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func fresh(_ u: URL) async -> (TrimModel, String?) {
        let m = TrimModel(); m.player.isMuted = true
        do { try await m.openProject(at: u); return (m, nil) } catch { return (m, error.localizedDescription) }
    }
    Task { @MainActor in
        let t = TrimModel(); t.add([a, b]); while t.items.contains(where: { $0.duration == 0 }) { try? await Task.sleep(nanoseconds: 50_000_000) }
        check("nothing to save at first", !t.hasUnsavedWork)
        let one = t.items[0], two = t.items[1], cut = 5.005005005005005
        one.start = 1.2345678; one.end = 9.87; one.turns = 3; two.markers = [2, cut]
        two.setInfo(cut) { $0.color = .green; $0.note = "Fast break \"and 1\" 🏀" }; t.select(two.id)
        check("unsaved markers count as work", t.hasUnsavedWork)
        try! t.save(to: file); check("saved means nothing left to save", !t.hasUnsavedWork && t.projectURL == file)
        two.setInfo(2) { $0.note = "x" }; check("a new note is a change", t.hasUnsavedWork); two.setInfo(2) { $0.note = "" }; check("undoing it isn't", !t.hasUnsavedWork)

        @MainActor func same(_ m: TrimModel) -> Bool {
            guard m.items.count == 2 else { return false }
            let x = m.items[0], y = m.items[1]
            return x.start == 1.2345678 && x.end == 9.87 && x.turns == 3 && y.markers == [2, cut] && y.info(cut) == MarkerInfo(color: .green, note: "Fast break \"and 1\" 🏀") && y.info(2).isPlain && m.selectedID == y.id
        }
        var (m, e) = await fresh(file)
        check("opens with every edit as it was", e == nil && same(m) && m.items.allSatisfy { $0.loadError == nil && $0.thumbnails.count == 12 }, e ?? m.status)
        check("just opened has nothing to save", !m.hasUnsavedWork)
        let moved = dir.appendingPathComponent("renamed.mp4"); try! fm.moveItem(at: a, to: moved)
        (m, e) = await fresh(file); check("finds a renamed video", same(m) && m.items[0].url.lastPathComponent == "renamed.mp4" && m.items[0].loadError == nil, m.status)
        try! fm.removeItem(at: moved)
        (m, e) = await fresh(file); check("a missing video keeps its edits and is named", same(m) && m.items[0].loadError != nil && m.status.contains("a.mp4"), m.status)
        let again = file.deletingLastPathComponent().appendingPathComponent("Again.videoboss"); try! m.save(to: again)
        (m, e) = await fresh(again); check("saving with a video missing loses nothing", same(m))
        try! fm.copyItem(at: first, to: again.deletingLastPathComponent().appendingPathComponent("a.mp4"))
        (m, e) = await fresh(again); check("looks beside the project too", same(m) && m.items[0].loadError == nil, m.status)

        do {   // videos that are gone: asking, and keeping every edit
            let old = dir.appendingPathComponent("old"), trash = dir.appendingPathComponent(".Trash"), card = dir.appendingPathComponent("card"); for d in [old, trash, card] { try! fm.createDirectory(at: d, withIntermediateDirectories: true) }
            let g1 = old.appendingPathComponent("g1.mp4"), g2 = old.appendingPathComponent("g2.mp4"); for g in [g1, g2] { try! fm.copyItem(at: first, to: g) }
            let k = TrimModel(); k.add([g1, g2]); while k.items.contains(where: { $0.duration == 0 }) { try? await Task.sleep(nanoseconds: 50_000_000) }
            k.select(k.items[0].id); let i = k.items[0]; i.start = 1; i.end = 10; i.markers = [3]; i.setInfo(3) { $0.note = "Press" }; i.extras.removed = [Cutout(from: 5, to: 6, gap: false)]; i.extras.freezes = [Freeze(at: 4, seconds: 2)]
            i.drawings = [Drawing(kind: .arrow, x1: 0.1, y1: 0.1, x2: 0.5, y2: 0.5, start: 4, end: 7)]; k.items[1].markers = [7]; let pf = dir.appendingPathComponent("Lost.videoboss"); try! k.save(to: pf); let edits = try! JSONDecoder().decode(ProjectFile.self, from: Data(contentsOf: pf)).edits
            func text<T: Encodable>(_ v: T) -> String { let c = JSONEncoder(); c.outputFormatting = .sortedKeys; return String(decoding: try! c.encode(v), as: UTF8.self) }   // as saved, so without the ids
            @MainActor func kept(_ m: TrimModel) -> Bool { let x = m.items[0]; return m.items.count == 2 && x.start == 1 && x.end == 10 && x.markers == [3] && x.info(3).note == "Press" && text(x.drawings) == text(i.drawings) && text(x.extras.plain) == text(i.extras.plain) && m.items[1].markers == [7] }
            // Copied to another drive with its project, and the originals thrown away
            for g in [g1, g2] { try! fm.copyItem(at: g, to: card.appendingPathComponent(g.lastPathComponent)); try! fm.moveItem(at: g, to: trash.appendingPathComponent(g.lastPathComponent)) }
            let there = card.appendingPathComponent("Lost.videoboss"); try! fm.copyItem(at: pf, to: there)
            let (c, _) = await fresh(there); check("finds videos beside the project, not in the Trash", kept(c) && c.items.allSatisfy { !$0.isLost && $0.url.deletingLastPathComponent().lastPathComponent == "card" }, c.items.map(\.url.path))
            let (h, _) = await fresh(pf); check("one that's only in the Trash counts as missing", h.items.allSatisfy(\.isLost) && kept(h) && !h.hasUnsavedWork, h.items.map(\.url.path))
            // Asking
            var asked: [String] = []; h.ask.place = { item, _, _ in asked.append(item.name); return nil }; h.askForLost(); try? await Task.sleep(nanoseconds: 300_000_000); check("not now asks once and keeps everything", asked == ["g1.mp4"] && h.items.allSatisfy(\.isLost) && kept(h), asked)
            asked = []; h.ask.place = { item, _, _ in asked.append(item.name); return card.appendingPathComponent("g1.mp4") }; h.askForLost(); while h.items.contains(where: \.isLost) { try? await Task.sleep(nanoseconds: 50_000_000) }; try? await Task.sleep(nanoseconds: 300_000_000)
            check("showing where one is brings back every edit, and finds the other beside it", asked == ["g1.mp4"] && kept(h) && h.items.allSatisfy { $0.duration > 11 } && h.selected === h.items[0], (asked, h.items.map(\.url.path)))
            check("that's worth saving", h.hasUnsavedWork); try! h.save(to: pf); let (z, _) = await fresh(pf); check("and after that it opens by itself", kept(z) && z.items.allSatisfy { !$0.isLost } && !z.hasUnsavedWork)
            let back = try! JSONDecoder().decode(ProjectFile.self, from: Data(contentsOf: pf)).edits; check("the file has the same edits with a new place", text(back.map { var v = $0; v.path = ""; return v }) == text(edits.map { var v = $0; v.path = ""; return v }))
            // Another length
            let short = dir.appendingPathComponent("short.mp4"), p = Process(); p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg"); p.arguments = ["-y", "-v", "error", "-i", first.path, "-t", "11", "-c", "copy", short.path]; try! p.run(); p.waitUntilExit()
            try! fm.removeItem(at: card); let (s, _) = await fresh(pf); let one = s.items[0], q = (try? await s.reconnect(one, to: short)); check("a video of another length isn't taken without asking", q == false && one.isLost && kept(s))
            var turns = 0; s.ask.place = { _, _, _ in turns += 1; return turns == 1 ? short : nil }; s.ask.otherLength = { _, _ in false }; let first2 = await s.locate(one); check("choosing another asks again", !first2 && turns == 2 && one.isLost && kept(s), turns)
            s.ask.place = { _, _, _ in short }; s.ask.otherLength = { _, _ in true }; let took = await s.locate(one); check("unless Shane says so", took && !one.isLost && one.markers == [3] && one.drawings.count == 1 && one.end == 10)
            do { _ = try await s.reconnect(s.items[1], to: pf); check("a file that's no video is refused", false) } catch { check("a file that's no video is refused", s.items[1].isLost && s.items[1].markers == [7], error.localizedDescription) }
            // Just loading the video, as with any other
            let (l, _) = await fresh(pf), new = dir.appendingPathComponent("new"); try! fm.createDirectory(at: new, withIntermediateDirectories: true); try! fm.copyItem(at: first, to: new.appendingPathComponent("G1.mp4")); l.add([new.appendingPathComponent("G1.mp4")])
            for _ in 0..<60 where l.items[0].duration == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }; check("loading the missing video puts it under its edits", kept(l) && !l.items[0].isLost && l.items[1].isLost && l.items[1].savedBookmark != nil && l.selected === l.items[0], (l.items.map(\.name), l.status))
            try! fm.copyItem(at: short, to: new.appendingPathComponent("g2.mp4")); l.add([new.appendingPathComponent("g2.mp4")]); for _ in 0..<60 where l.items.count < 3 { try? await Task.sleep(nanoseconds: 50_000_000) }; check("the same name on a different video is added as its own", l.items.count == 3 && l.items[1].isLost && l.items[1].markers == [7] && l.items[2].markers.isEmpty, l.items.map(\.name))
            let o = TrimItem(url: short); o.savedRange = (0, 12); check("older projects go by where the clip ended", !o.fits(11) && o.fits(12)); let view = NSHostingView(rootView: LostVideo(item: l.items[1], model: l).frame(width: 640, height: 360)); view.frame = NSRect(x: 0, y: 0, width: 640, height: 360); view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        do {   // the wrong footage must never get in by itself
            let ffmpeg = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
            func make(_ args: [String]) { let p = Process(); p.executableURL = ffmpeg; p.arguments = ["-y", "-v", "error"] + args; try! p.run(); p.waitUntilExit() }
            func folder(_ n: String) -> URL { let u = dir.appendingPathComponent("wrong/" + n); try! fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
            let short = folder("x").appendingPathComponent("short.mp4"); make(["-i", first.path, "-t", "6", "-c", "copy", short.path])
            let one = folder("north").appendingPathComponent("game.mp4"), two = folder("south").appendingPathComponent("game.mp4"); for g in [one, two] { try! fm.copyItem(at: first, to: g) }
            let near = folder("north").appendingPathComponent("talk.m4a"), far = folder("south").appendingPathComponent("talk.m4a"); make(["-f", "lavfi", "-i", "sine=duration=2", near.path]); make(["-f", "lavfi", "-i", "sine=duration=2", far.path])
            let k = TrimModel(); k.add([one, two]); while k.items.contains(where: { $0.duration == 0 }) { try? await Task.sleep(nanoseconds: 50_000_000) }
            k.items[0].start = 2; k.items[0].end = 5; k.items[0].markers = [3]; k.items[1].markers = [4]; let v = try! await TrimModel.soundLength(near)
            k.items[0].extras.voices = [Voice(path: near.path, start: 1, length: v)]; k.items[1].extras.voices = [Voice(path: far.path, start: 1, length: v)]
            let home = folder("project"), pf = home.appendingPathComponent("Two.videoboss"); try! k.save(to: pf); let was = try! Data(contentsOf: pf); for g in [one, two, near, far] { try! fm.removeItem(at: g) }
            @MainActor func whole(_ m: TrimModel) -> Bool { m.items.count == 2 && m.items[0].start == 2 && m.items[0].end == 5 && m.items[0].markers == [3] && m.items[1].markers == [4] }
            // 1: the same name beside the project, but another video
            let beside = home.appendingPathComponent("game.mp4"); try! fm.copyItem(at: short, to: beside); var (m, _) = await fresh(pf)
            check("a shorter video with the same name beside the project isn't used", m.items.allSatisfy(\.isLost) && whole(m) && m.items.map(\.url.path) == [one.path, two.path] && !m.hasUnsavedWork, (m.items.map(\.url.path), m.items[0].start, m.items[0].end, m.hasUnsavedWork)); check("and it says why", m.items[0].loadError?.contains("your edits were made on") == true, m.items[0].loadError ?? "")
            try! fm.removeItem(at: beside); try! fm.copyItem(at: short, to: one); (m, _) = await fresh(pf); check("nor one that took its place", m.items[0].isLost && whole(m), m.items[0].loadError ?? ""); try! fm.removeItem(at: one)
            var old = try! JSONSerialization.jsonObject(with: was) as! [String: Any]; old["videos"] = (old["videos"] as! [[String: Any]]).map { var x = $0; x["duration"] = nil; return x }; let of = home.appendingPathComponent("Old.videoboss"); try! JSONSerialization.data(withJSONObject: old).write(to: of)
            try! fm.copyItem(at: first, to: beside); (m, _) = await fresh(of); check("an older project can't be sure, and says so", m.items.allSatisfy { !$0.isLost } && m.status.contains("Check that this is the right video"), m.status); (m, _) = await fresh(pf); check("one that knows the length can", m.items.allSatisfy { !$0.isLost } && !m.status.contains("Check")); try! fm.removeItem(at: beside)
            // 2: the same name and length from two folders
            let found = folder("found"), g = found.appendingPathComponent("game.mp4"), t = found.appendingPathComponent("talk.m4a"); try! fm.copyItem(at: first, to: g); make(["-f", "lavfi", "-i", "sine=duration=2", t.path])
            (m, _) = await fresh(pf); let did = try? await m.reconnect(m.items[0], to: g); check("finding one leaves the other, from another folder, alone", did == true && !m.items[0].isLost && m.items[1].isLost && m.items[1].url.path == two.path && whole(m), m.items.map(\.url.path))
            check("voiceovers likewise", m.items[0].extras.voices[0].path == t.path && m.items[1].extras.voices[0].path == far.path, m.items.map { $0.extras.voices[0].path })
            make(["-f", "lavfi", "-i", "sine=duration=1", t.path]); (m, _) = await fresh(pf); _ = try? await m.reconnect(m.items[0], to: g); check("a voiceover of another length isn't taken", m.items[0].extras.voices[0].path == near.path)
            (m, _) = await fresh(pf); var asked = 0; m.ask.which = { l, _ in asked += 1; return l.firstIndex { $0.url.path == two.path } }; m.add([g]); for _ in 0..<60 where m.items[1].isLost { try? await Task.sleep(nanoseconds: 50_000_000) }
            check("loading it asks which one it is", asked == 1 && m.items[0].isLost && !m.items[1].isLost && whole(m), asked); (m, _) = await fresh(pf); m.ask.which = { _, _ in nil }; m.add([g]); check("or adds it as its own", m.items.count == 3 && m.items[0].isLost && m.items[1].isLost)
            // 3: a file that turns out to be unusable
            let bad2 = found.appendingPathComponent("bad.mp4"); try! Data(repeating: 7, count: 5000).write(to: bad2); let sound = found.appendingPathComponent("sound.mp4"); make(["-i", first.path, "-vn", sound.path])
            (m, _) = await fresh(pf); let marks = m.items.map(\.savedBookmark); for f in [bad2, sound] { check("an unusable file is refused", (try? await m.reconnect(m.items[0], to: f)) == nil) }
            check("and the project still points to its own video", m.items[0].url.path == one.path && m.items.map(\.savedBookmark) == marks && marks[0] != nil && m.items[0].isLost && whole(m) && !m.hasUnsavedWork); let af = home.appendingPathComponent("After.videoboss"); try! m.save(to: af)
            let a1 = try! JSONDecoder().decode(ProjectFile.self, from: Data(contentsOf: af)).videos, b1 = try! JSONDecoder().decode(ProjectFile.self, from: was).videos; check("also once saved", a1.map(\.path) == b1.map(\.path) && a1.map(\.bookmark) == b1.map(\.bookmark) && a1.map(\.duration) == b1.map(\.duration))
        }
        do {   // drawings from 0.23 and 0.24 stayed up after their own freeze
            let old = TrimModel(); old.add([b]); while old.items[0].duration == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
            old.items[0].drawings = [Drawing(kind: .box, x1: 0, y1: 0, x2: 1, y2: 1, start: 2, end: 5, color: .red, size: .small), Drawing(kind: .box, x1: 0, y1: 0, x2: 1, y2: 1, start: 6, end: 9, color: .red, size: .small)]
            old.items[0].extras.freezes = [Freeze(at: 2, seconds: 3, auto: true)]; let f = dir.appendingPathComponent("Old.videoboss"); try! old.writeCopy(to: f)
            let now = try! String(contentsOf: f, encoding: .utf8); try! now.replacingOccurrences(of: "Video Boss \(AppInfo.version)", with: "Video Boss 0.24.0").write(to: f, atomically: true, encoding: .utf8)
            let off = dir.appendingPathComponent("Off.videoboss"); old.items[0].drawings[0].start = 2.01; old.items[0].drawings[0].end = 2.03; try! old.writeCopy(to: off)
            let (q, _) = await fresh(off); check("one saved just off its frozen frame is put back on it", q.items[0].drawings[0].start == 2 && q.items[0].drawings[0].isHeld, q.items[0].drawings[0].start)
            let (o, _) = await fresh(f); check("old drawings end with their freeze now, others stay", o.items[0].drawings.map(\.isHeld) == [true, false], o.items[0].drawings.map(\.end))
        }
        let junk = file.deletingLastPathComponent().appendingPathComponent("junk.videoboss")
        for (text, words) in [("hello", "isn't a Video Boss project"), ("{\"format\": 99, \"videos\": []}", "newer Video Boss"), ("{\"format\": 1}", "damaged")] {
            try! text.write(to: junk, atomically: true, encoding: .utf8)
            do { try await t.openProject(at: junk); check("refuses a bad file", false) }
            catch { check("refuses a bad file and keeps the queue", error.localizedDescription.contains(words) && t.items.count == 2, error.localizedDescription) }
        }
        let store = UserDefaults(suiteName: "VideoBossRecentChecks")!; store.removePersistentDomain(forName: "VideoBossRecentChecks")
        let r = RecentProjects(store: store), other = dir.appendingPathComponent("Game.videoboss"); for i in 0..<12 { r.add(URL(fileURLWithPath: "/x/\(i).videoboss")) }; r.add(file); r.add(again); r.add(file)
        check("recents: newest first, once each, ten at most", r.files.count == 10 && r.files[0].path == file.path && r.files[1].path == again.path && RecentProjects(store: store).files == r.files, r.files.count)
        r.add(other); check("same names show their folder", r.title(other) == "Game — videos" && r.title(again) == "Again", r.title(other)); r.clear(); check("Clear Menu", RecentProjects(store: store).files.isEmpty); store.removePersistentDomain(forName: "VideoBossRecentChecks")
        let shared = RecentProjects.shared; shared.clear(); let (q, _) = await fresh(again); q.ask.place = { _, _, _ in nil }; q.saveProject(); check("saving adds it", shared.files.map(\.path) == [again.path])
        q.openRecent(file); while q.projectURL != file || q.items.contains(where: { $0.duration == 0 && $0.loadError == nil }) { try? await Task.sleep(nanoseconds: 50_000_000) }; try? await Task.sleep(nanoseconds: 1_500_000_000)
        check("opening one moves it to the top", shared.files.map(\.path) == [file.path, again.path], shared.files)
        try! fm.removeItem(at: again); q.openRecent(again); check("a deleted one is named, and leaves the list", q.status.contains("Again.videoboss was moved or deleted") && shared.files.map(\.path) == [file.path] && q.projectURL == file, q.status); shared.clear()
        try! await t.replaceTimeline([Segment(url: b, start: 0, end: 2, turns: 0)]); check("an agent's timeline lets go of the project file", t.projectURL == nil)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    NSApplication.shared.run()
}
MainActor.assumeIsolated { go() }
