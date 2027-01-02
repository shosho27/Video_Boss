import SwiftUI
import AppKit

/// What a new drawing starts with. Changing the selected drawing changes this too, so the next one matches.
struct Pen: Equatable { var hex = Drawing.Ink.red.hex, line: Double?, text: Double?, motion = Motions.kept }

/// How new drawings come in and go away. Remembered by the app; drawn on and off unless it was changed.
struct Motions: Codable, Equatable {
    var enter: Motion? = Motion(), leave: Motion? = Motion()
    static var kept: Motions { UserDefaults.standard.data(forKey: "drawMotion").flatMap { try? JSONDecoder().decode(Motions.self, from: $0) }.map { Motions(enter: $0.enter?.checked(leaving: false), leave: $0.leave?.checked(leaving: true)) } ?? Motions() }
    func keep() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "drawMotion") } }
}

/// The colors to pick from. They belong to the app, not to a project.
@MainActor
final class Palette: ObservableObject {
    static let shared = Palette(), most = 24
    static let first = Drawing.Ink.allCases.map(\.hex) + ["#AF52DE", "#FF2D95", "#000000"]
    @Published var colors: [String] { didSet { UserDefaults.standard.set(colors, forKey: "palette") } }
    private init() {
        let kept = (UserDefaults.standard.stringArray(forKey: "palette") ?? []).compactMap { Drawing.color($0).map(Drawing.hex) }
        colors = kept.isEmpty ? Self.first : kept
    }
}

extension TrimModel {
    /// Changes that come in a stream, as from a slider or the color window, count as one for ⌘Z.
    func tune(_ what: String, _ edit: (inout Marks) -> Void) {
        guard let item = selected else { return }
        var m = item.marks; edit(&m); guard m != item.marks else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if lastTune?.what != what || now - (lastTune?.at ?? 0) > 1.5 { remember(item.marks) }
        lastTune = (what, now)
        if m.drawings != item.drawings { item.drawings = m.drawings }
        if m.extras != item.extras { item.extras = m.extras }
    }
    func tuneDrawing(_ id: UUID, _ what: String, _ edit: (inout Drawing) -> Void) {
        tune("\(what) \(id)") { m in if let i = m.drawings.firstIndex(where: { $0.id == id }) { edit(&m.drawings[i]) } }
    }
    var chosenDrawing: Drawing? { selected?.drawings.first { $0.id == selectedDrawing } }
    var chosenFreeze: Freeze? { selectedDrawing == nil ? selected?.extras.freezes.first { $0.id == selectedFreeze } : nil }

    func use(_ hex: String) {
        pen.hex = hex
        if let id = chosenDrawing?.id { tuneDrawing(id, "color") { $0.paint(hex) } }
    }
    func removeFreeze(_ id: UUID?) -> Bool {
        guard let item = selected, item.extras.freezes.contains(where: { $0.id == id }) else { return false }
        change { $0.freezes.removeAll { $0.id == id } }; selectedFreeze = nil; return true
    }
}

