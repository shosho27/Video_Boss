import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Plays freezes and voiceovers in the window the way a saved clip will have them, and records new voiceovers.
@MainActor
final class LiveExtras: NSObject {
    weak var model: TrimModel?
    private var rateWatch: NSKeyValueObservation?
    private var freezeWatch: Any?
    private var thaw: Task<Void, Never>?
    private var players: [(voice: Voice, player: AVAudioPlayer)] = []
    private(set) var recorder: AVAudioRecorder?
    private var recordingStart = 0.0, recordingFor: UUID?, wasMuted = false

    init(_ model: TrimModel) {
        super.init(); self.model = model
        rateWatch = model.player.observe(\.rate) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.rateChanged() } } }
    }

    private func rateChanged() {
        guard let model else { return }
        let rate = model.player.rate
        armSkips(rate)
        if rate != 0 { armFreezes() } else if model.frozen == nil { last = nil }
        if rate == 1 {
            if model.frozen == nil, players.isEmpty || !players.contains(where: { $0.player.isPlaying }) { startVoices() }
        } else if model.frozen == nil { stopVoices(); if rate == 0, recorder != nil { stopRecording() } }
    }

    /// Right after a jump the player still reports the old place, while `playhead` already has the new one.
    private var now: Double {
        guard let model else { return 0 }
        let t = model.player.currentTime().seconds; return t.isFinite && abs(t - model.playhead) < 0.06 ? t : model.playhead
    }

    // MARK: Freezes

    private var last: Double?, target: Double?, direction: Float = 0, jumps = 0, settling = false   // where playing was a moment ago; nil right after a jump

    /// At any speed, either way. Where playing goes past a freeze is checked here and 20 times a second, because at 8× one alone can be late.
    private func armFreezes() {
        guard let model, let item = model.selected, model.frozen == nil else { return }
        if let w = freezeWatch { model.player.removeTimeObserver(w); freezeWatch = nil }
        let rate = model.player.rate, list = item.marks.freezes; guard rate != 0, !settling else { return }
        if last == nil {
            let now = target ?? self.now; last = now; target = nil
            // Playing from the frozen frame itself starts with the freeze. Backward, the freeze comes after it.
            if rate > 0, let f = list.first(where: { abs($0.at - now) < 0.01 }) { hold(f); return }
        } else if direction * rate < 0 { last = now }
        direction = rate
        guard !list.isEmpty else { return }
        freezeWatch = model.player.addBoundaryTimeObserver(forTimes: list.map { NSValue(time: CMTime(seconds: $0.at, preferredTimescale: 1_000_000)) }, queue: .main) { [weak self] in
            MainActor.assumeIsolated { if let self, let m = self.model { _ = self.pass(m.player.currentTime().seconds) } }
        }
    }
    /// Holds on the first freeze between here and a moment ago. True when it does.
    func pass(_ t: Double) -> Bool {
        guard let model, let item = model.selected, model.frozen == nil, !settling, !skipping, t.isFinite, let before = last else { return false }
        let rate = model.player.rate; guard rate != 0, rate * direction > 0 else { return false }
        let list = item.marks.freezes, hit = rate > 0 ? list.filter { $0.at > before + 0.005 && $0.at <= t + 0.005 }.min { $0.at < $1.at } : list.filter { $0.at < before - 0.005 && $0.at >= t - 0.005 }.max { $0.at < $1.at }
        if let hit { hold(hit); return true }
        last = rate > 0 ? max(before, t) : min(before, t); return false
    }
    /// Playing goes on from somewhere else. What lies between isn't passed.
    func jump(to t: Double) -> Int {
        last = nil; target = t; settling = true; jumps += 1; let n = jumps
        Task { try? await Task.sleep(nanoseconds: 3_000_000_000); landed(n) }   // in case the player never says so
        return n
    }
    func landed(_ n: Int) { if n == jumps, settling { settling = false; armFreezes() } }

    private func hold(_ f: Freeze) {
        guard let model, model.frozen == nil else { return }
        let rate = model.player.rate
        model.frozenRate = rate; model.frozenFrom = rate < 0 ? f.seconds : 0; model.frozenFor = model.frozenFrom; model.frozenSince = ProcessInfo.processInfo.systemUptime; model.frozen = f.id; model.player.pause()
        model.player.seek(to: CMTime(seconds: f.at, preferredTimescale: 1_000_000), toleranceBefore: .zero, toleranceAfter: .zero); model.playhead = f.at; last = f.at
        if rate == 1 { startVoicesIfNeeded() } else { stopVoices() }
        thaw = Task { [weak self] in
            while !Task.isCancelled, let model = self?.model {
                let at = model.heldFor(f), rate = Double(model.frozenRate), left = (rate < 0 ? at : f.seconds - at) / abs(rate); guard left > 0 else { break }
                model.frozenFor = at
                try? await Task.sleep(nanoseconds: UInt64(min(0.05, left) * 1e9))
            }
            guard !Task.isCancelled, let self, let model = self.model, model.frozen == f.id else { return }
            let rate = model.frozenRate
            model.thawed = rate > 0 ? f.id : nil; model.frozen = nil; self.thaw = nil; self.direction = rate
            model.player.rate = rate
        }
    }
    /// J and L during a freeze: on from where it is, at another speed or back the other way.
    func change(_ rate: Float) {
        guard let model, let f = model.selected?.extras.freezes.first(where: { $0.id == model.frozen }) else { return }
        model.frozenFrom = model.heldFor(f); model.frozenSince = ProcessInfo.processInfo.systemUptime; model.frozenRate = rate; model.speed = rate
        if rate == 1 { startVoices() } else { stopVoices() }
    }
    /// Ends a freeze without playing on.
    func stop() {
        guard let model else { return }
        thaw?.cancel(); thaw = nil; last = nil; target = nil; model.thawed = nil
        let held = model.frozen != nil; model.frozen = nil
        if held { stopVoices(); if recorder != nil { stopRecording() } }
    }

    // MARK: Parts that were taken out

    private var skipWatch: Any?, skipping = false
    private func armSkips(_ rate: Float) {
        guard let model else { return }
        if let w = skipWatch { model.player.removeTimeObserver(w); skipWatch = nil }
        guard rate != 0, let out = model.selected?.extras.ripples, !out.isEmpty else { return }
        skipWatch = model.player.addBoundaryTimeObserver(forTimes: out.map { NSValue(time: CMTime(seconds: rate > 0 ? $0.from : $0.to, preferredTimescale: 1_000_000)) }, queue: .main) { [weak self] in
            MainActor.assumeIsolated { if let self, let m = self.model { _ = self.skip(at: m.player.currentTime().seconds) } }
        }
    }
    /// Jumps over a part that was taken out while playing, either way. True while it does.
    func skip(at t: Double) -> Bool {
        guard let model, let item = model.selected else { return false }
        if skipping { return true }
        let rate = model.player.rate; guard rate != 0, model.frozen == nil, let c = item.extras.ripples.first(where: { rate > 0 ? t >= $0.from - 0.004 && t < $0.to - 0.004 : t > $0.from && t <= $0.to }) else { return false }
        let to = rate > 0 ? c.to : c.from - 0.01
        if to <= 0 || to >= (rate > 0 ? min(model.rangeEnd ?? item.duration, item.duration) : item.duration) - 0.01 {   // nothing after it
            model.player.pause(); let stay = max(0, rate > 0 ? c.from - 0.01 : c.to)
            model.player.seek(to: CMTime(seconds: stay, preferredTimescale: 1_000_000), toleranceBefore: .zero, toleranceAfter: .zero); model.playhead = stay; return true
        }
        skipping = true; model.playhead = to
        model.player.seek(to: CMTime(seconds: to, preferredTimescale: 1_000_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; self.skipping = false; self.last = nil; self.armFreezes() } }
        }
        return true
    }

    // MARK: Voiceovers

    private func startVoicesIfNeeded() { if !players.contains(where: { $0.player.isPlaying }) { startVoices() } }
    private func startVoices() {
        stopVoices()
        guard let model, recorder == nil, let item = model.selected else { return }
        // Joining during a freeze, or right after one, that much has been said already
        let now = self.now, e = item.extras, f = e.freezes.first { $0.id == (model.frozen ?? model.thawed) && abs($0.at - now) < 0.03 }, gone = f.map { model.frozen == nil ? $0.seconds : model.heldFor($0) } ?? 0
        for v in e.voices {
            guard let p = try? AVAudioPlayer(contentsOf: v.url) else { continue }
            let at = VoiceMix.offset(v, e, clipStart: now) - gone   // negative: it began this long ago
            if at <= 0 { guard -at < p.duration else { continue }; p.currentTime = -at; p.play() } else { p.prepareToPlay(); p.play(atTime: p.deviceCurrentTime + at) }
            players.append((v, p))
        }
        balance()
    }
    private func stopVoices() { players.forEach { $0.player.stop() }; players = []; model?.player.volume = 1 }
    /// The video's own sound goes down while someone is talking over it.
    func balance() {
        guard let model, let e = model.selected?.extras else { return }
        let talking = players.contains { $0.player.isPlaying && $0.player.currentTime > 0 && $0.player.currentTime < $0.player.duration }
        let volume: Float = e.inGap(model.playhead) ? 0 : talking ? e.sound.volume : 1
        if model.player.volume != volume { model.player.volume = volume }
    }

    // MARK: Recording

    static var folder: URL { FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss/Voiceovers", isDirectory: true) }

    func record() async {
        guard let model, recorder == nil, let item = model.selected, item.duration > 0, !model.busy else { return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            model.status = "Video Boss can't use the microphone. Turn it on in System Settings → Privacy & Security → Microphone."; model.log?.add(model.status); return
        }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let name = DownloadName.unique(item.url.deletingPathExtension().lastPathComponent + " voiceover", in: Self.folder, ext: "m4a")
            let r = try AVAudioRecorder(url: Self.folder.appendingPathComponent(name + ".m4a"), settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            guard r.prepareToRecord() else { throw VBError(message: "The microphone didn't start.") }
            model.stopPlayback()
            if model.playhead < item.start || model.playhead >= item.lastShown - 0.05 { model.seek(item.start) }
            recordingStart = model.playhead; recordingFor = item.id; wasMuted = model.player.isMuted
            model.player.isMuted = true   // so the speakers don't end up in the recording
            guard r.record() else { model.player.isMuted = wasMuted; throw VBError(message: "The microphone didn't start.") }
            recorder = r; model.recording = true; model.status = "Recording. The video's sound is off so it isn't picked up."
            model.stopAtRangeEnd(item.lastShown); model.player.play()
        } catch { model.status = "Couldn't record: \(error.localizedDescription)"; model.log?.add(model.status) }
    }

    func stopRecording() {
        guard let model, let r = recorder else { return }
        let length = r.currentTime; r.stop(); recorder = nil
        model.recording = false; model.player.isMuted = wasMuted; model.stopPlayback()
        guard length > 0.2, let item = model.items.first(where: { $0.id == recordingFor }) else { r.deleteRecording(); model.status = "The recording was too short to keep."; return }
        model.addVoice(r.url, length: length, at: recordingStart, to: item)
    }
}

