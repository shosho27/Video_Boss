import SwiftUI

struct DownloadView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @StateObject private var model = DownloadModel()
    @State private var ytdlpVersion: String?
    @State private var updatingYtdlp = false

    private func updateYtdlp() {
        updatingYtdlp = true; model.status = "Updating yt-dlp…"
        Task {
            do {
                let msg = try await YtDlpUpdater.update { m in Task { @MainActor in log.add(m) } }
                model.status = msg; log.add(msg)
            } catch {
                model.status = "yt-dlp update failed: \(error.localizedDescription)"; log.add(model.status)
            }
            ytdlpVersion = await Task.detached { YtDlpUpdater.currentVersion() }.value
            await app.checkForUpdate(log: log)
            updatingYtdlp = false
        }
    }

    var body: some View {
        Form {
            TextField("Video link", text: $model.url, prompt: Text("https://…"))
            Picker("Quality", selection: $model.quality) {
                ForEach(Quality.allCases) { Text($0.rawValue).tag($0) }
            }
            TextField("File name", text: $model.customName, prompt: Text("Optional — blank uses the video title"))
            HStack {
                Text("Save to"); Text(model.folder.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer(); Button("Change…") { model.chooseFolder() }
            }
            HStack {
                Button("Download") { model.start() }.keyboardShortcut(.defaultAction).disabled(model.isRunning)
                Button("Cancel") { model.cancel() }.disabled(!model.isRunning)
                Spacer()
                Button("Trim / Compress") { if let f = model.savedFile { app.pendingTrim = [f]; app.tab = 2 } }.disabled(model.savedFile == nil)
                Button("Transcribe") { app.pendingTranscript = model.savedFile; app.tab = 1 }.disabled(model.savedFile == nil)
                Button("Show in Finder") { model.reveal() }.disabled(model.savedFile == nil)
                Button("Folder") { model.openFolder() }
            }
            HStack {
                Text("yt-dlp \(ytdlpVersion ?? "not found")").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(updatingYtdlp ? "Updating…" : "Update Downloader") { updateYtdlp() }
                    .disabled(updatingYtdlp || model.isRunning).controlSize(.small)
                    .help("Installs the latest checksum-verified yt-dlp from GitHub for this app, and checks for a newer Video Boss")
            }
            ProgressView(value: model.progress).opacity(model.isRunning || model.progress > 0 ? 1 : 0)
            Text(model.status).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .formStyle(.grouped).padding()
        .onAppear { model.log = log }
        .task { ytdlpVersion = await Task.detached { YtDlpUpdater.currentVersion() }.value }
    }
}
