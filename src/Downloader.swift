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
    static func unique(_ base: String, in dir: URL) -> String {
        var candidate = base, n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(candidate).mp4").path) {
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

    private var process: Process?
    private var cancelled = false
    var log: SessionLog?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = folder
        if panel.runModal() == .OK, let u = panel.url { folder = u; log?.add("Folder: \(u.path)") }
    }

    func start() {
        let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, URL(string: link)?.scheme?.hasPrefix("http") == true else {
            status = "Paste a link that starts with http:// or https://"; return
        }
        guard let ytdlp = Tools.find("yt-dlp") else {
            status = "yt-dlp not found. Install it with: brew install yt-dlp"; log?.add(status); return
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { status = "Can't create folder: \(error.localizedDescription)"; log?.add(status); return }

        let custom = DownloadName.sanitize(customName)
        let nameTemplate = custom.isEmpty ? "%(title).150B" : DownloadName.unique(custom, in: folder)
        var args = [
            "--no-quiet", "-f", quality.format, "--merge-output-format", "mp4", "--no-playlist", "--newline",
            "--progress-template", "download:VBPROG %(progress._percent_str)s",
            "--print", "after_move:VBFILE %(filepath)s",
            "-P", folder.path, "-o", "\(nameTemplate).%(ext)s", "--no-overwrites"
        ]
        if let ffmpeg = Tools.find("ffmpeg") { args += ["--ffmpeg-location", ffmpeg] }
        args.append(link)

        cancelled = false; isRunning = true; progress = 0; savedFile = nil
        status = "Starting…"; log?.add("Download: \(link) [\(quality.rawValue)]")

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
        cancelled = true; process?.terminate(); log?.add("Cancel requested")
    }

    private func handle(line: String) {
        if line.hasPrefix("VBPROG ") {
            let pct = line.dropFirst(7).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let v = Double(pct) { progress = v / 100; status = String(format: "Downloading… %.0f%%", v) }
        } else if line.hasPrefix("VBFILE ") {
            savedFile = URL(fileURLWithPath: String(line.dropFirst(7)))
        } else if line.contains("[Merger]") || line.contains("[VideoConvertor]") {
            status = "Converting to MP4…"
        }
    }

    private func finish(code: Int32, stderr: String) {
        isRunning = false; process = nil
        if cancelled {
            status = "Cancelled."; log?.add(status)
        } else if code == 0, let f = savedFile {
            progress = 1; status = "Saved \(f.lastPathComponent)"; log?.add("Saved \(f.path)")
        } else {
            let msg = stderr.split(separator: "\n").last.map(String.init) ?? "exit code \(code)"
            status = "Failed: \(msg)"; log?.add("yt-dlp failed (\(code)): \(stderr.suffix(600))")
        }
    }

    func reveal() { if let f = savedFile { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
    func openFolder() { NSWorkspace.shared.open(folder) }
}
