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
        let shared = RecentProjects.shared; shared.clear(); let (q, _) = await fresh(again); q.saveProject(); check("saving adds it", shared.files.map(\.path) == [again.path])
        q.openRecent(file); while q.projectURL != file || q.items.contains(where: { $0.duration == 0 && $0.loadError == nil }) { try? await Task.sleep(nanoseconds: 50_000_000) }; try? await Task.sleep(nanoseconds: 1_500_000_000)
        check("opening one moves it to the top", shared.files.map(\.path) == [file.path, again.path], shared.files)
        try! fm.removeItem(at: again); q.openRecent(again); check("a deleted one is named, and leaves the list", q.status.contains("Again.videoboss was moved or deleted") && shared.files.map(\.path) == [file.path] && q.projectURL == file, q.status); shared.clear()
        try! await t.replaceTimeline([Segment(url: b, start: 0, end: 2, turns: 0)]); check("an agent's timeline lets go of the project file", t.projectURL == nil)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    NSApplication.shared.run()
}
MainActor.assumeIsolated { go() }
