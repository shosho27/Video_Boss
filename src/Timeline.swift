import SwiftUI
import AppKit

/// A clip's drawings and freezes, and where they sit on the timeline. The timeline runs in played time: a freeze takes up its real
/// length there and moves everything after it along, just as in a saved video.
struct Marks: Equatable {
    var drawings: [Drawing], extras: Extras
    let duration: Double
    static let near = 0.02, shortest = 0.1

    var freezes: [Freeze] { extras.freezes.filter { $0.at < duration && extras.cutout(at: $0.at) == nil }.sorted { $0.at < $1.at } }
    var length: Double { max(0.001, duration + extras.added(from: 0, to: duration)) }

    /// Where a moment of the video is on the timeline. The frozen frame itself is where its freeze starts.
    func place(_ t: Double, without id: UUID? = nil) -> Double {
        t + freezes.reduce(0) { $0 + ($1.id != id && $1.at < t - Drawing.slack ? $1.seconds : 0) } - extras.ripples.reduce(0) { $0 + max(0, min(t, $1.to) - $1.from) }
    }
    /// Stretches of the video that are on the timeline in one go, and how far they moved.
    var runs: [(from: Double, to: Double, shift: Double)] {
        var out: [(Double, Double, Double)] = [], from = 0.0, shift = 0.0
        for e in (freezes.map { (at: $0.at, to: $0.at, by: $0.seconds) } + extras.ripples.map { (at: $0.from, to: min($0.to, duration), by: $0.from - min($0.to, duration)) }).filter({ $0.at < duration }).sorted(by: { $0.at < $1.at }) {
            if e.at > from { out.append((from, e.at, shift)) }; from = max(from, e.to); shift += e.by
        }
        if duration > from { out.append((from, duration, shift)) }
        return out
    }
    /// The moment of the video at a place on the timeline. Anywhere in a freeze is the frozen frame.
    func source(_ p: Double, without id: UUID? = nil) -> Double {
        var shift = 0.0, least = 0.0, held = freezes.filter { $0.id != id }, out = extras.ripples.filter { $0.from < duration }
        while let next = [held.first?.at, out.first?.from].compactMap({ $0 }).min() {
            if let c = out.first, c.from == next {   // where a part was taken out is the first frame after it
                if p < c.from + shift - 1e-9 { break }
                if c.to >= duration { return max(least, c.from - 0.01) }
                shift -= c.to - c.from; least = c.to; out.removeFirst()
            } else {
                let f = held.removeFirst()
                if p <= f.at + shift { break }
                if p < f.at + shift + f.seconds { return f.at }
                shift += f.seconds
            }
        }
        return min(max(least, p - shift), duration)
    }
    func freeze(on t: Double) -> Freeze? { Self.nearest(t, in: freezes) }
    /// The one rule for which freeze something at `t` belongs to: the nearest, if it's within a hair. Two can be that close.
    static func nearest(_ t: Double, in freezes: [Freeze]) -> Freeze? {
        freezes.filter { abs($0.at - t) < near }.min { (abs($0.at - t), $0.at) < (abs($1.at - t), $1.at) }
    }
    func span(_ d: Drawing) -> (from: Double, to: Double) {
        let f = freeze(on: d.start), from = place(f?.at ?? d.start)
        return (from, d.isHeld ? from + (f?.seconds ?? Drawing.held) : place(d.end))
    }
    /// The freeze a drawing made, when no other drawing starts on that frame.
    func ownFreeze(_ d: Drawing) -> Freeze? {
        guard let f = freeze(on: d.start), f.auto == true, !drawings.contains(where: { $0.id != d.id && freeze(on: $0.start)?.id == f.id }) else { return nil }
        return f
    }

