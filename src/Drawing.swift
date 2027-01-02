import AppKit
import AVFoundation

/// Something drawn on the video for part of its length. Positions run 0 to 1 from the top left of the picture as shown
/// (after any rotation), so a drawing looks the same at every size. Times are seconds in the source video.
struct Drawing: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case arrow = "Arrow", circle = "Circle", box = "Box", text = "Text"
        var id: String { rawValue }
        var symbol: String { self == .arrow ? "arrow.up.right" : self == .circle ? "circle" : self == .box ? "square" : "textformat" }
    }
    enum Ink: String, Codable, CaseIterable, Identifiable, Sendable {
        case red = "Red", yellow = "Yellow", orange = "Orange", green = "Green", cyan = "Cyan", blue = "Blue", white = "White"
        var id: String { rawValue }
        var color: NSColor {
            let (r, g, b): (Double, Double, Double) = switch self {
            case .red: (1, 0.23, 0.19); case .yellow: (1, 0.84, 0.04); case .orange: (1, 0.58, 0); case .green: (0.2, 0.78, 0.35)
            case .cyan: (0.2, 0.85, 0.95); case .blue: (0.2, 0.5, 1); case .white: (1, 1, 1)
            }
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        var hex: String { Drawing.hex(color) }
    }
    enum Size: String, Codable, CaseIterable, Identifiable, Sendable {
        case small = "Small", medium = "Medium", large = "Large"
        var id: String { rawValue }
        var line: Double { self == .small ? 0.005 : self == .medium ? 0.009 : 0.016 }   // of the picture's shorter side
        var font: Double { self == .small ? 0.045 : self == .medium ? 0.07 : 0.11 }
        func points(_ k: Kind) -> Double { (k == .text ? font : line) * Drawing.full }
    }
    var id = UUID()
    var kind: Kind
    var x1: Double, y1: Double       // an arrow's tail, a corner of a circle or box, or the middle of a text
    var x2: Double, y2: Double       // an arrow's tip or the opposite corner; unused for text
    var start: Double, end: Double
    var color = Ink.red, size = Size.medium
    var text = ""
    var caption = false              // sits against the top or bottom edge instead of around its middle

    // Set in the panel. Without them the named color and size count, as in projects from before 0.27.
    var hex: String?                 // "#RRGGBB"
    var custom: Double?              // line thickness or text size, in pixels of a 1080p picture
    var angle: Double?               // degrees clockwise, around its middle

    var enter: Motion?, leave: Motion?   // without these it is simply there and gone, as before 0.28

    private enum CodingKeys: String, CodingKey { case kind, x1, y1, x2, y2, start, end, color, size, text, hex, custom, angle, enter, leave }

    static let full = 1080.0, lines = 1.0...60.0, fonts = 16.0...300.0
    var points: Double { custom ?? size.points(kind) }
    var paintHex: String { hex ?? color.hex }
    var nsColor: NSColor { hex.flatMap(Self.color) ?? color.color }
    mutating func paint(_ hex: String) { if let named = Ink.allCases.first(where: { $0.hex == hex }) { color = named; self.hex = nil } else { self.hex = hex } }
    /// As read from a file, which may have been edited by hand.
    var checked: Drawing {
        var d = self; let r = kind == .text ? Self.fonts : Self.lines
        if let c = custom { d.custom = c.isFinite ? min(r.upperBound, max(r.lowerBound, c)) : nil }
        if let a = angle { d.angle = a.isFinite && abs(a) <= 180 && a != 0 ? a : nil }
        if let h = hex, Self.color(h) == nil { d.hex = nil }
        d.enter = enter?.checked(leaving: false); d.leave = leave?.checked(leaving: true)
        return d
    }
    static func color(_ hex: String) -> NSColor? {
        guard hex.count == 7, hex.hasPrefix("#"), hex.dropFirst().allSatisfy(\.isHexDigit), let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
    }
    static func hex(_ c: NSColor) -> String {
        let c = c.usingColorSpace(.sRGB) ?? .red, n = { (v: Double) in Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", n(c.redComponent), n(c.greenComponent), n(c.blueComponent))
    }

    /// Half a millisecond or so of slack keeps a frame that sits exactly on an edge on the right side of it.
    static let slack = 0.001
    /// A drawing this short is only up while its frame is frozen: it starts on the freeze and goes when the video moves again.
    static let held = 0.02, lasting = 3.0
    var isHeld: Bool { end - start < 0.03 }
    func shows(at t: Double) -> Bool { t >= start - Self.slack && t < end - Self.slack }

    /// The same place in the picture after one more quarter turn.
    mutating func turn(clockwise: Bool) {
        (x1, y1) = clockwise ? (1 - y1, x1) : (y1, 1 - x1)
        (x2, y2) = clockwise ? (1 - y2, x2) : (y2, 1 - x2)
    }
    mutating func move(_ dx: Double, _ dy: Double) {
        let xs = kind == .text ? [x1] : [x1, x2], ys = kind == .text ? [y1] : [y1, y2]
        let dx = min(max(dx, -xs.min()!), 1 - xs.max()!), dy = min(max(dy, -ys.min()!), 1 - ys.max()!)
        x1 += dx; x2 += dx; y1 += dy; y2 += dy
    }
}

/// Paints drawings the same way for the preview, saved videos and still frames. Everything here counts down from the top.
enum DrawingPainter {
    static func font(_ d: Drawing, _ size: CGSize) -> NSFont { .boldSystemFont(ofSize: max(6, d.points / Drawing.full * min(size.width, size.height))) }

    private static func words(_ d: Drawing, _ size: CGSize) -> (NSAttributedString, CGRect) {
        let f = font(d, size), style = NSMutableParagraphStyle(); style.alignment = .center
        let s = NSAttributedString(string: d.text.isEmpty ? " " : d.text, attributes: [.font: f, .foregroundColor: d.nsColor, .paragraphStyle: style])
        let pad = margin(f)
        let fit = s.boundingRect(with: CGSize(width: max(10, size.width * (d.caption ? 0.84 : 0.94) - pad.width * 2), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let w = ceil(fit.width) + pad.width * 2, h = ceil(fit.height) + pad.height * 2
        if d.caption {
            let gap = size.height * 0.04
            return (s, CGRect(x: (size.width - w) / 2, y: d.y1 < 0.5 ? gap : max(0, size.height - h - gap), width: w, height: h))
        }
        // A long text near an edge slides in rather than being cut off.
        return (s, CGRect(x: min(max(0, d.x1 * size.width - w / 2), max(0, size.width - w)), y: min(max(0, d.y1 * size.height - h / 2), max(0, size.height - h)), width: w, height: h))
    }

    static func margin(_ font: NSFont) -> CGSize { CGSize(width: font.pointSize * 0.4, height: font.pointSize * 0.2) }

    /// The shape itself, without its line thickness.
    static func frame(_ d: Drawing, _ size: CGSize) -> CGRect {
        if d.kind == .text { return words(d, size).1 }
        return CGRect(x: min(d.x1, d.x2) * size.width, y: min(d.y1, d.y2) * size.height, width: abs(d.x2 - d.x1) * size.width, height: abs(d.y2 - d.y1) * size.height)
    }
    /// Turned around a drawing's middle, clockwise as seen.
    static func turn(_ p: CGPoint, around c: CGPoint, by degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180, x = p.x - c.x, y = p.y - c.y
        return CGPoint(x: c.x + x * cos(a) - y * sin(a), y: c.y + x * sin(a) + y * cos(a))
    }
    static func middle(_ d: Drawing, _ size: CGSize) -> CGPoint { let f = frame(d, size); return CGPoint(x: f.midX, y: f.midY) }
    static func turn(_ ctx: CGContext, _ d: Drawing, _ size: CGSize) {
        guard let a = d.angle else { return }
        let c = middle(d, size); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: a * .pi / 180); ctx.translateBy(x: -c.x, y: -c.y)
    }
    /// Everything it can touch.
    static func bounds(_ d: Drawing, _ size: CGSize) -> CGRect {
        let line = lineWidth(d, size)
        let r = d.kind == .text ? frame(d, size).insetBy(dx: -2, dy: -2) : frame(d, size).insetBy(dx: -line * 3.5, dy: -line * 3.5)
        guard let a = d.angle else { return r }
        let c = middle(d, size), q = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].map { turn($0, around: c, by: a) }
        let xs = q.map(\.x), ys = q.map(\.y); return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    static func lineWidth(_ d: Drawing, _ size: CGSize) -> Double { max(1.5, d.points / Drawing.full * min(size.width, size.height)) }

    static func paint(_ d: Drawing, _ look: Look = .full, size: CGSize, in ctx: CGContext) {
        guard !look.hidden else { return }
        ctx.saveGState(); defer { ctx.restoreGState() }
        if look.style == .fade {   // as one picture, so parts that overlap don't show through
            ctx.setAlpha(min(1, look.done)); ctx.beginTransparencyLayer(auxiliaryInfo: nil); defer { ctx.endTransparencyLayer() }
            paint(d, size: size, in: ctx); return
        }
        let by = shift(d, look, size), part = look.style == .draw ? min(1, look.done) : 1
        ctx.translateBy(x: by.width, y: by.height)
        turn(ctx, d, size)
        if d.kind == .text {
            guard !d.text.isEmpty else { return }
            let (s, box) = words(d, size), f = font(d, size).pointSize
            if part < 1 { ctx.clip(to: CGRect(x: box.minX - 2, y: box.minY - 2, width: (box.width + 4) * part, height: box.height + 4)) }   // written from the left
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.7))
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: f * 0.2, cornerHeight: f * 0.2, transform: nil)); ctx.fillPath()
            let old = NSGraphicsContext.current; NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            s.draw(with: box.insetBy(dx: f * 0.4, dy: f * 0.2), options: [.usesLineFragmentOrigin]); NSGraphicsContext.current = old
            return
        }
        let line = lineWidth(d, size), a = CGPoint(x: d.x1 * size.width, y: d.y1 * size.height), b = CGPoint(x: d.x2 * size.width, y: d.y2 * size.height)
        ctx.setStrokeColor(d.nsColor.cgColor); ctx.setFillColor(d.nsColor.cgColor); ctx.setLineWidth(line); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        switch d.kind {
        case .circle where part < 1, .box where part < 1: ctx.addPath(partly(d, part, size)); ctx.strokePath()
        case .circle: ctx.strokeEllipse(in: frame(d, size))
        case .box: ctx.stroke(frame(d, size))
        default:
            let length = hypot(b.x - a.x, b.y - a.y); guard length > 0 else { return }
            let head = min(line * 5, length * 0.7), ux = (b.x - a.x) / length, uy = (b.y - a.y) / length, back = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
            // Drawn in, the line comes first and then the head grows out of its end.
            let shaft = length - head + line * 0.5, far = shaft * min(1, part / 0.75), grown = max(0, part - 0.75) / 0.25, wing = head * 0.55 * grown
            ctx.move(to: a); ctx.addLine(to: CGPoint(x: a.x + ux * far, y: a.y + uy * far)); ctx.strokePath()
            guard grown > 0 else { return }
            ctx.move(to: CGPoint(x: back.x + ux * head * grown, y: back.y + uy * head * grown)); ctx.addLine(to: CGPoint(x: back.x - uy * wing, y: back.y + ux * wing)); ctx.addLine(to: CGPoint(x: back.x + uy * wing, y: back.y - ux * wing))
            ctx.closePath(); ctx.fillPath()
        }
    }

    private static func canvas(_ w: Int, _ h: Int) throws -> CGContext {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw VBError(message: "Not enough memory for the drawings.")
        }
        return ctx
    }

    /// One drawing on a clear background, cut down to the part of the picture it covers.
    static func image(_ d: Drawing, _ look: Look = .full, size: CGSize) throws -> (image: CGImage, at: CGRect)? {
        guard !look.hidden else { return nil }
        let by = shift(d, look, size), r = bounds(d, size).offsetBy(dx: by.width, dy: by.height).integral.intersection(CGRect(origin: .zero, size: size).integral)
        guard !r.isNull, r.width >= 1, r.height >= 1, d.kind != .text || !d.text.isEmpty else { return nil }
        let ctx = try canvas(Int(r.width), Int(r.height))
        ctx.translateBy(x: -r.minX, y: r.height + r.minY); ctx.scaleBy(x: 1, y: -1)
        paint(d, look, size: size, in: ctx)
        guard let image = ctx.makeImage() else { throw VBError(message: "Could not make a drawing.") }
        return (image, r)
    }

    /// A still frame with whatever shows at `t`, all of it there.
    static func stamp(_ drawings: [Drawing], at t: Double, on frame: CGImage) throws -> CGImage {
        let now = drawings.filter { $0.shows(at: t) }; guard !now.isEmpty else { return frame }
        let size = CGSize(width: frame.width, height: frame.height), ctx = try canvas(frame.width, frame.height)
        ctx.draw(frame, in: CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        for d in now { paint(d, size: size, in: ctx) }
        return ctx.makeImage() ?? frame
    }

    /// Drawings for one stretch of a video macOS renders, one for each of its instructions. `picture` is where that stretch's picture
    /// sits in the frame, and `offset` turns source time into the time the renderer uses.
    struct Overlay { let drawings: [Drawing], picture: CGRect, natural: CGSize, start: Double, end: Double, offset: Double; var extras = Extras(), dark: [ClosedRange<Double>] = [] }   // `dark`: gaps, in the renderer's time

    static func add(_ overlays: [Overlay], to composition: AVMutableVideoComposition) {
        guard overlays.contains(where: { !$0.drawings.isEmpty || !$0.dark.isEmpty }) else { return }
        composition.instructions = zip(composition.instructions, overlays).map { old, o in
            OverlayInstruction(old, natural: o.natural, dark: o.dark, marks: o.drawings.compactMap { d in
                let from = max(d.start, o.start), to = min(d.end, o.end); guard to > from, !o.extras.hides(from, to) else { return nil }
                let time = { (t: Double) in t + o.offset + o.extras.added(from: o.start, to: t) - Drawing.slack }
                // When it really starts, also if that is before this stretch.
                let held = o.extras.added(from: d.start, to: d.end), length = d.isHeld && held > 0 ? held : d.end - d.start + held   // as on the timeline
                let first = d.start >= o.start ? time(d.start) : d.start + o.offset - o.extras.added(from: d.start, to: o.start) - Drawing.slack
                return .init(drawing: d, picture: o.picture, begin: from == o.start ? -1 : time(from), end: to == o.end ? .infinity : time(to), first: first, length: length)
            })
        }
        composition.customVideoCompositorClass = OverlayRender.self
    }

    /// Writes one PNG per drawing for ffmpeg, placed on a picture of `size`. Times count from the start of the clip.
    struct Patch { let file: URL, x: Int, y: Int, start: Double, end: Double }
    static func patches(_ drawings: [Drawing], size: CGSize, start: Double, end: Double, folder: URL) throws -> [Patch] {
        let used = drawings.filter { $0.end > start && $0.start < end }
        guard used.count <= 200 else { throw VBError(message: "Compress MP4 can hold up to 200 drawings in one clip; this one has \(used.count). Save the clip first, then compress that.") }
        return try used.enumerated().compactMap { i, d in
            guard let (image, at) = try image(d, size: size) else { return nil }
            let file = folder.appendingPathComponent("\(i).png")
            try FrameExport.encode(image, as: .png, jpegQuality: 2).write(to: file)
            return Patch(file: file, x: Int(at.minX), y: Int(at.minY), start: d.start - start - Drawing.slack, end: d.end - start - Drawing.slack)
        }
    }
}