extension TrimModel {
    /// Pauses, also in the middle of a freeze.
    func stopPlayback() { live?.stop(); player.pause() }

    func change(_ edit: (inout Extras) -> Void) {
        guard let item = selected else { return }
        var e = item.extras; edit(&e); guard e != item.extras else { return }
        rememberDrawings(); item.extras = e; Self.settle(item)
    }

    func addFreeze(_ seconds: Double) {
        guard let item = selected, item.duration > 0 else { return }
        stopPlayback()
        let at = max(0, min(playhead, item.duration - 0.05))
        guard item.extras.cutout(at: at) == nil else { status = "There's no picture in a gap to freeze."; return }
        if let f = Marks.nearest(at, in: item.extras.freezes), let i = item.extras.freezes.firstIndex(where: { $0.id == f.id }) { change { $0.freezes[i].seconds = seconds } }
        else { change { $0.freezes.append(Freeze(at: at, seconds: seconds)); $0.freezes.sort { $0.at < $1.at } } }
        var m = item.marks; m.hold(at: at); item.drawings = m.drawings
        status = "The picture freezes at \(TimeFormat.string(at)) for \(TimeFormat.string(seconds)). Draw here to explain it."
    }

    func addVoice(_ url: URL, length: Double, at start: Double, to item: TrimItem) {
        remember(item.marks, in: item)
        item.extras.voices.append(Voice(path: url.path, start: start, length: length, bookmark: try? url.bookmarkData())); item.extras.voices.sort { $0.start < $1.start }
        status = "Voiceover added at \(TimeFormat.string(start)), \(TimeFormat.string(length)) long."; log?.add("\(item.name): voiceover \(url.path)")
    }

