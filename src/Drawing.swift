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
    }
    enum Size: String, Codable, CaseIterable, Identifiable, Sendable {
        case small = "Small", medium = "Medium", large = "Large"
        var id: String { rawValue }
        var line: Double { self == .small ? 0.005 : self == .medium ? 0.009 : 0.016 }   // of the picture's shorter side
        var font: Double { self == .small ? 0.045 : self == .medium ? 0.07 : 0.11 }
    }
    var id = UUID()
    var kind: Kind
    var x1: Double, y1: Double       // an arrow's tail, a corner of a circle or box, or the middle of a text
    var x2: Double, y2: Double       // an arrow's tip or the opposite corner; unused for text
    var start: Double, end: Double
    var color = Ink.red, size = Size.medium
    var text = ""

    private enum CodingKeys: String, CodingKey { case kind, x1, y1, x2, y2, start, end, color, size, text }

    /// Half a millisecond or so of slack keeps a frame that sits exactly on an edge on the right side of it.
    static let slack = 0.001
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
    private static func font(_ d: Drawing, _ size: CGSize) -> NSFont { .boldSystemFont(ofSize: max(6, d.size.font * min(size.width, size.height))) }

    private static func words(_ d: Drawing, _ size: CGSize) -> (NSAttributedString, CGRect) {
        let f = font(d, size), style = NSMutableParagraphStyle(); style.alignment = .center
        let s = NSAttributedString(string: d.text.isEmpty ? " " : d.text, attributes: [.font: f, .foregroundColor: d.color.color, .paragraphStyle: style])
        let pad = CGSize(width: f.pointSize * 0.4, height: f.pointSize * 0.2)
        let fit = s.boundingRect(with: CGSize(width: max(10, size.width * 0.94 - pad.width * 2), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let w = ceil(fit.width) + pad.width * 2, h = ceil(fit.height) + pad.height * 2
        // A long text near an edge slides in rather than being cut off.
        return (s, CGRect(x: min(max(0, d.x1 * size.width - w / 2), max(0, size.width - w)), y: min(max(0, d.y1 * size.height - h / 2), max(0, size.height - h)), width: w, height: h))
    }

    /// The shape itself, without its line thickness.
    static func frame(_ d: Drawing, _ size: CGSize) -> CGRect {
        if d.kind == .text { return words(d, size).1 }
        return CGRect(x: min(d.x1, d.x2) * size.width, y: min(d.y1, d.y2) * size.height, width: abs(d.x2 - d.x1) * size.width, height: abs(d.y2 - d.y1) * size.height)
    }
    /// Everything it can touch.
    static func bounds(_ d: Drawing, _ size: CGSize) -> CGRect {
        let line = lineWidth(d, size)
        return d.kind == .text ? frame(d, size).insetBy(dx: -2, dy: -2) : frame(d, size).insetBy(dx: -line * 3.5, dy: -line * 3.5)
    }
    static func lineWidth(_ d: Drawing, _ size: CGSize) -> Double { max(1.5, d.size.line * min(size.width, size.height)) }

    static func paint(_ d: Drawing, size: CGSize, in ctx: CGContext) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        if d.kind == .text {
            guard !d.text.isEmpty else { return }
            let (s, box) = words(d, size), f = font(d, size).pointSize
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.7))
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: f * 0.2, cornerHeight: f * 0.2, transform: nil)); ctx.fillPath()
            let old = NSGraphicsContext.current; NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            s.draw(with: box.insetBy(dx: f * 0.4, dy: f * 0.2), options: [.usesLineFragmentOrigin]); NSGraphicsContext.current = old
            return
        }
        let line = lineWidth(d, size), a = CGPoint(x: d.x1 * size.width, y: d.y1 * size.height), b = CGPoint(x: d.x2 * size.width, y: d.y2 * size.height)
        ctx.setStrokeColor(d.color.color.cgColor); ctx.setFillColor(d.color.color.cgColor); ctx.setLineWidth(line); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        switch d.kind {
        case .circle: ctx.strokeEllipse(in: frame(d, size))
        case .box: ctx.stroke(frame(d, size))
        default:
            let length = hypot(b.x - a.x, b.y - a.y); guard length > 0 else { return }
            let head = min(line * 5, length * 0.7), ux = (b.x - a.x) / length, uy = (b.y - a.y) / length, back = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
            ctx.move(to: a); ctx.addLine(to: CGPoint(x: back.x + ux * line * 0.5, y: back.y + uy * line * 0.5)); ctx.strokePath()
            ctx.move(to: b); ctx.addLine(to: CGPoint(x: back.x - uy * head * 0.55, y: back.y + ux * head * 0.55)); ctx.addLine(to: CGPoint(x: back.x + uy * head * 0.55, y: back.y - ux * head * 0.55))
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
    static func image(_ d: Drawing, size: CGSize) throws -> (image: CGImage, at: CGRect)? {
        let r = bounds(d, size).integral.intersection(CGRect(origin: .zero, size: size).integral)
        guard !r.isNull, r.width >= 1, r.height >= 1, d.kind != .text || !d.text.isEmpty else { return nil }
        let ctx = try canvas(Int(r.width), Int(r.height))
        ctx.translateBy(x: -r.minX, y: r.height + r.minY); ctx.scaleBy(x: 1, y: -1)
        paint(d, size: size, in: ctx)
        guard let image = ctx.makeImage() else { throw VBError(message: "Could not make a drawing.") }
        return (image, r)
    }

    /// A still frame with whatever shows at `t`.
    static func stamp(_ drawings: [Drawing], at t: Double, on frame: CGImage) throws -> CGImage {
        let now = drawings.filter { $0.shows(at: t) }; guard !now.isEmpty else { return frame }
        let size = CGSize(width: frame.width, height: frame.height), ctx = try canvas(frame.width, frame.height)
        ctx.draw(frame, in: CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        for d in now { paint(d, size: size, in: ctx) }
        return ctx.makeImage() ?? frame
    }

    /// Drawings for one stretch of a video macOS renders. `picture` is where that stretch's picture sits in the frame, and
    /// `offset` turns source time into the time the renderer uses.
    struct Overlay { let drawings: [Drawing], picture: CGRect, start: Double, end: Double, offset: Double }

    static func add(_ overlays: [Overlay], to composition: AVMutableVideoComposition) throws {
        guard overlays.contains(where: { !$0.drawings.isEmpty }) else { return }
        let size = composition.renderSize, parent = CALayer(), video = CALayer()
        parent.frame = CGRect(origin: .zero, size: size); video.frame = parent.frame; parent.addSublayer(video)
        for o in overlays {
            for d in o.drawings {
                let from = max(d.start, o.start), to = min(d.end, o.end)
                guard to > from, let (image, at) = try image(d, size: o.picture.size) else { continue }
                let layer = CALayer(); layer.contents = image; layer.opacity = 0
                layer.frame = CGRect(x: o.picture.minX.rounded(.down) + at.minX, y: size.height - o.picture.minY.rounded(.down) - at.maxY,   // whole pixels stay sharp
                                     width: at.width, height: at.height)
                let show = CABasicAnimation(keyPath: "opacity"); show.fromValue = 1; show.toValue = 1; show.isRemovedOnCompletion = false
                let begin = max(AVCoreAnimationBeginTimeAtZero, from + o.offset - Drawing.slack)
                show.beginTime = begin; show.duration = to + o.offset - Drawing.slack - begin
                layer.add(show, forKey: "show"); parent.addSublayer(layer)
            }
        }
        composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: parent)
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
