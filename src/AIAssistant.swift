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
        guard let (program, words) = AIConnect.arguments(app.id, helper: helper) else { return nil }
        return ([program] + words.map { $0 == helper ? "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" : $0 }).joined(separator: " ")
    }
    static func settings(_ app: AIApp) -> String {
        let value = ["mcpServers": ["videoboss": ["command": helper, "args": ["app=\(app.id)"]] as [String: Any]]]
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    static let ask = "Ask it: “Check the status of Video Boss.” This row then shows it as connected."
    static func steps(_ app: AIApp) -> [String] {
        switch app.id {
        case "claude" where AIConnect.claudeApp != nil:
            return ["Click Add to Claude. The Claude app opens with Video Boss filled in.", "Click Install in Claude and confirm.", "Start a new chat. " + ask]
        case "other":
            return ["Click Copy settings and paste them into the app's MCP settings. Any AI app on this Mac that runs local (stdio) MCP servers will do. If it already lists servers, add only the videoboss part.",
                    "Quit and reopen the app. " + ask]
        default:
            return ["Click Add to \(app.name). Video Boss adds itself to \(app.label)'s settings.", "Quit and reopen \(app.label). " + ask]
        }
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
    @State private var setUp = Set<String>()       // apps whose own settings already list this Video Boss
    @State private var working: String?
    @State private var result: [String: (text: String, good: Bool)] = [:]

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
        .onAppear { look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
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
                if app.id == "other" { copyButton("Copy settings", AISetup.settings(app), app.id) }
                else if !setUp.contains(app.id) { addButton(app) }
                Button(open == app.id ? "Hide steps" : "Steps") { open = open == app.id ? nil : app.id }
            }
            if let note = result[app.id] {
                Label(note.text, systemImage: note.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(note.good ? .green : .orange).fixedSize(horizontal: false, vertical: true).padding(.leading, 64)
            }
            if open == app.id { steps(app).padding(.leading, 64) }
        }.padding(.vertical, 9)
    }

    private func steps(_ app: AIApp) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(AISetup.steps(app).enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)").fixedSize(horizontal: false, vertical: true)
            }
            if app.id == "claude", AIConnect.claudeApp != nil {
                HStack {
                    Text("Using Claude Code too?")
                    Button(working == "claude code" ? "Adding…" : "Add to Claude Code") { addByCommand(app, key: "claude code", label: "Claude Code") }
                        .disabled(working != nil || AISetup.temporary)
                }
            }
            if let command = AISetup.command(app) {
                Text("Or do it yourself in Terminal:").font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .top) {
                    Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    copyButton("Copy command", command, app.id)
                }
            }
        }
    }

    // MARK: Adding Video Boss to an AI app
    private func addButton(_ app: AIApp) -> some View {
        Button(working == app.id ? "Adding…" : "Add to \(app.name)") { start(app) }
            .buttonStyle(.borderedProminent).disabled(working != nil || AISetup.temporary)
    }
    private func look() {
        let helper = AISetup.helper
        Task {
            setUp = await Task.detached {
                var found = Set(AIApp.all.map(\.id).filter { AIConnect.isSetUp($0, helper: helper) })
                // Claude's row is about its app when that is installed; Claude Code has its own button.
                if AIConnect.claudeApp != nil { if AIConnect.isInClaudeApp { found.insert("claude") } else { found.remove("claude") } }
                return found
            }.value
        }
    }
    /// One click: switches the app on and starts its setup.
    private func start(_ app: AIApp) {
        if !(enabled && bridge.isOn(app.id)) { turn(app, true) }
        open = app.id
        guard app.id == "claude", let claude = AIConnect.claudeApp else { addByCommand(app, key: app.id, label: app.label); return }
        do {
            let file = try AIConnect.makeExtension(helper: AISetup.helper, version: AppInfo.version, in: MCPTransport.directory)
            working = app.id
            NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                Task { @MainActor in
                    working = nil
                    finish(app.id, error.map { "Couldn't open Claude: \($0.localizedDescription)" } ?? "Claude is open. Click Install there to finish.", good: error == nil)
                }
            }
        } catch { finish(app.id, error.localizedDescription, good: false) }
    }
    private func addByCommand(_ app: AIApp, key: String, label: String) {
        if !(enabled && bridge.isOn(app.id)) { turn(app, true) }
        working = key
        let helper = AISetup.helper
        Task {
            let problem = await Task.detached { () -> String? in
                do { try AIConnect.add(app.id, helper: helper); return nil } catch { return error.localizedDescription }
            }.value
            working = nil
            finish(app.id, problem ?? "Added. Quit and reopen \(label), then ask it: “Check the status of Video Boss.”", good: problem == nil)
            look()
        }
    }
    private func finish(_ id: String, _ text: String, good: Bool) {
        result[id] = (text, good); log.add("MCP setup, \(id): \(text)")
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
        if on { if !setUp.contains(app.id) { open = app.id } } else { result[app.id] = nil }
    }

    private func status(_ app: AIApp) -> (text: String, color: Color) {
        let used = bridge.apps[app.id]?.lastUsed.map { "last used " + Self.when($0) }
        let here = bridge.connectedApps.contains(app.id)
        guard enabled && bridge.isOn(app.id) else {
            return (["Switched off", setUp.contains(app.id) ? "already added" : used].compactMap { $0 }.joined(separator: " · "), .secondary)
        }
        if here { return (["Connected", used].compactMap { $0 }.joined(separator: " · "), .green) }
        if let used { return ("Not connected now · " + used, .secondary) }
        return setUp.contains(app.id) ? ("Added · waiting for its first request", .orange) : ("Not added yet", .orange)
    }
    private static func when(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}
