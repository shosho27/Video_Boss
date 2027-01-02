import AVFoundation
import Foundation

/// One piece of agent work. Its record is kept on disk; transcript wording is not part of it.
struct AgentJob: Codable, Identifiable {
    var id: String
    var kind: String
    var agent: String
    var app: String?                 // which AI app's switch covers it; missing in records from before 0.19.0
    var subject: String
    var created: Date
    var state = "queued"
    var message = "Waiting to start."
    var progress = 0.0
    var outputs: [String] = []
    var folder: String?
    var words: Int?
    var cuts: [Double]?
    var finished: Date?
    var active: Bool { state == "queued" || state == "running" }
    /// Edits, downloads and transcriptions can run side by side; two of the same sort take turns.
    var lane: String { kind == "download" || kind == "transcribe" ? kind : "edit" }
    var doing: String {
        let verb = ["export": "exporting", "compress": "compressing", "split": "splitting", "frames": "saving frames from", "gif": "making a GIF from", "mp3": "saving the sound of", "contact_sheet": "making a contact sheet of", "find_scenes": "finding scenes in", "download": "downloading", "transcribe": "transcribing"][kind] ?? kind
        return "\(agent) is \(verb) \(subject)" + (state == "queued" ? " · waiting" : progress > 0 ? " · \(Int(progress * 100))%" : "")
    }
}

/// Runs agents' jobs away from the window: each job gets its own models and its own new folder.
@MainActor
final class AgentJobs: ObservableObject {
    @Published private(set) var list: [AgentJob] = []        // newest first
    var log: SessionLog?
    private var requests: [String: [String: Any]] = [:]
    private var stops: [String: () -> Void] = [:]
    private var canceled = Set<String>()

    func load() {
        guard list.isEmpty else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: MCPTransport.jobs, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        list = files.filter { $0.pathExtension == "json" }.compactMap { try? decoder.decode(AgentJob.self, from: Data(contentsOf: $0)) }.sorted { $0.id > $1.id }
        for job in list where job.active {
            change(job.id) { $0.state = "failed"; $0.message = "Video Boss closed before this finished. Source files are unchanged."; $0.finished = Date() }
        }
    }
    func job(_ id: Any?) throws -> AgentJob {
        guard let id = id as? String, let job = list.first(where: { $0.id == id }) else { throw VBError(message: "Unknown job id.") }
        return job
    }
    var active: [AgentJob] { list.filter(\.active) }

    func add(_ kind: String, _ request: [String: Any], agent: String, app: String, subject: String) throws -> AgentJob {
        let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let job = AgentJob(id: "\(stamp.string(from: Date()))-\(UUID().uuidString.prefix(4).lowercased())", kind: kind, agent: agent, app: app, subject: subject, created: Date())
        try save(job)
        requests[job.id] = request
        list.insert(job, at: 0)
        log?.add("MCP \(agent): \(kind) job \(job.id)")
        startNext()
        return job
    }
    func cancel(_ id: String) {
        guard let job = list.first(where: { $0.id == id }), job.active else { return }
        canceled.insert(id)
        if job.state == "queued" { finish(id, "canceled", "Canceled before it started.") } else { stops[id]?() }
    }
    func cancelAll(app: String? = nil) { active.filter { app == nil || $0.app == app }.forEach { cancel($0.id) } }

