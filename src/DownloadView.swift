import SwiftUI

struct DownloadView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @StateObject private var model = DownloadModel()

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
                Button("Trim / Compress") { if let f = model.savedFile { app.sendToTrim(f) } }.disabled(model.savedFile == nil)
                Button("Transcribe") { if let f = model.savedFile { app.sendToTranscript(f) } }.disabled(model.savedFile == nil)
                ShareButton(urls: model.savedFile.map { [$0] } ?? [])
                Button("Show in Finder") { model.reveal() }.disabled(model.savedFile == nil)
                Button("Folder") { model.openFolder() }
            }
            HStack {
                Text("yt-dlp \(app.ytdlpVersion ?? (app.ytdlpChecked ? "not found" : "checking…"))").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("GameChanger Sign-in…") { model.openGameChanger(GameChanger.home) }.controlSize(.small)
                    .help("Sign in to GameChanger inside Video Boss so web.gc.com game videos can be downloaded")
                Button(app.checking ? "Updating…" : "Update Downloader") { app.checkAll(log: log) }
                    .disabled(app.checking || model.isRunning).controlSize(.small)
                    .help("Installs the latest checksum-verified yt-dlp from GitHub for this app, and checks for a newer Video Boss")
            }
            ProgressView(value: model.progress).opacity(model.isRunning || model.progress > 0 ? 1 : 0)
            Text(model.status).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .formStyle(.grouped).padding()
        .onAppear { model.log = log; model.onSaved = { [weak app = app] in app?.remember($0, in: \.downloads) } }
        .task { await app.refreshYtdlpVersion(log: log) }
    }
}
