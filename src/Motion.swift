import CoreGraphics
import Foundation

/// How a drawing comes in or goes away.
struct Motion: Codable, Equatable, Sendable {
    /// Draw: stroke by stroke, the way a coach draws on a whiteboard. Going away, it runs backward.
    enum Style: String, Codable, CaseIterable, Identifiable, Sendable {
        case draw = "Draw", fade = "Fade", slide = "Slide", overshoot = "Overshoot", bounce = "Bounce"
        var id: String { rawValue }
        var travels: Bool { self == .slide || self == .overshoot || self == .bounce }
        static let leaving: [Style] = [.draw, .fade, .slide]
    }
    enum Side: String, Codable, CaseIterable, Identifiable, Sendable { case left = "Left", right = "Right", top = "Top", bottom = "Bottom"; var id: String { rawValue } }
    enum Ease: String, Codable, CaseIterable, Identifiable, Sendable {
        case both = "In and out", slowStart = "In", slowEnd = "Out"
        var id: String { rawValue }
        var label: String { self == .both ? "Ease in and out" : self == .slowStart ? "Ease in (slow start)" : "Ease out (slow stop)" }
    }
    var style = Style.draw, side = Side.left, seconds = 0.5, ease = Ease.both
    static let times = 0.1...5.0

    /// How far along it is after a share of its time. Overshoot and Bounce have a curve of their own.
    func value(_ t: Double) -> Double {
        let t = min(1, max(0, t)), u = 1 - t
        switch style {
        case .overshoot: let k = 1.1; return 1 - (k + 1) * u * u * u + k * u * u   // about 5% past its place, then back
        case .bounce:
            let n = 7.5625, d = 2.75
            if t < 1 / d { return n * t * t }
            if t < 2 / d { let q = t - 1.5 / d; return n * q * q + 0.75 }
            if t < 2.5 / d { let q = t - 2.25 / d; return n * q * q + 0.9375 }
            let q = t - 2.625 / d; return n * q * q + 0.984375
        default: return ease == .both ? t * t * (3 - 2 * t) : ease == .slowStart ? t * t : 1 - u * u
        }
    }
    /// As read from a file or an agent.
    func checked(leaving: Bool) -> Motion {
        var m = self; m.seconds = seconds.isFinite ? min(Self.times.upperBound, max(Self.times.lowerBound, seconds)) : 0.5
        if leaving, !Style.leaving.contains(style) { m.style = .slide }
        return m
    }
}

/// How a drawing looks at one moment. `done` 0 is not there yet, 1 is all there; on its way in it can go a little past 1.
struct Look: Equatable, Sendable {
    var style: Motion.Style?, side = Motion.Side.left, done = 1.0
    static let full = Look()
    var hidden: Bool { style != nil && done <= 0 }
}

extension Drawing {
    var moves: Bool { enter != nil || leave != nil }
    var still: Drawing { var d = self; d.enter = nil; d.leave = nil; return d }
    /// Both share the time when a drawing isn't up long enough for them.
    func ramps(_ length: Double) -> (enter: Double, leave: Double) {
        let a = enter?.seconds ?? 0, b = leave?.seconds ?? 0, k = a + b > length ? max(0, length) / (a + b) : 1
        return (a * k, b * k)
    }
    /// `t` seconds after it came up, out of `length`. Both count freezes, as a saved video does.
    func look(after t: Double, of length: Double) -> Look {
        let r = ramps(length)
        if let m = enter, t < r.enter { return Look(style: m.style, side: m.side, done: m.value(t / r.enter)) }
        if let m = leave, r.leave > 0, t > length - r.leave { return Look(style: m.style, side: m.side, done: 1 - m.value((t - length + r.leave) / r.leave)) }
        return .full
    }
}

extension Extras {
    /// Drawings as they should be shown: without their animation when that is off for the whole clip.
    func shown(_ drawings: [Drawing]) -> [Drawing] { still ? drawings.map(\.still) : drawings }
}

extension Marks {
    /// Changes how long a drawing takes to come in or go away, leaving room for the other.
    mutating func stretchRamp(_ id: UUID, leaving: Bool, by p: Double) {
        guard let i = drawings.firstIndex(where: { $0.id == id }) else { return }
        let s = span(drawings[i]), r = drawings[i].ramps(s.to - s.from), most = max(Motion.times.lowerBound, s.to - s.from - (leaving ? r.enter : r.leave))
        let new = (min(most, Motion.times.upperBound, max(Motion.times.lowerBound, leaving ? r.leave - p : r.enter + p)) * 100).rounded() / 100
        if leaving { drawings[i].leave?.seconds = new } else { drawings[i].enter?.seconds = new }
    }
}

extension DrawingPainter {
    /// How far a sliding drawing is from its place. It starts just outside the picture.
    static func shift(_ d: Drawing, _ look: Look, _ size: CGSize) -> CGSize {
        guard let s = look.style, s.travels else { return .zero }
        let b = bounds(d, size), away = 1 - look.done
        switch look.side {
        case .left: return CGSize(width: -b.maxX * away, height: 0)
        case .right: return CGSize(width: (size.width - b.minX) * away, height: 0)
        case .top: return CGSize(width: 0, height: -b.maxY * away)
        case .bottom: return CGSize(width: 0, height: (size.height - b.minY) * away)
        }
    }
    /// The first part of a circle, from the top and clockwise, or of a box, from its top left corner.
    static func partly(_ d: Drawing, _ done: Double, _ size: CGSize) -> CGPath {
        let f = frame(d, size), path = CGMutablePath()
        if d.kind == .circle {
            let n = max(2, Int((done * 180).rounded(.up)))
            for i in 0...n {
                let a = -Double.pi / 2 + 2 * .pi * done * Double(i) / Double(n), p = CGPoint(x: f.midX + f.width / 2 * cos(a), y: f.midY + f.height / 2 * sin(a))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            return path
        }
        let c = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.maxX, y: f.maxY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.minX, y: f.minY)]
        var left = done * 2 * (f.width + f.height); path.move(to: c[0])
        for i in 0..<4 where left > 0 {
            let l = hypot(c[i + 1].x - c[i].x, c[i + 1].y - c[i].y), k = l > 0 ? min(1, left / l) : 1
            path.addLine(to: CGPoint(x: c[i].x + (c[i + 1].x - c[i].x) * k, y: c[i].y + (c[i + 1].y - c[i].y) * k)); left -= l
        }
        return path
    }
}
