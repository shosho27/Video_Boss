import SwiftUI
import AVFoundation

/// A part of the video that was taken out. Without `gap` everything after it moves up; with it, its time stays, black and silent.
struct Cutout: Codable, Equatable, Identifiable, Sendable {
    var from: Double, to: Double, gap: Bool
    var id = UUID()
    private enum CodingKeys: String, CodingKey { case from, to, gap }
}
/// What lies between two cuts on the timeline. `gap`: a part that was taken out with its time left in.
struct VideoPiece: Equatable, Identifiable { let from: Double, to: Double, gap: Bool; var id: Double { from } }

extension Extras {
    private static let hair = 1e-6
    var ripples: [Cutout] { removed.filter { !$0.gap } }
    func cutout(at t: Double) -> Cutout? { removed.first { t >= $0.from - Self.hair && t < $0.to - Self.hair } }
    func inGap(_ t: Double) -> Bool { cutout(at: t)?.gap == true }

    /// How much longer a stretch of the video plays than it is: freezes add time, parts taken out without a gap take it away.
    func added(from a: Double, to b: Double) -> Double {
        freezes(from: a, to: b).reduce(0) { $0 + $1.seconds } - ripples.reduce(0) { $0 + max(0, min(b, $1.to) - max(a, $1.from)) }
    }
    /// The parts of a stretch that still show.
    func kept(from a: Double, to b: Double) -> [(from: Double, to: Double)] {
        var out: [(Double, Double)] = [], at = a
        for c in removed where c.to > a && c.from < b { if c.from > at + Self.hair { out.append((at, c.from)) }; at = max(at, c.to) }
        if b > at + Self.hair { out.append((at, b)) }
        return out
    }
    func keptLength(from a: Double, to b: Double) -> Double { kept(from: a, to: b).reduce(0) { $0 + $1.to - $1.from } }
    /// A drawing or caption of which nothing is left to see.
    func hides(_ a: Double, _ b: Double) -> Bool { !removed.isEmpty && keptLength(from: a, to: b) < 0.0005 }
    /// Evenly spread over what still shows.
    func spread(_ count: Int, from a: Double, to b: Double) -> [Double] {
        let parts = kept(from: a, to: b), all = parts.reduce(0) { $0 + $1.to - $1.from }
        return (0..<count).map { i in
            var left = all * (Double(i) + 0.5) / Double(count)
            for p in parts { if left < p.to - p.from { return p.from + left }; left -= p.to - p.from }
            return parts.last?.to ?? a
        }
    }
    /// The nearest frame that can be on screen: what was taken out without a gap can't.
    func landing(_ t: Double, in duration: Double) -> Double {
        guard let c = cutout(at: t), !c.gap else { return t }
        return c.to < duration - 0.001 ? landing(c.to, in: duration) : max(0, c.from - 0.01)
    }
    /// In order, without overlaps, and joined where two meet, also after a file was edited by hand.
    mutating func tidyCuts() {
        var out: [Cutout] = []
        for c in removed.filter({ $0.from.isFinite && $0.to.isFinite && $0.to > $0.from && $0.to > 0 }).sorted(by: { $0.from < $1.from }) {
            var c = c; c.from = max(0, c.from)
            if let last = out.last, c.from <= last.to + Self.hair {
                if last.gap == c.gap { out[out.count - 1].to = max(last.to, c.to); continue }
                c.from = last.to; guard c.to > c.from + Self.hair else { continue }
            }
            out.append(c)
        }
        removed = out
        cuts = Array(Set(cuts.filter { t in t.isFinite && t > 0 && !out.contains { t >= $0.from - Self.hair && t <= $0.to + Self.hair } })).sorted()
    }
}

extension Marks {
    static let shortestPiece = 0.05
    var pieces: [VideoPiece] {
        let edges = Array(Set([0, duration] + extras.cuts + extras.removed.flatMap { [$0.from, $0.to] })).filter { $0 >= 0 && $0 <= duration }.sorted()
        return zip(edges, edges.dropFirst()).compactMap { a, b in
            guard b - a > 1e-6 else { return nil }
            let out = extras.cutout(at: (a + b) / 2); return out?.gap == false ? nil : VideoPiece(from: a, to: b, gap: out != nil)
        }
    }
    /// False when there is nothing to cut there, or a piece would be too short to see.
    mutating func cut(at t: Double) -> Bool {
        guard let p = pieces.first(where: { t > $0.from && t < $0.to }), !p.gap, t - p.from >= Self.shortestPiece, p.to - t >= Self.shortestPiece else { return false }
        extras.cuts.append(t); extras.cuts.sort(); return true
    }
    mutating func remove(_ p: VideoPiece, gap: Bool) {
        if p.gap { extras.removed = extras.removed.map { var c = $0; if p.from >= c.from - 1e-6, p.to <= c.to + 1e-6 { c.gap = gap }; return c } }
        else { extras.removed.append(Cutout(from: p.from, to: p.to, gap: gap)) }
        extras.tidyCuts()
    }
}