    mutating func snap() { drawings = Self.snapped(drawings, to: extras.freezes) }
    /// A drawing that starts within a hair of a freeze starts on exactly that frame. Otherwise it would only appear once the freeze is over.
    static func snapped(_ drawings: [Drawing], to freezes: [Freeze]) -> [Drawing] {
        drawings.map { old in
            guard let f = nearest(old.start, in: freezes) else { return old }
            var d = old; d.start = f.at; if old.isHeld { d.end = f.at + Drawing.held }; return d
        }
    }
    /// Drawings that lost their freeze show for three seconds again instead of a single frame.
    mutating func settle() {
        snap()
        for i in drawings.indices where drawings[i].isHeld && Self.nearest(drawings[i].start, in: extras.freezes) == nil {
            drawings[i].end = min(max(duration, drawings[i].start + Self.shortest), drawings[i].start + Drawing.lasting)
        }
    }
    /// Drawings already on a newly frozen frame, with the usual length, now go away with the freeze too.
    mutating func hold(at t: Double) {
        guard let f = freeze(on: t) else { return }
        for i in drawings.indices where freeze(on: drawings[i].start)?.id == f.id && abs(drawings[i].end - drawings[i].start - Drawing.lasting) < 0.01 {
            drawings[i].end = drawings[i].start + Drawing.held
        }
        snap()
    }
    /// Drawings on the frozen frame go along. Two freezes can't share a frame.
    mutating func moveFreeze(_ id: UUID, to t: Double) {
        guard let i = extras.freezes.firstIndex(where: { $0.id == id }) else { return }
        let new = min(max(0, t), duration - 0.05)
        guard new != extras.freezes[i].at, !extras.freezes.contains(where: { $0.id != id && abs($0.at - new) < Self.near }) else { return }
        for n in drawings.indices where Self.nearest(drawings[n].start, in: extras.freezes)?.id == id {
            let long = drawings[n].end - drawings[n].start, held = drawings[n].isHeld
            drawings[n].start = new; drawings[n].end = held ? new + Drawing.held : min(max(duration, new + Self.shortest), new + long)
        }
        extras.freezes[i].at = new; extras.freezes.sort { $0.at < $1.at }; settle()
    }
    mutating func moveFreeze(_ id: UUID, by p: Double) {
        guard let f = freezes.first(where: { $0.id == id }) else { return }
        moveFreeze(id, to: source(place(f.at, without: id) + p, without: id))
    }
    mutating func stretchFreeze(_ id: UUID, by p: Double) {
        guard let i = extras.freezes.firstIndex(where: { $0.id == id }) else { return }
        extras.freezes[i].seconds = min(Freeze.longest, max(Self.shortest, ((extras.freezes[i].seconds + p) * 10).rounded() / 10))
    }
    /// A drawing with a freeze of its own takes it along. Near another freeze it snaps onto that frame.
    mutating func moveDrawing(_ id: UUID, by p: Double, snap: Double) {
        guard let i = drawings.firstIndex(where: { $0.id == id }) else { return }
        if let f = ownFreeze(drawings[i]) { moveFreeze(f.id, by: p); return }
        let long = drawings[i].end - drawings[i].start, held = drawings[i].isHeld, to = span(drawings[i]).from + p
        let caught = freezes.filter { abs(place($0.at) - to) < snap }.min { abs(place($0.at) - to) < abs(place($1.at) - to) }
        let free = source(to), on = caught ?? freeze(on: free)   // on a freeze it keeps that frame, and is cut short by the end of the video if need be
        let t = on?.at ?? max(0, min(free, duration - (held ? 0.05 : long)))
        drawings[i].start = t; drawings[i].end = held ? t + Drawing.held : min(duration, t + long)
        settle()
    }
    /// On a frozen frame a drawing stays at least as long as the freeze.
    mutating func stretchDrawing(_ id: UUID, by p: Double, snap: Double) {
        guard let i = drawings.firstIndex(where: { $0.id == id }) else { return }
        let to = span(drawings[i]).to + p
        if let f = freeze(on: drawings[i].start), to <= place(f.at) + f.seconds + snap { drawings[i].end = drawings[i].start + Drawing.held; return }
        drawings[i].end = max(drawings[i].start + Self.shortest, source(to))
    }
    mutating func moveVoice(_ id: UUID, by p: Double) {
        guard let v = extras.voices.first(where: { $0.id == id }) else { return }
        moveVoice(id, toPlace: place(v.start) + p)
    }
    /// No later than where all of it still fits. One that already runs past the end can stay where it is.
    mutating func moveVoice(_ id: UUID, toPlace p: Double) {
        guard let i = extras.voices.firstIndex(where: { $0.id == id }) else { return }
        let now = place(extras.voices[i].start), latest = max(0, length - extras.voices[i].length)
        extras.voices[i].start = source(min(max(0, p), max(latest, min(now, length - Self.shortest))))
    }
}

