import SwiftUI

struct FreezeMenu: View {
    @ObservedObject var model: TrimModel
    @AppStorage("drawFreeze") private var drawFreeze = 3.0
    var body: some View {
        Menu("Freeze") { ForEach([1.0, 2, 3, 5, 10], id: \.self) { s in Button("\(Int(s)) second\(s == 1 ? "" : "s")") { model.addFreeze(s) } }
            Divider()
            Picker("When I draw", selection: $drawFreeze) { Text("Don't freeze").tag(0.0); ForEach([1.0, 2, 3, 5, 10], id: \.self) { s in Text("Freeze for \(Int(s)) second\(s == 1 ? "" : "s")").tag(s) } }.pickerStyle(.menu)
        } primaryAction: { model.addFreeze(3) }
            .fixedSize().help("Holds the frame on screen for 3 seconds. Click the arrow for another length, or to change what drawing does")
    }
}

/// The buttons for voiceovers and captions.
struct ExtrasPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    private var e: Extras { item.extras }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Add").foregroundStyle(.secondary)
                Button { if model.recording { model.live?.stopRecording() } else { Task { await model.live?.record() } } } label: {
                    Label(model.recording ? "Stop recording" : "Record voice", systemImage: model.recording ? "stop.fill" : "mic").foregroundStyle(model.recording ? .red : .primary)
                }.help("Plays the video from the frame on screen while you talk. Click again to stop")
                Button("Audio file…") { model.chooseVoice() }.disabled(model.recording).help("Uses a recording you already have, starting at the frame on screen")
                Menu("Captions") {
                    Button("Make from speech") { model.makeCaptions() }
                    Button("Load SRT file…") { model.loadCaptions() }
                    Button("Add one here") { model.addCaption() }
                    Divider()
                    Button("Save as SRT file…") { model.saveCaptions() }.disabled(e.captions.isEmpty)
                    Button("Remove all captions") { model.change { $0.captions = [] } }.disabled(e.captions.isEmpty)
                }.fixedSize().disabled(model.recording).help("Captions are part of the picture in saved videos. Speech is turned into text on this Mac")
            }.controlSize(.small).disabled(item.duration == 0 || model.busy)
        }
    }
}

