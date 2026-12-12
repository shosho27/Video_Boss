import Foundation

/// Locates helper executables. Everything is bundled in Contents/Helpers (yt-dlp may be a newer
/// copy from the in-app updater); nothing is taken from Homebrew.
enum Tools {
    static func find(_ name: String) -> String? {
        var candidates: [String] = []
        if name == "yt-dlp" { candidates.append(YtDlpUpdater.managed.path) }   // updated via Update Downloader
        if let helpers = Bundle.main.bundlePath as String? {
            candidates.append("\(helpers)/Contents/Helpers/\(name)")
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// PATH for child processes.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Bundled helpers only, so yt-dlp merges with our ffmpeg and solves YouTube with our deno.
        env["PATH"] = Bundle.main.bundlePath + "/Contents/Helpers:/usr/bin:/bin"
        return env
    }
}
