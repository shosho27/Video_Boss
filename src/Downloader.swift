import Foundation
import AppKit

enum Quality: String, CaseIterable, Identifiable {
    case best = "Best available", p1080 = "Up to 1080p", p720 = "Up to 720p"
    var id: String { rawValue }
    var format: String {
        switch self {
        // Prefer H.264 + AAC so the MP4 plays in QuickTime and edits in AVFoundation; fall back to anything.
        case .best: return "bv*[vcodec^=avc1]+ba[acodec^=mp4a]/bv*+ba/b"
        case .p1080: return "bv*[vcodec^=avc1][height<=1080]+ba[acodec^=mp4a]/bv*[height<=1080]+ba/b[height<=1080]"
        case .p720: return "bv*[vcodec^=avc1][height<=720]+ba[acodec^=mp4a]/bv*[height<=720]+ba/b[height<=720]"
        }
    }
}

enum DownloadName {
    /// Makes a user-typed name safe for a filename; drops a trailing .mp4 so it isn't doubled.
    static func sanitize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasSuffix(".mp4") { s = String(s.dropLast(4)) }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        s = s.components(separatedBy: bad).joined(separator: "_")
        return s.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
    }

    /// Returns "name", or "name 2", "name 3"... when name.mp4 already exists in dir.
    static func unique(_ base: String, in dir: URL, ext: String = "mp4") -> String {
        var candidate = base, n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(candidate).\(ext)").path) {
            candidate = "\(base) \(n)"; n += 1
        }
        return candidate
    }
}

final class ErrBuffer: @unchecked Sendable {
    private let lock = NSLock(); private var s = ""
    func append(_ t: String) { lock.lock(); s += t; lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return s }
}

@MainActor
final class DownloadModel: ObservableObject {
    @Published var url = ""
    @Published var quality: Quality = .best
    @Published var customName = ""
    @Published var folder: URL = {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return movies.appendingPathComponent("Video Boss", isDirectory: true)
    }()
    @Published var progress: Double = 0
    @Published var status = "Ready."
    @Published var isRunning = false
    @Published var savedFile: URL?
    var onSaved: ((URL) -> Void)?

