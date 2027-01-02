import AVKit
import AppKit
import SwiftUI

@MainActor
final class MCPBridge: ObservableObject {
    let jobs = AgentJobs()
    @Published private(set) var agents: [String] = []
    @Published private(set) var recent: (agent: String, text: String, at: Date)?
    @Published private(set) var listening = false
    @Published private(set) var apps: [String: AIAppState] = [:]
    @Published private(set) var connectedApps = Set<String>()
    private var previewWindow: NSWindow?
    private var previewPlayer: AVPlayer?
    /// Off until Shane turns it on in the window. Read for every request, so switching off takes effect at once.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "mcpEnabled") }
    private static let actions = ["open_videos": "adding videos to the window", "set_timeline": "arranging the window's clips", "select_clip": "selecting a clip",
                                  "seek": "moving the player", "preview": "showing a preview", "set_markers": "marking up a clip", "set_drawings": "drawing on a clip", "set_freezes": "adding freezes", "set_voiceovers": "adding a voiceover", "set_captions": "adding captions", "read_captions": "reading captions", "save_project": "saving a project", "open_project": "opening a project", "find_video": "finding a missing video", "read_transcript": "reading a transcript's wording"]

    func serve(app: AppState, log: SessionLog) async {
        do { try MCPTransport.prepare() } catch { log.add("MCP unavailable: \(error.localizedDescription)"); return }
        var claimed = MCPTransport.claim()
        if claimed == nil { log.add("MCP: another open Video Boss is answering agents") }
        while claimed == nil {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            claimed = MCPTransport.claim()
        }
        guard let lock = claimed else { return }
        listening = true; jobs.log = log; jobs.load(); refreshApps()
        log.add("MCP is \(Self.enabled ? "on" : "off")")
        defer { jobs.cancelAll(); MCPTransport.release(lock); listening = false }
        var tick = 0
        while !Task.isCancelled {
            if tick % 10 == 0 { refreshAgents(); refreshApps() }
            tick += 1
            let files = (try? FileManager.default.contentsOfDirectory(at: MCPTransport.directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for request in files where ["request", "response"].contains(request.pathExtension) {
                let age = (try? request.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? 0
                guard age < 30 else { try? FileManager.default.removeItem(at: request); continue }
                guard request.pathExtension == "request" else { continue }
                var reply: [String: Any]
                do {
                    let input = try MCPTransport.decode(Data(contentsOf: request))
                    let name = input["name"] as? String ?? "", agent = input["agent"] as? String ?? "Agent"
                    let source = (input["app"] as? String).flatMap { id in AIApp.all.first { $0.id == id } } ?? AIApp.named(agent) ?? AIApp.all.last!
                    do { reply = try await execute(name, input["arguments"] as? [String: Any] ?? [:], agent: agent, source: source, app: app, log: log) }
                    catch { reply = ["error": error.localizedDescription]; log.add("MCP \(agent): \(name) refused: \(error.localizedDescription)") }
                } catch { reply = ["error": "The request could not be read."] }
                if FileManager.default.fileExists(atPath: request.path) {
                    try? MCPTransport.encode(reply).write(to: request.deletingPathExtension().appendingPathExtension("response"), options: .atomic)
                    try? FileManager.default.removeItem(at: request)
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func refreshAgents() {
        let files = (try? FileManager.default.contentsOfDirectory(at: MCPTransport.clients, includingPropertiesForKeys: nil)) ?? []
        var ids = Set<String>()
        let names = files.compactMap { file -> String? in
            guard let data = try? Data(contentsOf: file), let client = try? MCPTransport.decode(data), let pid = client["pid"] as? Int else { return nil }
            if kill(pid_t(pid), 0) == 0 || errno == EPERM {
                let name = client["name"] as? String
                ids.insert(client["app"] as? String ?? AIApp.named(name ?? "")?.id ?? "other")
                return name
            }
            try? FileManager.default.removeItem(at: file); return nil
        }
        let now = Array(Set(names)).sorted()
        if now != agents { agents = now }
        if ids != connectedApps { connectedApps = ids }
        if let recent, Date().timeIntervalSince(recent.at) > 6 { self.recent = nil }
    }
    var tasks: [String] { jobs.active.reversed().map(\.doing) + (recent.map { ["\($0.agent) is \($0.text)"] } ?? []) }

    // MARK: Each AI app's own switch
    func refreshApps() {
        let now = AIAppState.load()
        guard now != apps else { return }
        apps = now
        for app in AIApp.all where !isOn(app.id) { jobs.cancelAll(app: app.id) }
    }
    func isOn(_ id: String) -> Bool { apps[id]?.on ?? false }
    func setApp(_ app: AIApp, on: Bool, log: SessionLog) {
        refreshApps()
        apps[app.id, default: AIAppState()].on = on
        do { try AIAppState.save(apps) } catch {
            log.add("Could not save the \(app.label) switch: \(error.localizedDescription)"); refreshApps()
            if !on { jobs.cancelAll(app: app.id) }
            return
        }
        log.add("MCP: \(app.label) switched \(on ? "on" : "off")")
        if on { UserDefaults.standard.set(true, forKey: "mcpEnabled") } else { jobs.cancelAll(app: app.id) }
    }
    private func markUsed(_ app: AIApp) {
        guard Date().timeIntervalSince(apps[app.id]?.lastUsed ?? .distantPast) > 5 else { return }
        apps[app.id, default: AIAppState()].lastUsed = Date()
        try? AIAppState.save(apps)
    }

    /// Changes whenever the window's clips, order, ranges or rotation change, whoever changed them.
    private func revision(_ trim: TrimModel) -> String {
        let text = trim.items.map { "\($0.id)|\($0.start)|\($0.end)|\($0.turns)|\($0.savedMarkers)|\($0.drawings)|\($0.extras)" }.joined(separator: "\n")
        return String(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }
    private func describe(_ job: AgentJob) -> [String: Any] {
        var out: [String: Any] = ["job_id": job.id, "kind": job.kind, "agent": job.agent, "subject": job.subject, "state": job.state, "message": job.message,
                                  "progress": (job.progress * 100).rounded() / 100, "outputs": job.outputs, "created": ISO8601DateFormatter().string(from: job.created)]
        if let words = job.words { out["words"] = words }
        if let cuts = job.cuts { out["cuts"] = cuts }
        return out
    }

    private func execute(_ name: String, _ args: [String: Any], agent: String, source: AIApp, app: AppState, log: SessionLog) async throws -> [String: Any] {
        let trim = app.trim, transcript = app.transcript
        func fail(_ message: String) -> VBError { VBError(message: message) }
        guard Self.enabled else {
            if name == "status" { return ["version": AppInfo.version, "mcp_switch": "off", "message": "Shane can turn on MCP at the top of the Video Boss window."] }
            throw fail("MCP is switched off in Video Boss. Ask Shane to turn it on at the top of the window.")
        }
        refreshApps()   // so switching one app off takes effect at its next request
        let appOff = "\(source.label) is switched off in Video Boss. Ask Shane to open AI assistant at the top of the window and turn on \(source.label)."
        guard isOn(source.id) else {
            if name == "status" { return ["version": AppInfo.version, "mcp_switch": "on", "app": source.label, "app_switch": "off", "message": appOff] }
            throw fail(appOff)
        }
        markUsed(source)
        if let text = Self.actions[name] { recent = (agent, text, Date()); log.add("MCP \(agent): \(name)") }
        func start(_ request: [String: Any], _ subject: String) throws -> [String: Any] {
            // Reading the files above takes a moment, so a switch may have been turned off since.
            guard Self.enabled, isOn(source.id) else { throw fail(appOff) }
            if let folder = request["output_dir"] as? String {
                var isFolder: ObjCBool = false
                guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { throw fail("output_dir must be an existing folder's absolute path.") }
            }
            return ["job_id": try jobs.add(name, request, agent: agent, app: source.id, subject: subject).id, "state": "queued", "next": "Poll job with this job_id."]
        }
        /// Puts a finished transcript's wording in as captions, so it never has to pass through the agent.
        func withCaptions(_ piece: [String: Any]) throws -> [String: Any] {
            guard let id = piece["captions_job"] else { return piece }
            let job = try jobs.job(id)
            guard piece["captions"] == nil else { throw fail("Give captions or captions_job, not both.") }
            guard job.kind == "transcribe", job.state == "done", let file = job.outputs.first(where: { $0.hasSuffix(".srt") }) else { throw fail("captions_job must be a finished transcribe job.") }
            var out = piece; out["captions_job"] = nil
            out["captions"] = CaptionFile.short(CaptionFile.parse(try String(contentsOfFile: file, encoding: .utf8))).map { ["start": $0.start, "end": $0.end, "text": $0.text] as [String: Any] }
            return out
        }
        func clip() throws -> TrimItem {
            let i = args["index"] as? Int ?? (trim.items.firstIndex { $0.id == trim.selectedID } ?? -1) + 1
            guard i > 0, i <= trim.items.count, trim.items[i - 1].duration > 0 else { throw fail("Invalid index, or the clip is still loading.") }
            return trim.items[i - 1]
        }
        func seen(_ empty: Bool, _ what: String) throws {
            guard empty || args["queue_revision"] as? String == revision(trim) else { throw fail("This clip has \(what) you haven't just read, so nothing was changed. Read status, include the \(what) to keep, and pass its queue_revision.") }
        }
        func link() throws -> String {
            guard let url = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), let parts = URL(string: url),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil else { throw fail("url must start with http:// or https://.") }
            return url
        }
        if ["open_videos", "set_timeline", "select_clip", "seek", "preview", "set_markers", "set_drawings", "set_freezes", "set_cuts", "set_voiceovers", "set_captions", "open_project", "find_video"].contains(name) {
            guard !trim.busy else { throw fail("The window is busy exporting. Use export, which runs separately.") }
            app.tab = 2
        }
        switch name {
        case "status":
            return ["version": AppInfo.version, "mcp_switch": "on", "app": source.label, "app_switch": "on", "connected": agents, "active_jobs": jobs.active.map(describe),
                    "queue_revision": revision(trim), "window_busy": trim.busy, "window_status": trim.status,
                    "selected": trim.items.firstIndex { $0.id == trim.selectedID }.map { $0 + 1 } as Any? ?? NSNull(),
                    "clips": trim.items.map { ["path": $0.url.path, "duration": $0.duration, "start": $0.start, "end": $0.end, "turns": $0.turns, "markers": Self.describe($0.savedMarkers), "drawings": Self.describe($0.drawings), "extras": AgentJobs.describe($0.extras, captions: false), "caption_count": $0.extras.captions.count, "captions_shown": $0.extras.showCaptions, "saved_length": $0.savedLength, "error": $0.loadError as Any? ?? NSNull()] },
                    "project": trim.projectURL?.path as Any? ?? NSNull(), "unsaved_edits": trim.hasUnsavedWork,
                    "window_transcript_busy": transcript.busy]
        case "export":
            var request = args
            if args["segments"] == nil {
                request["segments"] = try timeline(trim).map { ["path": $0.url.path, "start": $0.start, "end": $0.end, "turns": $0.turns, "markers": Self.describe($0.markers), "drawings": Self.describe($0.drawings)].merging(AgentJobs.describe($0.extras, captions: true)) { a, _ in a } as [String: Any] }
            } else { request["segments"] = try (args["segments"] as? [[String: Any]] ?? []).map(withCaptions) }
            let pieces = request["segments"] as? [[String: Any]] ?? []
            let checked = try await AgentJobs.segments(pieces)
            return try start(request, checked.count == 1 ? checked[0].url.lastPathComponent : "\(checked.count) clips")
        case "compress", "split", "frames", "find_scenes", "gif", "mp3", "contact_sheet":
            let request = try withCaptions(args)
            return try start(request, try await AgentJobs.segments([request])[0].url.lastPathComponent)
        case "download": return try start(args, URL(string: try link())?.host ?? "a link")
        case "transcribe":
            guard (args["path"] == nil) != (args["url"] == nil) else { throw fail("Give either path or url.") }
            return try start(args, args["path"] != nil ? try AgentJobs.file(args["path"]).lastPathComponent : URL(string: try link())?.host ?? "a link")
        case "job": return describe(try jobs.job(args["job_id"]))
        case "jobs": return ["jobs": jobs.list.prefix(min(100, max(1, args["limit"] as? Int ?? 20))).map(describe)]
        case "cancel":
            let job = try jobs.job(args["job_id"])
            guard job.active else { return ["job_id": job.id, "state": job.state, "message": "Already finished."] }
            jobs.cancel(job.id)
            return ["job_id": job.id, "message": "Cancel requested. Poll job to see it stop."]
        case "read_transcript":
            if args["job_id"] != nil {
                let job = try jobs.job(args["job_id"])
                guard job.kind == "transcribe", job.state == "done", let file = job.outputs.first(where: { $0.hasSuffix(".srt") }) else { throw fail("That job has no finished transcript.") }
                return ["job_id": job.id, "srt": try String(contentsOfFile: file, encoding: .utf8)]
            }
            guard !transcript.busy else { throw fail("The window is still transcribing.") }
            guard transcript.hasResult else { throw fail("There is no transcript in the window. Give a job_id.") }
            return ["title": transcript.resultTitle, "srt": transcript.captions.isEmpty ? transcript.srt : Captions.srt(transcript.captions)]
        case "open_videos":
            guard let paths = args["paths"] as? [String], !paths.isEmpty else { throw fail("Provide paths.") }
            trim.add(try paths.map { try AgentJobs.file($0) })
        case "set_timeline":
            let seen = revision(trim)
            func unchanged() throws {
                guard trim.items.isEmpty || args["queue_revision"] as? String == revision(trim) else {
                    throw fail("The window's queue has clips you haven't just read, so nothing was changed. Read status, check it is all right to replace them, and pass its queue_revision.")
                }
            }
            try unchanged()
            let segments = try await AgentJobs.segments(try (args["segments"] as? [[String: Any]] ?? []).map(withCaptions))
            try await trim.replaceTimeline(segments) { self.revision(trim) == seen }
            return ["ok": true, "queue_revision": revision(trim)]
        case "set_markers":
            let i = args["index"] as? Int ?? (trim.items.firstIndex { $0.id == trim.selectedID } ?? -1) + 1
            guard i > 0, i <= trim.items.count, trim.items[i - 1].duration > 0 else { throw fail("Invalid index, or the clip is still loading.") }
            let item = trim.items[i - 1], list = try AgentJobs.markers(args["markers"] ?? [])
            guard item.markers.isEmpty || args["queue_revision"] as? String == revision(trim) else {
                throw fail("This clip has markers you haven't just read, so nothing was changed. Read status, include the markers to keep, and pass its queue_revision.")
            }
            guard list.allSatisfy({ $0.time <= item.duration }) else { throw fail("Every marker must be inside the video (0–\(item.duration) seconds).") }
            trim.select(item.id); item.setMarkers(list)
            return ["ok": true, "markers": Self.describe(item.savedMarkers), "queue_revision": revision(trim)]
        case "set_drawings":
            let i = args["index"] as? Int ?? (trim.items.firstIndex { $0.id == trim.selectedID } ?? -1) + 1
            guard i > 0, i <= trim.items.count, trim.items[i - 1].duration > 0 else { throw fail("Invalid index, or the clip is still loading.") }
            let item = trim.items[i - 1], list = try AgentJobs.drawings(args["drawings"] ?? [])
            guard item.drawings.isEmpty || args["queue_revision"] as? String == revision(trim) else {
                throw fail("This clip has drawings you haven't just read, so nothing was changed. Read status, include the drawings to keep, and pass its queue_revision.")
            }
            guard list.allSatisfy({ $0.end <= item.duration + 0.001 }) else { throw fail("Every drawing must be inside the video (0–\(item.duration) seconds).") }
            trim.select(item.id); trim.rememberDrawings(); item.drawings = Marks.snapped(list, to: item.extras.freezes); if let on = args["animate"] as? Bool { item.extras.still = !on }   // Shane can undo it with ⌘Z
            if let first = list.first { trim.seek(first.start) }
            return ["ok": true, "drawings": Self.describe(item.drawings), "queue_revision": revision(trim)]
        case "set_freezes", "set_voiceovers", "set_captions", "set_cuts":
            let item = try clip(), new = try await AgentJobs.extras(try withCaptions(args)), inside = item.duration + 0.001
            guard !trim.busy, trim.items.contains(where: { $0.id == item.id }) else { throw fail("The window changed meanwhile. Read status again.") }
            var e = item.extras
            switch name {
            case "set_freezes":
                try seen(e.freezes.isEmpty, "freezes"); guard new.freezes.allSatisfy({ $0.at < inside }) else { throw fail("Every freeze must be inside the video (0–\(item.duration) seconds).") }
                e.freezes = new.freezes
            case "set_cuts":
                try seen(e.cuts.isEmpty && e.removed.isEmpty, "cuts")
                guard new.cuts.allSatisfy({ $0 < inside }), new.removed.allSatisfy({ $0.to < inside }) else { throw fail("Every cut and removed part must be inside the video (0–\(item.duration) seconds).") }
                guard new.keptLength(from: item.start, to: item.end) >= TrimModel.minLength else { throw fail("Nothing would be left of this clip.") }
                e.cuts = new.cuts; e.removed = new.removed
            case "set_voiceovers":
                try seen(e.voices.isEmpty, "voiceovers"); guard new.voices.allSatisfy({ $0.start < inside }) else { throw fail("Every voiceover must start inside the video (0–\(item.duration) seconds).") }
                e.voices = new.voices; if args["voiceover_sound"] != nil { e.sound = new.sound }
            default:
                guard args["captions"] != nil || args["captions_job"] != nil else { throw fail("Give captions or captions_job.") }
                try seen(e.captions.isEmpty, "captions"); guard new.captions.allSatisfy({ $0.start < inside }) else { throw fail("Every caption must start inside the video (0–\(item.duration) seconds).") }
                e.captions = new.captions; e.showCaptions = true
                if args["caption_place"] != nil { e.place = new.place }; if args["caption_size"] != nil { e.size = new.size }
            }
            trim.select(item.id); trim.change { $0 = e }   // Shane can undo it with ⌘Z
            return ["ok": true, "saved_length": item.savedLength, "caption_count": e.captions.count, "queue_revision": revision(trim)]
        case "read_captions":
            let item = try clip()
            return ["captions": item.extras.captions.map { ["start": $0.start, "end": $0.end, "text": $0.text] as [String: Any] }, "queue_revision": revision(trim)]
        case "save_project":
            guard !trim.items.isEmpty else { throw fail("The window has no videos to save.") }
            let folder = (args["output_dir"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? ProcessInfo.processInfo.environment["VB_OUTPUT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss", isDirectory: true)
            if args["output_dir"] != nil {
                var isFolder: ObjCBool = false
                guard folder.path.hasPrefix("/"), FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw fail("output_dir must be an existing folder's absolute path.") }
            } else { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let wanted = (args["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let name = (wanted.isEmpty ? trim.items[0].url.deletingPathExtension().lastPathComponent : wanted).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            guard !name.hasPrefix("."), name.utf8.count <= 200 else { throw fail("Choose another name.") }
            // Always a new file, so an agent can't save over one of Shane's projects.
            var file = folder.appendingPathComponent(name + ".videoboss"), n = 2
            while FileManager.default.fileExists(atPath: file.path) { file = folder.appendingPathComponent("\(name) \(n).videoboss"); n += 1 }
            try trim.writeCopy(to: file)
            log.add("MCP \(agent): saved project \(file.path)")
            return ["ok": true, "path": file.path]
        case "open_project":
            let file = try AgentJobs.file(args["path"])
            guard file.pathExtension == "videoboss" else { throw fail("Give the path of a .videoboss project.") }
            guard trim.items.isEmpty || args["queue_revision"] as? String == revision(trim) else {
                throw fail("The window's queue has clips you haven't just read, so nothing was changed. Read status, check it is all right to replace them, and pass its queue_revision.")
            }
            guard !trim.hasUnsavedWork else { throw fail("The window has unsaved edits. Ask Shane to save the project first.") }
            try await trim.openProject(at: file)
            return ["ok": true, "message": trim.status, "queue_revision": revision(trim)]
        case "find_video":
            guard let i = args["index"] as? Int, i > 0, i <= trim.items.count else { throw fail("Invalid index.") }
            let item = trim.items[i - 1]; guard item.isLost else { throw fail("This clip's video isn't missing.") }
            guard try await trim.reconnect(item, to: try AgentJobs.file(args["path"])) else { throw fail("That video has another length than the one this clip was edited on, so nothing was changed. Ask Shane to choose it in the window.") }
            return ["ok": true, "message": trim.status, "queue_revision": revision(trim)]
        case "select_clip":
            guard let i = args["index"] as? Int, i > 0, i <= trim.items.count else { throw fail("Invalid index.") }
            trim.select(trim.items[i - 1].id)
        case "seek":
            guard let t = args["seconds"] as? Double, t.isFinite, let item = trim.selected, t >= 0, t <= item.duration else { throw fail("Invalid seek time.") }
            trim.seek(t)
        case "preview":
            let (composition, videoComposition, mix) = try await Combiner.build(try timeline(trim))
            let item = AVPlayerItem(asset: composition); item.videoComposition = videoComposition; item.audioMix = mix
            previewPlayer?.pause()
            let player = AVPlayer(playerItem: item)
            let view = AVPlayerView(); view.player = player; view.controlsStyle = .floating
            let window = previewWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 460), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.title = "Video Boss — Timeline preview"; window.contentView = view
            previewWindow = window; previewPlayer = player; window.center(); window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true); player.play()
        default: throw fail("Unknown tool.")
        }
        return ["ok": true]
    }

    private func timeline(_ trim: TrimModel) throws -> [Segment] {
        guard !trim.items.isEmpty, trim.items.allSatisfy({ $0.duration > 0 && $0.loadError == nil && $0.length >= TrimModel.minLength }) else {
            throw VBError(message: "The window's queue is empty or still loading. Give segments instead.")
        }
        return trim.items.map(\.segment)
    }
    private static func describe(_ drawings: [Drawing]) -> [[String: Any]] {
        drawings.map { d in
            var out: [String: Any] = ["kind": d.kind.rawValue, "x1": d.x1, "y1": d.y1, "start": d.start, "end": d.end, "color": d.hex ?? d.color.rawValue, "size": d.size.rawValue,
                                      "animate_in": AgentJobs.describe(d.enter), "animate_out": AgentJobs.describe(d.leave)]
            if let v = d.custom { out["size_pixels"] = v }; if let v = d.angle { out["rotation"] = v }
            if d.kind == .text { out["text"] = d.text } else { out["x2"] = d.x2; out["y2"] = d.y2 }
            return out
        }
    }
    private static func describe(_ markers: [ProjectFile.Marker]) -> [[String: Any]] {
        markers.map { ["time": $0.time, "color": $0.color ?? MarkerColor.cyan.rawValue, "note": $0.note ?? ""] }
    }
}

/// Header row: the MCP switch, which agents are connected and what they are doing.
struct AgentBar: View {
    @ObservedObject var bridge: MCPBridge
    @ObservedObject var jobs: AgentJobs
    @Binding var enabled: Bool
    @EnvironmentObject var log: SessionLog
    @State private var showApps = false
    private var active: Bool { enabled && (!bridge.agents.isEmpty || !jobs.active.isEmpty) }
    private var badge: String {
        guard enabled else { return "MCP off" }
        guard bridge.listening else { return "MCP waiting · another Video Boss is open" }
        guard AIApp.all.contains(where: { bridge.isOn($0.id) }) else { return "MCP on · no AI app switched on" }
        guard active else { return "MCP on · no agent connected" }
        let count = jobs.active.count
        return (["MCP active"] + (bridge.agents.isEmpty ? [] : [bridge.agents.joined(separator: ", ")]) + (count > 0 ? ["\(count) job\(count == 1 ? "" : "s")"] : [])).joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 10) {
            Toggle("MCP", isOn: $enabled).toggleStyle(.switch)
                .help("Lets the AI apps you switched on under AI assistant use Video Boss. If you ask one to read a transcript, its wording goes to that AI service. Turning this off stops agents' jobs.")
            Text(badge).font(.system(size: 12, weight: .semibold)).foregroundStyle(enabled ? .white : .primary).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(active ? Color(red: 0.22, green: 0.48, blue: 0.25) : enabled ? Color(red: 0.25, green: 0.33, blue: 0.50) : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
                .fixedSize()
            Button("AI assistant…") { showApps = true }
                .help("Connect Claude, ChatGPT and other AI apps, and switch each one on or off")
            if enabled {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(bridge.tasks.prefix(2).enumerated()), id: \.offset) { _, task in
                        Text(task).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    if bridge.tasks.count > 2 { Text("and \(bridge.tasks.count - 2) more").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 0)
        }
        .sheet(isPresented: $showApps) { AIAssistantView(bridge: bridge, enabled: enabled).environmentObject(log) }
    }
}
