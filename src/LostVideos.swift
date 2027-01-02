import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

/// A project's video that isn't where it was. Its edits wait in the list until Video Boss knows where the video is now.
extension TrimItem {
    var isLost: Bool { loadError != nil }
    /// The length of the video these edits were made on. Projects from before 0.30 only know where the clip ended.
    func fits(_ seconds: Double) -> Bool {
        if let was = savedDuration { return abs(was - seconds) < 0.5 }
        return savedRange == nil || neededLength <= seconds + 0.1
    }
    var neededLength: Double { savedDuration ?? ([savedRange?.end ?? end] + markers + extras.freezes.map(\.at)).max()! }
    /// Older projects don't say how long the video was. A clip that ended with the video gives it away.
    func surely(_ seconds: Double) -> Bool { abs(neededLength - seconds) < 0.5 }
    var editCount: String {
        let parts = [(markers.count, "marker"), (drawings.count, "drawing"), (extras.freezes.count, "freeze"), (extras.voices.count, "voiceover"), (extras.captions.count, "caption"), (extras.cuts.count + extras.removed.count, "cut")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: ", ")
    }
}

extension TrimModel {
    /// The saved place first, then wherever macOS says it went, then the project's own folder. Never the Trash: a video moved to another
    /// drive often leaves its old copy there.
    static func find(_ path: String, _ bookmark: Data?, beside project: URL) -> URL {
        let saved = URL(fileURLWithPath: path), good = { (u: URL) in FileManager.default.fileExists(atPath: u.path) && !inTrash(u) }
        if good(saved) { return saved }
        let beside = project.deletingLastPathComponent().appendingPathComponent(saved.lastPathComponent)
        var stale = false
        if let b = bookmark, let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale), good(u) { return u }
        return good(beside) ? beside : saved
    }
    static func inTrash(_ u: URL) -> Bool { u.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" } }

    /// Puts a video under edits that lost theirs, then finds others that were lost from the same folder.
    /// Nothing changes unless the whole file could be read, nor when it has another length and `anyLength` is false.
    @discardableResult func reconnect(_ item: TrimItem, to url: URL, anyLength: Bool = false) async throws -> Bool {
        let length = try await Self.videoLength(url)
        guard anyLength || item.fits(length) else { return false }
        let new = TrimItem(url: url); new.savedRange = item.savedRange ?? (item.start, item.end); new.savedDuration = item.savedDuration
        await load(new, includeThumbnails: false, anyLength: true)
        guard new.loadError == nil, new.duration > 0 else { throw VBError(message: new.loadError ?? "\(url.lastPathComponent) can't be read.") }
        guard items.contains(where: { $0 === item }), item.isLost else { return false }   // another project was opened meanwhile
        let was = item.url, folder = url.deletingLastPathComponent(), home = was.deletingLastPathComponent().path
        item.url = url; item.savedBookmark = nil; item.savedDuration = new.duration; item.duration = new.duration; item.start = new.start; item.end = new.end
        item.width = new.width; item.height = new.height; item.fps = new.fps; item.videoBPS = new.videoBPS; item.soundBPS = new.soundBPS; item.channels = new.channels; item.loadError = nil
        log?.add("\(was.path) is now \(url.path)")
        // Only what was in the same folder: the same name from elsewhere is another file.
        let moved = { (old: URL) -> URL? in
            guard old.deletingLastPathComponent().path == home else { return nil }
            let u = folder.appendingPathComponent(old.lastPathComponent); return FileManager.default.fileExists(atPath: u.path) ? u : nil
        }
        for i in items { for v in i.extras.voices where !FileManager.default.fileExists(atPath: v.path) {
            if let u = moved(v.url), await Self.sounds(u, like: v), let k = i.extras.voices.firstIndex(where: { $0.id == v.id }) { i.extras.voices[k].path = u.path }
        } }
        for other in items where other.isLost && other !== item { if let u = moved(other.url) { _ = try? await reconnect(other, to: u) } }
        if selectedID == item.id || selected?.isLost != false { select(item.id) }
        status = "Found \(url.lastPathComponent), with all your edits." + (projectURL == nil ? "" : " Save the project (⌘S) so it remembers the place.")
        Task { await loadThumbnails(item) }
        return true
    }
    static func sounds(_ url: URL, like v: Voice) async -> Bool { ((try? await soundLength(url)).map { abs($0 - v.length) < 0.5 }) ?? false }
    private static func videoLength(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url), d = try await asset.load(.duration).seconds
        guard d.isFinite, d > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw VBError(message: "\(url.lastPathComponent) isn't a video macOS can read.") }
        return d
    }

    /// From the run loop, because a dialog opened inside a task holds up everything else that waits for the main thread.
    private static func modal<T>(_ show: @escaping @MainActor () -> T) async -> T {
        await withCheckedContinuation { c in RunLoop.main.perform { MainActor.assumeIsolated { c.resume(returning: show()) } } }
    }
    /// Asks where each lost video is, until they're all found or Shane says not now.
    func askForLost() {
        Task { while let item = items.first(where: \.isLost) { guard await locate(item, explain: true) else { return } } }
    }
    /// Asks where one video is. False when it stays lost.
    @discardableResult func locate(_ item: TrimItem, explain: Bool = false) async -> Bool {
        guard !busy else { return false }
        var explain = explain
        while let url = await Self.modal({ [ask, projectURL] in ask.place(item, projectURL?.deletingLastPathComponent(), explain) }) {
            explain = false
            do {
                if try await reconnect(item, to: url) { return true }
                guard let sure = await Self.modal({ [ask] in ask.otherLength(item, url) }) else { return false }
                if sure { return try await reconnect(item, to: url, anyLength: true) }
            } catch { status = error.localizedDescription; log?.add("Find video: \(status)"); NSSound.beep() }
        }
        return false
    }
}