    private var process: Process?
    private var cancelled = false
    private var prefix = ""
    var log: SessionLog?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = folder
        if panel.runModal() == .OK, let u = panel.url { folder = u; log?.add("Folder: \(u.path)") }
    }

    /// One yt-dlp run. GameChanger jobs carry access cookies as a header and a fixed name.
    struct Job { let link: String; let extra: [String]; let name: String?; let label: String }
    private var jobs: [Job] = []
    private var total = 0
    private var currentLink: String?

    func start() {
        let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, URL(string: link)?.scheme?.hasPrefix("http") == true else {
            status = "Paste a link that starts with http:// or https://"; return
        }
        if GameChanger.handles(link), let u = URL(string: link) {
            openGameChanger(u); return
        }
        enqueue([Job(link: link, extra: [], name: DownloadName.sanitize(customName).nilIfEmpty, label: link)])
    }

    /// Opens Video Boss's GameChanger window: the page (sign in there once), then a pick-list of its videos.
    func openGameChanger(_ u: URL) {
        let gc = GameChanger.shared
        gc.onDownload = { [weak self] videos, base in self?.enqueueGameChanger(videos, base: base) }
        gc.downloader = self
        gc.open(u, log: log)
        status = "GameChanger opened in its own window. Pick the videos there."
    }

    private func enqueueGameChanger(_ all: [GCVideo], base: String) {
        // Skip videos already downloading or waiting, so a second click doesn't make a copy.
        let busy = Set(jobs.map(\.link) + [currentLink].compactMap { $0 })
        let videos = all.filter { !busy.contains($0.url) }
        if videos.count < all.count { log?.add("GameChanger: \(all.count - videos.count) video(s) already downloading or queued, skipped") }
        guard !videos.isEmpty else { return }
        let custom = DownloadName.sanitize(customName)
        let root = custom.isEmpty ? DownloadName.sanitize(base) : custom
        let jobs = videos.enumerated().map { i, v -> Job in
            var name = root
            if custom.isEmpty, let d = v.endedAt { name += " " + d.formatted(.iso8601.year().month().day()) }
            if custom.isEmpty { name += " " + v.kind.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "") }
            if videos.count > 1 && !custom.isEmpty { name += " \(i + 1)" }
            let cookie = v.cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            var extra = ["--user-agent", GameChanger.userAgent,
                         "--add-header", "Referer:https://web.gc.com/", "--add-header", "Origin:https://web.gc.com"]
            if !cookie.isEmpty { extra += ["--add-header", "Cookie:\(cookie)"] }
            return Job(link: v.url, extra: extra, name: name, label: "GameChanger \(v.kind)")
        }
        enqueue(jobs)
    }

    private func enqueue(_ new: [Job]) {
        guard !new.isEmpty else { return }
        if isRunning { jobs += new; total += new.count; status += " (+\(new.count) queued)"; return }
        jobs = new; total = new.count; runNext()
    }

    private func runNext() {
        guard !jobs.isEmpty else { return }
        run(jobs.removeFirst())
    }

    private func run(_ job: Job) {
        currentLink = job.link
        guard let ytdlp = Tools.find("yt-dlp") else {
            status = "yt-dlp is missing from Video Boss. Reinstall the app."; log?.add(status); return
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { status = "Can't create folder: \(error.localizedDescription)"; log?.add(status); return }

        let nameTemplate = job.name.map { DownloadName.unique($0, in: folder) } ?? "%(title).150B"
        var args = [
            "--no-quiet", "-f", quality.format, "--merge-output-format", "mp4", "--no-playlist", "--newline",
            "--progress-template", "download:VBPROG %(progress._percent_str)s",
            "--print", "after_move:VBFILE %(filepath)s",
            "-P", folder.path, "-o", "\(nameTemplate).%(ext)s", "--no-overwrites"
        ] + job.extra
        if let ffmpeg = Tools.find("ffmpeg") { args += ["--ffmpeg-location", ffmpeg] }
        args.append(job.link)

        cancelled = false; isRunning = true; progress = 0; savedFile = nil
        let n = total - jobs.count
        prefix = total > 1 ? "(\(n) of \(total)) " : ""
        status = prefix + "Starting…"; log?.add("Download: \(job.label) [\(quality.rawValue)]\(total > 1 ? " \(n) of \(total)" : "")")

        let p = Process()
        p.executableURL = URL(fileURLWithPath: ytdlp)
        p.arguments = args
        p.environment = Tools.environment
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        process = p

        let errBuf = ErrBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let s = String(data: h.availableData, encoding: .utf8), !s.isEmpty else { return }
            for line in s.split(whereSeparator: \.isNewline) {
                let l = String(line)
                Task { @MainActor in self?.handle(line: l) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            if let s = String(data: h.availableData, encoding: .utf8) { errBuf.append(s) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus, tail = errBuf.text
            Task { @MainActor in self?.finish(code: code, stderr: tail) }
        }
        do { try p.run() } catch {
            isRunning = false; status = "Couldn't start yt-dlp: \(error.localizedDescription)"; log?.add(status)
        }
    }

    func cancel() {
        guard isRunning else { return }
        cancelled = true; jobs = []; process?.terminate(); log?.add("Cancel requested")
    }

    private func handle(line: String) {
        if line.hasPrefix("VBPROG ") {
            let pct = line.dropFirst(7).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let v = Double(pct) { progress = v / 100; status = prefix + String(format: "Downloading… %.0f%%", v) }
        } else if line.hasPrefix("VBFILE ") {
            savedFile = URL(fileURLWithPath: String(line.dropFirst(7)))
        } else if line.contains("[Merger]") || line.contains("[VideoConvertor]") {
            status = prefix + "Converting to MP4…"
        }
    }

    private func finish(code: Int32, stderr: String) {
        isRunning = false; process = nil; currentLink = nil
        if cancelled {
            status = "Cancelled."; log?.add(status)
        } else if code == 0, let f = savedFile {
            onSaved?(f)
            progress = 1; status = prefix + "Saved \(f.lastPathComponent)"; log?.add("Saved \(f.path)")
        } else {
            let msg = stderr.split(separator: "\n").last.map(String.init) ?? "exit code \(code)"
            status = prefix + "Failed: \(msg)"; log?.add("yt-dlp failed (\(code)): \(Self.redact(String(stderr.suffix(600))))")
        }
        if !cancelled { runNext() }
    }

    /// Keeps GameChanger's access cookies out of the session log (it can be copied and shared).
    static func redact(_ s: String) -> String {
        s.replacingOccurrences(of: #"(CloudFront-[A-Za-z-]+)=[^;\s'"]+"#, with: "$1=…", options: .regularExpression)
    }

    func reveal() { if let f = savedFile { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
    func openFolder() { NSWorkspace.shared.open(folder) }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
