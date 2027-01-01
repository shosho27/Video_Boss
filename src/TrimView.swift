import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.player = player; v.controlsStyle = .none; v.videoGravity = .resizeAspect; return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}

struct TrimView: View {
    @EnvironmentObject var log: SessionLog
    @EnvironmentObject var app: AppState
    @ObservedObject var model: TrimModel
    @State private var dropTargeted = false

    var body: some View {
        HSplitView {
            queue.frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
            editor.frame(minWidth: 460)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.add([url]) } }
                }
            }
            return true
        }
        .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3) } }
        .background(EditKeys(model: model, active: app.tab == 2))
        .onAppear { model.log = log; takePending() }
        .onChange(of: app.pendingTrim) { _, _ in takePending() }
        .onChange(of: model.lastOutputs) { _, files in for f in files.reversed() { app.remember(f, in: \.clips) } }
    }

    private func takePending() {
        guard let last = app.pendingTrim.last else { return }
        model.add(app.pendingTrim); app.pendingTrim = []
        // Show the video that was sent, also when others were open or it was already in the queue.
        if let item = model.items.first(where: { $0.url == last }), item.id != model.selectedID { model.select(item.id) }
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button(model.items.isEmpty ? "Open videos…" : "+ Add") { model.openVideos() }.disabled(model.busy)
                Spacer()
                ProjectMenu(model: model)
            }
            if let p = model.projectURL { Text(p.deletingPathExtension().lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(p.path) }
            HStack {
                SharedVideosMenu(app: app, tab: 2) { app.sendToTrim($0) }.disabled(model.busy)
                Spacer()
            }
            List(selection: Binding(get: { model.selectedID }, set: { model.select($0) })) {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    QueueRow(item: item, number: index + 1).tag(item.id)
                        .contextMenu {
                            Button("Move up") { model.move(item.id, by: -1) }.disabled(index == 0)
                            Button("Move down") { model.move(item.id, by: 1) }.disabled(index == model.items.count - 1)
                            Divider()
                            Button("Remove") { model.remove(item.id) }
                        }
                }
                .onMove { model.move(from: $0, to: $1) }
            }
            .listStyle(.inset)
            .frame(maxHeight: model.selected == nil ? .infinity : Double(min(model.items.count, 5)) * 50 + 16)   // the chapters get the rest
            if model.items.isEmpty {
                Text("Or drop videos here.").font(.caption).foregroundStyle(.secondary)
            } else if model.items.count >= 2 {
                Toggle("Apply to all \(model.items.count) videos", isOn: $model.batchMode).disabled(model.busy)
                    .help("Save clip, Compress and Export frames run on every queued video, one after another, each with its own trim")
                Button("Combine all (\(model.items.count))") { model.combine() }
                    .disabled(model.busy).frame(maxWidth: .infinity)
                Text("Joins the videos in this order, each trimmed. Drag to reorder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let item = model.selected { Divider(); ChapterSidebar(item: item, model: model).padding(.top, 2) }
        }.padding(8)
    }

    @ViewBuilder private var editor: some View {
        if let item = model.selected {
            ItemEditor(item: item, model: model)
        } else {
            VStack(spacing: 8) {
                Text("Trim & Prepare").font(.title3.bold())
                Text("Open videos, or send one from the Download tab.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct QueueRow: View {
    @ObservedObject var item: TrimItem
    let number: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(number). \(item.name)").lineLimit(1).truncationMode(.middle)
            Text(item.loadError ?? (item.duration > 0 ? "\(TimeFormat.string(item.start))–\(TimeFormat.string(item.end))" : "Loading…"))
                .font(.caption).foregroundStyle(item.loadError == nil ? Color.secondary : Color.red)
            if let r = item.result {
                Text(r).font(.caption).lineLimit(2).foregroundStyle(item.resultFailed ? Color.red : Color.green)
            }
        }
    }
}

private struct ItemEditor: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @EnvironmentObject var app: AppState
    @AppStorage("videoHeight") private var chosenHeight = 0.0   // 0 = fill the space the controls leave
    @State private var heightAtDragStart: Double?
    @State private var controlsHeight = 0.0

    var body: some View {
        GeometryReader { space in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        PlayerView(player: model.player).frame(height: videoHeight(in: space.size.height)).background(Color.black)
                            .overlay { DrawingCanvas(item: item, model: model) }
                        resizeHandle(in: space.size.height)
                        controls.background(GeometryReader { g in Color.clear.preference(key: ControlsHeight.self, value: g.size.height) })
                    }.padding(10)
                }
                .onPreferenceChange(ControlsHeight.self) { h in Task { @MainActor in controlsHeight = h } }
                .onChange(of: model.busy) { _, busy in   // a big video can push the progress bar out of view
                    if busy { DispatchQueue.main.async { withAnimation { scroll.scrollTo("compress") } } }
                }
            }
        }
    }

    private static let handleHeight = 16.0, smallest = 140.0

    private func videoHeight(in space: Double) -> Double {
        let most = max(Self.smallest, space - 20 - Self.handleHeight)   // the handle always stays on screen
        return min(most, max(Self.smallest, chosenHeight > 0 ? chosenHeight : space - 20 - Self.handleHeight - controlsHeight))
    }

    private func resizeHandle(in space: Double) -> some View {
        ResizeHandle(
            began: { heightAtDragStart = videoHeight(in: space) },
            moved: { dy in
                let from = heightAtDragStart ?? videoHeight(in: space)
                chosenHeight = min(max(Self.smallest, from + dy), max(Self.smallest, space - 20 - Self.handleHeight))
            },
            ended: { heightAtDragStart = nil },
            reset: { chosenHeight = 0 })
            .frame(height: Self.handleHeight)
            .overlay { Capsule().fill(Color.secondary.opacity(heightAtDragStart == nil ? 0.5 : 0.9)).frame(width: 56, height: 5).allowsHitTesting(false) }
            .help("Drag to make the video bigger or smaller. Double-click to fit it to the window")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TrimStrip(item: item, model: model).frame(height: 64)
                .onChange(of: model.playhead) { old, new in item.follow(from: old, to: new, playing: model.isPlaying) }
            TimelineZoomBar(item: item, model: model)
            HStack(spacing: 14) {
                Button(model.isPlaying || model.frozen != nil ? "Pause" : "Play range") { model.togglePlay() }.keyboardShortcut(.space, modifiers: [])
                Text(TimeFormat.string(model.playhead)).monospacedDigit().foregroundStyle(.secondary)
                if model.speed != 0 && model.speed != 1 { Text("\(Int(model.speed))×").monospacedDigit().foregroundStyle(.orange) }
                Button { model.rotate(-1) } label: { Image(systemName: "rotate.left") }
                    .disabled(model.busy || item.duration == 0).help("Rotate 90° anticlockwise")
                Button { model.rotate(1) } label: { Image(systemName: "rotate.right") }
                    .disabled(model.busy || item.duration == 0).help("Rotate 90° clockwise. Applies to Save clip, Split, Combine, Compress and frames")
                if item.turns != 0 { Text("\(item.turns * 90)°").foregroundStyle(.orange).monospacedDigit() }
                Button("Save frame") { model.saveFrame() }.disabled(model.busy || item.duration == 0)
                    .help("Saves the frame under the playhead at full resolution as \(model.imageFormat.rawValue)")
                Spacer()
                Text("Clip length \(TimeFormat.string(item.savedLength))").monospacedDigit()
                Button("Reset") { model.resetRange() }
            }
            HStack(alignment: .top, spacing: 24) {
                TimeEditor(label: "Start", value: item.start, set: model.setStart)
                TimeEditor(label: "End", value: item.end, set: model.setEnd)
                Text("J back · K pause · L play\nJ or L again: faster, up to 8×\nI start · O end · M marker\n↑ ↓ previous or next marker\n← → 1 frame · with Shift, 10 frames\n− + or [ ] zoom the timeline")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Add marker (M)") { model.addMarker() }.fixedSize().disabled(item.duration == 0)
                Menu("Find scenes") {
                    ForEach(SceneSensitivity.allCases) { s in Button(s.label) { model.findScenes(s) } }
                } primaryAction: { model.findScenes(.normal) }
                    .fixedSize().disabled(model.busy || item.duration == 0)
                    .help("Puts a marker at every cut in the trimmed range. Click the arrow for fewer or more")
                Text(item.markers.isEmpty ? "No markers" : "\(model.splitCount(item)) part\(model.splitCount(item) == 1 ? "" : "s")")
                    .foregroundStyle(.secondary).lineLimit(1)
                if !item.markers.isEmpty { Button("Clear") { model.clearMarkers() }.controlSize(.small) }
                Spacer()
                Button("Split at markers") { model.splitAtMarkers() }.fixedSize().disabled(model.busy || model.splitCount(item) < 2)
            }
            if !item.markers.isEmpty { MarkerList(item: item, model: model) }
            DrawingPanel(item: item, model: model)
            ExtrasPanel(item: item, model: model)
            HStack {
                Button(model.batchMode && model.items.count >= 2 ? "Save all clips (\(model.items.count))" : item.height > 0 ? "Save clip (original \(min(item.width, item.height))p)" : "Save clip") { model.saveClip() }.disabled(model.busy || item.duration == 0)
                    .help("Keeps the video's own resolution. To make it smaller, pick a size below and click Compress MP4")
                Button("Transcribe") { model.player.pause(); app.sendToTranscript(item.url) }.disabled(item.duration == 0)
                    .help("Opens the whole video in Transcript. For just a part, save the clip and pick it there under From another tab")
                Spacer()
                ShareButton(urls: model.lastOutputs)
                Button("Show in Finder") { model.reveal() }.disabled(model.lastOutput == nil)
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            CompressPanel(item: item, model: model).id("compress")
            FramesPanel(item: item, model: model)
            MoreFilesPanel(item: item, model: model)
        }
    }
}

