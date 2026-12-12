import Foundation
import AppKit
import CryptoKit

enum Net {
    /// macOS blocks plain http (App Transport Security), and many podcast pages and feeds still say http://.
    /// Their hosts serve https too, so ask for that instead, including on redirects.
    static func secure(_ u: URL) -> URL {
        guard u.scheme?.lowercased() == "http", var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        c.scheme = "https"; return c.url ?? u
    }
    static let session = URLSession(configuration: .default, delegate: SecureRedirects(), delegateQueue: nil)

    static func get(_ url: String) async throws -> Data {
        guard let raw = URL(string: url) else { throw VBError(message: "Bad address: \(url)") }
        var req = URLRequest(url: secure(raw), timeoutInterval: 30)
        req.setValue("VideoBoss", forHTTPHeaderField: "User-Agent")   // Spotify's page has the show name only without a browser identity
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VBError(message: "Server answered \(code) for \(URL(string: url)?.lastPathComponent ?? url)") }
        return data
    }

    static func download(_ url: String) async throws -> URL {
        var req = URLRequest(url: URL(string: url)!, timeoutInterval: 60)
        req.setValue("VideoBoss", forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await session.download(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VBError(message: "Server answered \(code) for \(URL(string: url)?.lastPathComponent ?? url)") }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    final class SecureRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            var r = request; if let u = r.url { r.url = Net.secure(u) }; completionHandler(r)
        }
    }

    static func sha256(_ file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        var d = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { d.update(data: chunk) }
        return d.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func run(_ path: String, _ args: [String]) throws -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.environment = Tools.environment
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Keeps a checksum-verified standalone yt-dlp in Application Support; Tools.find prefers it over the bundled copy.
enum YtDlpUpdater {
    static var managed: URL { SpeechModel.support.appendingPathComponent("bin/yt-dlp") }

    static func currentVersion() -> String? { versionCheck().version }

    /// The yt-dlp version in use, or why it couldn't be read.
    static func versionCheck() -> (version: String?, problem: String?) {
        guard let path = Tools.find("yt-dlp") else { return (nil, "no yt-dlp in the app or its support folder") }
        do {
            let (code, out) = try Net.run(path, ["--version"])
            guard code == 0 else { return (nil, "\(path) exited \(code): \(out.suffix(300))") }
            return (out.split(separator: "\n").last.map(String.init), nil)
        } catch { return (nil, "\(path): \(error.localizedDescription)") }
    }

    /// Returns a message for the status line.
    static func update(log: @escaping @Sendable (String) -> Void) async throws -> String {
        let json = try await Net.get("https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")
        guard let tag = (try JSONSerialization.jsonObject(with: json) as? [String: Any])?["tag_name"] as? String else {
            throw VBError(message: "Couldn't read the latest yt-dlp release.")
        }
        if currentVersion() == tag { return "yt-dlp is up to date (\(tag))." }
        log("Updating yt-dlp to \(tag)")
        let root = "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)/"
        let sums = String(decoding: try await Net.get(root + "SHA2-256SUMS"), as: UTF8.self)
        guard let expected = sums.split(separator: "\n").first(where: { $0.hasSuffix(" yt-dlp_macos") })?.split(separator: " ").first.map(String.init) else {
            throw VBError(message: "The yt-dlp release is missing its checksum.")
        }
        let file = try await Net.download(root + "yt-dlp_macos")
        defer { try? FileManager.default.removeItem(at: file) }
        guard try Net.sha256(file) == expected.lowercased() else { throw VBError(message: "The downloaded yt-dlp didn't match its checksum.") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        _ = try? Net.run("/usr/bin/codesign", ["--force", "--sign", "-", file.path])
        let (code, out) = try Net.run(file.path, ["--version"])
        guard code == 0 else { throw VBError(message: "The new yt-dlp didn't run: \(out.suffix(200))") }
        try FileManager.default.createDirectory(at: managed.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try FileManager.default.replaceItemAt(managed, withItemAt: file)
        log("yt-dlp \(out) installed at \(managed.path)")
        return "yt-dlp updated to \(out)."
    }
}

struct AppRelease { let versionCode: Int; let versionName: String; let zipURL: String; let sha256: String }

/// Whole-app self-update from this repo's GitHub releases. A release must carry version.json
/// ({"versionCode", "versionName", "zip", "sha256"}) next to the zip; versionCode is compared, never the tag.
enum AppUpdater {
    static let repo = "shosho27/Video_Boss"
    static var currentCode: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0 }

    static func check() async throws -> AppRelease? {
        let json = try await Net.get("https://api.github.com/repos/\(repo)/releases/latest")
        guard let rel = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let assets = rel["assets"] as? [[String: Any]] else { return nil }
        func asset(_ name: String) -> String? { assets.first { ($0["name"] as? String) == name }?["browser_download_url"] as? String }
        guard let vURL = asset("version.json") else { return nil }
        guard let v = try JSONSerialization.jsonObject(with: try await Net.get(vURL)) as? [String: Any],
              let code = v["versionCode"] as? Int, let name = v["versionName"] as? String,
              let zip = v["zip"] as? String, let sha = v["sha256"] as? String, let zipURL = asset(zip) else {
            throw VBError(message: "The latest release's version.json is incomplete.")
        }
        return code > currentCode ? AppRelease(versionCode: code, versionName: name, zipURL: zipURL, sha256: sha) : nil
    }

    /// Downloads, verifies, swaps the app bundle in place (old one goes to the Trash) and relaunches.
    @MainActor static func install(_ r: AppRelease, log: SessionLog) async throws {
        let zip = try await Net.download(r.zipURL)
        defer { try? FileManager.default.removeItem(at: zip) }
        guard try Net.sha256(zip) == r.sha256.lowercased() else { throw VBError(message: "The update didn't match its checksum.") }
        let unpack = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBoss-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: unpack, withIntermediateDirectories: true)
        let (uc, uout) = try Net.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpack.path])
        guard uc == 0 else { throw VBError(message: "Couldn't unpack the update: \(uout)") }
        guard let newApp = try FileManager.default.contentsOfDirectory(at: unpack, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else {
            throw VBError(message: "The update has no app inside.")
        }
        let (vc, vout) = try Net.run("/usr/bin/codesign", ["--verify", "--strict", newApp.path])
        guard vc == 0 else { throw VBError(message: "The update's signature didn't verify: \(vout)") }
        let current = URL(fileURLWithPath: Bundle.main.bundlePath)
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            throw VBError(message: "Can't replace the app in \(current.deletingLastPathComponent().path). Move Video Boss to a folder you own.")
        }
        try FileManager.default.trashItem(at: current, resultingItemURL: nil)
        try FileManager.default.moveItem(at: newApp, to: current)
        log.add("Updated to \(r.versionName); relaunching")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", current.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }
}
