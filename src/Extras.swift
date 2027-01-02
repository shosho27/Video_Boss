import AVFoundation
import Foundation

/// The frame at `at` (seconds in the source video) stays on screen, silent, for `seconds`, then the video carries on.
struct Freeze: Codable, Equatable, Identifiable, Sendable {
    var at: Double, seconds: Double
    var auto: Bool?      // made by drawing on that frame, so it goes and moves with the drawing
    var id = UUID()
    private enum CodingKeys: String, CodingKey { case at, seconds, auto }
    static let longest = 60.0
}
/// A recording that starts at `start` in the source video and keeps playing through freezes.
struct Voice: Codable, Equatable, Identifiable, Sendable {
    enum Sound: String, Codable, CaseIterable, Identifiable, Sendable {
        case lower = "Lower", mute = "Mute", keep = "Keep"
        var id: String { rawValue }
        var label: String { self == .lower ? "Lower the video's sound" : self == .mute ? "Mute the video's sound" : "Keep the video's sound" }
        var volume: Float { self == .lower ? 0.2 : self == .mute ? 0 : 1 }
    }
    var path: String, start: Double, length: Double
    var bookmark: Data?
    var id = UUID()
    var url: URL { URL(fileURLWithPath: path) }
    private enum CodingKeys: String, CodingKey { case path, start, length, bookmark }
}
struct Caption: Codable, Equatable, Identifiable, Sendable {
    var start: Double, end: Double, text: String
    var id = UUID()
    private enum CodingKeys: String, CodingKey { case start, end, text }
}

/// What a clip has besides its trim, turn, markers and drawings.
struct Extras: Codable, Equatable, Sendable {
    enum Place: String, Codable, CaseIterable, Identifiable, Sendable { case bottom = "Bottom", top = "Top"; var id: String { rawValue } }
    var freezes: [Freeze] = [], voices: [Voice] = [], sound = Voice.Sound.lower
    var captions: [Caption] = [], showCaptions = true, place = Place.bottom, size = Drawing.Size.medium
    var cuts: [Double] = [], removed: [Cutout] = []   // where the razor cut, and what was taken out
    var still = false                // drawings don't animate in this clip, whatever they say themselves

    init() {}
    private enum CodingKeys: String, CodingKey { case freezes, voices, sound, captions, showCaptions, place, size, still, cuts, removed }
    init(from d: Decoder) throws {   // anything missing keeps its default
        let c = try d.container(keyedBy: CodingKeys.self)
        freezes = try c.decodeIfPresent([Freeze].self, forKey: .freezes) ?? []; voices = try c.decodeIfPresent([Voice].self, forKey: .voices) ?? []
        sound = try c.decodeIfPresent(Voice.Sound.self, forKey: .sound) ?? .lower; captions = try c.decodeIfPresent([Caption].self, forKey: .captions) ?? []
        showCaptions = try c.decodeIfPresent(Bool.self, forKey: .showCaptions) ?? true
        place = try c.decodeIfPresent(Place.self, forKey: .place) ?? .bottom; still = try c.decodeIfPresent(Bool.self, forKey: .still) ?? false
        cuts = try c.decodeIfPresent([Double].self, forKey: .cuts) ?? []; removed = try c.decodeIfPresent([Cutout].self, forKey: .removed) ?? []; tidyCuts()
        size = try c.decodeIfPresent(Drawing.Size.self, forKey: .size) ?? .medium
    }
    var isEmpty: Bool { freezes.isEmpty && voices.isEmpty && captions.isEmpty && !still && cuts.isEmpty && removed.isEmpty }
    /// Freezes, voiceovers and cut-out parts change the clip's length or sound, so it can't be saved straight from the source.
    var reshapes: Bool { !freezes.isEmpty || !voices.isEmpty || !removed.isEmpty }
    /// For telling whether something changed: ids and bookmarks don't count.
    var plain: Extras {
        var e = self; let none = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        for i in e.freezes.indices { e.freezes[i].id = none }
        for i in e.voices.indices { e.voices[i].id = none; e.voices[i].bookmark = nil }
        for i in e.captions.indices { e.captions[i].id = none }
        for i in e.removed.indices { e.removed[i].id = none }
        return e
    }

    func freezes(from a: Double, to b: Double) -> [Freeze] { freezes.filter { $0.at >= a - Drawing.slack && $0.at < b - Drawing.slack && cutout(at: $0.at) == nil }.sorted { $0.at < $1.at } }

    /// Captions as text on the picture, so every kind of saved file shows them the way it shows drawings.
    func captionDrawings(at t: Double? = nil) -> [Drawing] {
        guard showCaptions else { return [] }
        return captions.filter { c in !c.text.isEmpty && (t.map { $0 >= c.start - Drawing.slack && $0 < c.end - Drawing.slack } ?? true) }.map {
            Drawing(kind: .text, x1: 0.5, y1: place == .bottom ? 1 : 0, x2: 0.5, y2: 0, start: $0.start, end: $0.end, color: .white, size: size, text: $0.text, caption: true)
        }
    }
}

