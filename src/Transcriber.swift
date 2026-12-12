import Foundation
import AppKit
import UniformTypeIdentifiers

enum SRT {
    /// Turns SRT text into "[m:ss] text" lines.
    static func timestamped(_ srt: String) -> String {
        var lines: [String] = []
        for block in srt.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let parts = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 3, let arrow = parts[1].range(of: " --> ") else { continue }
            let start = String(parts[1][..<arrow.lowerBound])         // 00:01:02,500
            let hms = start.split(separator: ",")[0].split(separator: ":").compactMap { Int($0) }
            guard hms.count == 3 else { continue }
            let total = hms[0] * 3600 + hms[1] * 60 + hms[2]
            let stamp = total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
                                      : String(format: "%d:%02d", total / 60, total % 60)
            lines.append("[\(stamp)] " + parts[2...].joined(separator: " ").trimmingCharacters(in: .whitespaces))
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class TranscriptModel: ObservableObject {
    @Published var model: SpeechModel = SpeechModel(rawValue: UserDefaults.standard.string(forKey: "speechModel") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "speechModel") }
    }
    @Published var source: URL?
    @Published var busy = false
    @Published var progress: Double?
    @Published var status = "English transcription, processed entirely on this Mac."
    @Published var srt = ""
    @Published var plain = ""
    @Published var timestamps = false
    // Captions from a link
    @Published var link = ""
    @Published var captions: [CaptionLine] = []
    @Published var resultTitle = ""
    var log: SessionLog?
    private var work: Task<Void, Never>?
    private var process: Process?

    var displayText: String {
        if !captions.isEmpty { return Captions.format(captions, timestamps: timestamps) }
        return timestamps ? SRT.timestamped(srt) : plain
    }
    var hasResult: Bool { !plain.isEmpty || !captions.isEmpty }

    // Episodes of a show page, for the picker
    @Published var episodes: [FeedItem] = []
    @Published var showName = ""