extension TrimItem {
    /// Markers on a part that was taken out are out of sight with it.
    var liveMarkers: [Double] { extras.removed.isEmpty ? markers : markers.filter { extras.cutout(at: $0) == nil } }
    var liveDrawings: [Drawing] { extras.removed.isEmpty ? drawings : drawings.filter { !extras.hides($0.start, $0.end) } }
    /// Where playing the range really ends, when its last part was taken out.
    var lastShown: Double { var t = end; for c in extras.ripples.reversed() where c.from < t - 1e-6 && c.to >= t - 1e-6 { t = c.from }; return max(start, t) }
    /// The parts Split makes. One with too little left to be a video of its own joins its neighbor, so nothing that shows is lost.
    var splitRanges: [(Double, Double)] {
        var out: [(Double, Double)] = []
        for r in Combiner.splitRanges(start: start, end: end, markers: liveMarkers) {
            if let last = out.last, !leaves(last.0, last.1) || !leaves(r.0, r.1) { out[out.count - 1].1 = r.1 } else { out.append(r) }
        }
        return out
    }
    func leaves(_ a: Double, _ b: Double) -> Bool { extras.keptLength(from: a, to: b) >= TrimModel.minLength }
}

extension TrimModel {
    var chosenPiece: VideoPiece? { selectedDrawing == nil && selectedFreeze == nil && selectedPiece != nil ? selected?.marks.pieces.first { $0 == selectedPiece } : nil }

    func toggleRazor() {
        razor.toggle(); if razor { drawingTool = nil; status = "Razor: click the video on the timeline to cut it there. Press C or Esc when you're done." }
    }
    /// Cuts right before the frame at `t`, or the one on screen. After a second cut, the piece between the two is selected.
    func cut(at t: Double? = nil) {
        guard !busy, let item = selected, item.duration > 0 else { return }
        let there = player.currentTime().seconds, now = t ?? (player.rate != 0 && there.isFinite ? there : playhead)
        var at = item.fps > 0 ? (now * item.fps + 0.02).rounded(.down) / item.fps : now   // on a whole frame, so none shows up in two pieces
        if let f = item.marks.freeze(on: now) { at = f.at }
        var m = item.marks
        guard m.cut(at: at) else { status = item.extras.inGap(at) ? "This is a gap. There's nothing to cut." : "There's already a cut here, or the video ends here."; return }
        remember(item.marks); item.extras = m.extras
        let before = lastCut.flatMap { l in l.item == item.id && m.extras.cuts.contains(l.at) ? l.at : nil }; lastCut = (item.id, at)
        selectedDrawing = nil; selectedFreeze = nil
        if let before, let p = m.pieces.first(where: { $0.from == min(before, at) && $0.to == max(before, at) }) {   // not when an older cut lies in between
            selectedPiece = p; status = "The piece from \(TimeFormat.string(p.from)) to \(TimeFormat.string(p.to)) is selected. Delete takes it out; Option-Delete leaves a gap."
        } else { selectedPiece = nil; status = "Cut at \(TimeFormat.string(at)). Cut again to select what's in between, or click a piece." }
    }
    func selectPiece(at t: Double) {
        guard let pieces = selected?.marks.pieces, pieces.count > 1 || selected?.extras.removed.isEmpty == false, let p = pieces.first(where: { t >= $0.from - 1e-6 && t < $0.to - 1e-6 }) ?? pieces.last else { selectedPiece = nil; return }
        selectedDrawing = nil; selectedFreeze = nil; selectedPiece = p
        status = p.gap ? "This gap is selected. Delete closes it." : "The piece from \(TimeFormat.string(p.from)) to \(TimeFormat.string(p.to)) is selected. Delete takes it out; Option-Delete leaves a gap."
    }
    func removePiece(gap: Bool) -> Bool {
        guard let item = selected, let p = chosenPiece else { return false }
        guard !busy, !(p.gap && gap) else { return true }
        var m = item.marks; m.remove(p, gap: gap)
        guard m.extras.keptLength(from: item.start, to: item.end) >= Self.minLength else { status = "That's all there is. Something has to stay."; return true }
        let with = item.liveDrawings.count
        stopPlayback(); remember(item.marks); item.extras = m.extras; selectedPiece = nil; lastCut = nil
        seek(p.from); item.lookAt(item.viewStart)
        let gone = with - item.liveDrawings.count, long = TimeFormat.string(p.to - p.from)
        status = (p.gap ? "Closed the gap of \(long)." : gap ? "Took out \(long) and left a gap, which plays black and silent." : "Took out \(long). The clip is now \(TimeFormat.string(item.savedLength)).")
            + (gone > 0 ? " \(gone) drawing\(gone == 1 ? "" : "s") on it went along." : "") + " ⌘Z brings it back."
        return true
    }
    /// Takes one cut away, or puts back what was taken out there.
    func heal(at t: Double) {
        guard !busy, let item = selected else { return }
        stopPlayback(); remember(item.marks); var e = item.extras
        if let c = e.ripples.first(where: { $0.from == t || $0.to == t }) { e.removed.removeAll { $0.id == c.id }; status = "Brought back \(TimeFormat.string(c.to - c.from))." } else { e.cuts.removeAll { $0 == t }; status = "Removed the cut at \(TimeFormat.string(t))." }
        item.extras = e; selectedPiece = nil; item.lookAt(item.viewStart)
    }
}