extension TrimItem {
    var marks: Marks { Marks(drawings: drawings, extras: extras, duration: duration) }
}

extension TrimModel {
    /// Where the white line is: it moves through a freeze while the picture stands still.
    var position: Double {
        guard let item = selected else { return 0 }
        let m = item.marks
        if let f = m.freezes.first(where: { $0.id == (frozen ?? thawed) }), abs(f.at - playhead) < Marks.near { return m.place(f.at) + (frozen == nil ? f.seconds : min(f.seconds, frozenFor)) }
        return m.place(playhead)
    }
}

/// One bar above the video row.
struct Band: Identifiable {
    enum Row: Int, CaseIterable { case text, box, circle, arrow, voice }
    let id: UUID, row: Row, from: Double, to: Double, symbol: String, label: String
    var ink: Color?, lane = 0

    static func color(_ r: Row) -> Color {
        switch r {
        case .text: Color(red: 0.93, green: 0.70, blue: 0.22); case .box: Color(red: 0.34, green: 0.60, blue: 0.93)
        case .circle: Color(red: 0.24, green: 0.72, blue: 0.56); case .arrow: Color(red: 0.91, green: 0.47, blue: 0.31); case .voice: Color(red: 0.66, green: 0.52, blue: 0.90)
        }
    }
    /// Each kind has its own row. Bands that show at the same time get a line each.
    static func all(_ m: Marks) -> [Band] {
        var out: [Band] = [], top = 0
        for row in Row.allCases {
            var list: [Band] = []
            if row == .voice {
                list = m.extras.voices.map { let p = m.place($0.start); return Band(id: $0.id, row: row, from: p, to: p + $0.length, symbol: "mic", label: $0.url.deletingPathExtension().lastPathComponent) }
            } else {
                let kind: Drawing.Kind = row == .text ? .text : row == .box ? .box : row == .circle ? .circle : .arrow
                list = m.drawings.filter { $0.kind == kind && !m.extras.hides($0.start, $0.end) }.map { let s = m.span($0); return Band(id: $0.id, row: row, from: s.from, to: s.to, symbol: kind.symbol, label: kind == .text ? $0.text : kind.rawValue, ink: Color(nsColor: $0.nsColor)) }
            }
            var ends: [Double] = []
            for b in list.enumerated().sorted(by: { ($0.element.from, $0.offset) < ($1.element.from, $1.offset) }).map(\.element) {
                var b = b
                if let n = ends.firstIndex(where: { $0 <= b.from + 0.001 }) { b.lane = top + n; ends[n] = b.to } else { b.lane = top + ends.count; ends.append(b.to) }
                out.append(b)
            }
            top += ends.count
        }
        return out
    }
}