    /// The link box: podcast episodes are downloaded and transcribed with Whisper; videos use their captions.
    /// Other web pages are checked first for a podcast episode's audio or a show's feed.
    func getTranscript() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        episodes = []; showName = ""
        if PodcastResolver.isPodcastLink(url) {
            transcribeEpisode(label: url) { log in try await PodcastResolver.resolve(url, log: log) }
        } else if Captions.isYouTube(url) || URL(string: url)?.scheme?.hasPrefix("http") != true {
            getCaptions()
        } else {
            checkPage(url)
        }
    }

    /// Looks in a web page for a podcast episode (its audio file) or a show (its feed); otherwise uses the video route.
    private func checkPage(_ url: String) {
        busy = true; progress = nil; srt = ""; plain = ""; captions = []
        status = "Reading the page…"; log?.add("Link: \(url)")
        work = Task { [weak self] in
            var result = PodcastResolver.PageResult.nothing
            do { result = try await PodcastResolver.inspectPage(url) { msg in Task { @MainActor in self?.log?.add(msg) } } }
            catch { self?.log?.add("Page check: \(error.localizedDescription)") }
            guard let self, !Task.isCancelled else { self?.busy = false; self?.status = "Cancelled."; return }
            self.busy = false
            switch result {
            case .episode(let ep):
                self.transcribeEpisode(label: url) { _ in ep }
            case .show(let name, let items):
                self.showName = name; self.episodes = items
                self.status = "\(name): \(items.count) episodes. Pick one to transcribe."
                self.log?.add("Show page: \(name), \(items.count) episodes")
            case .nothing:
                self.getCaptions()
            }
        }
    }

    /// Transcribes one episode picked from a show's list.
    func transcribe(_ item: FeedItem) {
        let ep = PodcastEpisode(show: showName, title: item.title, audio: item.audio, date: item.date)
        transcribeEpisode(label: item.title) { _ in ep }
    }

    /// Finds the episode's public audio, saves it in ~/Movies/Video Boss, then runs Whisper on it.
    func transcribeEpisode(label: String, resolve: @escaping (@escaping @Sendable (String) -> Void) async throws -> PodcastEpisode) {
        guard !busy else { return }
        busy = true; progress = nil; srt = ""; plain = ""; captions = []
        status = "Finding the episode…"; log?.add("Podcast: \(label)")
        let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss", isDirectory: true)
        work = Task { [weak self] in
            do {
                let ep = try await resolve { msg in Task { @MainActor in self?.log?.add(msg) } }
                self?.status = "Downloading \(ep.title)…"
                let file = try await PodcastDownload.fetch(ep, to: folder) { p in
                    Task { @MainActor in self?.progress = p; self?.status = "Downloading \(ep.title)… \(Int(p * 100))%" }
                }
                guard let self else { return }
                self.log?.add("Saved \(file.path)")
                self.source = file; self.busy = false
                self.start()
            } catch is CancellationError {
                self?.status = "Cancelled."; self?.busy = false
            } catch {
                self?.status = "No transcript: \(error.localizedDescription)"; self?.log?.add("Podcast failed: \(error.localizedDescription)"); self?.busy = false
            }
        }
    }

    /// Gets the link's existing captions as text, without downloading the video.
    func getCaptions() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard URL(string: url)?.scheme?.hasPrefix("http") == true else { status = "Paste a link that starts with http:// or https://"; return }
        busy = true; progress = nil; srt = ""; plain = ""; captions = []
        status = "Getting captions…"; log?.add("Transcript from link: \(url)")
        work = Task { [weak self] in
            do {
                let r = try await CaptionFetcher.fetch(url) { msg in Task { @MainActor in self?.log?.add(msg) } }
                guard let self else { return }
                self.captions = r.lines; self.resultTitle = r.title
                let words = Captions.format(r.lines, timestamps: false).split(whereSeparator: \.isWhitespace).count
                self.status = "\(r.title) — \(words) words, \(r.language)\(r.auto == true ? " (auto-generated)" : "") via \(r.method)."
            } catch is CancellationError {
                self?.status = "Cancelled."
            } catch is NoCaptionsError {
                self?.log?.add("No captions; downloading the audio for Whisper")
                self?.busy = false
                self?.transcribeLinkAudio(url)
                return
            } catch {
                self?.status = "No transcript: \(error.localizedDescription)"; self?.log?.add("Transcript failed: \(error.localizedDescription)")
            }
            self?.busy = false
        }
    }

    /// For a video with no captions: saves just its audio in ~/Movies/Video Boss, then runs Whisper on it.
    func transcribeLinkAudio(_ url: String) {
        guard !busy else { return }
        busy = true; progress = nil; srt = ""; plain = ""; captions = []
        status = "No captions — downloading the audio to transcribe on this Mac…"
        let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss", isDirectory: true)
        work = Task { [weak self] in
            do {
                let file = try await LinkAudio.fetch(url, to: folder) { p in
                    Task { @MainActor in self?.progress = p; self?.status = "No captions — downloading the audio… \(Int(p * 100))%" }
                }
                guard let self else { return }
                self.log?.add("Saved \(file.path)")
                self.source = file; self.busy = false
                self.start()
            } catch is CancellationError {
                self?.status = "Cancelled."; self?.busy = false
            } catch {
                self?.status = "No transcript: \(error.localizedDescription)"; self?.log?.add("Audio download failed: \(error.localizedDescription)"); self?.busy = false
            }
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .mpeg4Audio]; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let u = panel.url { source = u; log?.add("Transcript source: \(u.path)") }
    }

    func start() {
        guard !busy, let source else { status = "Choose an audio or video file first."; return }
        busy = true; progress = nil; srt = ""; plain = ""; captions = []; resultTitle = source.deletingPathExtension().lastPathComponent
        let chosen = model
        work = Task { [weak self] in
            do {
                try await self?.run(source: source, model: chosen)
            } catch is CancellationError {
                self?.status = "Cancelled."; self?.log?.add("Transcription cancelled")
            } catch {
                self?.status = "Failed: \(error.localizedDescription)"; self?.log?.add("Transcription failed: \(error.localizedDescription)")
            }
            self?.busy = false; self?.progress = nil; self?.process = nil
        }
    }

    func cancel() { work?.cancel(); process?.terminate(); status = "Cancelling…" }

    private func run(source: URL, model: SpeechModel) async throws {
        guard let cli = Tools.find("whisper-cli") else {
            throw VBError(message: "The speech engine (whisper-cli) is missing from this copy of Video Boss.")
        }
        if !model.isInstalled { try await install(model) }
        try Task.checkCancellation()

        let dir = SpeechModel.support.appendingPathComponent("Transcripts/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appendingPathComponent("input.wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        status = "Preparing audio…"; log?.add("Transcribing \(source.lastPathComponent) with \(model.rawValue)")
        try await Task.detached { try AudioDecode.toWhisperWAV(from: source, to: wav) }.value
        try Task.checkCancellation()

        status = "Transcribing on this Mac…"
        let base = dir.appendingPathComponent("Transcript").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = ["-m", model.localURL.path, "-f", wav.path, "-l", "en", "-t", "4", "-otxt", "-osrt", "-of", base, "-sns", "-pp"]
        let err = Pipe(); p.standardError = err; p.standardOutput = FileHandle.nullDevice
        let tail = ErrBuffer()
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let s = String(data: h.availableData, encoding: .utf8), !s.isEmpty else { return }
            tail.append(s)
            if let r = s.range(of: #"progress =\s*(\d+)%"#, options: .regularExpression),
               let v = Double(s[r].filter(\.isNumber)) {
                Task { @MainActor in self?.progress = v / 100; self?.status = "Transcribing… \(Int(v))%" }
            }
        }
        process = p
        let code: Int32 = try await withCheckedThrowingContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
        err.fileHandleForReading.readabilityHandler = nil
        try Task.checkCancellation()
        guard code == 0 else { throw VBError(message: "Whisper stopped with code \(code). \(String(tail.text.suffix(400)))") }
        plain = try String(contentsOf: dir.appendingPathComponent("Transcript.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        srt = try String(contentsOf: dir.appendingPathComponent("Transcript.srt"), encoding: .utf8)
        let words = plain.split(whereSeparator: \.isWhitespace).count
        status = words == 0 ? "Done — no speech found (only music or sounds)." : "Done — \(words) words."
        log?.add("Transcript ready (\(plain.count) characters)")
    }

    private func install(_ model: SpeechModel) async throws {
        status = "Downloading speech model…"; log?.add("Downloading \(model.file) from huggingface.co")
        let downloader = ModelDownloader()
        downloader.onProgress = { [weak self] v in
            Task { @MainActor in self?.progress = v; self?.status = "Downloading speech model · \(Int(v * 100))%" }
        }
        let tmp = try await downloader.download(model.url)
        defer { try? FileManager.default.removeItem(at: tmp) }
        status = "Verifying speech model…"
        try model.verify(tmp)
        try FileManager.default.createDirectory(at: model.localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: model.localURL)
        try FileManager.default.moveItem(at: tmp, to: model.localURL)
        progress = nil; log?.add("Speech model installed and verified")
    }

    func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(displayText, forType: .string); status = "Copied." }

    func export(srt asSRT: Bool) {
        let panel = NSSavePanel()
        let stem = DownloadName.sanitize(resultTitle).isEmpty ? "Transcript" : DownloadName.sanitize(resultTitle)
        panel.nameFieldStringValue = stem + (asSRT ? ".srt" : ".txt")
        panel.allowedContentTypes = [asSRT ? UTType(filenameExtension: "srt") ?? .plainText : .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try (asSRT ? (captions.isEmpty ? srt : Captions.srt(captions)) : displayText).write(to: url, atomically: true, encoding: .utf8); log?.add("Exported \(url.path)") }
        catch { status = "Export failed: \(error.localizedDescription)" }
    }
}