/// The questions, apart from the work so checks can answer them.
@MainActor struct Questions {
    /// First button: save. Second: cancel. Third: don't save.
    var save: (String, String) -> NSApplication.ModalResponse = { title, about in
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = about
        for t in ["Save", "Cancel", "Don't Save"] { alert.addButton(withTitle: t) }
        return alert.runModal()
    }
    /// nil: not now.
    var place: (TrimItem, URL?, _ explain: Bool) -> URL? = { item, folder, explain in
        if explain {
            let alert = NSAlert(), edits = item.editCount
            alert.messageText = "Where is \(item.name)?"
            let here = FileManager.default.fileExists(atPath: item.url.path)
            alert.informativeText = (here ? "The video in its place can't be used: \(item.loadError ?? "")" : "Video Boss can't find this video. It may have been moved, renamed or put on another drive. It was in \(item.url.deletingLastPathComponent().path).") + "\n\nYour edits are safe" + (edits.isEmpty ? "" : ": \(edits)") + ". Show where the video is now and they go right back on it."
            alert.addButton(withTitle: "Find Video…"); alert.addButton(withTitle: "Not Now")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.movie]; panel.directoryURL = folder; panel.prompt = "Use This Video"; panel.message = "Where is \(item.name) now?"
        return panel.runModal() == .OK ? panel.url : nil
    }
    /// Several missing videos share the name of one that was just loaded: which is it? nil: none of them.
    var which: ([TrimItem], URL) -> Int? = { items, url in
        let alert = NSAlert(), few = items.prefix(4)
        alert.messageText = "Which missing video is \(url.lastPathComponent)?"; alert.informativeText = "The project is missing more than one with this name."
        for i in few { alert.addButton(withTitle: "The one from \(i.url.deletingLastPathComponent().lastPathComponent)" + (i.editCount.isEmpty ? "" : " (\(i.editCount))")) }
        alert.addButton(withTitle: "None, add it")
        let n = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return few.indices.contains(n) ? n : nil
    }
    /// True: use it anyway. False: choose another. nil: cancel.
    var otherLength: (TrimItem, URL) -> Bool? = { item, url in
        let alert = NSAlert()
        alert.messageText = "\(url.lastPathComponent) may be a different video"
        alert.informativeText = "It isn't as long as the one you edited (\(TimeFormat.string(item.neededLength))), so your markers and drawings could land in the wrong places."
        for t in ["Choose Another…", "Use It Anyway", "Cancel"] { alert.addButton(withTitle: t) }
        switch alert.runModal() { case .alertFirstButtonReturn: return false; case .alertSecondButtonReturn: return true; default: return nil }
    }
}

/// In place of the picture while the video is missing.
struct LostVideo: View {
    @ObservedObject var item: TrimItem
    let model: TrimModel
    var body: some View {
        if let why = item.loadError {
            VStack(spacing: 10) {
                Text("Can't open \(item.name)").font(.title3.bold())
                Text(item.editCount.isEmpty ? why : "Your edits are safe: \(item.editCount).").multilineTextAlignment(.center)
                Button("Find Video…") { Task { await model.locate(item) } }.buttonStyle(.borderedProminent).disabled(model.busy)
            }.foregroundStyle(.white).padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        }
    }
}
