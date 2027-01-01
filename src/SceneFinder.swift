import Foundation

/// How different a frame must be from the one before it to count as a cut (ffmpeg's scdet score, 0 to 100).
enum SceneSensitivity: String, CaseIterable, Identifiable {
    case fewer = "Fewer", normal = "Normal", more = "More"
    var id: String { rawValue }
    var score: Double { self == .fewer ? 18 : self == .normal ? 10 : 6 }
    var label: String { self == .fewer ? "Fewer: only the clearest cuts" : self == .normal ? "Normal" : "More: softer changes too" }
}

struct SceneCut: Equatable { let time: Double, score: Double }

/// A finished scan of one trim range. It holds every likely cut, so changing the sensitivity doesn't scan again.
struct SceneScan { let start: Double, end: Double, cuts: [SceneCut] }

enum SceneFinder {
    static let lowestScore = 5.0
    /// Cuts closer together than this count as one, so a camera flash or a glitch doesn't make a burst of markers.
    static let minGap = 0.5

    /// Frames are shrunk first: cuts still show and long videos scan much faster. Times are in microseconds to stay exact.
    /// In RGB, a cut between two shots of the same brightness still counts.
    static func arguments(input: URL, start: Double, length: Double, report: URL) -> [String] {
        ["-hide_banner", "-loglevel", "error", "-nostdin", "-ss", String(format: "%.6f", start), "-i", input.path,
         "-t", String(format: "%.6f", length), "-map", "0:v:0", "-an", "-sn", "-dn",
         "-vf", "scale=320:-2:flags=fast_bilinear,format=gbrp,settb=1/1000000,scdet=t=100,metadata=print:key=lavfi.scd.score:value=\(lowestScore):function=greater:file=\(report.path)",
         "-progress", "pipe:1", "-f", "null", "-"]
    }

    /// Reads "frame:12 pts:5005000 pts_time:5.005" lines, each followed by "lavfi.scd.score=23.4".
    static func parse(_ text: String, start: Double) -> [SceneCut] {
        var cuts: [SceneCut] = [], time: Double?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("frame:") {
                time = line.split(separator: " ").first { $0.hasPrefix("pts:") }.flatMap { Double($0.dropFirst(4)) }.map { start + $0 / 1e6 }
            } else if line.hasPrefix("lavfi.scd.score="), let t = time, let s = Double(line.dropFirst(16)) {
                cuts.append(SceneCut(time: t, score: s)); time = nil
            }
        }
        return cuts
    }

    static func times(_ scan: SceneScan, _ sensitivity: SceneSensitivity) -> [Double] {
        var out: [Double] = []
        for c in scan.cuts where c.score >= sensitivity.score && c.time - scan.start >= minGap && scan.end - c.time >= minGap {
            if let last = out.last, c.time - last < minGap { continue }
            out.append(c.time)
        }
        return out
    }
}

extension TrimModel {
    /// Puts a marker at each cut inside the trim range. Markers added by hand stay, and so do found ones given a color or note;
    /// the rest from an earlier search are replaced.
    func findScenes(_ sensitivity: SceneSensitivity) {
        guard !busy, let item = selected, item.duration > 0 else { return }
        if let scan = item.sceneScan, scan.start == item.start, scan.end == item.end { mark(scan, sensitivity, in: item); return }
        player.pause()
        let start = item.start, end = item.end
        scanScenes(item) { [weak self] cuts in
            let scan = SceneScan(start: start, end: end, cuts: cuts)
            item.sceneScan = scan
            self?.mark(scan, sensitivity, in: item)
        }
    }

    private func mark(_ scan: SceneScan, _ sensitivity: SceneSensitivity, in item: TrimItem) {
        let mine = item.markers.filter { !item.sceneMarkers.contains($0) || !item.info($0).isPlain }
        let found = SceneFinder.times(scan, sensitivity).filter { t in !mine.contains { abs($0 - t) < Self.minLength } }
        item.sceneMarkers = Set(found)
        item.markers = (mine + found).sorted()
        status = found.isEmpty ? "No cuts found (\(sensitivity.rawValue)). One continuous shot has none."
            : "Found \(found.count) cut\(found.count == 1 ? "" : "s") (\(sensitivity.rawValue)) · \(splitCount(item)) parts"
        log?.add("Find scenes in \(item.name), \(TimeFormat.string(scan.start))–\(TimeFormat.string(scan.end)): \(status)")
    }
}
