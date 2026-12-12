import SwiftUI

struct TranscriptView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @StateObject private var model = TranscriptModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("From a link (video captions, or a Spotify / Apple Podcasts episode)") {
                HStack {
                    TextField("Video link", text: $model.link, prompt: Text("https://… — videos use their captions; podcast episodes are downloaded and transcribed"))
                        .onSubmit { model.getTranscript() }
                    Button("Get transcript") { model.getTranscript() }.disabled(model.busy || model.link.isEmpty)
                }.padding(4)
            }
            GroupBox("From a file (Whisper, on this Mac)") {
            VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.source?.lastPathComponent ?? "No file chosen").lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(model.source == nil ? .secondary : .primary)
                Spacer()
                Button("Choose file…") { model.chooseFile() }.disabled(model.busy)
            }
            HStack {
                Picker("Accuracy", selection: $model.model) {
                    ForEach(SpeechModel.allCases) { Text($0.title + ($0.isInstalled ? "" : " (downloads on first use)")).tag($0) }
                }.disabled(model.busy)
                Button("Transcribe") { model.start() }.keyboardShortcut(.defaultAction).disabled(model.busy || model.source == nil)
            }
            }.padding(4)
            }
            HStack { Spacer(); Button("Cancel") { model.cancel() }.disabled(!model.busy) }
            if model.busy { ProgressView(value: model.progress) }
            Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if model.hasResult {
                HStack {
                    Toggle("Timestamps", isOn: $model.timestamps)
                    Spacer()
                    Button("Copy") { model.copy() }
                    Button("Export TXT…") { model.export(srt: false) }
                    Button("Export SRT…") { model.export(srt: true) }
                    ShareLink(item: model.displayText) { Label("Share…", systemImage: "square.and.arrow.up") }
                }
                ScrollView { Text(model.displayText).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .padding(8).background(.quaternary.opacity(0.4)).clipShape(RoundedRectangle(cornerRadius: 6))
            } else { Spacer() }
        }
        .padding()
        .onAppear { model.log = log; takePending() }
        .onChange(of: app.pendingTranscript) { _, _ in takePending() }
    }

    private func takePending() {
        if let f = app.pendingTranscript { model.source = f; app.pendingTranscript = nil; log.add("Transcript source: \(f.path)") }
    }
}
