import Foundation
import AVFoundation
import AppKit
import UniformTypeIdentifiers

@MainActor
final class TrimItem: ObservableObject, Identifiable {
    let id = UUID()
    @Published var url: URL              // changes only when a lost video is found again
    @Published var duration: Double = 0
    @Published var start: Double = 0
    @Published var end: Double = 0
    @Published var thumbnails: [NSImage] = []
    @Published var zoom = 1.0            // the part of the video the timeline shows
    @Published var viewStart = 0.0
    @Published var markers: [Double] = []
    @Published var markerInfo: [Double: MarkerInfo] = [:]   // color and note, for markers that have either
    @Published var drawings: [Drawing] = []
    @Published var extras = Extras()      // freezes, voiceovers and captions
    var past: [(drawings: [Drawing], extras: Extras)] = []   // for undo
    var sceneMarkers: Set<Double> = []   // the markers Find scenes added
    var sceneScan: SceneScan?
    var savedRange: (start: Double, end: Double)?   // from a project, applied once the video has loaded
    var savedBookmark: Data?
    var savedDuration: Double?
    @Published var width = 0
    @Published var height = 0
    @Published var fps = 0.0
    var soundBPS = 0.0, channels = 2     // the source's own sound; 0 channels when it has none
    @Published var videoBPS = 0.0        // the source's own video bitrate, 0 when unknown
    @Published var result: String?       // last batch outcome for this item
    @Published var resultFailed = false
    @Published var loadError: String?
    @Published var turns = 0             // clockwise quarter turns applied to every output
    init(url: URL) { self.url = url }
    var name: String { url.lastPathComponent }
    var length: Double { max(0, end - start) }
}

@MainActor
final class PlayClock: ObservableObject {
    @Published var playhead = 0.0
    @Published var frozenFor = 0.0
}

@MainActor
final class TrimModel: ObservableObject {
    @Published var items: [TrimItem] = []
    @Published var selectedID: UUID?
    @Published var projectURL: URL?
    @Published var drawingTool: Drawing.Kind? { didSet { if drawingTool != nil { razor = false } } }
    @Published var pen = Pen() { didSet { if pen.motion != oldValue.motion { pen.motion.keep() } } }
    var ask = Questions()
    var endTyping: (() -> Void)?         // keeps the words being typed on the video, before another one comes up
    @Published var selectedDrawing: UUID? { didSet { if selectedDrawing != nil { selectedFreeze = nil; selectedPiece = nil } } }   // one thing at a time
    @Published var selectedFreeze: UUID? { didSet { if selectedFreeze != nil { selectedPiece = nil } } }
    @Published var selectedPiece: VideoPiece?
    @Published var razor = false         // clicks on the timeline cut
    var lastCut: (item: UUID, at: Double)?
    var lastTune: (what: String, at: Double)?
    @Published var frozen: UUID?         // the freeze being shown while playing
    var frozenFor: Double { get { clock.frozenFor } set { clock.frozenFor = newValue } }   // and for how long already
    var frozenSince = 0.0                // by the computer's own clock, for smooth animation
    var frozenFrom = 0.0, frozenRate: Float = 1   // how far into the freeze it was then, and the speed it goes by. Backward is negative
    func heldFor(_ f: Freeze) -> Double { min(f.seconds, max(0, frozenFrom + Double(frozenRate) * (ProcessInfo.processInfo.systemUptime - frozenSince))) }
    var thawed: UUID?                    // the one that just ended, until something else is shown
    @Published var recording = false
    @Published var gifSide = 480
    @Published var mp3Rate = 192
    @Published var sheetCount = 12
    @Published var sheetMarkers = false
    private(set) var live: LiveExtras?
    var captioner: TranscriptModel?
    var savedEdits: [ProjectFile.Video] = []
    /// Kept apart because it changes 20 times a second: only what shows the time follows it, not the whole window.
    let clock = PlayClock()
    var playhead: Double { get { clock.playhead } set { clock.playhead = newValue } }
    @Published var isPlaying = false
    @Published var speed: Float = 0      // below zero plays backward
    @Published var busy = false
    @Published var progress: Double = 0
    @Published var status = "Open one or more videos to trim."
    @Published var lastOutput: URL?
    @Published var lastOutputs: [URL] = []   // everything the last action saved, for Share
    // Export
    @Published var exportPreset = ExportPreset.named(UserDefaults.standard.string(forKey: "exportPreset")) ?? .sharp { didSet { if !transient { UserDefaults.standard.set(exportPreset.name, forKey: "exportPreset") } } }
    @Published var exportChanges = ExportChanges()
    @Published var exportOwnMB = 9.5
    private var ffmpeg: Process?
    @Published var batchMode = false     // Save clip / Export / Export frames act on every queued video
    var progressBase = 0.0, progressSpan = 1.0
    // Frames PDF
    @Published var sampling = SamplingPreset.balanced.settings
    @Published var samplingPreset: SamplingPreset? = .balanced
    @Published var framesFullQuality = false
    @Published var imageFormat: ImageFormat = ImageFormat(rawValue: UserDefaults.standard.string(forKey: "imageFormat") ?? "") ?? .png {
        didSet { if !transient { UserDefaults.standard.set(imageFormat.rawValue, forKey: "imageFormat") } }
    }
    let player = AVPlayer()
    var log: SessionLog?
    private var timeObserver: Any?
    private var boundaryObserver: Any?
    private(set) var rangeEnd: Double?   // where playing stops
    private var exportSession: AVAssetExportSession?
    var cancelled = false