    func chooseVoice() {
        guard let item = selected else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.audio]; panel.prompt = "Add"
        panel.message = "The audio starts at the frame on screen."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let at = playhead
        Task {
            do { addVoice(url, length: try await Self.soundLength(url), at: at, to: item) }
            catch { status = error.localizedDescription; log?.add(status) }
        }
    }
    static func soundLength(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let t = try? await track.load(.timeRange).duration.seconds, t > 0 else { throw VBError(message: "\(url.lastPathComponent) has no sound macOS can read.") }
        return t
    }

    // MARK: Captions

    /// Turns the speech in the trimmed range into captions, on this Mac. Captions outside the range stay.
    func makeCaptions() {
        guard !busy, let item = selected, item.duration > 0, let ffmpeg = Tools.find("ffmpeg") else { return }
        stopPlayback()
        let start = item.start, end = item.end, url = item.url
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossSpeech-\(UUID().uuidString)", isDirectory: true)
        runTask("Making captions") { [weak self] in
            defer { try? FileManager.default.removeItem(at: folder) }
            guard try await !AVURLAsset(url: url).loadTracks(withMediaType: .audio).isEmpty else { throw VBError(message: "This video has no sound to caption.") }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sound = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".wav")
            try await self?.runFFmpeg(ffmpeg, ["-hide_banner", "-loglevel", "warning", "-nostdin", "-y", "-ss", String(format: "%.3f", start), "-i", url.path, "-t", String(format: "%.3f", end - start), "-map", "0:a:0", "-ac", "1", "-ar", "16000", "-progress", "pipe:1", sound.path], clipSeconds: end - start, output: sound)
            guard let self else { return "" }
            let t = TranscriptModel(); t.log = self.log; t.source = sound; self.captioner = t; defer { self.captioner = nil }
            t.start()
            while t.busy { self.progress = t.progress ?? 0; self.status = t.status; try? await Task.sleep(nanoseconds: 150_000_000) }
            if self.cancelled { throw CancellationError() }
            guard t.hasResult || t.status.hasPrefix("Done") else { throw VBError(message: t.status) }
            let made = CaptionFile.short(CaptionFile.parse(t.srt)).map { Caption(start: start + $0.start, end: min(end, start + $0.end), text: $0.text) }.filter { $0.end > $0.start }
            guard !made.isEmpty else { return "No speech found in this part of the video." }
            remember(item.marks, in: item)
            item.extras.captions = (item.extras.captions.filter { $0.end <= start || $0.start >= end } + made).sorted { $0.start < $1.start }
            return "Made \(made.count) caption\(made.count == 1 ? "" : "s"). Check the wording in the list, since names are often wrong."
        }
    }
    func loadCaptions() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]; panel.prompt = "Load"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let list = (try? Data(contentsOf: url)).map { CaptionFile.parse(String(decoding: $0, as: UTF8.self)) } ?? []
        guard !list.isEmpty else { status = "\(url.lastPathComponent) has no captions Video Boss can read."; return }
        change { $0.captions = list }; status = "Loaded \(list.count) captions."
    }
    func saveCaptions() {
        guard let item = selected else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = item.url.deletingPathExtension().lastPathComponent + ".srt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try CaptionFile.write(item.extras.captions).write(to: url, atomically: true, encoding: .utf8); status = "Saved \(url.lastPathComponent)"; log?.add("Saved \(url.path)") }
        catch { status = "Couldn't save the captions: \(error.localizedDescription)" }
    }
    func addCaption() {
        guard let item = selected else { return }
        let (a, b) = drawingTimes(item); change { $0.captions.append(Caption(start: a, end: b, text: "Caption")); $0.captions.sort { $0.start < $1.start } }
    }

    // MARK: GIF, MP3 and contact sheets

    func saveGIF() { dispatch(label: "Saving GIF", verb: "Save GIF", gifJob) }
    func saveMP3() { dispatch(label: "Saving MP3", verb: "Save MP3", mp3Job) }
    func saveContactSheet() { dispatch(label: "Making contact sheet", verb: "Contact sheet", sheetJob) }
    static let longestGIF = 60.0

    private func output(_ item: TrimItem, _ suffix: String, _ ext: String) -> URL {
        let dir = folder(for: item.url)
        return dir.appendingPathComponent(DownloadName.unique(item.url.deletingPathExtension().lastPathComponent + suffix, in: dir, ext: ext) + "." + ext)
    }

    private func gifJob(_ item: TrimItem) throws -> Job {
        guard let ffmpeg = Tools.find("ffmpeg") else { throw VBError(message: "ffmpeg is missing from Video Boss. Reinstall the app.") }
        let length = item.savedLength, segment = item.segment, out = output(item, " clip", "gif"), side = min(gifSide, max(item.width, item.height))
        guard length <= Self.longestGIF else { throw VBError(message: "A GIF can be up to 60 seconds; this clip is \(TimeFormat.string(length)). Trim it shorter.") }
        let direct = item.turns == 0 && item.overlays.isEmpty && !item.extras.reshapes
        return { [weak self] in
            let colors = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossColors-\(UUID().uuidString).png"); defer { try? FileManager.default.removeItem(at: colors) }
            @MainActor func make(_ input: URL, _ from: Double) async throws {
                guard let self else { return }
                let (base, span) = (self.progressBase, self.progressSpan); defer { self.progressBase = base; self.progressSpan = span }
                let source = ["-hide_banner", "-loglevel", "warning", "-nostdin", "-y", "-ss", String(format: "%.3f", from), "-t", String(format: "%.3f", length), "-i", input.path]
                let small = "fps=12,scale=w=\(side):h=\(side):force_original_aspect_ratio=decrease:flags=lanczos"
                // Two passes, because one pass keeps every frame in memory.
                self.progressSpan = span / 2
                try await self.runFFmpeg(ffmpeg, source + ["-vf", small + ",palettegen=stats_mode=diff", "-frames:v", "1", "-update", "1", "-progress", "pipe:1", colors.path], clipSeconds: length, output: colors)
                self.progressBase = base + span / 2
                try await self.runFFmpeg(ffmpeg, source + ["-i", colors.path, "-lavfi", small + "[v];[v][1:v]paletteuse=dither=bayer:bayer_scale=5", "-loop", "0", "-progress", "pipe:1", out.path], clipSeconds: length, output: out)
            }
            if direct { try await make(item.url, segment.start) } else { try await self?.withRender(segment) { try await make($0, 0) } }
            return [out]
        }
    }

    private func mp3Job(_ item: TrimItem) throws -> Job {
        guard let ffmpeg = Tools.find("ffmpeg") else { throw VBError(message: "ffmpeg is missing from Video Boss. Reinstall the app.") }
        let segment = item.segment, length = item.savedLength, out = output(item, " audio", "mp3"), rate = mp3Rate
        return { [weak self] in
            func make(_ input: URL, _ from: Double) async throws {
                try await self?.runFFmpeg(ffmpeg, ["-hide_banner", "-loglevel", "warning", "-nostdin", "-y", "-ss", String(format: "%.3f", from), "-i", input.path, "-t", String(format: "%.3f", length), "-vn", "-map", "0:a:0",
                                                   "-c:a", "libmp3lame", "-b:a", "\(rate)k", "-progress", "pipe:1", out.path], clipSeconds: length, output: out)
            }
            if !segment.extras.reshapes {
                guard try await !AVURLAsset(url: segment.url).loadTracks(withMediaType: .audio).isEmpty else { throw VBError(message: "This video has no sound.") }
                try await make(segment.url, segment.start); return [out]
            }
            let (comp, _, mix) = try await Combiner.build([segment], drawn: false)
            let tracks = comp.tracks(withMediaType: .audio); guard !tracks.isEmpty else { throw VBError(message: "This video has no sound.") }
            let sound = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossRender-\(UUID().uuidString).wav"); defer { try? FileManager.default.removeItem(at: sound) }
            try await Task.detached { try Self.writeSound(comp, tracks, mix, length, to: sound) }.value
            try await make(sound, 0)
            return [out]
        }
    }
    /// Mixes the clip's sound into an uncompressed file, with silence to the very end.
    nonisolated private static func writeSound(_ comp: AVComposition, _ tracks: [AVCompositionTrack], _ mix: AVAudioMix?, _ length: Double, to url: URL) throws {
        let reader = try AVAssetReader(asset: comp), out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.audioMix = mix; reader.add(out)
        guard reader.startReading(), let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true) else { throw reader.error ?? VBError(message: "macOS couldn't mix the sound.") }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true); var done = 0
        func write(_ frames: Int, _ fill: (UnsafeMutableRawPointer) -> Void) throws {
            guard frames > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
            b.frameLength = AVAudioFrameCount(frames); fill(b.mutableAudioBufferList.pointee.mBuffers.mData!); try file.write(from: b); done += frames
        }
        func silence(_ frames: Int) throws { var left = frames; while left > 0 { let n = min(left, 48_000); try write(n) { memset($0, 0, n * 4) }; left -= n } }
        while let s = out.copyNextSampleBuffer() {
            let n = CMSampleBufferGetNumSamples(s), at = Int((CMSampleBufferGetPresentationTimeStamp(s).seconds * 48_000).rounded())
            if at > done + 1 { try silence(at - done) }
            if let block = CMSampleBufferGetDataBuffer(s) { try write(n) { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0) } }
        }
        guard reader.status == .completed else { throw reader.error ?? VBError(message: "macOS couldn't mix the sound.") }
        try silence(Int(length * 48_000) - done)
    }

    private func sheetJob(_ item: TrimItem) throws -> Job {
        let inside = item.liveMarkers.filter { $0 >= item.start && $0 < item.end }, count = sheetCount
        guard !sheetMarkers || !inside.isEmpty else { throw VBError(message: "Add a marker inside the trimmed range, or choose evenly spaced pictures.") }
        guard inside.count <= 500 || !sheetMarkers else { throw VBError(message: "A contact sheet can have up to 500 pictures.") }
        let times = sheetMarkers ? inside : item.extras.spread(count, from: item.start, to: item.end)
        let pictures = times.map { t in ContactSheet.Picture(time: t, label: TimeFormat.string(t) + (sheetMarkers && !item.info(t).note.isEmpty ? "  " + item.info(t).note : "")) }
        let url = item.url, turns = item.turns, drawings = item.overlays, shown = Self.shown(item), out = output(item, " contact sheet", "pdf")
        let title = "\(item.name)   \(TimeFormat.string(item.start))–\(TimeFormat.string(item.end))"
        return { [weak self] in
            try await ContactSheet.write(pictures, of: url, turns: turns, drawings: drawings, shape: shown, title: title, to: out) { v in Task { @MainActor in self?.report(v) } }
            return [out]
        }
    }
}

