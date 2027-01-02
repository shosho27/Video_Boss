import SwiftUI
import AppKit

extension TrimModel {
    /// The picture's shape as shown, after any rotation.
    static func shown(_ item: TrimItem) -> CGSize {
        item.turns % 2 == 0 ? CGSize(width: item.width, height: item.height) : CGSize(width: item.height, height: item.width)
    }
    /// Call before changing drawings, so ⌘Z can bring them back.
    func rememberDrawings() {
        guard let item = selected else { return }
        remember(item.marks)
    }
    /// Every edit that ⌘Z can take back goes through here, so a slide or typing that came before it isn't carried on.
    func remember(_ m: Marks, in other: TrimItem? = nil) {
        lastTune = nil
        guard let item = other ?? selected else { return }
        item.past.append((m.drawings, m.extras)); if item.past.count > 100 { item.past.removeFirst() }
    }
    func undoDrawing() -> Bool {
        lastTune = nil
        guard let item = selected, let last = item.past.popLast() else { return false }
        item.drawings = last.drawings; item.extras = last.extras; status = "Undid the last change"; return true
    }
    /// From the frame on screen for three seconds, or the last three seconds near the end.
    func drawingTimes(_ item: TrimItem) -> (Double, Double) {
        let start = max(0, min(playhead, item.duration - 0.5)); return (start, min(item.duration, start + 3))
    }
    func removeDrawing(_ id: UUID?, in other: TrimItem? = nil) -> Bool {
        guard let item = other ?? selected, item.drawings.contains(where: { $0.id == id }) else { return false }
        remember(item.marks, in: item)
        if let i = ownFreeze(of: id, item) { item.extras.freezes.remove(at: i) }
        item.drawings.removeAll { $0.id == id }; if item === selected { selectedDrawing = nil }; return true
    }
    /// How long drawing something freezes its frame. 0 = it doesn't.
    static var drawFreeze: Double {
        get { UserDefaults.standard.object(forKey: "drawFreeze") as? Double ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: "drawFreeze") }
    }
    /// Adds a drawing, and a freeze on its frame unless that frame already has one. It goes away when the freeze ends. One ⌘Z takes both away.
    func addDrawing(_ d: Drawing) {
        guard let item = selected else { return }
        rememberDrawings(); var d = d
        let seconds = Self.drawFreeze
        if seconds > 0, Marks.nearest(d.start, in: item.extras.freezes) == nil {
            item.extras.freezes.append(Freeze(at: d.start, seconds: seconds, auto: true)); item.extras.freezes.sort { $0.at < $1.at }
            var m = item.marks; m.hold(at: d.start); item.drawings = m.drawings   // also what was already drawn on this frame
        }
        let held = Marks.nearest(d.start, in: item.extras.freezes)
        if let held { d.start = held.at; d.end = held.at + Drawing.held }
        item.drawings.append(d); selectedDrawing = d.id
        status = "\(d.kind.rawValue) added at \(TimeFormat.string(d.start))." + (held.map { " It shows while the picture freezes there for \(TimeFormat.string($0.seconds)); drag the edge of the freeze to change that." } ?? " Drag the end of its band to change that.")
    }
    /// Drawings that lost their freeze show for three seconds again instead of a single frame.
    static func settle(_ item: TrimItem) {
        var m = item.marks; m.settle(); if m.drawings != item.drawings { item.drawings = m.drawings }
    }
    /// Drawings on a frozen frame go along when the freeze is moved.
    func moveFreeze(_ id: UUID, to t: Double) {
        guard let item = selected else { return }
        var m = item.marks; m.moveFreeze(id, to: t); guard m != item.marks else { return }
        rememberDrawings(); item.drawings = m.drawings; item.extras = m.extras
    }
    /// The freeze a drawing made, when no other drawing starts on that frame.
    private func ownFreeze(of id: UUID?, _ item: TrimItem) -> Int? {
        guard let d = item.drawings.first(where: { $0.id == id }), let f = item.marks.ownFreeze(d) else { return nil }
        return item.extras.freezes.firstIndex { $0.id == f.id }
    }
    func changeDrawing(_ id: UUID, _ edit: (inout Drawing) -> Void) {
        guard let item = selected, let i = item.drawings.firstIndex(where: { $0.id == id }) else { return }
        var d = item.drawings[i]; edit(&d); guard d != item.drawings[i] else { return }
        rememberDrawings()
        if d.start != item.drawings[i].start, let f = ownFreeze(of: id, item), Marks.nearest(d.start, in: item.extras.freezes) == nil {
            item.extras.freezes[f].at = d.start; item.extras.freezes.sort { $0.at < $1.at }
        }
        item.drawings[i] = d; Self.settle(item)
    }
}