    private func save(_ job: AgentJob) throws {
        try MCPTransport.prepare()
        try JSONEncoder().encode(job).write(to: MCPTransport.jobs.appendingPathComponent(job.id + ".json"), options: .atomic)
    }
    private func change(_ id: String, write: Bool = true, _ edit: (inout AgentJob) -> Void) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        edit(&list[i])
        if write { do { try save(list[i]) } catch { log?.add("Could not save job \(id): \(error.localizedDescription)") } }
    }
    private func finish(_ id: String, _ state: String, _ message: String) {
        change(id) { $0.state = state; $0.message = message; $0.finished = Date(); if state == "done" { $0.progress = 1 } }
        requests[id] = nil; stops[id] = nil; canceled.remove(id)
        if let job = list.first(where: { $0.id == id }) { log?.add("MCP \(job.agent): \(job.kind) job \(id) \(state)") }
    }
    private func startNext() {
        for job in list.reversed() where job.state == "queued" && !list.contains(where: { $0.state == "running" && $0.lane == job.lane }) {
            change(job.id) { $0.state = "running"; $0.message = "Starting…" }
            Task {
                var folder: URL?
                do {
                    let made = try self.makeFolder(job); folder = made
                    self.change(job.id) { $0.folder = made.path }
                    let outputs = try await self.run(job, self.requests[job.id] ?? [:], made)
                    self.change(job.id) { $0.outputs = outputs.map(\.path) }
                    self.finish(job.id, "done", self.list.first { $0.id == job.id }?.cuts.map { "Found \($0.count) cut\($0.count == 1 ? "" : "s")" } ?? (outputs.count == 1 ? "Saved \(outputs[0].lastPathComponent)" : "Saved \(outputs.count) files"))
                } catch {
                    let stopped = self.canceled.contains(job.id)
                    self.finish(job.id, stopped ? "canceled" : "failed", stopped ? "Canceled. Source files are unchanged." : error.localizedDescription)
                }
                // Leave nothing behind when a job saved nothing; rmdir only ever removes an empty folder.
                if let folder { rmdir(folder.path) }
                self.startNext()
            }
        }
    }
    private func makeFolder(_ job: AgentJob) throws -> URL {
        let parent = (requests[job.id]?["output_dir"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ProcessInfo.processInfo.environment["VB_OUTPUT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let folder = parent.appendingPathComponent("\(job.agent.replacingOccurrences(of: "/", with: "-")) \(job.kind) \(job.id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// Waits for one of the app's own models to finish, copying its progress into the job.
    private func follow(_ id: String, busy: () -> Bool, state: () -> (Double, String), stop: @escaping () -> Void) async {
        stops[id] = stop
        if canceled.contains(id) { stop() }
        while busy() {
            let now = state()
            if let job = list.first(where: { $0.id == id }), job.progress != now.0 || job.message != now.1 {
                // Whole-percent steps are plenty for the record on disk.
                change(id, write: Int(job.progress * 100) != Int(now.0 * 100) || job.message != now.1) { $0.progress = now.0; $0.message = now.1 }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func run(_ job: AgentJob, _ a: [String: Any], _ folder: URL) async throws -> [URL] {
        switch job.kind {
        case "download":
            let model = DownloadModel(); model.log = log; model.folder = folder
            model.url = a["url"] as? String ?? ""; model.customName = a["name"] as? String ?? ""
            model.quality = ["1080p": .p1080, "720p": .p720][a["quality"] as? String ?? ""] ?? .best
            model.start()
            await follow(job.id, busy: { model.isRunning }, state: { (model.progress, model.status) }, stop: model.cancel)
            guard let file = model.savedFile, model.progress == 1, !canceled.contains(job.id) else { throw VBError(message: model.status) }
            return [file]
        case "transcribe":
            let model = TranscriptModel(); model.log = log; model.timestamps = true
            if let path = a["path"] as? String { model.source = URL(fileURLWithPath: path); model.start() }
            else { model.link = a["url"] as? String ?? ""; model.getTranscript() }
            await follow(job.id, busy: { model.busy }, state: { (model.progress ?? 0, model.status) }, stop: model.cancel)
            guard !canceled.contains(job.id) else { throw VBError(message: "Canceled.") }
            // A silent file finishes with no words, which is a result rather than a failure.
            guard model.hasResult || model.status.hasPrefix("Done") else { throw VBError(message: model.status) }
            let srt = model.captions.isEmpty ? model.srt : Captions.srt(model.captions)
            model.timestamps = false
            let plain = model.displayText
            let text = folder.appendingPathComponent("Transcript.txt"), timed = folder.appendingPathComponent("Transcript.srt")
            try plain.write(to: text, atomically: true, encoding: .utf8); try srt.write(to: timed, atomically: true, encoding: .utf8)
            change(job.id) { $0.words = plain.split(whereSeparator: \.isWhitespace).count }
            return [text, timed]
        default:
            let model = TrimModel(transient: true); model.log = log; model.outputOverride = folder
            let pieces = job.kind == "export" ? a["segments"] as? [[String: Any]] ?? [] : [a]
            try await model.replaceTimeline(try await Self.segments(pieces))
            guard !canceled.contains(job.id), let item = model.selected else { throw VBError(message: "Canceled.") }
            if job.kind == "find_scenes" {
                let level = SceneSensitivity(rawValue: a["sensitivity"] as? String ?? "") ?? .normal
                model.findScenes(level)
                await follow(job.id, busy: { model.busy }, state: { (model.progress, model.status) }, stop: model.cancel)
                guard let scan = item.sceneScan, !canceled.contains(job.id) else { throw VBError(message: model.status) }
                change(job.id) { $0.cuts = SceneFinder.times(scan, level) }
                return []
            }
            switch job.kind {
            case "export": if model.items.count == 1 { model.saveClip() } else { model.combine() }
            case "compress":
                guard ["preset", "target_mb", "quality"].filter({ a[$0] != nil }).count <= 1 else { throw VBError(message: "Give only one of preset, target_mb and quality.") }
                if let target = a["target_mb"] as? Double {
                    guard target.isFinite, target > 0 else { throw VBError(message: "target_mb must be more than 0.") }
                    model.choose(.ownSize); model.exportOwnMB = target
                } else if let name = a["preset"] as? String {
                    guard let p = ExportPreset.named(name), p != .ownSize else { throw VBError(message: "There is no preset called \(name).") }
                    model.choose(p)
                } else { model.choose(["Small": .small, "Sharp": .sharp][a["quality"] as? String ?? ""] ?? .good) }
                if let n = a["passes"] as? Int {
                    guard model.exportPreset.limitMB != nil, n == 1 || n == 2 else { throw VBError(message: "passes must be 1 or 2, and goes with target_mb or an Under preset.") }
                    model.exportChanges.twoPass = n == 2
                }
                if let plan = model.exportPlan(for: item).problem { throw VBError(message: plan) }
                model.exportCopy()
            case "split":
                let times = (a["at"] as? [Any] ?? []).compactMap { $0 as? Double }
                guard !times.isEmpty, times.allSatisfy({ $0 > item.start && $0 < item.end }) else { throw VBError(message: "Every split time must be inside the range \(item.start)–\(item.end) seconds.") }
                item.markers = Array(Set(times)).sorted()
                model.splitAtMarkers()
            case "frames":
                if let rate = a["per_second"] as? Double { model.sampling.fps = rate; model.samplingPreset = nil }
                model.imageFormat = a["format"] as? String == "JPEG" ? .jpeg : .png
                model.framesFullQuality = a["full_quality"] as? Bool ?? false
                model.exportFrames()
            case "gif":
                if let side = a["size"] as? Int { guard (100...1280).contains(side) else { throw VBError(message: "size must be between 100 and 1280.") }; model.gifSide = side }
                model.saveGIF()
            case "mp3":
                if let rate = a["kbps"] as? Int { guard [128, 192, 320].contains(rate) else { throw VBError(message: "kbps must be 128, 192 or 320.") }; model.mp3Rate = rate }
                model.saveMP3()
            case "contact_sheet":
                if let n = a["pictures"] as? Int { guard (1...500).contains(n) else { throw VBError(message: "pictures must be between 1 and 500.") }; model.sheetCount = n }
                else { model.sheetMarkers = !item.markers.isEmpty }
                model.saveContactSheet()
            default: throw VBError(message: "Unknown job.")
            }
            await follow(job.id, busy: { model.busy }, state: { (model.progress, model.status) }, stop: model.cancel)
            guard !model.lastOutputs.isEmpty, !canceled.contains(job.id) else { throw VBError(message: model.status) }
            return model.lastOutputs
        }
    }

    static func file(_ value: Any?) throws -> URL {
        var folder: ObjCBool = false
        guard let path = value as? String, path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &folder), !folder.boolValue,
              FileManager.default.isReadableFile(atPath: path) else { throw VBError(message: "Give the absolute path of a readable file.") }
        return URL(fileURLWithPath: path).standardizedFileURL
    }
    /// Times are seconds in the source video, not in the trimmed range.
    static func markers(_ value: Any?) throws -> [ProjectFile.Marker] {
        guard let value else { return [] }
        guard let list = value as? [[String: Any]], list.count <= 1000 else { throw VBError(message: "markers must be a list of up to 1000 {time, color, note}.") }
        return try list.map { m in
            guard let time = m["time"] as? Double, time.isFinite, time >= 0 else { throw VBError(message: "Every marker needs a time in seconds, 0 or more.") }
            let color = m["color"] as? String, note = m["note"] as? String
            guard color == nil || MarkerColor(rawValue: color!) != nil else { throw VBError(message: "Marker colors are \(MarkerColor.allCases.map(\.rawValue).joined(separator: ", ")).") }
            guard (note?.count ?? 0) <= 500 else { throw VBError(message: "A marker note can have up to 500 characters.") }
            return .init(time: time, color: color, note: note)
        }
    }
    /// Positions run 0 to 1 from the top left of the picture as shown, after any turns.
    static func drawings(_ value: Any?) throws -> [Drawing] {
        guard let value else { return [] }
        guard let list = value as? [[String: Any]], list.count <= 200 else { throw VBError(message: "drawings must be a list of up to 200.") }
        return try list.map { d in
            func pick<T: RawRepresentable & CaseIterable>(_ key: String, _ fallback: T?) throws -> T where T.RawValue == String {
                if d[key] == nil, let fallback { return fallback }
                guard let v = (d[key] as? String).flatMap(T.init) else { throw VBError(message: "A drawing's \(key) must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return v
            }
            func place(_ key: String) throws -> Double {
                guard let v = d[key] as? Double, v.isFinite, (0...1).contains(v) else { throw VBError(message: "A drawing's \(key) must be between 0 and 1, from the top left of the picture.") }
                return v
            }
            let kind: Drawing.Kind = try pick("kind", nil), x1 = try place("x1"), y1 = try place("y1"), words = d["text"] as? String ?? ""
            guard let start = d["start"] as? Double, let end = d["end"] as? Double, start.isFinite, end.isFinite, start >= 0, end > start else { throw VBError(message: "A drawing needs start and end times in seconds, end after start.") }
            guard kind != .text || !words.isEmpty, words.count <= 500 else { throw VBError(message: "A Text drawing needs text of up to 500 characters.") }
            func amount(_ key: String, _ r: ClosedRange<Double>) throws -> Double? {
                guard let given = d[key] else { return nil }
                guard let v = given as? Double, v.isFinite, r.contains(v) else { throw VBError(message: "A \(kind.rawValue) drawing's \(key) must be a number from \(Int(r.lowerBound)) to \(Int(r.upperBound)).") }
                return v
            }
            var out = Drawing(kind: kind, x1: x1, y1: y1, x2: kind == .text ? x1 : try place("x2"), y2: kind == .text ? y1 : try place("y2"), start: start, end: end,
                           size: try pick("size", .medium), text: kind == .text ? words : "")
            if let hex = d["color"] as? String, let c = Drawing.color(hex) { out.paint(Drawing.hex(c)) } else if d["color"] != nil {
                guard let ink = (d["color"] as? String).flatMap(Drawing.Ink.init) else { throw VBError(message: "A drawing's color must be one of \(Drawing.Ink.allCases.map(\.rawValue).joined(separator: ", ")), or like #1A2B3C.") }
                out.color = ink
            }
            out.custom = try amount("size_pixels", kind == .text ? Drawing.fonts : Drawing.lines)
            out.angle = try amount("rotation", -180...180).flatMap { $0 == 0 ? nil : $0 }
            func motion(_ key: String, _ leaving: Bool) throws -> Motion? {
                guard let given = d[key] else { return Motion() }   // the same as drawing it in the window
                let styles = leaving ? Motion.Style.leaving : Motion.Style.allCases, names = (styles.map(\.rawValue) + ["None"]).joined(separator: ", ")
                guard let m = given as? [String: Any], let name = m["style"] as? String, name == "None" || styles.contains(where: { $0.rawValue == name }) else { throw VBError(message: "\(key) needs a style: \(names).") }
                guard let style = Motion.Style(rawValue: name) else { return nil }
                var out = Motion(); out.style = style
                if m["direction"] != nil { guard let s = (m["direction"] as? String).flatMap(Motion.Side.init) else { throw VBError(message: "\(key)'s direction must be one of Left, Right, Top, Bottom.") }; out.side = s }
                if m["easing"] != nil { guard let s = (m["easing"] as? String).flatMap(Motion.Ease.init) else { throw VBError(message: "\(key)'s easing must be one of In and out, In, Out.") }; out.ease = s }
                if m["seconds"] != nil { guard let s = m["seconds"] as? Double, Motion.times.contains(s) else { throw VBError(message: "\(key)'s seconds must be from 0.1 to 5.") }; out.seconds = s }
                return out
            }
            out.enter = try motion("animate_in", false); out.leave = try motion("animate_out", true)
            return out
        }
    }
    static func describe(_ m: Motion?) -> [String: Any] { m.map { ["style": $0.style.rawValue, "direction": $0.side.rawValue, "seconds": $0.seconds, "easing": $0.ease.rawValue] } ?? ["style": "None"] }
    static func extras(_ piece: [String: Any]) async throws -> Extras {
        var e = Extras()
        func list(_ key: String, _ most: Int) throws -> [[String: Any]] {
            guard let value = piece[key] else { return [] }
            guard let l = value as? [[String: Any]], l.count <= most else { throw VBError(message: "\(key) must be a list of up to \(most).") }
            return l
        }
        func pick<T: RawRepresentable & CaseIterable>(_ key: String, _ fallback: T) throws -> T where T.RawValue == String {
            guard let given = piece[key] else { return fallback }
            guard let v = (given as? String).flatMap(T.init) else { throw VBError(message: "\(key) must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return v
        }
        e.freezes = try list("freezes", 100).map {
            guard let at = $0["at"] as? Double, let s = $0["seconds"] as? Double, at.isFinite, at >= 0, s >= 0.1, s <= Freeze.longest else { throw VBError(message: "A freeze needs at (seconds in the source video) and seconds from 0.1 to 60.") }
            return Freeze(at: at, seconds: s)
        }.sorted { $0.at < $1.at }
        for v in try list("voiceovers", 50) {
            guard let start = v["start"] as? Double, start.isFinite, start >= 0 else { throw VBError(message: "A voiceover needs a start time in seconds, 0 or more.") }
            let url = try file(v["path"]); e.voices.append(Voice(path: url.path, start: start, length: try await TrimModel.soundLength(url)))
        }
        e.captions = try list("captions", 5000).map {
            guard let a = $0["start"] as? Double, let b = $0["end"] as? Double, a.isFinite, b.isFinite, a >= 0, b > a, let text = $0["text"] as? String, !text.isEmpty, text.count <= 500 else { throw VBError(message: "A caption needs start, end (after start) and text of up to 500 characters.") }
            return Caption(start: a, end: b, text: text)
        }.sorted { $0.start < $1.start }
        e.sound = try pick("voiceover_sound", .lower); e.place = try pick("caption_place", .bottom); e.size = try pick("caption_size", .medium)
        e.cuts = try (piece["cuts"] as? [Any] ?? []).map { guard let t = $0 as? Double, t.isFinite, t > 0 else { throw VBError(message: "cuts must be times in seconds, above 0.") }; return t }
        if piece["cuts"] != nil, !(piece["cuts"] is [Any]) || e.cuts.count > 1000 { throw VBError(message: "cuts must be a list of up to 1000 times.") }
        e.removed = try list("removed", 1000).map {
            guard let a = $0["start"] as? Double, let b = $0["end"] as? Double, a.isFinite, b.isFinite, a >= 0, b - a >= Marks.shortestPiece, $0["leave_gap"] == nil || $0["leave_gap"] is Bool else { throw VBError(message: "A removed part needs start and end, at least 0.05 seconds apart, and optionally leave_gap.") }
            return Cutout(from: a, to: b, gap: $0["leave_gap"] as? Bool ?? false)
        }
        e.tidyCuts()
        if let given = piece["animate"] { guard let on = given as? Bool else { throw VBError(message: "animate must be true or false.") }; e.still = !on }
        return e
    }
    /// The same, as a request.
    static func describe(_ e: Extras, captions: Bool) -> [String: Any] {
        var out: [String: Any] = ["freezes": e.freezes.map { ["at": $0.at, "seconds": $0.seconds] }, "voiceovers": e.voices.map { ["path": $0.path, "start": $0.start] as [String: Any] },
                                  "voiceover_sound": e.sound.rawValue, "caption_place": e.place.rawValue, "caption_size": e.size.rawValue, "animate": !e.still,
                                  "cuts": e.cuts, "removed": e.removed.map { ["start": $0.from, "end": $0.to, "leave_gap": $0.gap] as [String: Any] }]
        if captions, e.showCaptions { out["captions"] = e.captions.map { ["start": $0.start, "end": $0.end, "text": $0.text] as [String: Any] } }
        return out
    }
    /// Checks ranges and fills in a missing end from the file's own length.
    static func segments(_ pieces: [[String: Any]]) async throws -> [Segment] {
        guard !pieces.isEmpty else { throw VBError(message: "Provide at least one segment.") }
        var lengths: [URL: Double] = [:], result: [Segment] = []
        for piece in pieces {
            let url = try file(piece["path"]), start = piece["start"] as? Double ?? 0
            var end = piece["end"] as? Double
            if end == nil {
                if lengths[url] == nil { lengths[url] = try await AVURLAsset(url: url).load(.duration).seconds }
                end = lengths[url]
            }
            guard let end, start.isFinite, end.isFinite, start >= 0, end - start >= TrimModel.minLength else { throw VBError(message: "Invalid segment range.") }
            let turns = piece["turns"] as? Int ?? 0
            guard (0...3).contains(turns) else { throw VBError(message: "Turns must be between 0 and 3.") }
            let extra = try await extras(piece)
            guard extra.keptLength(from: start, to: end) >= TrimModel.minLength else { throw VBError(message: "Nothing would be left of that range once the removed parts are gone.") }
            result.append(Segment(url: url, start: start, end: end, turns: turns, markers: try markers(piece["markers"]), drawings: Marks.snapped(try drawings(piece["drawings"]), to: extra.freezes), extras: extra))
        }
        return result
    }
}
