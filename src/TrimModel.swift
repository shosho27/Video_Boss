import Foundation
import AVFoundation
import AppKit
import UniformTypeIdentifiers

@MainActor
final class TrimItem: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    @Published var duration: Double = 0
    @Published var start: Double = 0
    @Published var end: Double = 0
    @Published var thumbnails: [NSImage] = []
    @Published var markers: [Double] = []
    @Published var loadError: String?
    init(url: URL) { self.url = url }
    var name: String { url.lastPathComponent }
    var length: Double { max(0, end - start) }
}

@MainActor
final class TrimModel: ObservableObject {
    @Published var items: [TrimItem] = []
    @Published var selectedID: UUID?
    @Published var playhead: Double = 0
    @Published var isPlaying = false
    @Published var busy = false
    @Published var progress: Double = 0
    @Published var status = "Open one or more videos to trim."
    @Published var lastOutput: URL?
    let player = AVPlayer()
    var log: SessionLog?
    private var timeObserver: Any?
    private var boundaryObserver: Any?
    private var exportSession: AVAssetExportSession?
    private var cancelled = false

    static let minLength = 0.1

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.playhead = t.seconds
                self.isPlaying = self.player.rate != 0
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
        for url in urls where !items.contains(where: { $0.url == url }) {
            let item = TrimItem(url: url)
            items.append(item)
            log?.add("Added \(url.lastPathComponent)")
            Task { await load(item) }
            if selectedID == nil { select(item.id) }
        }
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if selectedID == id { select(items.first?.id) }
    }

    func select(_ id: UUID?) {
        selectedID = id
        player.pause()
        if let item = selected {
            player.replaceCurrentItem(with: AVPlayerItem(url: item.url))
            seek(item.start)
        } else {
            player.replaceCurrentItem(with: nil)
        }
    }

    private func load(_ item: TrimItem) async {
        let asset = AVURLAsset(url: item.url)
        do {
            let d = try await asset.load(.duration).seconds
            guard d.isFinite, d > 0 else { throw VBError(message: "Video has no duration.") }
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else { throw VBError(message: "No video track macOS can read.") }
            item.duration = d; item.start = 0; item.end = d
            if item.id == selectedID { status = "\(item.name) · \(TimeFormat.string(d))" }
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
        } catch {
            item.loadError = error.localizedDescription
            log?.add("Can't open \(item.name): \(error.localizedDescription)")
            if item.id == selectedID { status = "Can't open \(item.name): \(error.localizedDescription)" }
        }
    }

    // MARK: Range editing

    func setStart(_ t: Double) {
        guard let item = selected else { return }
        item.start = min(max(0, t), item.end - Self.minLength)
        seek(item.start)
    }

    func setEnd(_ t: Double) {
        guard let item = selected else { return }
        item.end = max(min(item.duration, t), item.start + Self.minLength)
        seek(item.end)
    }

    func resetRange() {
        guard let item = selected else { return }
        item.start = 0; item.end = item.duration; seek(0)
    }

    // MARK: Playback

    func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        playhead = t
    }

    /// Plays strictly inside the selected range, stopping at the end handle.
    func togglePlay() {
        guard let item = selected else { return }
        if player.rate != 0 { player.pause(); return }
        if playhead < item.start || playhead >= item.end - 0.05 { seek(item.start) }
        if let b = boundaryObserver { player.removeTimeObserver(b) }
        boundaryObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: item.end, preferredTimescale: 600))], queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.player.pause() }
        }
        player.play()
    }

    // MARK: Save clip

    static func outputFolder(for source: URL) -> URL {
        let dir = source.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) { return dir }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Video Boss")
        try? FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
        return movies
    }

    func saveClip() {
        guard !busy, let item = selected, item.duration > 0 else { return }
        player.pause()
        let dir = Self.outputFolder(for: item.url)
        let out = dir.appendingPathComponent(DownloadName.unique(item.url.deletingPathExtension().lastPathComponent + " clip", in: dir) + ".mp4")
        log?.add("Save clip \(TimeFormat.string(item.start))–\(TimeFormat.string(item.end)) of \(item.name)")
        let range = Self.timeRange(item.start, item.end)
        run(label: "Saving clip") { [weak self] in
            guard let session = AVAssetExportSession(asset: AVURLAsset(url: item.url), presetName: AVAssetExportPresetHighestQuality) else {
                throw VBError(message: "This video can't be exported by macOS.")
            }
            session.timeRange = range
            try await self?.export(session, to: out, part: 0, of: 1)
            return [out]
        }
    }

    /// Joins every queued video, in queue order, each cut to its own range.
    func combine() {
        guard !busy, items.count >= 2 else { return }
        guard items.allSatisfy({ $0.duration > 0 && $0.loadError == nil }) else {
            status = "Wait for every video to load, or remove the ones that can't open."; return
        }
        player.pause()
        let segments = items.map { Segment(url: $0.url, start: $0.start, end: $0.end) }
        let first = items[0].url
        let dir = Self.outputFolder(for: first)
        let out = dir.appendingPathComponent(DownloadName.unique(first.deletingPathExtension().lastPathComponent + " combined", in: dir) + ".mp4")
        log?.add("Combine \(segments.count) videos → \(out.lastPathComponent)")
        run(label: "Combining \(segments.count) videos") { [weak self] in
            let (comp, vc) = try await Combiner.build(segments)
            guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw VBError(message: "macOS can't export the combined video.")
            }
            session.videoComposition = vc
            try await self?.export(session, to: out, part: 0, of: 1)
            return [out]
        }
    }

    // MARK: Markers and split

    func addMarker() {
        guard let item = selected, item.duration > 0 else { return }
        let t = min(max(0, playhead), item.duration)
        guard !item.markers.contains(where: { abs($0 - t) < Self.minLength }) else { status = "There's already a marker here."; return }
        item.markers.append(t); item.markers.sort()
        status = "Marker at \(TimeFormat.string(t)) · \(splitCount(item)) parts"
    }

    func removeMarker(_ t: Double) {
        guard let item = selected else { return }
        item.markers.removeAll { $0 == t }
        status = item.markers.isEmpty ? "Markers cleared." : "\(splitCount(item)) parts"
    }

    func clearMarkers() { selected?.markers = []; status = "Markers cleared." }

    func splitCount(_ item: TrimItem) -> Int { Combiner.splitRanges(start: item.start, end: item.end, markers: item.markers).count }

    /// Saves one MP4 per section between markers, inside the trim range.
    func splitAtMarkers() {
        guard !busy, let item = selected, item.duration > 0 else { return }
        let ranges = Combiner.splitRanges(start: item.start, end: item.end, markers: item.markers)
        guard ranges.count >= 2 else { status = "Add a marker inside the trimmed range to split."; return }
        player.pause()
        let dir = Self.outputFolder(for: item.url)
        let stem = item.url.deletingPathExtension().lastPathComponent
        var names: [URL] = []
        for i in ranges.indices {
            let base = DownloadName.unique("\(stem) part \(i + 1)", in: dir)
            names.append(dir.appendingPathComponent(base + ".mp4"))
        }
        log?.add("Split \(item.name) into \(ranges.count) parts")
        let source = item.url
        run(label: "Splitting into \(ranges.count) parts") { [weak self] in
            var done: [URL] = []
            for (i, r) in ranges.enumerated() {
                try Task.checkCancellation()
                guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetHighestQuality) else {
                    throw VBError(message: "This video can't be exported by macOS.")
                }
                session.timeRange = Self.timeRange(r.0, r.1)
                try await self?.export(session, to: names[i], part: i, of: ranges.count)
                done.append(names[i])
                await MainActor.run { self?.log?.add("Saved \(names[i].lastPathComponent) (\(TimeFormat.string(r.0))–\(TimeFormat.string(r.1)))") }
            }
            return done
        }
    }

    // MARK: Export plumbing

    private var work: Task<Void, Never>?

    static func timeRange(_ a: Double, _ b: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 600), end: CMTime(seconds: b, preferredTimescale: 600))
    }

    private func run(label: String, _ body: @escaping @MainActor () async throws -> [URL]) {
        busy = true; progress = 0; cancelled = false; status = "\(label)…"
        work = Task { [weak self] in
            do {
                let outs = try await body()
                guard let self else { return }
                self.progress = 1; self.lastOutput = outs.last
                self.status = outs.count == 1 ? "Saved \(outs[0].lastPathComponent)" : "Saved \(outs.count) videos"
                self.log?.add(outs.count == 1 ? "Saved \(outs[0].path)" : "Saved \(outs.count) videos in \(outs[0].deletingLastPathComponent().path)")
            } catch {
                guard let self else { return }
                if self.cancelled || error is CancellationError { self.status = "Cancelled."; self.log?.add("\(label) cancelled") }
                else { self.status = "Failed: \(error.localizedDescription)"; self.log?.add("\(label) failed: \(error.localizedDescription)") }
            }
            self?.busy = false; self?.exportSession = nil
        }
    }

    /// Runs one export, feeding overall progress across `of` parts. Removes the partial file on failure.
    private func export(_ session: AVAssetExportSession, to out: URL, part: Int, of total: Int) async throws {
        if cancelled { throw CancellationError() }
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        exportSession = session
        let poll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.progress = (Double(part) + Double(session.progress)) / Double(total)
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

    func cancel() { cancelled = true; exportSession?.cancelExport(); work?.cancel() }

    func move(from: IndexSet, to: Int) { items.move(fromOffsets: from, toOffset: to) }

    func move(_ id: UUID, by delta: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = i + delta
        guard items.indices.contains(j) else { return }
        items.swapAt(i, j)
    }

    func reveal() { if let f = lastOutput { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
}
