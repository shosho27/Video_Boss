import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A saved Trim & Prepare session: plain JSON that points to the videos instead of copying them.
/// Times are seconds from the start of the source video. Readers should ignore fields they don't know.
struct ProjectFile: Codable, Equatable {
    struct Marker: Codable, Equatable, Sendable { var time: Double, color: String?, note: String? }
    struct Video: Codable, Equatable {
        var path: String
        var bookmark: Data?          // lets macOS find a video that was moved or renamed
        var start: Double, end: Double
        var turns: Int               // clockwise quarter turns
        var markers: [Marker]
        var drawings: [Drawing]?     // missing when there are none
        var extras: Extras?          // freezes, voiceovers and captions
        var duration: Double?        // of the whole video, to tell a different one apart
    }
    static let currentFormat = 1
    var format = currentFormat
    var savedBy: String?
    var selected: Int?
    var videos: [Video]

    /// What counts as an edit: not the selection, the app version or the bookmarks.
    var edits: [Video] { videos.map { var v = $0; v.bookmark = nil; v.duration = nil; v.extras = v.extras?.plain; return v } }
}

extension UTType { static let videoBossProject = UTType(filenameExtension: "videoboss") ?? .json }

extension TrimModel {
    private func snapshot(bookmarks: Bool) -> ProjectFile {
        ProjectFile(savedBy: "Video Boss \(AppInfo.version)", selected: items.firstIndex { $0.id == selectedID }, videos: items.map { i in
            .init(path: i.url.path, bookmark: bookmarks ? (i.isLost ? nil : try? i.url.bookmarkData()) ?? i.savedBookmark : nil, start: i.start, end: i.end, turns: i.turns,
                  markers: i.savedMarkers, drawings: i.drawings.isEmpty ? nil : i.drawings, extras: i.extras.isEmpty ? nil : i.savedExtras(bookmarks), duration: i.isLost ? i.savedDuration : i.duration > 0 ? i.duration : i.savedDuration)
        })
    }

    /// An open project that differs from its file, or markers that were never saved. Trims alone don't nag.
    var hasUnsavedWork: Bool {
        if projectURL != nil { return snapshot(bookmarks: false).edits != savedEdits }
        return items.contains { !$0.markers.isEmpty || !$0.drawings.isEmpty || !$0.extras.isEmpty }
    }

    func save(to url: URL) throws {
        savedEdits = try writeCopy(to: url).edits; projectURL = url
        status = "Saved project \(url.lastPathComponent)"; log?.add("Saved project \(url.path)")
    }

    /// Writes the file without making it the open project.
    @discardableResult func writeCopy(to url: URL) throws -> ProjectFile {
        let file = snapshot(bookmarks: true), coder = JSONEncoder()
        coder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try coder.encode(file).write(to: url, options: .atomic)
        return file
    }

    /// Replaces the queue. A video that can't be found stays in the list with its edits, so saving again doesn't lose them.
    func openProject(at url: URL) async throws {
        guard !busy else { throw VBError(message: "Wait for the current job to finish, or cancel it.") }
        struct Header: Decodable { var format: Int }
        let data = try Data(contentsOf: url), coder = JSONDecoder()
        guard let header = try? coder.decode(Header.self, from: data) else { throw VBError(message: "\(url.lastPathComponent) isn't a Video Boss project.") }
        guard header.format <= ProjectFile.currentFormat else { throw VBError(message: "\(url.lastPathComponent) was made by a newer Video Boss. Check for Updates, then open it again.") }
        guard let file = try? coder.decode(ProjectFile.self, from: data) else { throw VBError(message: "\(url.lastPathComponent) is damaged and can't be read.") }
        let opened = file.videos.map { v -> TrimItem in
            let item = TrimItem(url: Self.find(v.path, v.bookmark, beside: url))
            item.start = v.start; item.end = v.end; item.turns = ((v.turns % 4) + 4) % 4
            item.savedRange = (v.start, v.end); item.savedBookmark = v.bookmark; item.savedDuration = v.duration
            item.setMarkers(v.markers); item.drawings = (v.drawings ?? []).map(\.checked); item.extras = v.extras ?? Extras()
            if ["Video Boss 0.23.0", "Video Boss 0.24.0"].contains(file.savedBy) {   // these left drawings up for three seconds after their own freeze
                for i in item.drawings.indices where abs(item.drawings[i].end - item.drawings[i].start - Drawing.lasting) < 0.01 && Marks.nearest(item.drawings[i].start, in: item.extras.freezes)?.auto == true { item.drawings[i].end = item.drawings[i].start + Drawing.held }
            }
            item.drawings = Marks.snapped(item.drawings, to: item.extras.freezes)   // up to 0.26 some could miss their frozen frame
            return item
        }
        for item in opened { for i in item.extras.voices.indices {   // one found elsewhere has to be as long as the one that was used
            let o = item.extras.voices[i], u = Self.find(o.path, o.bookmark, beside: url); if u.path != o.path, await Self.sounds(u, like: o) { item.extras.voices[i].path = u.path }
        } }
        guard !busy else { throw VBError(message: "Wait for the current job to finish, or cancel it.") }
        items = opened
        select(file.selected.flatMap { opened.indices.contains($0) ? opened[$0].id : nil } ?? opened.first?.id)
        projectURL = url; savedEdits = snapshot(bookmarks: false).edits
        log?.add("Opened project \(url.path): \(opened.count) video\(opened.count == 1 ? "" : "s")")
        var unsure: [String] = []
        for (k, item) in opened.enumerated() {
            await load(item, includeThumbnails: false)
            let place = URL(fileURLWithPath: file.videos[k].path); guard item.url.path != place.path else { continue }
            if item.isLost { item.url = place; if projectURL == url, savedEdits.indices.contains(k) { savedEdits[k].path = place.path } }   // not the same video after all, so the project goes on looking for its own
            else if !item.surely(item.duration) { unsure.append(item.name) }
        }
        let missing = opened.filter { $0.loadError != nil }
        status = missing.isEmpty ? "Opened \(url.lastPathComponent)" + (unsure.isEmpty ? "" : ". Check that this is the right video, found in a new place: \(unsure.joined(separator: ", "))") : "Opened \(url.lastPathComponent), but can't open: \(missing.map(\.name).joined(separator: ", ")). Click Find Video to show where it is; your edits are safe."
        if let item = selected { seek(item.start) }
        for item in opened where item.loadError == nil { await loadThumbnails(item) }
    }

