import AppKit
import Foundation

/// Starts the setup for an AI app, only when Shane clicks its button. Claude's own app gets an extension it asks him to confirm;
/// the others are added with their own "mcp add" command.
enum AIConnect {
    static let name = "videoboss"
    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    private static var folders: [String] {
        [".local/bin", ".grok/bin", ".opencode/bin", ".bun/bin", ".npm-global/bin"].map { home.appendingPathComponent($0).path } + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }
    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") }

    /// The program and the words after it, for each app that has an add command.
    static func arguments(_ id: String, helper: String) -> (program: String, words: [String])? {
        let tag = "app=\(id)"
        switch id {
        case "claude-code": return ("claude", ["mcp", "add", "--scope", "user", name, "--", helper, tag])
        case "codex": return ("codex", ["mcp", "add", name, "--", helper, tag])
        case "gemini": return ("gemini", ["mcp", "add", "--scope", "user", name, helper, tag])
        case "antigravity": return ("agy", ["mcp", "add", name, helper, tag])
        case "grok": return ("grok", ["mcp", "add", "--scope", "user", name, helper, tag])
        case "opencode": return ("opencode", ["mcp", "add", "--global", name, "--", helper, tag])
        default: return nil
        }
    }

    /// True when the app's own settings already point at this copy of Video Boss. Only looks; changes nothing.
    static func isSetUp(_ id: String, helper: String) -> Bool {
        if id == "claude" { return isInClaudeApp }
        let files = ["codex": [".codex/config.toml"], "gemini": [".gemini/settings.json"],
                     "antigravity": [".gemini/config/mcp_config.json"], "grok": [".grok/config.toml"],
                     "opencode": [".config/opencode/opencode.json", ".config/opencode/opencode.jsonc"]][id] ?? []
        // Before Claude Code had its own row it was added as the Claude app; adding it again gives it its own switch.
        if id == "claude-code" {
            let text = (try? String(contentsOf: home.appendingPathComponent(".claude.json"), encoding: .utf8)) ?? ""
            return text.contains(helper) && !text.contains("\"app=claude\"")
        }
        return files.contains { (try? String(contentsOf: home.appendingPathComponent($0), encoding: .utf8))?.contains(helper) ?? false }
    }
    static var isInClaudeApp: Bool {
        let claude = home.appendingPathComponent("Library/Application Support/Claude")
        let added = (try? FileManager.default.contentsOfDirectory(atPath: claude.appendingPathComponent("Claude Extensions").path)) ?? []
        return added.contains { $0.contains("video-boss") }
            || ((try? String(contentsOf: claude.appendingPathComponent("claude_desktop_config.json"), encoding: .utf8))?.contains("VideoBossMCP") ?? false)
    }

    /// Runs the app's own add command. `environment` lets checks use a throwaway home folder.
    static func add(_ id: String, helper: String, environment: [String: String] = [:]) throws {
        guard let (program, words) = arguments(id, helper: helper) else { throw VBError(message: "This app has to be set up by hand.") }
        guard let tool = folders.map({ $0 + "/" + program }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw VBError(message: "Couldn't find the \(program) command on this Mac. Install it first, or copy the command below and run it where \(program) works.")
        }
        // Claude Code refuses a name it already has, so an older Video Boss entry is taken out first. The others replace it themselves.
        if id == "claude-code" { _ = try? run(tool, ["mcp", "remove", "--scope", "user", name], environment) }
        let result = try run(tool, words, environment)
        guard result.code == 0 else {
            let why = result.text.split(separator: "\n").last.map(String.init) ?? "it stopped with code \(result.code)"
            throw VBError(message: "\(program) didn't add Video Boss: \(why)")
        }
    }
    private static func run(_ tool: String, _ words: [String], _ environment: [String: String]) throws -> (code: Int32, text: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool); process.arguments = words
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": folders.joined(separator: ":")]) { $1 }.merging(environment) { $1 }
        process.currentDirectoryURL = environment["HOME"].map { URL(fileURLWithPath: $0) } ?? home
        process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// A Claude extension that starts this Video Boss's own helper, so it stays current when Video Boss updates.
    static func makeExtension(helper: String, version: String, in folder: URL) throws -> URL {
        let work = folder.appendingPathComponent("Claude extension", isDirectory: true), file = folder.appendingPathComponent("Video Boss.mcpb")
        try? FileManager.default.removeItem(at: work); try? FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: work.appendingPathComponent("server"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let quoted = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let script = """
        #!/bin/sh
        # Starts the MCP helper inside Video Boss.
        for helper in \(quoted) '/Applications/Video Boss.app/Contents/Helpers/VideoBossMCP'; do
          [ -x "$helper" ] && exec "$helper" app=claude
        done
        echo "Video Boss was moved or removed. Open it and add it to Claude again." >&2
        exit 1

        """
        try script.write(to: work.appendingPathComponent("server/videoboss.sh"), atomically: true, encoding: .utf8)
        let manifest: [String: Any] = [
            "manifest_version": "0.3", "name": "video-boss", "display_name": "Video Boss", "version": version,
            "description": "Download, clip, compress and transcribe videos with Video Boss on this Mac.",
            "author": ["name": "Shane Shornock"],
            "server": ["type": "binary", "entry_point": "server/videoboss.sh",
                       "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/videoboss.sh"]] as [String: Any]] as [String: Any],
            "compatibility": ["platforms": ["darwin"]]]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: work.appendingPathComponent("manifest.json"))
        guard try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", work.path, file.path], [:]).code == 0 else { throw VBError(message: "Couldn't make the Claude extension.") }
        return file
    }
}