/// Plain mouse handling, so the drag keeps working while the handle itself moves with the video.
private struct ResizeHandle: NSViewRepresentable {
    let began: () -> Void, moved: (Double) -> Void, ended: () -> Void, reset: () -> Void
    func makeNSView(context: Context) -> Grip { let v = Grip(); v.owner = self; return v }
    func updateNSView(_ v: Grip, context: Context) { v.owner = self }

    final class Grip: NSView {
        var owner: ResizeHandle?
        private var startY = 0.0
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { owner?.reset(); return }
            startY = event.locationInWindow.y; owner?.began()
        }
        override func mouseDragged(with event: NSEvent) { if event.clickCount < 2 { owner?.moved(startY - event.locationInWindow.y) } }
        override func mouseUp(with event: NSEvent) { owner?.ended() }
    }
}

private struct ControlsHeight: PreferenceKey {
    static let defaultValue = 0.0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = max(value, nextValue()) }
}

/// Thumbnail strip with draggable start/end handles; dragging inside scrubs the playhead.
private struct TrimStrip: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    private let handle: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let d = max(item.duration, 0.001), from = item.viewStart, to = item.viewEnd
            let x = { (t: Double) -> CGFloat in CGFloat((min(max(from, t), to) - from) / item.viewSpan) * w }   // things past the edges stop there
            let t = { (px: CGFloat) -> Double in min(d, from + Double(min(max(0, px), w) / w) * item.viewSpan) }
            ZStack(alignment: .topLeading) {
                TimelinePictures(item: item).frame(width: w, height: h).background(SidewaysScroll(item: item))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("strip")).onChanged { g in model.seek(t(g.location.x)) })
                // dim outside the range
                Rectangle().fill(.black.opacity(0.55)).frame(width: x(item.start), height: h)
                Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, w - x(item.end)), height: h).offset(x: x(item.end))
                // selected range outline
                ForEach([-1.5, h - 1.5], id: \.self) { y in
                    Rectangle().fill(Color.yellow).frame(width: max(0, x(item.end) - x(item.start)), height: 3).offset(x: x(item.start), y: y).allowsHitTesting(false)
                }
                // when each drawing shows
                ForEach(Array(item.drawings.enumerated()).filter { $0.element.end > from && $0.element.start < to }, id: \.element.id) { n, d in
                    Capsule().fill(Color(nsColor: d.color.color)).overlay(Capsule().stroke(.black.opacity(0.6), lineWidth: 1))
                        .frame(width: max(6, x(d.end) - x(d.start)), height: 7).offset(x: x(d.start), y: h - 11 - Double(n % 4) * 9)
                        .help("\(d.kind == .text ? d.text : d.kind.rawValue), \(TimeFormat.string(d.start))–\(TimeFormat.string(d.end)) — click to select")
                        .onTapGesture { model.selectedDrawing = d.id; model.seek(d.start) }
                }
                ForEach(item.extras.voices.filter { $0.start + $0.length > from && $0.start < to }) { v in
                    Capsule().fill(.purple).overlay(Capsule().stroke(.white.opacity(0.7), lineWidth: 1)).frame(width: max(6, x(min(d, v.start + v.length)) - x(v.start)), height: 7).offset(x: x(v.start), y: 5)
                        .help("Voiceover at \(TimeFormat.string(v.start)) — click to jump").onTapGesture { model.seek(v.start) }
                }
                ForEach(item.extras.freezes.filter { item.inView($0.at) }) { f in
                    Image(systemName: "snowflake").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(2).background(.cyan, in: Circle()).offset(x: x(f.at) - 8, y: 14)
                        .help("Freezes for \(TimeFormat.string(f.seconds)) at \(TimeFormat.string(f.at)) — click to jump").onTapGesture { model.seek(f.at) }
                }
                // playhead
                Rectangle().fill(.white).frame(width: 2, height: h + 6).offset(x: x(model.playhead) - 1, y: -3).opacity(item.inView(model.playhead) ? 1 : 0)
                    .allowsHitTesting(false)
                ForEach(item.markers.filter(item.inView), id: \.self) { m in
                    Rectangle().fill(item.info(m).color.color).frame(width: 3, height: h + 10).offset(x: x(m) - 1.5, y: -5)
                        .help("\(item.info(m).note.isEmpty ? "Marker" : item.info(m).note) at \(TimeFormat.string(m)) — click to jump, right-click to remove")
                        .onTapGesture { model.seek(m) }
                        .contextMenu {
                            ForEach(MarkerColor.allCases) { c in Button(c.rawValue) { item.setInfo(m) { $0.color = c } } }
                            Divider()
                            Button("Remove marker") { model.removeMarker(m) }
                        }
                }
                handleView.offset(x: x(item.start) - handle, y: 0).opacity(item.inView(item.start) ? 1 : 0).allowsHitTesting(item.inView(item.start))
                    .gesture(DragGesture(coordinateSpace: .named("strip")).onChanged { g in model.setStart(t(g.location.x)) })
                handleView.offset(x: x(item.end), y: 0).opacity(item.inView(item.end) ? 1 : 0).allowsHitTesting(item.inView(item.end))
                    .gesture(DragGesture(coordinateSpace: .named("strip")).onChanged { g in model.setEnd(t(g.location.x)) })
            }
            .coordinateSpace(name: "strip")
        }
    }

    private var handleView: some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.yellow).frame(width: handle)
            .overlay(Capsule().fill(.black.opacity(0.6)).frame(width: 2, height: 18))
    }
}

