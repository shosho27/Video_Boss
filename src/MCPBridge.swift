import Foundation
import AppKit
import AVKit

@MainActor
final class MCPBridge {
    private var previewWindow: NSWindow?
    private var previewPlayer: AVPlayer?

    func serve(app: AppState, log: SessionLog) async {
        do { try MCPTransport.prepare() }
        catch { log.add("MCP unavailable: \(error.localizedDescription)"); return }
        log.add("MCP enabled (local clients)")
        while !Task.isCancelled {
            let requests = (try? FileManager.default.contentsOfDirectory(at: MCPTransport.directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for request in requests where request.pathExtension == "request" {
                guard !Task.isCancelled else { return }
                let age = (try? request.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? 60
                guard age < 30 else { try? FileManager.default.removeItem(at: request); continue }
                let response = request.deletingPathExtension().appendingPathExtension("response")
                var reply: [String: Any]
                do {
                    let input = try MCPTransport.decode(Data(contentsOf: request))
                    let name = input["name"] as? String ?? ""
                    if name != "status" && name != "read_transcript" { log.add("MCP: \(name)") }
                    reply = try await execute(name, input["arguments"] as? [String: Any] ?? [:], app: app)
                } catch { reply = ["error": error.localizedDescription]; log.add("MCP: \(error.localizedDescription)") }
                if FileManager.default.fileExists(atPath: request.path) {
                    try? MCPTransport.encode(reply).write(to: response, options: .atomic)
                    try? FileManager.default.removeItem(at: request)
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func execute(_ name: String, _ args: [String: Any], app: AppState) async throws -> [String: Any] {
        let trim = app.trim
        let transcript = app.transcript
        func fail(_ message: String) -> VBError { VBError(message: message) }
        func file(_ path: String) throws -> URL {
            guard path.hasPrefix("/"), FileManager.default.isReadableFile(atPath: path) else { throw fail("File is not readable: \(path)") }
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        if ["open_videos", "set_timeline", "select_clip", "seek", "preview", "export"].contains(name) {
            guard !trim.busy else { throw fail("An export is running.") }
            app.tab = 2
        }
        switch name {
        case "status":
            return ["version": AppInfo.version, "busy": trim.busy, "progress": trim.progress,
                    "status": trim.status, "outputs": trim.lastOutputs.map(\.path),
                    "selected": trim.items.firstIndex { $0.id == trim.selectedID }.map { $0 + 1 } as Any? ?? NSNull(),
                    "clips": trim.items.map { ["path": $0.url.path, "duration": $0.duration, "start": $0.start, "end": $0.end, "turns": $0.turns, "error": $0.loadError as Any? ?? NSNull()] },
                    "transcriptBusy": transcript.busy, "transcriptStatus": transcript.status]
        case "open_videos":
            guard let paths = args["paths"] as? [String], !paths.isEmpty else { throw fail("Provide paths.") }
            trim.add(try paths.map(file))
        case "set_timeline":
            guard let pieces = args["segments"] as? [[String: Any]], !pieces.isEmpty else { throw fail("Provide at least one segment.") }
            var segments: [Segment] = []
            for piece in pieces {
                guard let path = piece["path"] as? String, let start = piece["start"] as? Double, let end = piece["end"] as? Double,
                      start.isFinite, end.isFinite, start >= 0, end - start >= TrimModel.minLength else { throw fail("Invalid segment range.") }
                let turns = piece["turns"] as? Int ?? 0
                guard (0...3).contains(turns) else { throw fail("Turns must be between 0 and 3.") }
                segments.append(Segment(url: try file(path), start: start, end: end, turns: turns))
            }
            try await trim.replaceTimeline(segments)
        case "select_clip":
            guard let i = args["index"] as? Int, i > 0, i <= trim.items.count else { throw fail("Invalid index.") }
            trim.select(trim.items[i - 1].id)
        case "seek":
            guard let t = args["seconds"] as? Double, t.isFinite, let item = trim.selected, t >= 0, t <= item.duration else { throw fail("Invalid seek time.") }
            trim.seek(t)
        case "preview":
            let segments = try timeline(trim)
            let (composition, videoComposition) = try await Combiner.build(segments)
            let item = AVPlayerItem(asset: composition); item.videoComposition = videoComposition
            previewPlayer?.pause()
            let player = AVPlayer(playerItem: item)
            let view = AVPlayerView(); view.player = player; view.controlsStyle = .floating
            let window = previewWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 460), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.title = "Video Boss — Timeline preview"; window.contentView = view
            previewWindow = window; previewPlayer = player; window.center(); window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true); player.play()
        case "export":
            _ = try timeline(trim)
            trim.lastOutput = nil; trim.lastOutputs = []
            trim.batchMode = false
            if trim.items.count == 1 { trim.select(trim.items[0].id); trim.saveClip() } else { trim.combine() }
        case "transcribe":
            guard !transcript.busy, let path = args["path"] as? String else { throw fail("Transcript busy or missing path.") }
            transcript.source = try file(path); app.tab = 1; transcript.timestamps = true; transcript.start()
        case "read_transcript":
            guard !transcript.busy else { throw fail("Transcription in progress.") }
            return ["source": transcript.source?.path as Any? ?? NSNull(), "srt": transcript.srt, "status": transcript.status]
        case "cancel":
            if trim.busy { trim.cancel() }
            if transcript.busy { transcript.cancel() }
        default: throw fail("Unknown tool.")
        }
        return ["ok": true]
    }

    private func timeline(_ trim: TrimModel) throws -> [Segment] {
        guard !trim.items.isEmpty, trim.items.allSatisfy({ $0.duration > 0 && $0.loadError == nil && $0.length >= TrimModel.minLength }) else {
            throw VBError(message: "Wait for videos to load or provide valid segments.")
        }
        return trim.items.map { Segment(url: $0.url, start: $0.start, end: $0.end, turns: $0.turns) }
    }
}