/// Sits over the player: shows what is drawn at this moment, and lets it be drawn, moved and reshaped.
struct DrawingCanvas: NSViewRepresentable {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @ObservedObject var clock: PlayClock
    func makeNSView(context: Context) -> Canvas { Canvas() }
    func updateNSView(_ v: Canvas, context: Context) { v.item = item; v.model = model; v.needsDisplay = true; v.animate(); v.place(); v.window?.invalidateCursorRects(for: v) }

    final class Canvas: NSView, NSTextViewDelegate {
        weak var item: TrimItem?
        weak var model: TrimModel?
        private enum Grab { case new, move, first, second }
        private var grab: Grab?, at = CGPoint.zero, draft: Drawing?, before: [Drawing] = []
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        // Words are typed right on the picture: a double-click on a text, or placing a new one, opens them.
        private var words: (id: UUID, box: NSTextView, before: Marks, item: TrimItem)?   // `item`: the clip they belong to, also when another one comes up
        private lazy var typed: UndoManager = {
            let m = UndoManager()   // undoing changes the box without telling its delegate
            for n in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] { NotificationCenter.default.addObserver(self, selector: #selector(keepWords), name: n, object: m) }
            return m
        }()
        private var styled: (size: CGFloat, color: NSColor)?
        func type(_ id: UUID) {
            finish(); guard let item, let d = item.drawings.first(where: { $0.id == id && $0.kind == .text }), let window else { return }
            let box = NSTextView(frame: .zero); box.isRichText = false; box.allowsUndo = true; box.drawsBackground = false; box.isVerticallyResizable = false
            box.textContainer?.lineFragmentPadding = 0; box.textContainer?.widthTracksTextView = true; box.string = d.text; box.delegate = self; box.setAccessibilityLabel("Words on the video")
            words = (id, box, item.marks, item); model?.endTyping = { [weak self] in self?.finish() }; styled = nil; addSubview(box); place(); window.makeFirstResponder(box); box.selectAll(nil); needsDisplay = true
            model?.status = "Type the words. Click anywhere else, or press Esc, when you're done."
        }
        /// Keeps the typing exactly over the words, which grow and shrink around their middle.
        func place() {
            guard let (id, box, _, _) = words else { return }
            guard !playing, let d = visible().first(where: { $0.id == id }), model?.selectedDrawing == id else { DispatchQueue.main.async { [weak self] in if self?.words?.box === box { self?.finish() } }; return }
            let r = picture, f = DrawingPainter.font(d, r.size), line = NSMutableParagraphStyle(); line.alignment = .center
            let look: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: d.nsColor, .paragraphStyle: line]
            if styled?.size != f.pointSize || styled?.color != d.nsColor {   // not at every key: that would break undo
                styled = (f.pointSize, d.nsColor); box.textContainerInset = DrawingPainter.margin(f); box.insertionPointColor = .white
                box.textStorage?.setAttributes(look, range: NSRange(location: 0, length: box.string.utf16.count))
            }
            box.typingAttributes = look
            box.frame = DrawingPainter.frame(d, r.size).offsetBy(dx: r.minX, dy: r.minY).insetBy(dx: -1, dy: 0)
        }
        override func layout() { super.layout(); place() }
        func undoManager(for view: NSTextView) -> UndoManager? { typed }
        func textDidChange(_ n: Notification) { keepWords() }
        @objc private func keepWords() {
            guard let (id, box, _, item) = words, let i = item.drawings.firstIndex(where: { $0.id == id }) else { return }
            item.drawings[i].text = box.string; place(); needsDisplay = true
        }
        func textDidEndEditing(_ n: Notification) { finish() }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            if s == #selector(cancelOperation(_:)) { finish(); return true }
            return false
        }
        /// One ⌘Z takes back everything typed. A text left empty goes away.
        private func finish() {
            guard let (id, box, before, item) = words else { return }
            words = nil; model?.endTyping = nil; typed.removeAllActions(); if window?.firstResponder === box { window?.makeFirstResponder(nil) }; box.removeFromSuperview(); needsDisplay = true
            guard let i = item.drawings.firstIndex(where: { $0.id == id }), let old = before.drawings.first(where: { $0.id == id }), item.drawings[i].text != old.text else { return }
            if item.drawings[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { item.drawings[i].text = old.text; _ = model?.removeDrawing(id, in: item) }
            else { var m = item.marks; m.drawings[i].text = old.text; model?.remember(m, in: item) }
        }

        /// Where the player puts the picture: as large as fits, centered.
        var picture: CGRect {
            guard let item, item.width > 0, item.height > 0 else { return .zero }
            let s = TrimModel.shown(item), k = min(bounds.width / s.width, bounds.height / s.height)
            return CGRect(x: (bounds.width - s.width * k) / 2, y: (bounds.height - s.height * k) / 2, width: s.width * k, height: s.height * k)
        }
        private func spot(_ e: NSEvent) -> CGPoint {
            let p = convert(e.locationInWindow, from: nil), r = picture; guard r.width > 0 else { return .zero }
            return CGPoint(x: min(1, max(0, (p.x - r.minX) / r.width)), y: min(1, max(0, (p.y - r.minY) / r.height)))
        }
        private func visible() -> [Drawing] { item?.extras.inGap(model?.playhead ?? 0) == true ? [] : item?.drawings.filter { $0.shows(at: model?.playhead ?? 0) } ?? [] }
        // Drawings move only while the video plays. Paused, they're all there, ready to be changed.
        private var timer: Timer?, last: [UUID: Look] = [:]
        private var playing: Bool { model.map { $0.player.rate != 0 || $0.frozen != nil } ?? false }
        /// What is on screen now and how it looks, to the exact moment: `playhead` only moves 20 times a second.
        func looks() -> [(Drawing, Look)] {
            guard let item, let model, playing else { return visible().map { ($0, .full) } }
            let m = item.marks; var t = model.player.currentTime().seconds, p: Double
            if let f = m.freezes.first(where: { $0.id == model.frozen }) { t = f.at; p = m.place(f.at) + min(f.seconds, ProcessInfo.processInfo.systemUptime - model.frozenSince) }
            else {
                if !t.isFinite { t = model.playhead }
                if let f = m.freezes.first(where: { $0.id == model.thawed }), abs(t - f.at) < Marks.near { p = m.place(f.at) + f.seconds + max(0, t - f.at) } else { p = m.place(t) }
            }
            return item.extras.shown(item.drawings).filter { $0.shows(at: t) }.map { d in
                guard d.moves else { return (d, .full) }
                let s = m.span(d); return (d, d.look(after: p - s.from, of: s.to - s.from))
            }
        }
        /// 60 times a second while something may move.
        func animate() {
            guard playing, item?.extras.still == false, item?.drawings.contains(where: \.moves) == true else { timer?.invalidate(); timer = nil; last = [:]; return }
            guard timer == nil else { return }
            let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] t in MainActor.assumeIsolated {
                guard let self, self.window != nil, self.playing else { self?.timer = nil; self?.needsDisplay = true; t.invalidate(); return }
                let now = Dictionary(self.looks().map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
                if now != self.last { self.last = now; self.needsDisplay = true }
            } }
            RunLoop.main.add(t, forMode: .common); timer = t
        }
        private var chosen: Drawing? { visible().first { $0.id == model?.selectedDrawing } }
        private func handles(_ d: Drawing) -> [CGPoint] {
            let s = picture.size, c = DrawingPainter.middle(d, s)
            return d.kind == .text ? [] : [(d.x1, d.y1), (d.x2, d.y2)].map { let p = DrawingPainter.turn(CGPoint(x: $0.0 * s.width, y: $0.1 * s.height), around: c, by: d.angle ?? 0); return CGPoint(x: p.x / s.width, y: p.y / s.height) }
        }
        /// Puts one end of a turned drawing under the mouse while the other stays where it is.
        private func reshape(_ d: inout Drawing, second: Bool, to p: CGPoint) {
            guard let a = d.angle else { if second { d.x2 = p.x; d.y2 = p.y } else { d.x1 = p.x; d.y1 = p.y }; return }
            let s = picture.size, h = handles(d), moved = CGPoint(x: p.x * s.width, y: p.y * s.height), fixed = CGPoint(x: h[second ? 0 : 1].x * s.width, y: h[second ? 0 : 1].y * s.height)
            let c = CGPoint(x: (moved.x + fixed.x) / 2, y: (moved.y + fixed.y) / 2), m = DrawingPainter.turn(moved, around: c, by: -a), f = DrawingPainter.turn(fixed, around: c, by: -a)
            let share = { (q: CGPoint) -> (Double, Double) in (Double(min(1, max(0, q.x / s.width))), Double(min(1, max(0, q.y / s.height)))) }, (one, two) = second ? (f, m) : (m, f)
            (d.x1, d.y1) = share(one); (d.x2, d.y2) = share(two)
        }