    static let minLength = TrimModelLimits.minLength

    /// Agents' jobs use their own model, which saves to its own folder and leaves the window's settings alone.
    private let transient: Bool
    var outputOverride: URL?

    init(transient: Bool = false) {
        self.transient = transient
        if transient { return }
        live = LiveExtras(self)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.frozen == nil, self.live?.pass(t.seconds) != true, self.live?.skip(at: t.seconds) != true { self.playhead = t.seconds }
                self.isPlaying = self.player.rate != 0
                self.live?.balance()
                let speed = self.frozen == nil ? self.player.rate : self.frozenRate; if self.speed != speed { self.speed = speed }
            }
        }
    }

    var selected: TrimItem? { items.first { $0.id == selectedID } }

    func openVideos() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]; panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        var claimed = Set<UUID>()
        for url in urls where !items.contains(where: { $0.url == url }) {
            // The one a project is missing goes under its edits.
            let named = items.filter { $0.isLost && !claimed.contains($0.id) && $0.name.lowercased() == url.lastPathComponent.lowercased() }
            let lost = Set(named.map(\.url.path)).count > 1 ? ask.which(named, url).map { named[$0] } : named.first
            if let lost { claimed.insert(lost.id); Task { if (try? await reconnect(lost, to: url)) == true { select(lost.id) } else { append(url) } } } else { append(url) }
        }
    }
    private func append(_ url: URL) {
        do {
            let item = TrimItem(url: url)
            items.append(item)
            log?.add("Added \(url.lastPathComponent)")
            Task { await load(item) }
            if selectedID == nil { select(item.id) }
        }
    }

    /// Validate each source once before replacing the current queue.
    func replaceTimeline(_ segments: [Segment], ifStill unchanged: () -> Bool = { true }) async throws {
        var sources: [URL: TrimItem] = [:]
        var replacement: [TrimItem] = []
        for segment in segments {
            let source: TrimItem
            if let loaded = sources[segment.url] {
                source = loaded
            } else if let loaded = items.first(where: { $0.url == segment.url && $0.duration > 0 && $0.loadError == nil }) {
                source = loaded
                sources[segment.url] = loaded
            } else {
                source = TrimItem(url: segment.url)
                await load(source, includeThumbnails: false)
                sources[segment.url] = source
            }
            guard source.loadError == nil, segment.end <= source.duration else {
                throw VBError(message: source.loadError ?? "Range exceeds duration of \(source.name).")
            }
            let item = TrimItem(url: source.url)
            item.duration = source.duration; item.width = source.width; item.height = source.height
            item.fps = source.fps; item.videoBPS = source.videoBPS; item.soundBPS = source.soundBPS; item.channels = source.channels; item.thumbnails = source.thumbnails
            item.start = segment.start; item.end = segment.end; item.turns = segment.turns
            item.setMarkers(segment.markers); item.drawings = segment.drawings; item.extras = segment.extras
            replacement.append(item)
        }
        try Task.checkCancellation()
        guard !busy else { throw VBError(message: "An export is running.") }
        guard unchanged() else { throw VBError(message: "The window's queue changed while the videos loaded, so nothing was replaced. Read status again.") }
        items = replacement; projectURL = nil   // an agent's timeline never saves over the open project
        select(replacement.first?.id)
        status = "Timeline: \(replacement.count) clips"
        if transient { return }
        log?.add("MCP timeline: \(replacement.count) segments")
        for (url, source) in sources where source.thumbnails.isEmpty {
            Task {
                await loadThumbnails(source)
                for item in replacement where item.url == url { item.thumbnails = source.thumbnails }
            }
        }
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if selectedID == id { select(items.first?.id) }
    }

    func select(_ id: UUID?) {
        endTyping?(); live?.stop(); selectedID = id; selectedDrawing = nil; selectedFreeze = nil; selectedPiece = nil; lastCut = nil; drawingTool = nil; razor = false
        player.pause()
        if let item = selected {
            player.replaceCurrentItem(with: AVPlayerItem(url: item.url))
            applyPreviewRotation(item)
            seek(item.start)
        } else {
            player.replaceCurrentItem(with: nil)
        }
    }

    func load(_ item: TrimItem, includeThumbnails: Bool = true, anyLength: Bool = false) async {
        let asset = AVURLAsset(url: item.url)
        do {
            let d = try await asset.load(.duration).seconds
            guard d.isFinite, d > 0 else { throw VBError(message: "Video has no duration.") }
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else { throw VBError(message: "No video track macOS can read.") }
            guard anyLength || item.fits(d) else { throw VBError(message: "This video is \(TimeFormat.string(d)) long, not the \(TimeFormat.string(item.neededLength)) your edits were made on.") }
            item.duration = d
            let end = min(d, item.savedRange?.end ?? d), start = max(0, item.savedRange?.start ?? 0)
            (item.start, item.end) = end - start >= Self.minLength ? (start, end) : (0, d)
            let (natural, transform, rate, bps) = try await tracks[0].load(.naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate)
            let oriented = CGRect(origin: .zero, size: natural).applying(transform)
            item.width = Int(abs(oriented.width).rounded()); item.height = Int(abs(oriented.height).rounded()); item.fps = Double(rate); item.videoBPS = Double(bps)
            item.channels = 0
            if let sound = try? await asset.loadTracks(withMediaType: .audio).first {
                item.channels = (try? await sound.load(.formatDescriptions))?.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }.map(Int.init) ?? 2
                item.soundBPS = Double((try? await sound.load(.estimatedDataRate)) ?? 0)
            }
            if item.id == selectedID { status = "\(item.name) · \(TimeFormat.string(d))" }
            if includeThumbnails { await loadThumbnails(item) }
        } catch {
            item.loadError = error.localizedDescription
            log?.add("Can't open \(item.name): \(error.localizedDescription)")
            if item.id == selectedID { status = "Can't open \(item.name): \(error.localizedDescription)" }
        }
    }

    func loadThumbnails(_ item: TrimItem) async {
        let asset = AVURLAsset(url: item.url)
        let d = item.duration
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 240)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        let count = 12
        var thumbs: [NSImage] = []
        for i in 0..<count {
            let t = CMTime(seconds: d * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let (cg, _) = try? await gen.image(at: t) {
                thumbs.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            }
        }
        item.thumbnails = thumbs
    }

    // MARK: Rotate

    /// Turns the selected video by a quarter turn (+1 clockwise, -1 anticlockwise). Applies to the preview and every output.
    func rotate(_ delta: Int) {
        guard let item = selected, !busy else { return }
        item.turns = ((item.turns + delta) % 4 + 4) % 4
        for i in item.drawings.indices { item.drawings[i].turn(clockwise: delta > 0) }
        item.past = []; lastTune = nil
        applyPreviewRotation(item)
        status = Rotation.label(item.turns) + ". Applies to Save clip, Split, Combine, Export and frames."
        log?.add("\(item.name): \(Rotation.label(item.turns))")
    }

    func applyPreviewRotation(_ item: TrimItem) {
        guard let current = player.currentItem else { return }
        let turns = item.turns
        guard turns != 0 else { current.videoComposition = nil; return }
        let asset = current.asset
        Task { @MainActor in
            if let vc = try? await Rotation.videoComposition(for: asset, turns: turns), self.selectedID == item.id, self.player.currentItem === current {
                current.videoComposition = vc
            }
        }
    }

    // MARK: Range editing

    func setStart(_ t: Double) {
        guard let item = selected else { return }
        let t = min(max(0, t), item.end - Self.minLength); guard item.leaves(t, item.end) else { return }
        item.start = t
        seek(item.start)
    }

    func setEnd(_ t: Double) {
        guard let item = selected else { return }
        let t = max(min(item.duration, t), item.start + Self.minLength); guard item.leaves(item.start, t) else { return }
        item.end = t
        seek(item.end)
    }

    func resetRange() {
        guard let item = selected else { return }
        item.start = 0; item.end = item.duration; seek(0)
    }

    // MARK: Playback

    func seek(_ t: Double) {
        live?.stop()
        let t = selected.map { $0.extras.landing(t, in: $0.duration) } ?? t   // never on a part that was taken out
        let jump = live?.jump(to: t)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 1_000_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { if let jump { self?.live?.landed(jump) } } } }
        playhead = t
    }

    /// Plays strictly inside the selected range, stopping at the end handle.
    func togglePlay() {
        guard let item = selected else { return }
        if player.rate != 0 || frozen != nil { stopPlayback(); return }
        if playhead < item.start || playhead >= item.lastShown - 0.05 { seek(item.start) }
        stopAtRangeEnd(item.lastShown)
        player.play()
    }

    /// Pauses playback when it reaches `end`; nil lets it run on.
    func stopAtRangeEnd(_ end: Double?) {
        if let b = boundaryObserver { player.removeTimeObserver(b); boundaryObserver = nil }
        rangeEnd = end
        guard let end else { return }
        boundaryObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: end, preferredTimescale: 600))], queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.player.pause() }
        }
    }

    // MARK: Save clip

    static func outputFolder(for source: URL) -> URL {
        let dir = source.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) { return dir }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss")
        try? FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
        return movies
    }

    func folder(for source: URL) -> URL { outputOverride ?? Self.outputFolder(for: source) }

    typealias Job = @MainActor () async throws -> [URL]

    func saveClip() { dispatch(label: "Saving clip", verb: "Save clip", clipJob) }

    private func clipJob(_ item: TrimItem) throws -> Job {
        let dir = folder(for: item.url)
        let out = dir.appendingPathComponent(DownloadName.unique(item.url.deletingPathExtension().lastPathComponent + " clip", in: dir) + ".mp4")
        log?.add("Save clip \(TimeFormat.string(item.start))–\(TimeFormat.string(item.end)) of \(item.name)")
        let segment = item.segment, chapters = chapters([item])
        return { [weak self] in
            try await self?.export(Self.session(segment), to: out, part: 0, of: 1)
            await self?.addChapters(chapters, to: out)
            return [out]
        }
    }

    /// The edited clip, ready to save. A plain one comes straight from the source; freezes and voiceovers need it put together first.
    static func session(_ s: Segment, prores: Bool = false) async throws -> AVAssetExportSession {
        let kind = prores ? AVAssetExportPresetAppleProRes422LPCM : AVAssetExportPresetHighestQuality
        let problem = VBError(message: "This video can't be exported by macOS.")
        if s.extras.reshapes {
            let (comp, vc, mix) = try await Combiner.build([s])
            guard let session = AVAssetExportSession(asset: comp, presetName: kind) else { throw problem }
            session.videoComposition = vc; session.audioMix = mix
            return session
        }
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: s.url), presetName: kind) else { throw problem }
        session.timeRange = timeRange(s.start, s.end)
        session.videoComposition = try await Rotation.render(session.asset, turns: s.turns, drawings: s.extras.shown(s.drawings) + s.extras.captionDrawings(), start: s.start, end: s.end)
        return session
    }

    /// Renders the edited clip to a temporary video for `body`, using the first half of the progress bar.
    func withRender(_ s: Segment, prores: Bool = false, _ body: (URL) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossRender-\(UUID().uuidString).\(prores ? "mov" : "mp4")"), (base, span) = (progressBase, progressSpan)
        defer { try? FileManager.default.removeItem(at: file); progressBase = base; progressSpan = span }
        progressSpan = span / 2
        try await export(Self.session(s, prores: prores), to: file, part: 0, of: 1)
        progressBase = base + span / 2
        try await body(file)
    }

    /// Joins every queued video, in queue order, each cut to its own range.
    func combine() {
        guard !busy, items.count >= 2 else { return }
        guard items.allSatisfy({ $0.duration > 0 && $0.loadError == nil }) else {
            status = "Wait for every video to load, or remove the ones that can't open."; return
        }
        player.pause()
        let segments = items.map(\.segment), chapters = chapters(items)
        let first = items[0].url
        let dir = folder(for: first)
        let out = dir.appendingPathComponent(DownloadName.unique(first.deletingPathExtension().lastPathComponent + " combined", in: dir) + ".mp4")
        log?.add("Combine \(segments.count) videos → \(out.lastPathComponent)")
        run(label: "Combining \(segments.count) videos") { [weak self] in
            let (comp, vc, mix) = try await Combiner.build(segments)
            guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw VBError(message: "macOS can't export the combined video.")
            }
            session.videoComposition = vc; session.audioMix = mix
            try await self?.export(session, to: out, part: 0, of: 1)
            await self?.addChapters(chapters, to: out)
            return [out]
        }
    }

    // MARK: Export with a preset

    func exportPlan(for item: TrimItem) -> ExportPlan { .make(exportPreset, exportChanges, ownMB: exportOwnMB, for: item) }
    func choose(_ p: ExportPreset) { exportPreset = p; exportChanges = ExportChanges() }

    func exportCopy() {
        guard Tools.find("ffmpeg") != nil else { status = "ffmpeg is missing from Video Boss. Reinstall the app."; return }
        dispatch(label: "Exporting \(exportPreset.name)", verb: "Export") { [unowned self] item in try self.exportJob(item) }
    }

    private func exportJob(_ item: TrimItem) throws -> Job {
        guard let ffmpegPath = Tools.find("ffmpeg") else { throw VBError(message: "ffmpeg not found.") }
        let plan = exportPlan(for: item), preset = plan.preset
        if let p = plan.problem { throw VBError(message: p) }
        let clip = item.savedLength, dir = folder(for: item.url)
        if let room = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, plan.bytes * 1.1 > Double(room) {
            throw VBError(message: "This needs about \(ByteCountFormatter.string(fromByteCount: Int64(plan.bytes), countStyle: .file)), and the disk has \(ByteCountFormatter.string(fromByteCount: Int64(room), countStyle: .file)) free.")
        }
        var tag = preset.name; if preset == .ownSize { tag = String(format: "%g MB", exportOwnMB) }
        let out = dir.appendingPathComponent(DownloadName.unique(item.url.deletingPathExtension().lastPathComponent + " " + tag, in: dir) + "." + preset.ext)
        let source = item.url, start = item.start, turns = item.turns, drawings = item.overlays, shown = Self.shown(item)
        // ffmpeg can only show a drawing or not, and would draw on ProRes with less color
        let segment = item.segment, render = item.extras.reshapes || item.overlays.count > 100 || item.overlays.contains(where: \.moves) || (preset.isProRes && !item.overlays.isEmpty)
        let chapters = preset.isProRes ? [] : chapters([item])
        log?.add("Export \(item.name) as \(preset.name): \(plan.text)")
        return { [weak self] in
            let patches = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossDrawings-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: patches) }
            try FileManager.default.createDirectory(at: patches, withIntermediateDirectories: true)
            func encode(_ c: ExportCommand) async throws { try await self?.encode(c, with: ffmpegPath, to: out, work: patches) }
            if render { try await self?.withRender(segment, prores: preset.isProRes) { try await encode(ExportCommand(plan: plan, input: $0, start: 0, seconds: clip)) } }
            else { try await encode(ExportCommand(plan: plan, input: source, start: start, seconds: clip, turns: turns, drawings: try DrawingPainter.patches(drawings, size: shown, start: start, end: start + clip, folder: patches), shown: shown)) }
            await self?.addChapters(chapters, to: out)
            self?.log?.add("Saved \(out.lastPathComponent), \(ByteCountFormatter.string(fromByteCount: Int64(Self.bytes(out)), countStyle: .file))")
            return [out]
        }
    }
    private static func bytes(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }

    private func encode(_ c: ExportCommand, with path: String, to out: URL, work: URL) async throws {
        let (base, span) = (progressBase, progressSpan); defer { progressBase = base; progressSpan = span }
        func part(_ from: Double, _ share: Double) { progressBase = base + span * from; progressSpan = span * share }
        switch c.plan.rate {
        case .prores: try await runFFmpeg(path, c.arguments(to: out.path), clipSeconds: c.seconds, output: out)
        case .quality(let wanted):
            var quality = wanted, done = 0.0; let most = c.plan.most
            // A source that is already squeezed has no more detail to keep. A look at a few moments tells how far to go.
            if most > 0, c.plan.video > most * 0.15 {
                let each = min(c.seconds, c.plan.width * c.plan.height > 2_100_000 ? 2 : 4), n = max(1, min(4, Int(c.seconds / each))), tries = 4; var before: (q: Double, rate: Double)?; done = 0.12
                for k in 0..<tries {
                    var size = 0
                    for i in 0..<n {
                        part(done * Double(k * n + i) / Double(tries * n), done / Double(tries * n)); let file = work.appendingPathComponent("look\(i).mp4")
                        try await runFFmpeg(path, c.arguments(to: file.path, quality: quality, sample: ((c.seconds - each) * (Double(i) + 0.5) / Double(n), each)), clipSeconds: each, output: file)
                        size += Self.bytes(file); try? FileManager.default.removeItem(at: file)
                    }
                    let rate = Double(size * 8) / (Double(n) * each), over = log2(rate / most); if over <= 0.03 { break }
                    var step = 6 * over; if let b = before, b.rate > rate { step = over * (quality - b.q) / log2(b.rate / rate) }   // how this video really responds
                    before = (quality, rate); quality = min(wanted + 18, quality + max(0.5, min(12, step * 1.05)))
                }
                if quality > wanted { log?.add(String(format: "The source has %.1f Mbps, so quality %.1f is enough", most / 1e6, quality)) }
            }
            part(done, 1 - done); try await runFFmpeg(path, c.arguments(to: out.path, quality: quality), clipSeconds: c.seconds, output: out)
        case .size(let limit):
            let stats = work.appendingPathComponent("pass"), two = c.plan.twoPass; var bitrate = c.plan.video
            if two { part(0, 0.4); try await runFFmpeg(path, c.arguments(to: "", pass: 1, stats: stats), clipSeconds: c.seconds, output: out) }
            for attempt in 0..<4 {   // it has to fit, so one that came out too big is made again
                part(two ? 0.4 : 0, two ? 0.6 : 1); try await runFFmpeg(path, c.arguments(to: out.path, pass: two ? 2 : 0, stats: stats, bitrate: bitrate), clipSeconds: c.seconds, output: out)
                let got = Double(Self.bytes(out)) + 15_000; if got <= limit { return }
                let sound = Double(c.plan.sound * 1000), now = got * 8 / c.seconds - sound, want = limit * 8 / c.seconds * 0.98 - sound
                guard attempt < 3, now > 0, want > 20_000 else { break }
                log?.add("A little over the limit, so making it again"); bitrate *= min(0.97, want / now)
            }
            try? FileManager.default.removeItem(at: out); throw VBError(message: String(format: "This clip doesn't fit in %g MB. Trim more or raise the size.", limit / 1_000_000))
        }
    }

    func runFFmpeg(_ path: String, _ args: [String], clipSeconds: Double, output: URL) async throws {
        if cancelled { throw CancellationError() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        let errBuf = ErrBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let s = String(data: h.availableData, encoding: .utf8) else { return }
            for line in s.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                if let us = Double(line.dropFirst(12)), clipSeconds > 0 {
                    let v = min(1, max(0, us / 1e6 / clipSeconds))
                    Task { @MainActor in self?.report(v) }
                }
            }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            if let s = String(data: h.availableData, encoding: .utf8) { errBuf.append(s) }
        }
        ffmpeg = p
        let code: Int32 = try await withCheckedThrowingContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
        out.fileHandleForReading.readabilityHandler = nil; err.fileHandleForReading.readabilityHandler = nil
        ffmpeg = nil
        if cancelled { try? FileManager.default.removeItem(at: output); throw CancellationError() }
        guard code == 0 else {
            try? FileManager.default.removeItem(at: output)
            throw VBError(message: "ffmpeg stopped (\(code)). \(String(errBuf.text.suffix(300)))")
        }
    }

    // MARK: Frames

    func applyPreset(_ p: SamplingPreset) { samplingPreset = p; sampling = p.settings }

    func framesSummary(for item: TrimItem) -> (text: String, problem: String?) {
        if let p = sampling.problem(duration: item.length) { return (p, p) }
        let frames = frameTimes(item).count
        let srcMax = max(item.width, item.height)
        let scale = framesFullQuality || srcMax == 0 ? 1 : min(1, Double(sampling.maxSide) / Double(srcMax))
        let w = Int(Double(item.width) * scale), h = Int(Double(item.height) * scale)
        let each = FrameExport.estimatedBytes(width: w, height: h, format: imageFormat, fullQuality: framesFullQuality, jpegQuality: sampling.jpegQuality)
        let total = each * Double(frames) / 1_048_576
        let size = total >= 1024 ? String(format: "%.1f GB", total / 1024) : String(format: "%.0f MB", max(1, total))
        let res = framesFullQuality ? "full \(item.width)×\(item.height)" : "\(w)×\(h)"
        return ("\(frames) \(imageFormat.rawValue) image\(frames == 1 ? "" : "s"), one every \(FrameExport.fpsLabel(sampling.interval)) s, \(res) · about \(size) in a new folder", nil)
    }

    /// Evenly through the trimmed range, without what was taken out.
    func frameTimes(_ item: TrimItem) -> [Double] {
        let all = (0..<sampling.expectedFrames(item.length)).map { item.start + Double($0) * sampling.interval }
        guard !item.extras.removed.isEmpty else { return all }
        let left = all.filter { item.extras.cutout(at: $0) == nil }; return left.isEmpty ? item.extras.spread(1, from: item.start, to: item.end) : left
    }

    func exportFrames() { dispatch(label: "Exporting frames", verb: "Export frames", framesJob) }

    private func framesJob(_ item: TrimItem) throws -> Job {
        if let p = framesSummary(for: item).problem { throw VBError(message: p) }
        let settings = sampling, times = frameTimes(item), format = imageFormat, full = framesFullQuality, source = item.url, start = item.start, end = item.end, turns = item.turns, drawings = item.overlays
        let dir = folder(for: source)
        let stem = source.deletingPathExtension().lastPathComponent
        var name = "\(stem) frames \(FrameExport.fpsLabel(settings.fps))fps", n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) {
            name = "\(stem) frames \(FrameExport.fpsLabel(settings.fps))fps \(n)"; n += 1
        }
        let folder = dir.appendingPathComponent(name, isDirectory: true)
        log?.add("Export frames of \(item.name): \(framesSummary(for: item).text)")
        return { [weak self] in
            let f = try await FrameExport.export(source: source, times: times, start: start, end: end, settings: settings, format: format, fullQuality: full, turns: turns, drawings: drawings, folder: folder) { v in
                Task { @MainActor in self?.report(v) }
            }
            return [f]
        }
    }

    /// Saves the frame under the playhead at full resolution.
    func saveFrame() {
        guard !busy, let item = selected, item.duration > 0 else { return }
        player.pause()
        guard item.extras.cutout(at: playhead) == nil else { status = "There's no picture in a gap."; return }
        let source = item.url, t = playhead, format = imageFormat, q = sampling.jpegQuality, turns = item.turns, drawings = item.overlays
        let dir = folder(for: source)
        log?.add("Save frame at \(TimeFormat.string(t)) of \(item.name) as \(format.rawValue)")
        run(label: "Saving frame") {
            [try await FrameExport.saveFrame(source: source, time: t, format: format, jpegQuality: q, dir: dir, turns: turns, drawings: drawings)]
        }
    }

    // MARK: Markers and split

    func addMarker() {
        guard let item = selected, item.duration > 0 else { return }
        let t = min(max(0, playhead), item.duration)
        guard item.extras.cutout(at: t) == nil else { status = "This is a gap. Put the marker on a part with a picture."; return }
        guard !item.markers.contains(where: { abs($0 - t) < Self.minLength }) else { status = "There's already a marker here."; return }
        item.markers.append(t); item.markers.sort()
        status = "Marker at \(TimeFormat.string(t)) · \(splitCount(item)) parts"
    }

    func removeMarker(_ t: Double) {
        guard let item = selected else { return }
        item.markers.removeAll { $0 == t }; item.markerInfo[t] = nil
        status = item.markers.isEmpty ? "Markers cleared." : "\(splitCount(item)) parts"
    }

    func clearMarkers() { selected?.markers = []; selected?.markerInfo = [:]; selected?.sceneMarkers = []; status = "Markers cleared." }

    func splitCount(_ item: TrimItem) -> Int { item.splitRanges.count }

    /// Scans the trim range for cuts, with the same progress bar and Cancel as a render. It saves no file.
    func scanScenes(_ item: TrimItem, done: @escaping @MainActor ([SceneCut]) -> Void) {
        guard let path = Tools.find("ffmpeg") else { status = "ffmpeg is missing from Video Boss. Reinstall the app."; return }
        let start = item.start, length = item.length
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBossScenes-\(UUID().uuidString).txt")
        progressBase = 0; progressSpan = 1
        busy = true; progress = 0; cancelled = false; status = "Finding scenes…"
        work = Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: report) }
            do {
                try await self?.runFFmpeg(path, SceneFinder.arguments(input: item.url, start: start, length: length, report: report), clipSeconds: length, output: report)
                let cuts = SceneFinder.parse((try? String(contentsOf: report, encoding: .utf8)) ?? "", start: start)
                self?.progress = 1; self?.busy = false
                done(cuts)
            } catch {
                guard let self else { return }
                self.busy = false
                self.status = self.cancelled || error is CancellationError ? "Cancelled." : "Couldn't find scenes: \(error.localizedDescription)"
                self.log?.add("Find scenes in \(item.name): \(self.status)")
            }
        }
    }

    /// Saves one MP4 per section between markers, inside the trim range.
    func splitAtMarkers() {
        guard !busy, let item = selected, item.duration > 0 else { return }
        let ranges = item.splitRanges
        guard ranges.count >= 2 else { status = "Add a marker inside the trimmed range to split."; return }
        player.pause()
        let dir = folder(for: item.url)
        let stem = item.url.deletingPathExtension().lastPathComponent
        var names: [URL] = []
        for i in ranges.indices {
            let base = DownloadName.unique("\(stem) part \(i + 1)", in: dir)
            names.append(dir.appendingPathComponent(base + ".mp4"))
        }
        log?.add("Split \(item.name) into \(ranges.count) parts")
        let whole = item.segment
        run(label: "Splitting into \(ranges.count) parts") { [weak self] in
            var done: [URL] = []
            for (i, r) in ranges.enumerated() {
                try Task.checkCancellation()
                var s = whole; s.start = r.0; s.end = r.1
                try await self?.export(Self.session(s), to: names[i], part: i, of: ranges.count)
                done.append(names[i])
                await MainActor.run { self?.log?.add("Saved \(names[i].lastPathComponent) (\(TimeFormat.string(r.0))–\(TimeFormat.string(r.1)))") }
            }
            return done
        }
    }

    // MARK: Export plumbing

    private var work: Task<Void, Never>?

    /// The start lands a hair after the frame it names, so no frame from the previous scene gets in. The end never rounds up:
    /// reaching even a microsecond past the video's own end can make macOS stall a rotated export.
    nonisolated static func timeRange(_ a: Double, _ b: Double) -> CMTimeRange {
        CMTimeRange(start: a <= 0 ? .zero : CMTime(value: Int64((a * 1_000_000).rounded()) + 2, timescale: 1_000_000),
                    end: CMTime(value: Int64((b * 1_000_000).rounded(.down)), timescale: 1_000_000))
    }

    /// Progress from the running step, mapped into this item's share of a batch.
    func report(_ v: Double) { progress = progressBase + min(1, max(0, v)) * progressSpan }

    /// Runs `make` on the selected video, or on every queued video when batch mode is on.
    func dispatch(label: String, verb: String, _ make: @escaping (TrimItem) throws -> Job) {
        guard !busy else { return }
        player.pause()
        if batchMode && items.count >= 2 { runBatch(label: label, verb: verb, make); return }
        guard let item = selected, item.duration > 0 else { return }
        do { run(label: label, try make(item)) } catch { status = error.localizedDescription }
    }

    /// Serial batch: each video uses its own trim range; a failure is recorded on that video and the batch continues.
    private func runBatch(label: String, verb: String, _ make: @escaping (TrimItem) throws -> Job) {
        let queue = items
        queue.forEach { $0.result = nil; $0.resultFailed = false }
        busy = true; progress = 0; cancelled = false
        log?.add("Batch \(verb.lowercased()): \(queue.count) videos")
        work = Task { [weak self] in
            guard let self else { return }
            var ok = 0, failed = 0
            var last: URL?; var all: [URL] = []
            for (i, item) in queue.enumerated() {
                if self.cancelled || Task.isCancelled { break }
                self.progressBase = Double(i) / Double(queue.count); self.progressSpan = 1 / Double(queue.count)
                self.report(0)
                self.status = "\(label) — video \(i + 1) of \(queue.count): \(item.name)"
                item.result = "Working…"
                do {
                    guard item.duration > 0, item.loadError == nil else { throw VBError(message: item.loadError ?? "Not loaded yet.") }
                    let outs = try await make(item)()
                    ok += 1; last = outs.last ?? last; all += outs
                    item.result = outs.count == 1 ? "✓ \(outs[0].lastPathComponent)" : "✓ \(outs.count) files"
                    self.log?.add("Batch \(i + 1)/\(queue.count) saved \(outs.map(\.lastPathComponent).joined(separator: ", "))")
                } catch {
                    if self.cancelled || error is CancellationError { item.result = "Cancelled"; break }
                    failed += 1; item.result = "✗ \(error.localizedDescription)"; item.resultFailed = true
                    self.log?.add("Batch \(i + 1)/\(queue.count) \(item.name) failed: \(error.localizedDescription)")
                }
            }
            self.progressBase = 0; self.progressSpan = 1
            self.lastOutput = last; self.lastOutputs = all; self.busy = false; self.exportSession = nil
            let skipped = queue.count - ok - failed
            if self.cancelled { self.progress = 0 } else { self.progress = 1 }
            self.status = "\(verb): \(ok) done" + (failed > 0 ? ", \(failed) failed" : "") + (self.cancelled && skipped > 0 ? ", \(skipped) cancelled" : "") + "."
            self.log?.add(self.status)
        }
    }

    /// Work that changes the clip instead of saving a file, with the same progress bar and Cancel. `body` returns what to say at the end.
    func runTask(_ label: String, _ body: @escaping @MainActor () async throws -> String) {
        progressBase = 0; progressSpan = 1
        busy = true; progress = 0; cancelled = false; status = "\(label)…"
        work = Task { [weak self] in
            var said: String
            do { said = try await body() } catch { said = self?.cancelled == true || error is CancellationError ? "Cancelled." : "\(label) failed: \(error.localizedDescription)" }
            self?.progress = 1; self?.busy = false; self?.status = said; self?.log?.add("\(label): \(said)")
        }
    }

    private func run(label: String, _ body: @escaping @MainActor () async throws -> [URL]) {
        progressBase = 0; progressSpan = 1
        busy = true; progress = 0; cancelled = false; status = "\(label)…"
        work = Task { [weak self] in
            do {
                let outs = try await body()
                guard let self else { return }
                self.progress = 1; self.lastOutput = outs.last; self.lastOutputs = outs
                self.status = outs.count == 1 ? "Saved \(outs[0].lastPathComponent)" : "Saved \(outs.count) files"
                self.log?.add(outs.count == 1 ? "Saved \(outs[0].path)" : "Saved \(outs.count) files in \(outs[0].deletingLastPathComponent().path)")
            } catch {
                guard let self else { return }
                if self.cancelled || error is CancellationError { self.status = "Cancelled."; self.log?.add("\(label) cancelled") }
                else { self.status = "Failed: \(error.localizedDescription)"; self.log?.add("\(label) failed: \(error.localizedDescription)") }
            }
            self?.busy = false; self?.exportSession = nil
        }
    }

    /// Runs one export, feeding overall progress across `of` parts. Removes the partial file on failure.
    func export(_ session: AVAssetExportSession, to out: URL, part: Int, of total: Int) async throws {
        if cancelled { throw CancellationError() }
        session.outputURL = out
        session.outputFileType = out.pathExtension == "mov" ? .mov : .mp4
        session.shouldOptimizeForNetworkUse = true
        exportSession = session
        let poll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.report((Double(part) + Double(session.progress)) / Double(total))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in session.exportAsynchronously { c.resume() } }
        poll.cancel()
        exportSession = nil
        switch session.status {
        case .completed: return
        case .cancelled: try? FileManager.default.removeItem(at: out); throw CancellationError()
        default:
            try? FileManager.default.removeItem(at: out)
            throw session.error ?? VBError(message: "Export failed.")
        }
    }

    func cancel() { cancelled = true; captioner?.cancel(); exportSession?.cancelExport(); ffmpeg?.terminate(); work?.cancel() }

    func move(from: IndexSet, to: Int) { items.move(fromOffsets: from, toOffset: to) }

    func move(_ id: UUID, by delta: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = i + delta
        guard items.indices.contains(j) else { return }
        items.swapAt(i, j)
    }

    /// Shows a loaded video's own file in Finder, or says so when it's gone.
    func reveal(_ item: TrimItem) {
        guard FileManager.default.fileExists(atPath: item.url.path) else { status = "\(item.url.lastPathComponent) isn't at \(item.url.deletingLastPathComponent().path) any more."; log?.add(status); return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
    func reveal() { if let f = lastOutput { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
}