/// Settings of whatever is selected, and the lists. Floats over the window or sits at its right edge. H shows and hides it.
struct FloatingPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    let docked: Bool, room: CGSize
    @AppStorage("panelShown") private var shown = true
    @AppStorage("panelDocked") private var wantsDock = true
    @AppStorage("panelRight") private var right = 14.0      // from the right edge
    @AppStorage("panelTop") private var top = 14.0
    @AppStorage("panelList") private var list = Part.markers
    @State private var from: CGPoint?
    @State private var tall = 300.0
    static let width = 300.0, dockRoom = 180 + 460 + width   // a narrower window has no room beside the video

    enum Part: String, CaseIterable { case markers = "Markers", drawings = "Drawings", freezes = "Freezes", voices = "Voiceovers", captions = "Captions"
        var symbol: String { switch self { case .markers: "bookmark"; case .drawings: "pencil.and.outline"; case .freezes: "snowflake"; case .voices: "mic"; case .captions: "captions.bubble" } }
    }

    var body: some View {
        VStack(spacing: 0) {
            title
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    settings.controlSize(.small).font(.callout)
                    Divider()
                    lists
                }.padding(12).background(GeometryReader { g in Color.clear.preference(key: PanelHeight.self, value: g.size.height) })
            }.frame(height: docked ? nil : min(tall, max(120, room.height - 50)))
                .onPreferenceChange(PanelHeight.self) { h in Task { @MainActor in tall = h } }
        }
        .frame(width: Self.width).frame(maxHeight: docked ? .infinity : nil, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor)).background(Blocker())
        .modifier(Edge(docked: docked))
        .offset(x: docked ? 0 : -place.x, y: docked ? 0 : place.y)
        .onChange(of: item.markers.count) { old, new in if new > old { list = .markers } }
        .onChange(of: model.selectedDrawing) { _, id in if id != nil { list = .drawings } }
        .onChange(of: model.selectedFreeze) { _, id in if id != nil { list = .freezes } }
    }

    private var fits: Bool { room.width >= Self.dockRoom }
    /// Kept inside the window, also after the window got smaller.
    private var place: CGPoint { CGPoint(x: min(max(0, right), max(0, room.width - Self.width)), y: min(max(0, top), max(0, room.height - 60))) }

    private var title: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Text(model.chosenDrawing?.kind.rawValue ?? (model.chosenFreeze != nil ? "Freeze" : model.chosenPiece.map { $0.gap ? "Gap" : "Piece" } ?? "New drawings")).font(.headline)
            Spacer()
            Button { wantsDock = !docked } label: { Image(systemName: docked ? "macwindow.on.rectangle" : "sidebar.right") }
                .disabled(!docked && !fits).help(docked ? "Let it float" : fits ? "Keep it at the right edge" : "Make the window wider to keep it at the right edge").accessibilityLabel(docked ? "Float panel" : "Dock panel")
            Button { shown = false } label: { Image(systemName: "xmark") }.help("Hide (H)").accessibilityLabel("Hide panel")
        }.buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("tab")).onChanged { g in
                if from == nil { from = docked ? .zero : place }
                guard let from else { return }
                if docked { if g.translation.width < -40 { right = max(0, -g.translation.width); top = max(0, g.translation.height); wantsDock = false; self.from = CGPoint(x: 0, y: 0) } ; return }
                right = min(max(0, from.x - g.translation.width), max(0, room.width - Self.width)); top = min(max(0, from.y + g.translation.height), max(0, room.height - 60))
            }.onEnded { g in
                if !docked, g.location.x > room.width - 30 { wantsDock = true }
                from = nil
            })
            .help("Drag to move it. Drag it to the right edge of the window to dock it")
    }

    // MARK: Settings

    @ViewBuilder private var settings: some View {
        if let d = model.chosenDrawing { DrawingSettings(d: d, item: item, model: model).id(d.id) }
        else if let f = model.chosenFreeze { freeze(f).id(f.id) }
        else if let p = model.chosenPiece { piece(p) }
        else {
            VStack(alignment: .leading, spacing: 10) {
                Swatches(model: model, now: model.pen.hex)
                Dial("Thickness", model.pen.line ?? Drawing.Size.medium.points(.arrow), Drawing.lines) { model.pen.line = $0 }
                Dial("Text size", model.pen.text ?? Drawing.Size.medium.points(.text), Drawing.fonts) { model.pen.text = $0 }
                MotionSettings(item: item, model: model, d: nil)
                Text("Click a drawing or a freeze to change it.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func piece(_ p: VideoPiece) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(TimeFormat.string(p.from)) to \(TimeFormat.string(p.to)), \(TimeFormat.string(p.to - p.from)) long").monospacedDigit()
            Button(p.gap ? "Close the gap" : "Take it out") { _ = model.removePiece(gap: false) }.help("Everything after it moves up (Delete)")
            if !p.gap { Button("Take it out and leave a gap") { _ = model.removePiece(gap: true) }.help("The gap plays black and silent (Option-Delete)") }
        }.controlSize(.small).disabled(model.busy)
    }
    private func freeze(_ f: Freeze) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Dial("Freezes for", f.seconds, 0.5...15, most: Freeze.longest, decimals: 1, unit: "s") { v in model.tuneFreeze(f.id, v) }
            HStack { Text("Frame").frame(width: Dial.label, alignment: .leading); TimeBox(value: f.at) { t in model.moveFreeze(f.id, to: t) }; Spacer() }
            Button("Remove freeze") { _ = model.removeFreeze(f.id) }
        }.controlSize(.small)
    }

    // MARK: Lists

    private var lists: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $list) { ForEach(Part.allCases, id: \.self) { Image(systemName: $0.symbol).accessibilityLabel($0.rawValue).help($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            let n = count(list)
            HStack { Text(list.rawValue).font(.headline); if n > 0 { Text("\(n)").foregroundStyle(.secondary) }; Spacer() }
            switch list {
            case .markers: if n > 0 { MarkerList(item: item, model: model) } else { none("Press M to add one at the frame on screen.") }
            case .drawings: if n > 0 { DrawingList(item: item, model: model) } else { none("Pick Arrow, Circle, Box or Text above the timeline.") }
            case .freezes: if n > 0 { ExtrasList(item: item, model: model, part: list) } else { none("Click Freeze above the timeline.") }
            case .voices: if n > 0 { ExtrasList(item: item, model: model, part: list) } else { none("Use Record voice or Audio file below the timeline.") }
            case .captions: if n > 0 { ExtrasList(item: item, model: model, part: list) } else { none("Use Captions below the timeline.") }
            }
        }
    }
    private func none(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func count(_ p: Part) -> Int {
        switch p { case .markers: item.liveMarkers.count; case .drawings: item.liveDrawings.count; case .freezes: item.marks.freezes.count; case .voices: item.extras.voices.count; case .captions: item.extras.captions.count }
    }

    private struct Edge: ViewModifier {
        let docked: Bool
        func body(content: Content) -> some View {
            content.clipShape(RoundedRectangle(cornerRadius: docked ? 0 : 10))
                .overlay(alignment: .leading) { Rectangle().fill(.gray.opacity(docked ? 0.3 : 0)).frame(width: 1).allowsHitTesting(false) }
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.gray.opacity(docked ? 0 : 0.4)).allowsHitTesting(false))
                .shadow(color: .black.opacity(docked ? 0 : 0.35), radius: 10, y: 3)
        }
    }
}
/// Stops clicks on the panel's empty parts from reaching the video under it.
private struct Blocker: NSViewRepresentable {
    final class Wall: NSView {
        override func mouseDown(with event: NSEvent) {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
    }
    func makeNSView(context: Context) -> Wall { Wall() }
    func updateNSView(_ v: Wall, context: Context) {}
}
private struct PanelHeight: PreferenceKey { static let defaultValue = 0.0; static func reduce(value: inout Double, nextValue: () -> Double) { value = max(value, nextValue()) } }

extension TrimModel {
    func tuneFreeze(_ id: UUID, _ seconds: Double) {
        tune("freeze \(id)") { m in if let i = m.extras.freezes.firstIndex(where: { $0.id == id }) { m.extras.freezes[i].seconds = min(Freeze.longest, max(Marks.shortest, seconds)) } }
    }
}

/// The selected drawing: words, color, size, rotation and when it shows.
private struct DrawingSettings: View {
    let d: Drawing
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel

