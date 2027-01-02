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
    @AppStorage("panelShown") private var panelShown = true
    @AppStorage("panelDocked") private var panelDocked = true

    var body: some View {
        GeometryReader { geo in
            let dock = panelDocked && geo.size.width >= FloatingPanel.dockRoom
            HSplitView {
                queue.frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
                editor.frame(minWidth: 460)
            }
            .padding(.trailing, panelShown && dock && model.selected != nil ? FloatingPanel.width : 0)
            // The same view docked or not, so one drag can pull it out and go on.
            .overlay(alignment: .topTrailing) { if panelShown, let item = model.selected { FloatingPanel(item: item, model: model, docked: dock, room: geo.size) } }
        }.coordinateSpace(name: "tab")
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
                    QueueRow(item: item, number: index + 1, reveal: { model.reveal(item) }).tag(item.id)
                        .contextMenu {
                            Button("Move up") { model.move(item.id, by: -1) }.disabled(index == 0)
                            Button("Move down") { model.move(item.id, by: 1) }.disabled(index == model.items.count - 1)
                            Divider()
                            if item.isLost { Button("Find Video…") { Task { await model.locate(item) } }.disabled(model.busy) }
                            Button("Reveal in Finder") { model.reveal(item) }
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
                    .help("Save clip, Export and Export frames run on every queued video, one after another, each with its own trim")
                Button("Combine all (\(model.items.count))") { model.combine() }
                    .disabled(model.busy).frame(maxWidth: .infinity)
                Text("Joins the videos in this order, each trimmed. Drag to reorder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let item = model.selected { Divider(); ChapterSidebar(item: item, model: model, clock: model.clock).padding(.top, 2) }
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
    let number: Int, reveal: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            words.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: reveal) { Image(systemName: "folder").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless).help("Reveal in Finder").accessibilityLabel("Reveal in Finder")
        }
    }
    private var words: some View {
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
                            .overlay { DrawingCanvas(item: item, model: model, clock: model.clock) }
                            .overlay { LostVideo(item: item, model: model) }
                        resizeHandle(in: space.size.height)
                        controls.background(GeometryReader { g in Color.clear.preference(key: ControlsHeight.self, value: g.size.height) })
                    }.padding(10)
                }
                .onPreferenceChange(ControlsHeight.self) { h in Task { @MainActor in controlsHeight = h } }
                .onChange(of: model.busy) { _, busy in   // a big video can push the progress bar out of view
                    if busy { DispatchQueue.main.async { withAnimation { scroll.scrollTo("export") } } }
                }
            }
        }
    }

    private static let handleHeight = 16.0, smallest = 140.0

    private func videoHeight(in space: Double) -> Double {
        let most = max(Self.smallest, space - 20 - Self.handleHeight)   // the handle always stays on screen
        return min(most, max(Self.smallest, chosenHeight > 0 ? chosenHeight : max(space * 0.4, space - 20 - Self.handleHeight - controlsHeight)))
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
            TimelineTools(item: item, model: model)
            EditTimeline(item: item, model: model)
                .onChange(of: item.extras.freezes) { item.lookAt(item.viewStart) }
                .onChange(of: item.extras.removed) { item.lookAt(item.viewStart) }
            TimelineBar(item: item)
            HStack(spacing: 14) {
                Button(model.isPlaying || model.frozen != nil ? "Pause" : "Play range") { model.togglePlay() }.keyboardShortcut(.space, modifiers: [])
                PlayTime(clock: model.clock)
                if model.speed != 0 && model.speed != 1 { Text("\(Int(model.speed))×").monospacedDigit().foregroundStyle(.orange) }
                Button { model.rotate(-1) } label: { Image(systemName: "rotate.left") }
                    .disabled(model.busy || item.duration == 0).help("Rotate 90° anticlockwise")
                Button { model.rotate(1) } label: { Image(systemName: "rotate.right") }
                    .disabled(model.busy || item.duration == 0).help("Rotate 90° clockwise. Applies to Save clip, Split, Combine, Export and frames")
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
            ExtrasPanel(item: item, model: model)
            HStack {
                Button(model.batchMode && model.items.count >= 2 ? "Save all clips (\(model.items.count))" : item.height > 0 ? "Save clip (original \(min(item.width, item.height))p)" : "Save clip") { model.saveClip() }.disabled(model.busy || item.duration == 0)
                    .help("Keeps the video's own resolution. To make it smaller, pick a preset below and click Export")
                Button("Transcribe") { model.player.pause(); app.sendToTranscript(item.url) }.disabled(item.duration == 0)
                    .help("Opens the whole video in Transcript. For just a part, save the clip and pick it there under From another tab")
                Spacer()
                ShareButton(urls: model.lastOutputs)
                Button("Show in Finder") { model.reveal() }.disabled(model.lastOutput == nil)
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            ExportPanel(item: item, model: model).id("export")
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

private struct PlayTime: View {
    @ObservedObject var clock: PlayClock
    var body: some View { Text(TimeFormat.string(clock.playhead)).monospacedDigit().foregroundStyle(.secondary) }
}

private struct ControlsHeight: PreferenceKey {
    static let defaultValue = 0.0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = max(value, nextValue()) }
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

private struct ExportPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @State private var customize = false

    var body: some View {
        let plan = model.exportPlan(for: item), preset = model.exportPreset
        GroupBox("Export") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Picker("Preset", selection: Binding(get: { model.exportPreset.name }, set: { if let p = ExportPreset.named($0) { model.choose(p) } })) {
                        ForEach(ExportPreset.Group.allCases, id: \.self) { g in
                            Section(g.rawValue) { ForEach(ExportPreset.all.filter { $0.group == g }) { Text($0.name).tag($0.name) } }
                        }
                    }.frame(width: 240)
                    if preset == .ownSize {
                        Text("Under")
                        TextField("", value: $model.exportOwnMB, format: .number.precision(.fractionLength(0...2))).frame(width: 64).multilineTextAlignment(.trailing)
                        Text("MB")
                    }
                    Spacer()
                    Button(model.batchMode && model.items.count >= 2 ? "Export all (\(model.items.count))" : "Export") { model.exportCopy() }
                        .buttonStyle(.borderedProminent).disabled(model.busy || item.duration == 0 || plan.problem != nil)
                }
                if model.busy {   // every render shows here: clips, splits, combines, exports and frames
                    HStack(spacing: 10) {
                        ProgressView(value: model.progress)
                        Text("\(Int(model.progress * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                        Button("Cancel") { model.cancel() }
                    }
                }
                if item.duration > 0 {
                    Text(plan.text).font(.callout).foregroundStyle(plan.problem == nil ? Color.secondary : Color.red).fixedSize(horizontal: false, vertical: true)
                    if let w = plan.warning { Text(w).font(.caption).foregroundStyle(.orange) }
                }
                DisclosureGroup(isExpanded: $customize) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) {
                            Picker("Longest side", selection: $model.exportChanges.side) {
                                Text("Preset").tag(Int?.none); ForEach(AutoPlan.ladder, id: \.self) { Text("\(String($0)) px").tag(Int?.some($0)) }
                            }.frame(width: 190)
                            HStack(spacing: 6) { Text("Most fps").fixedSize(); TextField("preset", text: $model.exportChanges.fps).frame(width: 60) }
                            Toggle("Sound", isOn: $model.exportChanges.sound).fixedSize()
                        }
                        if preset.limitMB != nil {
                            HStack(spacing: 10) {
                                Picker("", selection: $model.exportChanges.twoPass) { Text("1 pass").tag(false); Text("2 passes").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                                Text(model.exportChanges.twoPass ? "Best picture for the size" : "Quicker, a little softer").foregroundStyle(.secondary).fixedSize()
                            }
                        } else if !preset.isProRes {
                            Picker("", selection: $model.exportChanges.quality) { ForEach(ExportChanges.Quality.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                        }
                    }.padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                } label: {
                    HStack(spacing: 8) {
                        Text("Customize").onTapGesture { customize.toggle() }
                        if model.exportChanges != ExportChanges() { Text("changed").foregroundStyle(.orange); Button("Reset") { model.exportChanges = ExportChanges() }.controlSize(.small) }
                    }
                }.font(.callout)
                Text("Uses the trimmed range. Source \(item.width)×\(item.height), \(item.fps > 0 ? String(format: "%g fps", (item.fps * 100).rounded() / 100) : "unknown fps").")
                    .font(.caption).foregroundStyle(.tertiary)
            }.padding(4)
        }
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
