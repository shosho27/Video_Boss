import Foundation

/// Locates helper executables: bundled copy in Contents/Helpers first, then common install paths.
enum Tools {
    static func find(_ name: String) -> String? {
        var candidates: [String] = []
        if name == "yt-dlp" { candidates.append(YtDlpUpdater.managed.path) }   // updated via Update Downloader
        if let helpers = Bundle.main.bundlePath as String? {
            candidates.append("\(helpers)/Contents/Helpers/\(name)")
        }
        candidates += ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// PATH for child processes so yt-dlp can find ffmpeg and python.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        return env
    }
}
