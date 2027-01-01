import AppKit
import SwiftUI

/// One AI app's switch and when it last used Video Boss. Kept beside the MCP files; every app starts off.
struct AIAppState: Codable, Equatable {
    var on = false
    var lastUsed: Date?
    private static var file: URL { MCPTransport.directory.appendingPathComponent("apps.json") }
    static func load() -> [String: AIAppState] {
        (try? JSONDecoder().decode([String: AIAppState].self, from: Data(contentsOf: file))) ?? [:]
    }
    static func save(_ apps: [String: AIAppState]) throws {
        try MCPTransport.prepare()
        try JSONEncoder().encode(apps).write(to: file, options: .atomic)
    }
}

/// What to copy into each AI app, and the steps to follow.
enum AISetup {
    static var helper: String { Bundle.main.bundlePath + "/Contents/Helpers/VideoBossMCP" }
    /// macOS runs a just-downloaded app from a temporary folder, so its path would stop working.
    static var temporary: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }
    static var settled: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }

    static func command(_ app: AIApp) -> String? {
        let path = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "' app=\(app.id)"
        switch app.id {
        case "claude": return "claude mcp add --scope user videoboss -- \(path)"
        case "codex": return "codex mcp add videoboss -- \(path)"
        case "gemini": return "gemini mcp add --scope user videoboss \(path)"
        case "antigravity": return "agy mcp add videoboss \(path)"
        case "grok": return "grok mcp add --scope user videoboss \(path)"
        case "opencode": return "opencode mcp add --global videoboss -- \(path)"
        default: return nil
        }
    }
    static func settings(_ app: AIApp) -> String {
        let value = ["mcpServers": ["videoboss": ["command": helper, "args": ["app=\(app.id)"]] as [String: Any]]]
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    static func steps(_ app: AIApp) -> [String] {
        let ask = "Ask it: “Check the status of Video Boss.” This row then shows it as connected."
        guard app.id != "other" else {
            return ["Turn on the switch and click Copy settings.",
                    "Paste them into the app's MCP settings. Any AI app on this Mac that runs local (stdio) MCP servers will do. If it already lists servers, add only the videoboss part.",
                    "Quit and reopen the app. " + ask]
        }
        var steps = ["Turn on the switch and click Copy command.", "Paste it into Terminal and press Return.", "Quit and reopen \(app.label). " + ask]
        if app.id == "claude" {
            steps.append("That covers Claude Code, in Terminal and in the Claude app's Code tab. For chats in the Claude app, click Copy settings and add them in Claude's Settings → Developer → Edit Config.")
        }
        return steps
    }
}

/// The AI assistant panel: a switch, setup and status for each AI app.
struct AIAssistantView: View {
    @ObservedObject var bridge: MCPBridge
    let enabled: Bool
    @EnvironmentObject var log: SessionLog
    @Environment(\.dismiss) private var dismiss
    @State private var open: String?
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("AI assistant").font(.title2.bold())
                Text("Video Boss v\(AppInfo.version)").foregroundStyle(.secondary)
                Spacer()
                Button("Copy log") { log.copy() }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Let your own AI apps download, clip, compress and transcribe for you. Everything runs on this Mac while Video Boss is open. Each app works only while its switch is on, and can't delete or overwrite your files.")
                .fixedSize(horizontal: false, vertical: true)
            if AISetup.temporary {
                warning("macOS is running Video Boss from a temporary folder. Move it to Applications and open it again before connecting an app.")
            } else if !AISetup.settled {
                warning("Video Boss isn't in your Applications folder. If you move it later, set up each AI app again.")
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AIApp.all) { app in
                        row(app)
                        if app.id != AIApp.all.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 12)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }
            Text("If you ask an AI app to read a transcript, its wording goes to that AI service. Turning a switch off also stops that app's jobs. The MCP switch in the main window stops every app at once.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20).frame(width: 680, height: 590)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ app: AIApp) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(app.label, isOn: Binding(get: { enabled && bridge.isOn(app.id) }, set: { turn(app, $0) }))
                    .toggleStyle(.switch).labelsHidden()
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.label).fontWeight(.semibold)
                    HStack(spacing: 5) {
                        Circle().fill(status(app).color).frame(width: 7, height: 7)
                        Text(status(app).text).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let command = AISetup.command(app) { copyButton("Copy command", command, app.id) }
                if app.id == "other" { copyButton("Copy settings", AISetup.settings(app), app.id) }
                Button(open == app.id ? "Hide steps" : "Setup steps") { open = open == app.id ? nil : app.id }
            }
            if open == app.id {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(AISetup.steps(app).enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)").fixedSize(horizontal: false, vertical: true)
                    }
                    Text(AISetup.command(app) ?? AISetup.settings(app)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    if app.id == "claude" { copyButton("Copy settings", AISetup.settings(app), "claude settings") }
                }.padding(.leading, 48)
            }
        }.padding(.vertical, 9)
    }

    private func copyButton(_ title: String, _ text: String, _ key: String) -> some View {
        Button(copied == key ? "Copied" : title) {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            copied = key
        }.disabled(AISetup.temporary)
    }

    /// Turning one app on while MCP is off turns MCP on for that app alone, not for every app switched on earlier.
    private func turn(_ app: AIApp, _ on: Bool) {
        if on && !enabled { for other in AIApp.all where other.id != app.id && bridge.isOn(other.id) { bridge.setApp(other, on: false, log: log) } }
        bridge.setApp(app, on: on, log: log)
    }

    private func status(_ app: AIApp) -> (text: String, color: Color) {
        let used = bridge.apps[app.id]?.lastUsed.map { "last used " + Self.when($0) }
        let here = bridge.connectedApps.contains(app.id)
        guard enabled && bridge.isOn(app.id) else {
            return (["Switched off", here ? "set up in the app" : used].compactMap { $0 }.joined(separator: " · "), .secondary)
        }
        if here { return (["Connected", used].compactMap { $0 }.joined(separator: " · "), .green) }
        if let used { return ("Not connected now · " + used, .secondary) }
        return ("Waiting for its first connection", .orange)
    }
    private static func when(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}