/// The timeline: a row per kind of drawing, then the video with its freezes, markers and yellow trim handles.
struct EditTimeline: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @State private var held: (marks: Marks, perPoint: Double)?
    static let video = 64.0, lane = 20.0, flags = 20.0, wide = 30.0   // a freeze narrower than `wide` gets a flag
    static let thin: CGFloat = 4, easy: CGFloat = 18   // the least that's drawn, and the least that can be clicked
    /// Where something is drawn. One rule for the bars, the flags and the freezes, so what lasts equally long looks equally long.
    static func bar(_ from: CGFloat, _ to: CGFloat, _ w: CGFloat) -> (x: CGFloat, width: CGFloat) { let width = max(thin, to - from); return (max(0, min(from, w - width)), width) }
    private let handle: CGFloat = 12

    static func bandsHeight(_ item: TrimItem) -> Double { Double((Band.all(item.marks).map(\.lane).max() ?? -1) + 1) * lane }
    static func height(_ item: TrimItem) -> Double { bandsHeight(item) + (item.extras.freezes.isEmpty ? 0 : flags) + video }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = Self.video, m = item.marks, bands = Band.all(m)
            let top = Self.height(item) - h, from = item.viewStart, to = item.viewEnd, span = item.viewSpan
            let px = { (p: Double) -> CGFloat in CGFloat((min(max(from, p), to) - from) / span) * w }   // things past the edges stop there
            let x = { (t: Double) -> CGFloat in px(m.place(t)) }
            let t = { (at: CGFloat) -> Double in m.source(from + Double(min(max(0, at), w) / w) * span) }
            let scrub = DragGesture(minimumDistance: 0, coordinateSpace: .named("strip")).onChanged { g in if !model.razor { model.seek(t(g.location.x)) } }
                .onEnded { g in
                    guard g.startLocation.y >= top, abs(g.translation.width) < 4 else { return }
                    if model.razor { model.cut(at: t(g.location.x)) } else { model.selectPiece(at: t(g.location.x)) }
                }
            ZStack(alignment: .topLeading) {
                Color.gray.opacity(0.001).frame(width: w, height: top + h).contentShape(Rectangle()).gesture(scrub)
                ForEach(0..<Int(Self.bandsHeight(item) / Self.lane), id: \.self) { n in
                    RoundedRectangle(cornerRadius: 3).fill(.gray.opacity(0.10)).frame(width: w, height: Self.lane - 2).offset(y: Double(n) * Self.lane).allowsHitTesting(false)
                }
                videoRow(w, h, m, x, px, t, scrub).offset(y: top)
                ForEach(bands.filter { $0.to > from && $0.from < to }) { b in band(b, px, w, span) }
                flags(m, px, w, span).offset(y: top - Self.flags)
                WhiteLine(item: item, model: model, clock: model.clock, width: w, height: top + h)
            }
            .coordinateSpace(name: "strip")
        }.frame(height: Self.height(item))
    }

    // MARK: Video row

    private func videoRow(_ w: CGFloat, _ h: Double, _ m: Marks, _ x: @escaping (Double) -> CGFloat, _ px: @escaping (Double) -> CGFloat, _ t: @escaping (CGFloat) -> Double, _ scrub: some Gesture) -> some View {
        ZStack(alignment: .topLeading) {
            TimelinePictures(item: item).frame(width: w, height: h).background(SidewaysScroll(item: item)).contentShape(Rectangle()).gesture(scrub)
            PieceMarks(item: item, model: model, px: px, width: w, height: h).gesture(scrub)
            ForEach(m.freezes.filter { item.shows(m.place($0.at), m.place($0.at) + $0.seconds) }) { f in piece(f, m, px, h, w) }
            // dim outside the range
            Rectangle().fill(.black.opacity(0.55)).frame(width: x(item.start), height: h).allowsHitTesting(false)
            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, w - x(item.end)), height: h).offset(x: x(item.end)).allowsHitTesting(false)
            // selected range outline
            ForEach([-1.5, h - 1.5], id: \.self) { y in
                Rectangle().fill(Color.yellow).frame(width: max(0, x(item.end) - x(item.start)), height: 3).offset(x: x(item.start), y: y).allowsHitTesting(false)
            }
            ForEach(item.liveMarkers.filter(item.inView), id: \.self) { k in
                Rectangle().fill(item.info(k).color.color).frame(width: 3, height: h + 10).offset(x: x(k) - 1.5, y: -5)
                    .help("\(item.info(k).note.isEmpty ? "Marker" : item.info(k).note) at \(TimeFormat.string(k)) — click to jump, right-click to remove")
                    .onTapGesture { model.seek(k) }
                    .contextMenu {
                        ForEach(MarkerColor.allCases) { c in Button(c.rawValue) { item.setInfo(k) { $0.color = c } } }
                        Divider()
                        Button("Remove marker") { model.removeMarker(k) }
                    }
            }
            handleView.offset(x: x(item.start) - handle).opacity(item.inView(item.start) ? 1 : 0).allowsHitTesting(item.inView(item.start))
                .gesture(DragGesture(coordinateSpace: .named("strip")).onChanged { g in model.setStart(t(g.location.x)) })
            handleView.offset(x: x(item.end)).opacity(item.inView(item.end) ? 1 : 0).allowsHitTesting(item.inView(item.end))
                .gesture(DragGesture(coordinateSpace: .named("strip")).onChanged { g in model.setEnd(t(g.location.x)) })
        }.frame(width: w, height: h, alignment: .topLeading)
    }
    private var handleView: some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.yellow).frame(width: handle, height: Self.video)
            .overlay(Capsule().fill(.black.opacity(0.6)).frame(width: 2, height: 18))
    }

    /// A freeze in the video row, as wide as it lasts.
    private func piece(_ f: Freeze, _ m: Marks, _ px: @escaping (Double) -> CGFloat, _ h: Double, _ w: CGFloat) -> some View {
        let p = m.place(f.at), (left, width) = Self.bar(px(p), px(p + f.seconds), w), roomy = width >= Self.wide, per = item.viewSpan / Double(w)
        return ZStack {
            Rectangle().fill(Color(red: 0.55, green: 0.83, blue: 0.96)).overlay(Rectangle().strokeBorder(Color(red: 0.16, green: 0.52, blue: 0.72), lineWidth: roomy ? 1.5 : 0))
            if model.chosenFreeze?.id == f.id { Rectangle().strokeBorder(.white, lineWidth: 3) }
            if roomy {
                VStack(spacing: 2) {
                    Image(systemName: "snowflake").font(.system(size: 15, weight: .semibold))
                    Text("\(f.seconds, specifier: "%.1f") s").font(.caption.bold()).monospacedDigit().lineLimit(1).fixedSize()
                }.foregroundStyle(Color(red: 0.05, green: 0.27, blue: 0.42))
            }
        }
        .frame(width: width, height: h).clipped().contentShape(Rectangle())
        .onTapGesture { if model.razor { model.cut(at: f.at); return }; model.seek(f.at); model.selectedDrawing = nil; model.selectedFreeze = f.id }
        .gesture(edit(per) { $0.moveFreeze(f.id, by: $1) } said: { "Freeze moved to \(TimeFormat.string($0.freezes.first { $0.id == f.id }?.at ?? 0))." })
        .overlay(alignment: .trailing) {
            if roomy, m.place(f.at) + f.seconds <= item.viewEnd + 1e-6 {
                grip(Color(red: 0.05, green: 0.27, blue: 0.42), 30).gesture(edit(per) { $0.stretchFreeze(f.id, by: $1) } said: { String(format: "Freezes for %.1f seconds.", $0.freezes.first { $0.id == f.id }?.seconds ?? 0) })
            }
        }
        .allowsHitTesting(roomy && !model.busy)
        .help("Freezes for \(TimeFormat.string(f.seconds)) at \(TimeFormat.string(f.at)). Drag the right edge to change how long, or the middle to move it")
        .offset(x: left)
    }

    // MARK: Bands

    private func band(_ b: Band, _ px: (Double) -> CGFloat, _ w: CGFloat, _ span: Double) -> some View {
        let (left, width) = Self.bar(px(b.from), px(b.to), w), hit = max(Self.easy, width), at = max(0, min(left, w - hit)), per = span / Double(w), snap = per * 6, drawing = b.row != .voice
        let chosen = model.selectedDrawing == b.id, ends = drawing && b.to <= item.viewEnd + 1e-6
        return HStack(spacing: 4) {
            if width >= 16 { Image(systemName: b.symbol).font(.system(size: 10, weight: .bold)).frame(width: 12) }
            if width > 44 {
                if let ink = b.ink { Circle().fill(ink).overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1)).frame(width: 8, height: 8) }
                Text(b.label).font(.caption).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.black.opacity(0.8)).padding(.leading, width >= 16 ? 3 : 0).padding(.trailing, width > 44 ? 8 : 0)
        .frame(width: width, height: Self.lane - 2, alignment: .leading).clipped()
        .background(Band.color(b.row), in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(chosen ? Color.white : .black.opacity(0.35), lineWidth: chosen ? 2 : 1))
        .offset(x: left - at).frame(width: hit, height: Self.lane - 2, alignment: .leading).contentShape(Rectangle())
        .onTapGesture { choose(b) }
        .gesture(edit(per) { m, p in if drawing { m.moveDrawing(b.id, by: p, snap: snap) } else { m.moveVoice(b.id, by: p) } } said: { said($0, b) })
        .overlay(alignment: .trailing) {
            if ends, width > 30 { grip(.black.opacity(0.55), 10).gesture(edit(per) { $0.stretchDrawing(b.id, by: $1, snap: snap) } said: { said($0, b) }) }
        }
        .overlay(alignment: .topLeading) { if drawing, !item.extras.still { ramps(b, per, width, chosen, CGFloat((b.from - item.viewStart) / per) - left).offset(x: left - at) } }
        .allowsHitTesting(!model.busy)
        .help(drawing ? "\(b.label). Click to select, drag to move it, or drag its right end to change how long it shows" : "Voiceover \(b.label). Drag to move it")
        .offset(x: at, y: Double(b.lane) * Self.lane)
    }
    /// Slopes at a band's ends, as long as it takes to come in and go away. On the selected one their dots can be dragged.
    @ViewBuilder private func ramps(_ b: Band, _ per: Double, _ width: CGFloat, _ chosen: Bool, _ start: CGFloat) -> some View {
        if let d = item.drawings.first(where: { $0.id == b.id }), d.moves {
            let r = d.ramps(b.to - b.from), h = Self.lane - 2, stop = start + CGFloat((b.to - b.from) / per), a = CGFloat(r.enter / per), z = CGFloat(r.leave / per)
            ZStack(alignment: .topLeading) {
            Path { p in
                if a > 0 { p.move(to: CGPoint(x: start, y: 0)); p.addLine(to: CGPoint(x: start + a, y: 0)); p.addLine(to: CGPoint(x: start, y: h)); p.closeSubpath() }
                if z > 0 { p.move(to: CGPoint(x: stop, y: 0)); p.addLine(to: CGPoint(x: stop - z, y: 0)); p.addLine(to: CGPoint(x: stop, y: h)); p.closeSubpath() }
            }.fill(.black.opacity(0.28)).frame(width: width, height: h).clipShape(RoundedRectangle(cornerRadius: 3)).allowsHitTesting(false)
            if chosen, width > 60 {
                if a > 0, start + a > 0, start + a < width { dot(b, per, false).offset(x: start + a - 7) }
                if z > 0, stop - z > 0, stop - z < width { dot(b, per, true).offset(x: min(stop - z, width - 16) - 7) }   // clear of the grip
            }
            }.frame(width: width, height: h, alignment: .topLeading)
        }
    }
    private func dot(_ b: Band, _ per: Double, _ leaving: Bool) -> some View {
        Circle().fill(.white).overlay(Circle().stroke(.black.opacity(0.7), lineWidth: 1)).frame(width: 8, height: 8).frame(width: 14, height: 12).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .help(leaving ? "Drag to change how long it takes to go away" : "Drag to change how long it takes to come in")
            .gesture(edit(per) { $0.stretchRamp(b.id, leaving: leaving, by: $1) } said: { m in
                let d = m.drawings.first { $0.id == b.id }; return String(format: leaving ? "Goes away in %.2f seconds." : "Comes in over %.2f seconds.", (leaving ? d?.leave : d?.enter)?.seconds ?? 0) })
    }
    private func choose(_ b: Band) {
        if let d = item.drawings.first(where: { $0.id == b.id }) { model.selectedDrawing = d.id; model.seek(d.start) }
        else if let v = item.extras.voices.first(where: { $0.id == b.id }) { model.seek(v.start) }
    }
    private func said(_ m: Marks, _ b: Band) -> String {
        if let v = m.extras.voices.first(where: { $0.id == b.id }) { return "Voiceover starts at \(TimeFormat.string(v.start))." }
        guard let d = m.drawings.first(where: { $0.id == b.id }) else { return "" }
        let s = m.span(d)
        return "\(d.kind.rawValue) shows at \(TimeFormat.string(d.start)) " + (d.isHeld ? "while the picture is frozen" : "for") + String(format: d.isHeld ? " (%.1f seconds)." : " %.1f seconds.", s.to - s.from)
    }

    private func grip(_ color: Color, _ tall: Double) -> some View {
        Capsule().fill(color).frame(width: 2.5, height: tall).frame(width: 9).frame(maxHeight: .infinity).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
    }
    /// Every step of a drag starts from how things were, so nothing adds up, and one ⌘Z undoes the whole drag.
    private func edit(_ per: Double, _ change: @escaping (inout Marks, Double) -> Void, said: @escaping (Marks) -> String) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("strip")).onChanged { g in
            if held == nil { model.stopPlayback(); held = (item.marks, per) }
            guard let held else { return }
            var m = held.marks; change(&m, Double(g.translation.width) * held.perPoint)
            if m.drawings != item.drawings { item.drawings = m.drawings }
            if m.extras != item.extras { item.extras = m.extras }
            model.status = said(m)
        }.onEnded { _ in
            if let held, held.marks != item.marks { model.remember(held.marks); item.lookAt(item.viewStart) }
            held = nil
        }
    }

    // MARK: Flags

    struct Flag: Identifiable { var id: UUID, freezes: [Freeze], x: CGFloat }
    /// Freezes too narrow to grab, those too close to click apart as one.
    static func flags(_ m: Marks, _ item: TrimItem, _ w: CGFloat) -> [Flag] {
        var out: [Flag] = []
        for f in m.freezes where item.shows(m.place(f.at)) && f.seconds / item.viewSpan * Double(w) < wide {
            let x = CGFloat((m.place(f.at) - item.viewStart) / item.viewSpan) * w
            if let last = out.last, x < last.x + easy + 4 { out[out.count - 1].freezes.append(f) } else { out.append(Flag(id: f.id, freezes: [f], x: x)) }
        }
        return out
    }
    private func flags(_ m: Marks, _ px: @escaping (Double) -> CGFloat, _ w: CGFloat, _ span: Double) -> some View {
        ForEach(Self.flags(m, item, w)) { f in
            let bars = f.freezes.map { z in (id: z.id, at: Self.bar(px(m.place(z.at)), px(m.place(z.at) + z.seconds), w)) }
            let end = bars.map { $0.at.x + $0.at.width }.max() ?? 0, hit = max(Self.easy, end - bars[0].at.x), at = max(0, min(bars[0].at.x, w - hit))
            Button { item.zoomIn(on: f.freezes, width: Double(w)); model.seek(f.freezes[0].at); model.selectedDrawing = nil; model.selectedFreeze = f.freezes[0].id } label: {
                ZStack(alignment: .topLeading) {
                    ForEach(bars, id: \.id) { b in
                        RoundedRectangle(cornerRadius: min(3, b.at.width / 3)).fill(Color(red: 0.55, green: 0.83, blue: 0.96))
                            .overlay { if b.at.width >= 14 { Image(systemName: "snowflake").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 0.05, green: 0.27, blue: 0.42)) } }
                            .frame(width: b.at.width, height: 17).offset(x: b.at.x - at)
                    }
                }.frame(width: hit, height: 17, alignment: .topLeading).contentShape(Rectangle())
            }.buttonStyle(.plain).help((f.freezes.count == 1 ? "Freeze" : "\(f.freezes.count) freezes") + ". Click to zoom in, where you can drag \(f.freezes.count == 1 ? "it" : "them")")
                .offset(x: at, y: 1)
        }
    }
}

