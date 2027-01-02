import SwiftUI

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

@MainActor
final class AppState: ObservableObject {
    let trim = TrimModel()
    let transcript = TranscriptModel()
    let mcp = MCPBridge()
    @Published var tab = 0
    @Published var pendingTranscript: URL?
    @Published var pendingTrim: [URL] = []
    @Published var downloads: [URL] = []   // saved this session, newest first
    @Published var clips: [URL] = []       // made in Trim & Prepare this session
    @Published var update: AppRelease?
    @Published var updating = false

    @Published var checking = false
    @Published var updateStatus = ""
    @Published var ytdlpVersion: String?
    @Published var ytdlpChecked = false

    func checkForUpdate(log: SessionLog) async {
        do {
            update = try await AppUpdater.check()
            updateStatus = update.map { "Video Boss \($0.versionName) is available" } ?? "Video Boss is up to date"
        } catch {
            let msg = error.localizedDescription
            updateStatus = msg.contains("404") ? "No Video Boss release published yet" : "Couldn't check for a new Video Boss"
            log.add("Update check: \(msg)")
        }
        log.add(updateStatus)
    }

    func refreshYtdlpVersion(log: SessionLog? = nil) async {
        let r = await Task.detached { YtDlpUpdater.versionCheck() }.value
        ytdlpVersion = r.version; ytdlpChecked = true
        if let p = r.problem { log?.add("yt-dlp check: \(p)") } else if let v = r.version { log?.add("yt-dlp \(v) at \(Tools.find("yt-dlp") ?? "")") }
    }

    /// One button: brings yt-dlp up to date, then looks for a newer Video Boss.
    func checkAll(log: SessionLog) {
        guard !checking else { return }
        checking = true; updateStatus = "Updating yt-dlp…"
        Task {
            var parts: [String] = []
            do { parts.append(try await YtDlpUpdater.update { m in Task { @MainActor in log.add(m) } }) }
            catch { parts.append("yt-dlp update failed: \(error.localizedDescription)"); log.add(parts[0]) }
            await refreshYtdlpVersion()
            updateStatus = "Checking for a new Video Boss…"
            await checkForUpdate(log: log)
            updateStatus = (parts + [updateStatus]).joined(separator: " · ")
            checking = false
        }
    }

    func installUpdate(log: SessionLog) {
        guard let u = update, !updating else { return }
        updating = true; log.add("Downloading \(u.versionName)…")
        Task {
            do { try await AppUpdater.install(u, log: log) }
            catch { log.add("Update failed: \(error.localizedDescription)"); updating = false }
        }
    }
}

@main
struct VideoBossApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var log = SessionLog()
    @StateObject private var app = AppState()
    var body: some Scene {
        WindowGroup("Video Boss") {
            ContentView().environmentObject(log).environmentObject(app).frame(minWidth: 820, minHeight: 640)
                .onAppear { delegate.trim = app.trim }.background(CloseGuard(model: app.trim))
        }
        .commands {
            CommandGroup(before: .saveItem) {
                Button("Open Project…") { app.tab = 2; app.trim.chooseProject() }.keyboardShortcut("o")
                RecentProjectsMenu { app.tab = 2; app.trim.openRecent($0) }
                Button("Save Project") { app.tab = 2; app.trim.saveProject() }.keyboardShortcut("s")
                Button("Save Project As…") { app.tab = 2; app.trim.saveProject(asNew: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(before: .help) { ShortcutsMenuItem() }
        }
        Window("Keyboard Shortcuts", id: ShortcutsView.id) { ShortcutsView() }.windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @State private var showLog = false
    @AppStorage("mcpEnabled") private var mcpEnabled = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Video Boss").font(.title2.bold())
                Text("v\(AppInfo.version)").foregroundStyle(.secondary)
                Spacer()
                if !app.updateStatus.isEmpty {
                    Text(app.updateStatus).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if let u = app.update {
                    Button(app.updating ? "Updating…" : "Install Video Boss \(u.versionName)") { app.installUpdate(log: log) }
                        .buttonStyle(.borderedProminent).disabled(app.updating)
                }
                Button(app.checking ? "Checking…" : "Check for Updates") { app.checkAll(log: log) }
                    .disabled(app.checking || app.updating)
                    .help("Updates the yt-dlp downloader and checks GitHub for a newer Video Boss")
            }.padding([.horizontal, .top]).padding(.bottom, 8)
            AgentBar(bridge: app.mcp, jobs: app.mcp.jobs, enabled: $mcpEnabled).padding(.horizontal).padding(.bottom, 8)
            TabView(selection: $app.tab) {
                DownloadView()
                    .tabItem { Text("Download") }.tag(0)
                TranscriptView(model: app.transcript)
                    .tabItem { Text("Transcript") }.tag(1)
                TrimView(model: app.trim)
                    .tabItem { Text("Trim & Prepare") }.tag(2)
            }
            Divider()
            DisclosureGroup(isExpanded: $showLog) {
                ScrollView {
                    Text(log.lines.isEmpty ? "No messages yet." : log.lines.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.frame(height: 110)
            } label: {
                HStack { Text("Session log"); Spacer(); Button("Copy log") { log.copy() } }
            }.padding(10)
        }
        .onAppear { log.add("Video Boss \(AppInfo.version) started") }
        .task { await app.checkForUpdate(log: log) }
        .task {
            app.trim.log = log; app.transcript.log = log
            await app.mcp.serve(app: app, log: log)
        }
        .onChange(of: mcpEnabled) { _, on in
            log.add("MCP switched \(on ? "on" : "off")")
            if !on { app.mcp.jobs.cancelAll() }
        }
    }

    private func placeholder(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(.secondary)
            Text("Not built yet").font(.caption).foregroundStyle(.tertiary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
