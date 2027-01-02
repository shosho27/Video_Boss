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
    func remember(_ m: Marks) {
        guard let item = selected else { return }
        item.past.append((m.drawings, m.extras)); if item.past.count > 100 { item.past.removeFirst() }
    }
    func undoDrawing() -> Bool {
        guard let item = selected, let last = item.past.popLast() else { return false }
        item.drawings = last.drawings; item.extras = last.extras; status = "Undid the last change"; return true
    }
    /// From the frame on screen for three seconds, or the last three seconds near the end.
    func drawingTimes(_ item: TrimItem) -> (Double, Double) {
        let start = max(0, min(playhead, item.duration - 0.5)); return (start, min(item.duration, start + 3))
    }
    func removeDrawing(_ id: UUID?) -> Bool {
        guard let item = selected, item.drawings.contains(where: { $0.id == id }) else { return false }
        rememberDrawings()
        if let i = ownFreeze(of: id, item) { item.extras.freezes.remove(at: i) }
        item.drawings.removeAll { $0.id == id }; selectedDrawing = nil; return true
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
        if seconds > 0, !item.extras.freezes.contains(where: { abs($0.at - d.start) < 0.02 }) {
            item.extras.freezes.append(Freeze(at: d.start, seconds: seconds, auto: true)); item.extras.freezes.sort { $0.at < $1.at }
            var m = item.marks; m.hold(at: d.start); item.drawings = m.drawings   // also what was already drawn on this frame
        }
        let held = item.extras.freezes.first { abs($0.at - d.start) < 0.02 }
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
        guard let d = item.drawings.first(where: { $0.id == id }), !item.drawings.contains(where: { $0.id != id && abs($0.start - d.start) < 0.02 }) else { return nil }
        return item.extras.freezes.firstIndex { $0.auto == true && abs($0.at - d.start) < 0.02 }
    }
    func changeDrawing(_ id: UUID, _ edit: (inout Drawing) -> Void) {
        guard let item = selected, let i = item.drawings.firstIndex(where: { $0.id == id }) else { return }
        var d = item.drawings[i]; edit(&d); guard d != item.drawings[i] else { return }
        rememberDrawings()
        if d.start != item.drawings[i].start, let f = ownFreeze(of: id, item), !item.extras.freezes.contains(where: { abs($0.at - d.start) < 0.02 }) {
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
    func updateNSView(_ v: Canvas, context: Context) { v.item = item; v.model = model; v.needsDisplay = true; v.window?.invalidateCursorRects(for: v) }

    final class Canvas: NSView {
        weak var item: TrimItem?
        weak var model: TrimModel?
        private enum Grab { case new, move, first, second }
        private var grab: Grab?, at = CGPoint.zero, draft: Drawing?, before: [Drawing] = []
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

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
        private func visible() -> [Drawing] { item?.drawings.filter { $0.shows(at: model?.playhead ?? 0) } ?? [] }
        private var chosen: Drawing? { visible().first { $0.id == model?.selectedDrawing } }
        private func handles(_ d: Drawing) -> [CGPoint] { d.kind == .text ? [] : [CGPoint(x: d.x1, y: d.y1), CGPoint(x: d.x2, y: d.y2)] }

        override func draw(_ dirty: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let r = picture; guard r.width > 0 else { return }
            ctx.clip(to: r); ctx.translateBy(x: r.minX, y: r.minY)
            for d in (item?.extras.captionDrawings(at: model?.playhead ?? 0) ?? []) + visible() + (draft.map { [$0] } ?? []) { DrawingPainter.paint(d, size: r.size, in: ctx) }
            guard let d = chosen, model?.isPlaying == false else { return }
            ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(DrawingPainter.frame(d, r.size).insetBy(dx: -4, dy: -4)); ctx.setLineDash(phase: 0, lengths: [])
            for h in handles(d) {
                let box = CGRect(x: h.x * r.width - 5, y: h.y * r.height - 5, width: 10, height: 10)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: box); ctx.setStrokeColor(NSColor.black.cgColor); ctx.strokeEllipse(in: box)
            }
        }
        override func resetCursorRects() { if model?.drawingTool != nil { addCursorRect(picture, cursor: .crosshair) } }

        private func hits(_ d: Drawing, _ p: CGPoint) -> Bool {
            let s = picture.size, q = CGPoint(x: p.x * s.width, y: p.y * s.height)
            guard d.kind == .arrow else { return DrawingPainter.frame(d, s).insetBy(dx: -6, dy: -6).contains(q) }
            let a = CGPoint(x: d.x1 * s.width, y: d.y1 * s.height), b = CGPoint(x: d.x2 * s.width, y: d.y2 * s.height), l = max(0.01, pow(b.x - a.x, 2) + pow(b.y - a.y, 2))
            let k = min(1, max(0, ((q.x - a.x) * (b.x - a.x) + (q.y - a.y) * (b.y - a.y)) / l))
            return hypot(q.x - a.x - k * (b.x - a.x), q.y - a.y - k * (b.y - a.y)) < DrawingPainter.lineWidth(d, s) + 8
        }

        override func mouseDown(with event: NSEvent) {
            guard let item, let model, item.duration > 0, !model.busy, picture.contains(convert(event.locationInWindow, from: nil)) else { return }
            let moving = model.player.rate != 0; model.stopPlayback()
            if moving { model.seek(model.player.currentTime().seconds) }   // the frame that is really on screen, so the drawing stays on it
            let p = spot(event), s = picture.size; at = p; before = item.drawings; grab = nil
            if let d = chosen {   // the selected one can be reshaped or moved even while a tool is on
                let h = handles(d); let near = { (i: Int) in hypot((h[i].x - p.x) * s.width, (h[i].y - p.y) * s.height) < 11 }
                if h.count == 2, near(1) { grab = .second; return }
                if h.count == 2, near(0) { grab = .first; return }
                if model.drawingTool == nil || d.kind == .text, hits(d, p) { grab = .move; return }
            }
            guard let tool = model.drawingTool else {
                model.selectedDrawing = visible().last { hits($0, p) }?.id
                if model.selectedDrawing != nil { grab = .move }
                return
            }
            let (start, end) = model.drawingTimes(item)
            let new = Drawing(kind: tool, x1: p.x, y1: p.y, x2: p.x, y2: p.y, start: start, end: end, color: model.drawingInk, size: model.drawingSize, text: tool == .text ? "Text" : "")
            if tool == .text { add(new); model.drawingTool = nil; model.typeInto = new.id } else { draft = new; grab = .new }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let item, let grab else { return }
            let p = spot(event)
            if grab == .new { draft?.x2 = p.x; draft?.y2 = p.y; needsDisplay = true; return }
            guard let i = item.drawings.firstIndex(where: { $0.id == model?.selectedDrawing }) else { return }
            switch grab {
            case .first: item.drawings[i].x1 = p.x; item.drawings[i].y1 = p.y
            case .second: item.drawings[i].x2 = p.x; item.drawings[i].y2 = p.y
            default: item.drawings[i].move(p.x - at.x, p.y - at.y); at = p
            }
        }
        override func mouseUp(with event: NSEvent) {
            defer { grab = nil; draft = nil; needsDisplay = true }
            guard let item else { return }
            if let d = draft {   // a click without a drag draws nothing
                if hypot((d.x2 - d.x1) * picture.width, (d.y2 - d.y1) * picture.height) > 6 { add(d) }
            } else if grab != nil, item.drawings != before { item.past.append((before, item.extras)) }
        }
        private func add(_ d: Drawing) {
            model?.addDrawing(d)
        }
    }
}