    var body: some View {
        let f = item.marks.freeze(on: d.start)
        VStack(alignment: .leading, spacing: 10) {
            if d.kind == .text {
                TextField("Words to show", text: Binding(get: { item.drawings.first { $0.id == d.id }?.text ?? "" }, set: { v in model.tuneDrawing(d.id, "words") { $0.text = v } })).textFieldStyle(.roundedBorder).onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
            }
            Swatches(model: model, now: d.paintHex)
            Dial(d.kind == .text ? "Text size" : "Thickness", d.points, d.kind == .text ? Drawing.fonts : Drawing.lines) { v in
                model.tuneDrawing(d.id, "size") { $0.custom = v }; if d.kind == .text { model.pen.text = v } else { model.pen.line = v }
            }
            Dial("Rotation", d.angle ?? 0, -180...180, unit: "°") { v in model.tuneDrawing(d.id, "angle") { $0.angle = v == 0 ? nil : v } }
            HStack {
                Text("Starts").frame(width: Dial.label, alignment: .leading)
                TimeBox(value: d.start) { t in model.changeDrawing(d.id) { if $0.isHeld { $0.start = min(max(0, t), item.duration - 0.05); $0.end = $0.start + Drawing.held } else { $0.start = min(max(0, t), $0.end - 0.1) } } }
                Spacer()
            }
            if let f {
                Dial("Freezes for", f.seconds, 0.5...15, most: Freeze.longest, decimals: 1, unit: "s") { v in model.tuneFreeze(f.id, v) }
                    .help("How long the frame stays. Every drawing on it stays at least that long")
                Dial("Then stays", d.isHeld ? 0 : d.end - d.start, 0...10, most: max(0, item.duration - d.start), decimals: 1, unit: "s") { v in
                    model.tuneDrawing(d.id, "end") { $0.end = v < Marks.shortest ? $0.start + Drawing.held : min(item.duration, $0.start + v) }
                }.help("How long it stays after the video moves again")
            } else {
                Dial("Shows for", d.end - d.start, 0.1...15, most: max(0.1, item.duration - d.start), decimals: 1, unit: "s") { v in
                    model.tuneDrawing(d.id, "end") { $0.end = min(max(item.duration, $0.start + Marks.shortest), $0.start + max(Marks.shortest, v)) }
                }
            }
            MotionSettings(item: item, model: model, d: d)
            Button("Remove \(d.kind.rawValue.lowercased())") { _ = model.removeDrawing(d.id) }.controlSize(.small)
        }
    }
}

/// How the selected drawing, or else every new one, comes in and goes away.
private struct MotionSettings: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    let d: Drawing?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("Animation").fontWeight(.semibold); Spacer()
                if let d { Button { play(d) } label: { Label("Play", systemImage: "play.fill") }.help("Plays from this drawing's start") }
            }
            part("Comes in", false); part("Goes away", true)
            if let d, item.drawings.count > 1 {
                Button("Use for every drawing") { model.tune("all motion") { m in for i in m.drawings.indices { m.drawings[i].enter = d.enter; m.drawings[i].leave = d.leave } } }
                    .help("Gives every drawing in this video this animation")
            }
            Toggle("Animate drawings in this video", isOn: Binding(get: { !item.extras.still }, set: { on in model.tune("still") { $0.extras.still = !on } }))
                .toggleStyle(.checkbox).help("Off, every drawing in this video is simply there and gone. Their settings are kept")
        }
    }
    @ViewBuilder private func part(_ name: String, _ leaving: Bool) -> some View {
        let now = d.map { leaving ? $0.leave : $0.enter } ?? (leaving ? model.pen.motion.leave : model.pen.motion.enter)
        HStack {
            Text(name).frame(width: Dial.label, alignment: .leading)
            Menu(now.map { title($0.style, leaving) } ?? "None") {
                ForEach(leaving ? Motion.Style.leaving : Motion.Style.allCases) { s in Button(title(s, leaving)) { set(leaving) { var m = $0 ?? Motion(); m.style = s; return m } } }
                Divider()
                Button("None") { set(leaving) { _ in nil } }
            }.fixedSize().accessibilityLabel(name)
            if let m = now, m.style.travels {
                Menu("\(leaving ? "To" : "From") \(m.side.rawValue.lowercased())") { ForEach(Motion.Side.allCases) { s in Button(s.rawValue) { set(leaving) { var m = $0 ?? Motion(); m.side = s; return m } } } }.fixedSize()
            }
            Spacer(minLength: 0)
        }
        if let m = now {
            Dial("Takes", m.seconds, Motion.times.lowerBound...3, most: Motion.times.upperBound, decimals: 1, unit: "s") { v in set(leaving) { var m = $0 ?? Motion(); m.seconds = v; return m } }
            if m.style != .overshoot, m.style != .bounce {
                HStack {
                    Text("Easing").frame(width: Dial.label, alignment: .leading)
                    Menu(m.ease.label) { ForEach(Motion.Ease.allCases) { e in Button(e.label) { set(leaving) { var m = $0 ?? Motion(); m.ease = e; return m } } } }.fixedSize()
                }
            }
        }
    }
    private func title(_ s: Motion.Style, _ leaving: Bool) -> String { s == .draw ? (leaving ? "Draw off" : "Draw on") : s.rawValue }
    /// The selected drawing and the next new one.
    private func set(_ leaving: Bool, _ change: (Motion?) -> Motion?) {
        if let d { model.tuneDrawing(d.id, leaving ? "leave" : "enter") { x in if leaving { x.leave = change(x.leave); model.pen.motion.leave = x.leave } else { x.enter = change(x.enter); model.pen.motion.enter = x.enter } } }
        else if leaving { model.pen.motion.leave = change(model.pen.motion.leave) } else { model.pen.motion.enter = change(model.pen.motion.enter) }
    }
    private func play(_ d: Drawing) { model.stopPlayback(); model.seek(d.start); model.stopAtRangeEnd(nil); model.player.play() }
}