enum ContactSheet {
    struct Picture: Sendable { let time: Double, label: String }
    static let page = CGSize(width: 792, height: 612), margin = 32.0, header = 22.0, caption = 15.0, gap = 10.0

    /// The columns and rows, about 12 to a page, that make the pictures biggest for their shape.
    static func grid(_ count: Int, shape: CGSize) -> (columns: Int, rows: Int, size: CGSize) {
        let wide = page.width - margin * 2, high = page.height - margin * 2 - header * 2, each = min(12, max(1, count))
        return (1...each).map { c -> (Int, Int, CGSize) in
            let r = Int((Double(each) / Double(c)).rounded(.up)), w = (wide - gap * Double(c - 1)) / Double(c), h = (high - gap * Double(r - 1)) / Double(r) - caption
            let k = max(0, min(w / max(1, shape.width), h / max(1, shape.height)))
            return (c, r, CGSize(width: shape.width * k, height: shape.height * k))
        }.max { $0.2.width < $1.2.width }!
    }

    static func write(_ pictures: [Picture], of url: URL, turns: Int, drawings: [Drawing], shape: CGSize, title: String, to out: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url)); gen.appliesPreferredTrackTransform = true; gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let (columns, rows, size) = grid(pictures.count, shape: shape), pages = (pictures.count + columns * rows - 1) / (columns * rows)
        let side = max(size.width, size.height) * 3.2; gen.maximumSize = CGSize(width: side, height: side)   // about 230 dots per inch
        var box = CGRect(origin: .zero, size: page)
        guard let pdf = CGContext(out as CFURL, mediaBox: &box, [kCGPDFContextTitle: title] as CFDictionary) else { throw VBError(message: "Couldn't create \(out.lastPathComponent).") }
        var finished = false; defer { if !finished { pdf.closePDF(); try? FileManager.default.removeItem(at: out) } }
        func text(_ s: String, _ r: CGRect, _ size: Double, bold: Bool = false, right: Bool = false) {
            let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail; style.alignment = right ? .right : .left
            let old = NSGraphicsContext.current; NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
            NSAttributedString(string: s, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black, .paragraphStyle: style]).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            NSGraphicsContext.current = old
        }
        let wide = page.width - margin * 2, cellW = (wide - gap * Double(columns - 1)) / Double(columns), cellH = size.height + caption + gap
        for p in 0..<pages {
            pdf.beginPDFPage(nil)
            text(title, CGRect(x: margin, y: page.height - margin - 14, width: wide, height: 16), 11, bold: true)
            text("\(p + 1) of \(pages)", CGRect(x: margin, y: margin - 12, width: wide, height: 12), 8, right: true)
            for i in 0..<min(columns * rows, pictures.count - p * columns * rows) {
                try Task.checkCancellation()
                let n = p * columns * rows + i, pic = pictures[n]
                let raw = try await gen.image(at: TrimModel.timeRange(pic.time, pic.time + 1).start).image
                let frame = try DrawingPainter.stamp(drawings, at: pic.time, on: Rotation.rotate(raw, turns: turns))
                // As JPEG, which the PDF keeps as it is, so a sheet stays small enough to send.
                guard let data = CGDataProvider(data: try FrameExport.encode(frame, as: .jpeg, jpegQuality: 4) as CFData), let image = CGImage(jpegDataProviderSource: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw VBError(message: "Couldn't make a picture for the sheet.") }
                let x = margin + Double(i % columns) * (cellW + gap) + (cellW - size.width) / 2, top = page.height - margin - header - Double(i / columns) * cellH
                pdf.draw(image, in: CGRect(x: x, y: top - size.height, width: size.width, height: size.height))
                text(pic.label, CGRect(x: x, y: top - size.height - caption + 2, width: size.width, height: 12), 8.5)
                progress(Double(n + 1) / Double(pictures.count))
            }
            pdf.endPDFPage()
        }
        pdf.closePDF(); finished = true
    }
}