/// Where the video is now. The timeline turns the page for it while playing.
private struct WhiteLine: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @ObservedObject var clock: PlayClock
    let width: CGFloat, height: Double
    var body: some View {
        let p = model.position
        Rectangle().fill(.white).frame(width: 2, height: height + 6).shadow(color: .black.opacity(0.5), radius: 1)
            .offset(x: CGFloat((p - item.viewStart) / item.viewSpan) * width - 1, y: -3).opacity(item.shows(p) ? 1 : 0).allowsHitTesting(false)
            .onChange(of: p) { old, new in item.follow(from: old, to: new, playing: model.isPlaying || model.frozen != nil) }
    }
}

/// Zoom, drawing tools and Freeze, right above the timeline.
struct TimelineTools: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    var body: some View {
        ViewThatFits(in: .horizontal) { row(names: true); row(names: false) }.controlSize(.small).disabled(item.duration == 0)
    }
    private func row(names: Bool) -> some View {
        HStack(spacing: 6) {
            TimelineZoomButtons(item: item, model: model)
            Divider().frame(height: 16)
            RazorButton(model: model, names: names)
            DrawingTools(item: item, model: model, names: names)
            FreezeMenu(model: model).disabled(model.busy)
            PanelButton(model: model)
            Spacer(minLength: 0)
        }
    }
}

private struct PanelButton: View {
    @ObservedObject var model: TrimModel
    @AppStorage("panelShown") private var shown = true
    var body: some View {
        Button { shown.toggle() } label: { HStack(spacing: 5) { Circle().fill(Color(nsColor: Drawing.color(model.chosenDrawing?.paintHex ?? model.pen.hex) ?? .red)).overlay(Circle().stroke(.gray.opacity(0.6))).frame(width: 10, height: 10); Image(systemName: "slider.horizontal.3") } }
            .help("\(shown ? "Hide" : "Show") the panel with colors, sizes and lists (H)").accessibilityLabel(shown ? "Hide panel" : "Show panel")
    }
}