/// A slider and a number box for the same value. The box can go past the slider, up to `most`.
struct Dial: View {
    static let label = 74.0
    let name: String, value: Double, range: ClosedRange<Double>, most: Double, decimals: Int, unit: String, set: (Double) -> Void
    init(_ name: String, _ value: Double, _ range: ClosedRange<Double>, most: Double? = nil, decimals: Int = 0, unit: String = "", set: @escaping (Double) -> Void) {
        self.name = name; self.value = value; self.range = range; self.most = most ?? range.upperBound; self.decimals = decimals; self.unit = unit; self.set = set
    }
    @State private var text = ""
    @FocusState private var focused: Bool
    private var shown: String { let s = String(format: "%.\(decimals)f", value); return Double(s) == 0 ? String(format: "%.\(decimals)f", 0.0) : s }
    private func round(_ v: Double) -> Double { let k = pow(10, Double(decimals)); return (v * k).rounded() / k }

    var body: some View {
        HStack(spacing: 8) {
            Text(name).frame(width: Self.label, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: { v in let r = round(v); if r != round(value) { set(r) } }), in: range).accessibilityLabel(name)
            TextField("", text: $text).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 48).focused($focused).accessibilityLabel(name)
                .onSubmit { commit(); focused = false }.onAppear { text = shown }.onChange(of: shown) { text = shown }
                .onChange(of: focused) { _, on in if !on { commit() } }
            Text(unit).foregroundStyle(.secondary).frame(width: 10, alignment: .leading)
        }.controlSize(.small)
    }
    private func commit() {
        if text != shown, let v = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), v.isFinite { set(round(min(max(v, range.lowerBound), max(most, range.lowerBound)))) }
        text = shown
    }
}