/// A row for each freeze, voiceover or caption.
struct ExtrasList: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    let part: FloatingPanel.Part
    @FocusState private var typing: UUID?
    private var e: Extras { item.extras }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if part == .captions { captions }
            if part == .freezes {
                ForEach(item.marks.freezes) { f in
                    row("snowflake", .cyan, selected: model.chosenFreeze?.id == f.id || model.frozen == f.id, jump: f.at, pick: { model.selectedDrawing = nil; model.selectedFreeze = f.id }, remove: { _ = model.removeFreeze(f.id) }) {
                        TimeBox(value: f.at) { t in model.moveFreeze(f.id, to: t) }.help("The frame that freezes")
                        Text("for").foregroundStyle(.secondary)
                        TimeBox(value: f.seconds) { s in model.change { x in if let i = x.freezes.firstIndex(where: { $0.id == f.id }) { x.freezes[i].seconds = min(Freeze.longest, max(0.1, s)) } } }.help("How long it stays")
                        Spacer(minLength: 0)
                    }
                }
            }
            if part == .voices {
                ForEach(e.voices) { v in
                    row("mic", .purple, selected: false, jump: v.start, remove: { model.change { $0.voices.removeAll { $0.id == v.id } } }) {
                        TimeBox(value: v.start) { t in var m = item.marks; m.moveVoice(v.id, toPlace: m.place(min(max(0, t), item.duration))); model.change { $0 = m.extras } }.help("When it starts")
                        Text("\(v.url.lastPathComponent) · \(TimeFormat.string(v.length))").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(v.path)
                        Spacer(minLength: 0)
                    }
                }
                if !e.voices.isEmpty {
                    Menu(e.sound.label) { ForEach(Voice.Sound.allCases) { s in Button(s.label) { model.change { $0.sound = s } } } }.controlSize(.small).fixedSize().padding(.leading, 4)
                        .help("What happens to the video's own sound while a voiceover plays")
                }
            }
        }
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Toggle("Show \(e.captions.count) caption\(e.captions.count == 1 ? "" : "s")", isOn: Binding(get: { e.showCaptions }, set: { v in model.change { $0.showCaptions = v } }))
                    .help("On: they're part of the picture in saved videos and images. Off: they're kept here only")
                Menu(e.place.rawValue) { ForEach(Extras.Place.allCases) { p in Button(p.rawValue) { model.change { $0.place = p } } } }.fixedSize()
                Menu(e.size.rawValue) { ForEach(Drawing.Size.allCases) { s in Button(s.rawValue) { model.change { $0.size = s } } } }.fixedSize()
            }.controlSize(.small)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(e.captions) { c in
                        row("captions.bubble", .secondary, selected: false, jump: c.start, remove: { model.change { $0.captions.removeAll { $0.id == c.id } } }) {
                            TimeBox(value: c.start) { t in edit(c.id) { $0.start = min(max(0, t), $0.end - 0.1) } }
                            Text("–")
                            TimeBox(value: c.end) { t in edit(c.id) { $0.end = max(min(item.duration, t), $0.start + 0.1) } }
                            TextField("Caption", text: Binding(get: { item.extras.captions.first { $0.id == c.id }?.text ?? "" }, set: { v in
                                model.tune("caption \(c.id)") { m in if let i = m.extras.captions.firstIndex(where: { $0.id == c.id }) { m.extras.captions[i].text = v } }
                            })).textFieldStyle(.roundedBorder).controlSize(.small).focused($typing, equals: c.id).onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
                        }.background(NowShowing(clock: model.clock, from: c.start, to: c.end))
                    }
                }.padding(.trailing, 6)
            }.frame(height: min(Double(e.captions.count), 8.5) * 26)
        }
    }
    private func edit(_ id: UUID, _ change: (inout Caption) -> Void) { model.change { x in if let i = x.captions.firstIndex(where: { $0.id == id }) { change(&x.captions[i]) } } }

    private func row<C: View>(_ symbol: String, _ color: Color, selected: Bool, jump: Double, pick: @escaping () -> Void = {}, remove: @escaping () -> Void, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 6) {
            Button { model.seek(jump); pick() } label: { Image(systemName: symbol).foregroundStyle(color).frame(width: 18) }.buttonStyle(.borderless).help("Jump here")
            content()
            Button(action: remove) { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove")
        }.frame(height: 26).padding(.leading, 4).background(selected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }
}

private struct NowShowing: View {
    @ObservedObject var clock: PlayClock
    let from: Double, to: Double
    var body: some View { RoundedRectangle(cornerRadius: 5).fill(clock.playhead >= from && clock.playhead < to ? Color.accentColor.opacity(0.15) : .clear) }
}

struct MoreFilesPanel: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    private var all: String { model.batchMode && model.items.count >= 2 ? " (\(model.items.count))" : "" }
    var body: some View {
        GroupBox("GIF, MP3 and contact sheet") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("GIF size", selection: $model.gifSide) { ForEach([320, 480, 720], id: \.self) { Text("\($0) px").tag($0) } }.frame(width: 150)
                    if item.savedLength > TrimModel.longestGIF { Text("Up to 60 seconds. Trim this clip shorter").font(.caption).foregroundStyle(.orange) }
                    Spacer(); Button("Save GIF" + all) { model.saveGIF() }.disabled(item.savedLength > TrimModel.longestGIF && all.isEmpty)
                }
                HStack {
                    Picker("MP3 quality", selection: $model.mp3Rate) { ForEach([128, 192, 320], id: \.self) { Text("\($0) kbps").tag($0) } }.frame(width: 190)
                    Spacer(); Button("Save MP3" + all) { model.saveMP3() }
                }
                HStack {
                    Picker("Pictures", selection: Binding(get: { model.sheetMarkers ? 0 : model.sheetCount }, set: { model.sheetMarkers = $0 == 0; if $0 > 0 { model.sheetCount = $0 } })) {
                        ForEach([6, 12, 24, 48, 96], id: \.self) { Text("\($0) evenly spaced").tag($0) }; Divider(); Text("One per marker").tag(0)
                    }.frame(width: 240)
                    Spacer(); Button("Save contact sheet" + all) { model.saveContactSheet() }.help("A printable PDF of pictures with their times")
                }
            }.padding(4).disabled(model.busy || item.duration == 0)
        }
    }
}