        override func draw(_ dirty: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let r = picture; guard r.width > 0 else { return }
            ctx.clip(to: r); ctx.translateBy(x: r.minX, y: r.minY)
            if item?.extras.inGap(model?.playhead ?? 0) == true { ctx.setFillColor(.black); ctx.fill(CGRect(origin: .zero, size: r.size)); return }
            for d in item?.extras.captionDrawings(at: model?.playhead ?? 0) ?? [] { DrawingPainter.paint(d, size: r.size, in: ctx) }
            if let id = words?.id, let d = visible().first(where: { $0.id == id }) {   // just its background, upright while it's typed
                let f = DrawingPainter.frame(d, r.size), c = DrawingPainter.font(d, r.size).pointSize * 0.2
                ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.7)); ctx.addPath(CGPath(roundedRect: f, cornerWidth: c, cornerHeight: c, transform: nil)); ctx.fillPath()
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(2); ctx.stroke(f.insetBy(dx: -3, dy: -3))
            }
            for (d, look) in looks() where d.id != words?.id { DrawingPainter.paint(d, look, size: r.size, in: ctx) }
            if let draft { DrawingPainter.paint(draft, size: r.size, in: ctx) }
            guard let d = chosen, !playing, d.id != words?.id else { return }
            ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.saveGState(); DrawingPainter.turn(ctx, d, r.size); ctx.stroke(DrawingPainter.frame(d, r.size).insetBy(dx: -4, dy: -4)); ctx.restoreGState(); ctx.setLineDash(phase: 0, lengths: [])
            for h in handles(d) {
                let box = CGRect(x: h.x * r.width - 5, y: h.y * r.height - 5, width: 10, height: 10)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: box); ctx.setStrokeColor(NSColor.black.cgColor); ctx.strokeEllipse(in: box)
            }
        }
        override func resetCursorRects() { if model?.drawingTool != nil { addCursorRect(picture, cursor: .crosshair) } }

        private func hits(_ d: Drawing, _ p: CGPoint) -> Bool {
            let s = picture.size, q = DrawingPainter.turn(CGPoint(x: p.x * s.width, y: p.y * s.height), around: DrawingPainter.middle(d, s), by: -(d.angle ?? 0))
            guard d.kind == .arrow else { return DrawingPainter.frame(d, s).insetBy(dx: -6, dy: -6).contains(q) }
            let a = CGPoint(x: d.x1 * s.width, y: d.y1 * s.height), b = CGPoint(x: d.x2 * s.width, y: d.y2 * s.height), l = max(0.01, pow(b.x - a.x, 2) + pow(b.y - a.y, 2))
            let k = min(1, max(0, ((q.x - a.x) * (b.x - a.x) + (q.y - a.y) * (b.y - a.y)) / l))
            return hypot(q.x - a.x - k * (b.x - a.x), q.y - a.y - k * (b.y - a.y)) < DrawingPainter.lineWidth(d, s) + 8
        }

        override func mouseDown(with event: NSEvent) {
            guard let item, let model, item.duration > 0, !model.busy, picture.contains(convert(event.locationInWindow, from: nil)) else { return }
            let moving = model.player.rate != 0; model.stopPlayback()
            if moving { model.seek(model.player.currentTime().seconds) }   // the frame that is really on screen, so the drawing stays on it
            finish()
            let p = spot(event), s = picture.size; at = p; before = item.drawings; grab = nil
            if event.clickCount == 2, let d = visible().last(where: { hits($0, p) }), d.kind == .text { model.selectedDrawing = d.id; type(d.id); return }
            if let d = chosen {   // the selected one can be reshaped or moved even while a tool is on
                let h = handles(d); let near = { (i: Int) in hypot((h[i].x - p.x) * s.width, (h[i].y - p.y) * s.height) < 11 }
                if h.count == 2, near(1) { grab = .second; return }
                if h.count == 2, near(0) { grab = .first; return }
                if model.drawingTool == nil || d.kind == .text, hits(d, p) { grab = .move; return }
            }
            if item.extras.inGap(model.playhead) { model.status = "This is a gap, which stays black. Draw on a part with a picture."; return }
            guard let tool = model.drawingTool else {
                model.selectedDrawing = visible().last { hits($0, p) }?.id
                if model.selectedDrawing != nil { grab = .move } else { model.selectedFreeze = nil }
                return
            }
            let (start, end) = model.drawingTimes(item)
            var new = Drawing(kind: tool, x1: p.x, y1: p.y, x2: p.x, y2: p.y, start: start, end: end, text: tool == .text ? "Text" : "")
            new.paint(model.pen.hex); new.custom = tool == .text ? model.pen.text : model.pen.line; new.enter = model.pen.motion.enter; new.leave = model.pen.motion.leave
            if tool == .text { add(new); model.drawingTool = nil; type(new.id) } else { draft = new; grab = .new }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let item, let grab else { return }
            let p = spot(event)
            if grab == .new { draft?.x2 = p.x; draft?.y2 = p.y; needsDisplay = true; return }
            guard let i = item.drawings.firstIndex(where: { $0.id == model?.selectedDrawing }) else { return }
            switch grab {
            case .first: reshape(&item.drawings[i], second: false, to: p)
            case .second: reshape(&item.drawings[i], second: true, to: p)
            default: item.drawings[i].move(p.x - at.x, p.y - at.y); at = p
            }
        }
        override func mouseUp(with event: NSEvent) {
            defer { grab = nil; draft = nil; needsDisplay = true }
            guard let item else { return }
            if let d = draft {   // a click without a drag draws nothing
                if hypot((d.x2 - d.x1) * picture.width, (d.y2 - d.y1) * picture.height) > 6 { add(d) }
            } else if grab != nil, item.drawings != before { model?.remember(Marks(drawings: before, extras: item.extras, duration: item.duration), in: item) }
        }
        private func add(_ d: Drawing) {
            model?.addDrawing(d)
        }
    }
}