enum CaptionFile {
    static func parse(_ srt: String) -> [Caption] {
        func time(_ s: Substring) -> Double? {
            let parts = s.trimmingCharacters(in: .whitespaces).split(separator: " ").first?.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) } ?? []
            guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
            return parts.reduce(0) { $0 * 60 + $1! }
        }
        return srt.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{feff}", with: "").components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n"); guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let ends = lines[i].components(separatedBy: "-->"); guard ends.count == 2, let a = time(Substring(ends[0])), let b = time(Substring(ends[1])), b > a else { return nil }
            let text = lines[(i + 1)...].joined(separator: "\n").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Caption(start: a, end: b, text: text)
        }.sorted { $0.start < $1.start }
    }
    static func write(_ captions: [Caption]) -> String {
        func stamp(_ t: Double) -> String { let ms = Int((max(0, t) * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000) }
        return captions.enumerated().map { "\($0 + 1)\n\(stamp($1.start)) --> \(stamp($1.end))\n\($1.text)\n" }.joined(separator: "\n")
    }
    /// Speech-to-text can put a whole paragraph in one caption. Long ones are cut between words, sharing the time by length.
    static func short(_ captions: [Caption], most: Int = 84) -> [Caption] {
        captions.flatMap { c -> [Caption] in
            let text = c.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard text.count > most else { return [Caption(start: c.start, end: c.end, text: text)] }
            let pieces = Int((Double(text.count) / Double(most)).rounded(.up)), goal = text.count / pieces; var lines: [String] = [""]
            for word in text.split(separator: " ") {
                if !lines[lines.count - 1].isEmpty, lines[lines.count - 1].count + word.count / 2 >= goal, lines.count < pieces { lines.append("") }
                lines[lines.count - 1] += (lines[lines.count - 1].isEmpty ? "" : " ") + word
            }
            let total = Double(lines.reduce(0) { $0 + $1.count }); var at = c.start
            return lines.map { l in let next = at + (c.end - c.start) * Double(l.count) / total; defer { at = next }; return Caption(start: at, end: next, text: l) }
        }
    }
}

extension TrimItem {
    /// Drawings with the captions on top.
    var overlays: [Drawing] { extras.shown(drawings) + extras.captionDrawings() }
    /// How long the saved clip runs, with freezes and without what was taken out.
    var savedLength: Double { max(0.001, length + extras.added(from: start, to: end)) }
    var segment: Segment { Segment(url: url, start: start, end: end, turns: turns, markers: savedMarkers, drawings: drawings, extras: extras) }
}

/// Fits a voiceover and a clip's own sound together.
enum VoiceMix {
    /// Where a voice falls in a clip that runs from `start`, in the saved clip's own time. Negative when it began before the clip.
    static func offset(_ v: Voice, _ e: Extras, clipStart: Double) -> Double {
        v.start >= clipStart ? v.start - clipStart + e.added(from: clipStart, to: v.start) : v.start - clipStart - e.added(from: v.start, to: clipStart)
    }
    /// Quick ramps at each change, because a hard cut in sound is heard as a click.
    static func shape(_ track: AVMutableCompositionTrack, quiet: [(ClosedRange<Double>, Float)], length: Double) -> AVMutableAudioMixInputParameters? {
        guard !quiet.isEmpty else { return nil }
        let p = AVMutableAudioMixInputParameters(track: track), fade = 0.08
        func level(_ t: Double) -> Float { quiet.reduce(1) { $1.0.contains(t) ? min($0, $1.1) : $0 } }
        let edges = Array(Set(quiet.flatMap { [$0.0.lowerBound, $0.0.upperBound] })).filter { $0 > 0 && $0 < length }.sorted()
        var now = level(0), free = 0.0; p.setVolume(now, at: .zero)
        for (i, e) in edges.enumerated() {
            let next = level(e + 1e-6 < length ? e + 1e-6 : e); guard next != now else { continue }
            let a = next < now ? max(free, e - fade) : max(free, e), b = next < now ? e : min(e + fade, i + 1 < edges.count ? edges[i + 1] : length)
            if b - a > 0.001 { p.setVolumeRamp(fromStartVolume: now, toEndVolume: next, timeRange: CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 1_000_000), end: CMTime(seconds: b, preferredTimescale: 1_000_000))); free = b }
            else { p.setVolume(next, at: CMTime(seconds: max(free, e), preferredTimescale: 1_000_000)) }
            now = next
        }
        return p
    }
}