private struct TimeEditor: View {
    let label: String
    let value: Double
    let set: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).frame(width: 36, alignment: .leading)
                TextField("", text: $text).frame(width: 90).monospacedDigit().focused($focused)
                    .onSubmit { if let v = TimeFormat.parse(text) { set(v) }; text = TimeFormat.string(value); focused = false }
            }
            HStack(spacing: 4) {
                ForEach([-1.0, -0.1, 0.1, 1.0], id: \.self) { step in
                    Button(step > 0 ? "+\(step == 1 ? "1" : "0.1")s" : "\(step == -1 ? "−1" : "−0.1")s") { set(value + step) }
                        .controlSize(.small)
                }
            }
        }
        .onAppear { text = TimeFormat.string(value) }
        .onChange(of: value) { _, v in if !focused { text = TimeFormat.string(v) } }
    }
}

private struct CompressPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    private let sides = [3840, 2560, 1920, 1280, 960, 854, 640, 480]

    var body: some View {
        let summary = model.compressSummary(for: item)
        GroupBox("Compress MP4") {
            VStack(alignment: .leading, spacing: 6) {
                if item.duration > 0 {
                    HStack(spacing: 6) {
                        Text("Recommended").foregroundStyle(.secondary)
                        ForEach(model.tiers(for: item)) { t in
                            let label = "\(t.name) · \(t.label(width: item.width, height: item.height, sourceFPS: item.fps)) · \(String(format: "%.1f", model.tierMB(t, item))) MB"
                            if model.activeTier(item) == t {
                                Button(label) { model.applyTier(t, item) }.buttonStyle(.borderedProminent)
                            } else {
                                Button(label) { model.applyTier(t, item) }.buttonStyle(.bordered)
                            }
                        }
                    }.controlSize(.small)
                }
                HStack(spacing: 10) {
                    Text("Target")
                    TextField("", value: $model.compressTargetMB, format: .number.precision(.fractionLength(0...2)))
                        .frame(width: 60).multilineTextAlignment(.trailing)
                    Text("MB")
                    Picker("", selection: $model.compressAuto) { Text("Auto").tag(true); Text("Manual").tag(false) }
                        .pickerStyle(.segmented).frame(width: 150).labelsHidden()
                    Toggle("Audio (mono)", isOn: $model.compressAudio)
                    Spacer()
                    Button(model.batchMode && model.items.count >= 2 ? "Compress all (\(model.items.count))" : "Compress MP4") { model.compress() }.disabled(model.busy || item.duration == 0 || summary.problem != nil)
                }
                if model.busy {   // every render shows here: clips, splits, combines, compressing and frames
                    HStack(spacing: 10) {
                        ProgressView(value: model.progress)
                        Text("\(Int(model.progress * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                        Button("Cancel") { model.cancel() }
                    }
                }
                if !model.compressAuto {
                    HStack(spacing: 10) {
                        Picker("Longest side", selection: $model.manualSide) { ForEach(sides, id: \.self) { Text("\($0) px").tag($0) } }
                            .frame(width: 200)
                        Text("FPS cap")
                        TextField("keep", text: $model.manualFPS).frame(width: 50)
                    }
                }
                Text(summary.text).font(.caption).foregroundStyle(summary.problem == nil ? Color.secondary : Color.red)
                if model.activeTier(item) == nil && model.compressAuto,
                   let small = model.tiers(for: item).first, model.compressTargetMB < model.tierMB(small, item) {
                    Text("Below the \(small.name) recommendation (\(String(format: "%.1f", model.tierMB(small, item))) MB): the picture will be soft.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Uses the trimmed range. Source \(item.width)×\(item.height), \(item.fps > 0 ? String(format: "%g fps", (item.fps * 100).rounded() / 100) : "unknown fps").")
                    .font(.caption).foregroundStyle(.tertiary)
            }.padding(4)
        }
        .onChange(of: item.start) { _, _ in model.syncTier(item) }
        .onChange(of: item.end) { _, _ in model.syncTier(item) }
        .onChange(of: model.compressAudio) { _, _ in model.syncTier(item) }
        .onChange(of: model.compressAuto) { _, auto in if !auto { model.compressTier = nil } }
    }
}

private struct FramesPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel

    var body: some View {
        let summary = model.framesSummary(for: item)
        GroupBox("Export frames") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Picker("", selection: $model.imageFormat) { ForEach(ImageFormat.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 120).labelsHidden()
                    ForEach(SamplingPreset.allCases) { p in
                        if model.samplingPreset == p && model.sampling == p.settings {
                            Button(p.rawValue) { model.applyPreset(p) }.buttonStyle(.borderedProminent)
                        } else {
                            Button(p.rawValue) { model.applyPreset(p) }.buttonStyle(.bordered)
                        }
                    }
                    Spacer()
                    Button(model.batchMode && model.items.count >= 2 ? "Export frames for all (\(model.items.count))" : "Export frames") { model.exportFrames() }.disabled(model.busy || item.duration == 0 || summary.problem != nil)
                }.controlSize(.small)
                HStack(spacing: 10) {
                    Text("Frames/sec")
                    TextField("", value: $model.sampling.fps, format: .number.precision(.fractionLength(0...2))).frame(width: 55)
                    Toggle("Full quality", isOn: $model.framesFullQuality)
                        .help("Every frame at the video's own resolution; PNG is lossless, JPEG uses the best quality")
                    if !model.framesFullQuality {
                        Text("Max side")
                        TextField("", value: $model.sampling.maxSide, format: .number.grouping(.never)).frame(width: 55)
                        Text("px")
                    }
                    if model.imageFormat == .jpeg && !model.framesFullQuality {
                        Text("JPEG q")
                        TextField("", value: $model.sampling.jpegQuality, format: .number).frame(width: 35)
                        Text("(2 best – 31 smallest)").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Text(summary.text).font(.caption).foregroundStyle(summary.problem == nil ? Color.secondary : Color.red)
            }.padding(4)
        }
    }
}