/// The tools that draw on the video.
struct DrawingTools: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    let names: Bool
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Drawing.Kind.allCases) { k in
                Button { model.drawingTool = model.drawingTool == k ? nil : k } label: { if names { Label(k.rawValue, systemImage: k.symbol) } else { Image(systemName: k.symbol).frame(width: 14, height: 14).accessibilityLabel(k.rawValue) } }
                    .tint(model.drawingTool == k ? .accentColor : nil).modifier(Picked(on: model.drawingTool == k))
                    .help(k == .text ? "Text: click the video to place text" : "\(k.rawValue): drag on the video to draw. Click again to stop drawing")
            }
        }.disabled(model.busy)
    }

    struct Picked: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) } }
    }
}

/// A row for each drawing. Its settings are above the list once it's selected.
struct DrawingList: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { ForEach(item.liveDrawings) { row($0) } }
        }.frame(height: min(Double(item.liveDrawings.count), 8.5) * 26)
    }
    private func row(_ d: Drawing) -> some View {
        HStack(spacing: 6) {
            Button { model.selectedDrawing = d.id; model.seek(d.start) } label: {
                HStack(spacing: 8) {
                    Image(systemName: d.kind.symbol).foregroundStyle(Color(nsColor: d.nsColor)).frame(width: 18)
                    Text(TimeFormat.string(d.start)).monospacedDigit().foregroundStyle(.secondary)
                    Text(d.kind == .text ? d.text : d.kind.rawValue).lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Jump to this \(d.kind.rawValue.lowercased()) and select it")
            Button { _ = model.removeDrawing(d.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove this drawing")
        }.frame(height: 26).padding(.horizontal, 4)
            .background(model.selectedDrawing == d.id ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct TimeBox: View {
    let value: Double, set: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text).textFieldStyle(.roundedBorder).controlSize(.small).monospacedDigit().frame(width: 74).focused($focused)
            .onSubmit { commit(); focused = false }
            .onAppear { text = TimeFormat.string(value) }
            .onChange(of: value) { _, v in text = TimeFormat.string(v) }
            .onChange(of: focused) { _, on in if !on { commit() } }
    }
    /// Times show in tenths, so only a time that was really edited is set.
    private func commit() { if text != TimeFormat.string(value), let t = TimeFormat.parse(text) { set(t) }; text = TimeFormat.string(value) }
}
