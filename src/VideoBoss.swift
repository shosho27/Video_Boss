import SwiftUI

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var tab = 0
    @Published var pendingTranscript: URL?
    @Published var pendingTrim: [URL] = []
    @Published var update: AppRelease?
    @Published var updating = false

    func checkForUpdate(log: SessionLog) async {
        do {
            update = try await AppUpdater.check()
            log.add(update.map { "Update available: \($0.versionName)" } ?? "Video Boss is up to date")
        } catch {
            log.add("Update check skipped: \(error.localizedDescription)")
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
    @StateObject private var log = SessionLog()
    @StateObject private var app = AppState()
    var body: some Scene {
        WindowGroup("Video Boss") {
            ContentView().environmentObject(log).environmentObject(app).frame(minWidth: 820, minHeight: 640)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @State private var showLog = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Video Boss").font(.title2.bold())
                Text("v\(AppInfo.version)").foregroundStyle(.secondary)
                Spacer()
                if let u = app.update {
                    Button(app.updating ? "Updating…" : "Update to \(u.versionName)") { app.installUpdate(log: log) }
                        .buttonStyle(.borderedProminent).disabled(app.updating)
                }
            }.padding()
            TabView(selection: $app.tab) {
                DownloadView()
                    .tabItem { Text("Download") }.tag(0)
                TranscriptView()
                    .tabItem { Text("Transcript") }.tag(1)
                TrimView()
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
    }

    private func placeholder(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(.secondary)
            Text("Not built yet").font(.caption).foregroundStyle(.tertiary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