/// Cuts on the timeline: where pieces meet, gaps, and which piece is selected.
struct PieceMarks: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    let px: (Double) -> CGFloat, width: CGFloat, height: Double
    private struct Seam: Identifiable { let at: Double, out: Double?; var id: Double { at } }

    var body: some View {
        let m = item.marks, all = m.pieces, chosen = model.chosenPiece
        let seams = m.extras.cuts.filter { $0 < item.duration }.map { Seam(at: $0, out: nil) } + m.extras.ripples.filter { $0.from < item.duration }.map { Seam(at: $0.from > 0 ? $0.from : $0.to, out: $0.to - $0.from) }
        ZStack(alignment: .topLeading) {
            ForEach(all.filter { $0.gap || $0 == chosen }) { p in
                let a = min(width, max(0, px(m.place(p.from)))), w = max(0, min(width, px(m.place(p.to))) - a)   // only what's in view
                ZStack {
                    if p.gap { Rectangle().fill(.black); if w > 40 { Text("Gap").font(.caption.bold()).foregroundStyle(.white.opacity(0.7)) } }
                    if p == chosen { Rectangle().fill(Color.accentColor.opacity(p.gap ? 0.25 : 0.4)); Rectangle().strokeBorder(.white, lineWidth: 3) }
                }.frame(width: w, height: height).offset(x: a).allowsHitTesting(false)
            }
            ForEach(seams.filter { item.shows(m.place($0.at)) }) { s in
                ZStack {
                    Rectangle().fill(.white).frame(width: 4, height: height); Rectangle().fill(s.out == nil ? .black : .red).frame(width: 2, height: height)
                }.frame(width: 4, height: height).contentShape(Rectangle())
                    .contextMenu { Button(s.out.map { "Bring back \(TimeFormat.string($0))" } ?? "Remove this cut") { model.heal(at: s.at) } }
                    .help(s.out.map { "\(TimeFormat.string($0)) was taken out here. Right-click to bring it back" } ?? "A cut. Right-click to remove it")
                    .offset(x: min(width - 4, max(0, px(m.place(s.at)) - 2)))
            }
        }.frame(width: width, height: height, alignment: .topLeading)
    }
}

struct RazorButton: View {
    @ObservedObject var model: TrimModel
    let names: Bool
    var body: some View {
        Button { model.toggleRazor() } label: { if names { Label("Razor", systemImage: "scissors") } else { Image(systemName: "scissors").frame(width: 14, height: 14).accessibilityLabel("Razor") } }
            .modifier(DrawingTools.Picked(on: model.razor)).disabled(model.busy)
            .help("Razor (C): click the video on the timeline to cut it there. ⌘K cuts at the white line")
    }
}