    // MARK: Menu actions

    /// False when the save was cancelled or failed.
    @discardableResult func saveProject(asNew: Bool = false) -> Bool {
        guard !items.isEmpty else { status = "Open a video before saving a project."; return false }
        var target = asNew ? nil : projectURL
        if target == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.videoBossProject]; panel.canCreateDirectories = true
            panel.nameFieldStringValue = (projectURL ?? items[0].url).deletingPathExtension().lastPathComponent + ".videoboss"
            panel.message = "The project points to your videos, so keep the video files too."
            guard panel.runModal() == .OK else { return false }
            target = panel.url
        }
        guard let target else { return false }
        do { try save(to: target); RecentProjects.shared.add(target); return true }
        catch { status = "Couldn't save the project: \(error.localizedDescription)"; log?.add(status); NSSound.beep(); return false }
    }

    func chooseProject() {
        guard !busy, okToLoseEdits("opening another project") else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.videoBossProject]; panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFromMenu(url)
    }

    func openRecent(_ url: URL) {
        guard !busy else { status = "Wait for the current job to finish, or cancel it."; return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            RecentProjects.shared.remove(url); status = "\(url.lastPathComponent) was moved or deleted, so it's off the recent list. Use Open Project to find it."; log?.add(status); NSSound.beep(); return
        }
        if okToLoseEdits("opening another project") { openFromMenu(url) }
    }

    private func openFromMenu(_ url: URL) {
        Task {
            do { try await openProject(at: url); RecentProjects.shared.add(url); askForLost() }
            catch { status = error.localizedDescription; log?.add("Open project: \(status)"); NSSound.beep() }
        }
    }

    /// Asks about unsaved work. True means go ahead.
    func okToLoseEdits(_ doing: String, closing: Bool = false) -> Bool {
        guard hasUnsavedWork else { return true }
        let title = projectURL.map { "Save changes to \($0.deletingPathExtension().lastPathComponent)?" } ?? "Save your edits as a project?"
        switch ask.save(title, closing ? "You have unsaved edits. If you don't save them now, they stay until you quit Video Boss." : "Your unsaved edits will be lost by \(doing).") {
        case .alertFirstButtonReturn: return saveProject()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}

extension TrimItem {
    /// With bookmarks, so a voiceover that was moved or renamed can still be found.
    func savedExtras(_ bookmarks: Bool) -> Extras {
        var e = extras
        if bookmarks { for i in e.voices.indices { e.voices[i].bookmark = (try? e.voices[i].url.bookmarkData()) ?? e.voices[i].bookmark } }
        return e
    }
    var savedMarkers: [ProjectFile.Marker] {
        markers.map { t in
            let m = info(t)
            return .init(time: t, color: m.color == .cyan ? nil : m.color.rawValue, note: m.note.isEmpty ? nil : m.note)
        }
    }
    func setMarkers(_ list: [ProjectFile.Marker]) {
        markers = Array(Set(list.map(\.time))).sorted(); markerInfo = [:]; sceneMarkers = []
        for m in list { setInfo(m.time) { $0.color = m.color.flatMap(MarkerColor.init) ?? .cyan; $0.note = m.note ?? "" } }
    }
}

struct ProjectMenu: View {
    @ObservedObject var model: TrimModel
    var body: some View {
        Menu("Project") {
            Button("Open Project…") { model.chooseProject() }.disabled(model.busy)
            RecentProjectsMenu { model.openRecent($0) }.disabled(model.busy)
            Button("Save Project") { model.saveProject() }.disabled(model.items.isEmpty)
            Button("Save Project As…") { model.saveProject(asNew: true) }.disabled(model.items.isEmpty)
        }.fixedSize().help("Save your videos, trims, markers, notes and drawings to carry on later (⌘S)")
    }
}

/// Asks before the window closes with unsaved work, by its red button or ⌘W. Everything else still goes to the window's own delegate.
struct CloseGuard: NSViewRepresentable {
    let model: TrimModel
    func makeNSView(context: Context) -> Watcher { let v = Watcher(); v.model = model; return v }
    func updateNSView(_ v: Watcher, context: Context) { v.model = model; v.attach() }

    final class Watcher: NSView, NSWindowDelegate {
        weak var model: TrimModel?
        private weak var own: NSWindowDelegate?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        func attach() { guard let window, window.delegate !== self else { return }; own = window.delegate; window.delegate = self }
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard own?.windowShouldClose?(sender) ?? true else { return false }
            return model?.okToLoseEdits("closing the window", closing: true) ?? true
        }
        override func responds(to s: Selector!) -> Bool { super.responds(to: s) || own?.responds(to: s) == true }
        override func forwardingTarget(for s: Selector!) -> Any? { own?.responds(to: s) == true ? own : super.forwardingTarget(for: s) }
    }
}

/// Asks before quitting with unsaved work, including when an update restarts the app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var trim: TrimModel?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        trim?.okToLoseEdits("quitting") ?? true ? .terminateNow : .terminateCancel
    }
}