/// Click a color to use it. The last one clicked can be changed to any color, and stays changed.
private struct Swatches: View {
    @ObservedObject var model: TrimModel
    @ObservedObject private var palette = Palette.shared
    let now: String
    init(model: TrimModel, now: String) { self.model = model; self.now = now }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 7), count: 10), alignment: .leading, spacing: 7) {
                ForEach(Array(palette.colors.enumerated()), id: \.offset) { i, hex in
                    Button { model.use(hex) } label: {
                        RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: Drawing.color(hex) ?? .red)).frame(width: 20, height: 20)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.gray.opacity(0.6)))
                            .overlay { if i == palette.colors.lastIndex(of: now) { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2).padding(-3) } }
                    }.buttonStyle(.plain).help("\(Drawing.Ink.allCases.first { $0.hex == hex }?.rawValue ?? hex). Right-click to remove it").accessibilityLabel("Color \(hex)")
                        .contextMenu {
                            Button("Remove from palette") { if palette.colors.count > 1, palette.colors.indices.contains(i) { palette.colors.remove(at: i) } }.disabled(palette.colors.count < 2)
                            Button("Put back the first colors") { palette.colors = Palette.first }
                        }
                }
            }
            HStack(spacing: 8) {
                ColorPicker(palette.colors.contains(now) ? "Change this color" : "Color", selection: Binding(get: { Color(nsColor: Drawing.color(now) ?? .red) }, set: { c in
                    let new = Drawing.hex(NSColor(c)); guard new != now else { return }
                    // The color window sends these faster than the panel redraws, so this asks for the color as it is at this moment.
                    if let i = palette.colors.lastIndex(of: model.chosenDrawing?.paintHex ?? model.pen.hex) { palette.colors[i] = new }
                    model.use(new)
                }), supportsOpacity: false)
                Spacer()
                Button { palette.colors.append(now) } label: { Label("Add", systemImage: "plus") }.disabled(palette.colors.count >= Palette.most)
                    .help("Adds a copy of this color, so you can change one and keep the other")
            }.controlSize(.small)
        }
    }
}
