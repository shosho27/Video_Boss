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
    }
    static let currentFormat = 1
    var format = currentFormat
    var savedBy: String?
    var selected: Int?
    var videos: [Video]

    /// What counts as an edit: not the selection, the app version or the bookmarks.
    var edits: [Video] { videos.map { var v = $0; v.bookmark = nil; v.extras = v.extras?.plain; return v } }
}

extension UTType { static let videoBossProject = UTType(filenameExtension: "videoboss") ?? .json }

extension TrimModel {
    private func snapshot(bookmarks: Bool) -> ProjectFile {
        ProjectFile(savedBy: "Video Boss \(AppInfo.version)", selected: items.firstIndex { $0.id == selectedID }, videos: items.map { i in
            .init(path: i.url.path, bookmark: bookmarks ? (try? i.url.bookmarkData()) ?? i.savedBookmark : nil, start: i.start, end: i.end, turns: i.turns,
                  markers: i.savedMarkers, drawings: i.drawings.isEmpty ? nil : i.drawings, extras: i.extras.isEmpty ? nil : i.savedExtras(bookmarks))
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
            item.savedRange = (v.start, v.end); item.savedBookmark = v.bookmark
            item.setMarkers(v.markers); item.drawings = v.drawings ?? []; item.extras = v.extras ?? Extras()
            if ["Video Boss 0.23.0", "Video Boss 0.24.0"].contains(file.savedBy) {   // these left drawings up for three seconds after their own freeze
                for i in item.drawings.indices where abs(item.drawings[i].end - item.drawings[i].start - Drawing.lasting) < 0.01 && item.extras.freezes.contains(where: { $0.auto == true && abs($0.at - item.drawings[i].start) < 0.02 }) { item.drawings[i].end = item.drawings[i].start + Drawing.held }
            }
            for i in item.drawings.indices where item.drawings[i].isHeld {   // up to 0.25 these could miss their frozen frame
                if let f = item.extras.freezes.first(where: { abs($0.at - item.drawings[i].start) < Marks.near }) { item.drawings[i].start = f.at; item.drawings[i].end = f.at + Drawing.held }
            }
            for i in item.extras.voices.indices { let o = item.extras.voices[i]; item.extras.voices[i].path = Self.find(o.path, o.bookmark, beside: url).path }
            return item
        }
        items = opened
        select(file.selected.flatMap { opened.indices.contains($0) ? opened[$0].id : nil } ?? opened.first?.id)
        projectURL = url; savedEdits = snapshot(bookmarks: false).edits
        log?.add("Opened project \(url.path): \(opened.count) video\(opened.count == 1 ? "" : "s")")
        for item in opened { await load(item, includeThumbnails: false) }
        let missing = opened.filter { $0.loadError != nil }
        status = missing.isEmpty ? "Opened \(url.lastPathComponent)" : "Opened \(url.lastPathComponent), but can't open: \(missing.map(\.name).joined(separator: ", "))"
        if let item = selected { seek(item.start) }
        for item in opened where item.loadError == nil { await loadThumbnails(item) }
    }

    /// The saved place first, then wherever macOS says it went, then the project's own folder.
    private static func find(_ path: String, _ bookmark: Data?, beside project: URL) -> URL {
        let saved = URL(fileURLWithPath: path), here = { (u: URL) in FileManager.default.fileExists(atPath: u.path) }
        if here(saved) { return saved }
        var stale = false
        if let b = bookmark, let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale), here(u) { return u }
        let beside = project.deletingLastPathComponent().appendingPathComponent(saved.lastPathComponent)
        return here(beside) ? beside : saved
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
            do { try await openProject(at: url); RecentProjects.shared.add(url) }
            catch { status = error.localizedDescription; log?.add("Open project: \(status)"); NSSound.beep() }
        }
    }

    /// Asks about unsaved work. True means go ahead.
    func okToLoseEdits(_ doing: String) -> Bool {
        guard hasUnsavedWork else { return true }
        let alert = NSAlert()
        alert.messageText = projectURL.map { "Save changes to \($0.deletingPathExtension().lastPathComponent)?" } ?? "Save your edits as a project?"
        alert.informativeText = "Your unsaved edits will be lost by \(doing)."
        for title in ["Save", "Cancel", "Don't Save"] { alert.addButton(withTitle: title) }
        switch alert.runModal() {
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

/// Asks before quitting with unsaved work, including when an update restarts the app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var trim: TrimModel?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        trim?.okToLoseEdits("quitting") ?? true ? .terminateNow : .terminateCancel
    }
}