/// The tools that draw on the video, with their color and size.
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
            Menu { ForEach(Drawing.Ink.allCases) { c in Button(c.rawValue) { model.drawingInk = c; if let id = model.selectedDrawing { model.changeDrawing(id) { $0.color = c } } } } }
                label: { Text("●").foregroundStyle(Color(nsColor: model.drawingInk.color)) + Text(" \(model.drawingInk.rawValue)") }.fixedSize().help("Color, also for the selected drawing")
            Menu(model.drawingSize.rawValue) { ForEach(Drawing.Size.allCases) { s in Button(s.rawValue) { model.drawingSize = s; if let id = model.selectedDrawing { model.changeDrawing(id) { $0.size = s } } } } }
                .fixedSize().help("Line thickness and text size, also for the selected drawing")
        }.disabled(model.busy)
    }

    private struct Picked: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) } }
    }
}

/// A row for each drawing with its times and words.
struct DrawingPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @FocusState private var typing: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !item.drawings.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) { ForEach(item.drawings) { row($0) } }.padding(.trailing, 6)
                }.frame(height: min(Double(item.drawings.count), 4.5) * 26)
            }
        }
        .onChange(of: model.typeInto) { _, id in if let id { DispatchQueue.main.async { typing = id; model.typeInto = nil } } }
    }

    private func row(_ d: Drawing) -> some View {
        HStack(spacing: 6) {
            Button { model.selectedDrawing = d.id; model.seek(d.start) } label: { Image(systemName: d.kind.symbol).foregroundStyle(Color(nsColor: d.color.color)).frame(width: 18) }
                .buttonStyle(.borderless).help("Jump to this \(d.kind.rawValue.lowercased()) and select it")
            TimeBox(value: d.start) { t in
                model.changeDrawing(d.id) { if $0.isHeld { $0.start = min(max(0, t), item.duration - 0.05); $0.end = $0.start + Drawing.held } else { $0.start = min(max(0, t), $0.end - 0.1) } }
            }.help("When it appears")
            if d.isHeld {
                Menu("while frozen") { Button("Keep it 3 seconds longer") { model.changeDrawing(d.id) { $0.end = min(item.duration, $0.start + Drawing.lasting) } } }
                    .controlSize(.small).fixedSize().help("It goes away when the freeze ends. Drag the freeze's edge on the timeline to change its length")
            } else {
                Text("–")
                TimeBox(value: d.end) { t in model.changeDrawing(d.id) { $0.end = max(min(item.duration, t), $0.start + 0.1) } }.help("When it goes away")
            }
            if d.kind == .text {
                TextField("Words to show", text: Binding(get: { item.drawings.first { $0.id == d.id }?.text ?? "" }, set: { v in
                    if let i = item.drawings.firstIndex(where: { $0.id == d.id }) { item.drawings[i].text = v }
                })).textFieldStyle(.roundedBorder).controlSize(.small).focused($typing, equals: d.id)
                    .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
            } else { Text(d.kind.rawValue).foregroundStyle(.secondary); Spacer(minLength: 0) }
            Button { _ = model.removeDrawing(d.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove this drawing")
        }.frame(height: 26).padding(.leading, 4)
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
