import Foundation

/// Downloads only the audio of a video link with yt-dlp (for Whisper when the video has no captions).
enum LinkAudio {
    static func fetch(_ url: String, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let ytdlp = Tools.find("yt-dlp") else { throw VBError(message: "yt-dlp is missing from Video Boss. Reinstall the app.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ytdlp)
        p.environment = Tools.environment
        var args = ["--ignore-config", "--no-playlist", "--no-colors", "--newline", "--socket-timeout", "20", "--retries", "3",
                    // M4A (AAC) decodes natively on macOS; anything else is decoded with the bundled ffmpeg.
                    "-f", "ba[ext=m4a]/ba/b",
                    "--progress-template", "download:VBPROG %(progress._percent_str)s",
                    "--print", "after_move:VBFILE %(filepath)s",
                    "-P", folder.path, "-o", "%(title).150B.%(ext)s", "--no-overwrites"]
        if let ffmpeg = Tools.find("ffmpeg") { args += ["--ffmpeg-location", ffmpeg] }
        p.arguments = args + ["--", url]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        let errBuf = ErrBuffer(), file = ErrBuffer()
        out.fileHandleForReading.readabilityHandler = { h in
            guard let s = String(data: h.availableData, encoding: .utf8), !s.isEmpty else { return }
            for line in s.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("VBPROG ") {
                    let pct = line.dropFirst(7).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
                    if let v = Double(pct) { progress(v / 100) }
                } else if line.hasPrefix("VBFILE ") { file.append(String(line.dropFirst(7))) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            if let s = String(data: h.availableData, encoding: .utf8) { errBuf.append(s) }
        }
        let code: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                p.terminationHandler = { proc in
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    c.resume(returning: proc.terminationStatus)
                }
                do { try p.run() } catch { c.resume(throwing: error) }
            }
        } onCancel: { p.terminate() }
        try Task.checkCancellation()
        let path = file.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code == 0, !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            let last = errBuf.text.split(separator: "\n").last { $0.hasPrefix("ERROR") }.map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
            throw VBError(message: String((last ?? "yt-dlp couldn't download the audio (code \(code)).").prefix(220)))
        }
        return URL(fileURLWithPath: path)
    }
}
