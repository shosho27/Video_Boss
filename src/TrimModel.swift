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
        let source = item.url
        let dir = Self.outputFolder(for: source)
        let base = DownloadName.unique(source.deletingPathExtension().lastPathComponent + " clip", in: dir)
        let out = dir.appendingPathComponent(base + ".mp4")
        let range = CMTimeRange(start: CMTime(seconds: item.start, preferredTimescale: 600),
                                end: CMTime(seconds: item.end, preferredTimescale: 600))
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetHighestQuality) else {
            status = "This video can't be exported by macOS."; return
        }
        session.timeRange = range
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        exportSession = session; cancelled = false; busy = true; progress = 0
        status = "Saving clip…"
        log?.add("Save clip \(TimeFormat.string(item.start))–\(TimeFormat.string(item.end)) of \(item.name) → \(out.lastPathComponent)")

        Task {
            let poll = Task { @MainActor in
                while !Task.isCancelled { progress = Double(session.progress); try? await Task.sleep(nanoseconds: 200_000_000) }
            }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { c.resume() }
            }
            poll.cancel()
            busy = false; exportSession = nil
            switch session.status {
            case .completed:
                progress = 1; lastOutput = out
                status = "Saved \(out.lastPathComponent)"; log?.add("Saved \(out.path)")
            case .cancelled:
                try? FileManager.default.removeItem(at: out)
                status = "Cancelled."; log?.add("Save clip cancelled")
            default:
                try? FileManager.default.removeItem(at: out)
                let msg = session.error?.localizedDescription ?? "unknown error"
                status = "Save failed: \(msg)"; log?.add("Save clip failed: \(msg)")
            }
        }
    }

    func cancel() { cancelled = true; exportSession?.cancelExport() }

    func reveal() { if let f = lastOutput { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
}
