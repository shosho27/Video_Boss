import Foundation
import AVFoundation

/// One trimmed piece of a source video.
struct Segment: Sendable {
    let url: URL
    var start: Double
    var end: Double
    var turns = 0   // extra clockwise quarter turns
    var markers: [ProjectFile.Marker] = []
    var drawings: [Drawing] = []
    var extras = Extras()
}

enum Combiner {
    /// Joins segments end to end. Every segment is scaled to fit the first segment's frame
    /// (aspect kept, black bars), so mixed sizes and orientations line up. Missing audio stays silent.
    static func build(_ segments: [Segment], drawn: Bool = true) async throws -> (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix?) {
        guard !segments.isEmpty else { throw VBError(message: "Nothing to combine.") }
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VBError(message: "Could not create the combined video.")
        }

        struct Piece { let range: CMTimeRange; let transform: CGAffineTransform; let natural: CGSize; let size: CGSize }
        var pieces: [(Piece, AVAssetTrack, AVAssetTrack?, URL)] = []
        var maxFPS: Float = 0, step = CMTime.invalid
        var assets: [AVURLAsset] = []   // tracks only weakly reference their asset; keep them alive
        defer { _ = assets }
        for seg in segments {
            let asset = AVURLAsset(url: seg.url)
            assets.append(asset)
            guard let v = try await asset.loadTracks(withMediaType: .video).first else {
                throw VBError(message: "\(seg.url.lastPathComponent) has no video macOS can read.")
            }
            let a = try await asset.loadTracks(withMediaType: .audio).first
            let (natural, preferred, trackRange, fps, frame) = try await v.load(.naturalSize, .preferredTransform, .timeRange, .nominalFrameRate, .minFrameDuration)
            let transform = preferred.concatenating(Rotation.transform(turns: seg.turns))
            if fps > maxFPS { maxFPS = fps; step = frame }
            let wanted = TrimModel.timeRange(seg.start, seg.end)
            let range = wanted.intersection(trackRange)
            guard range.duration.seconds > 0.05 else { throw VBError(message: "\(seg.url.lastPathComponent): the trimmed range is empty.") }
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            pieces.append((Piece(range: range, transform: transform, natural: natural, size: CGSize(width: abs(rect.width), height: abs(rect.height))), v, a, seg.url))
        }

        func even(_ x: CGFloat) -> CGFloat { max(2, (x / 2).rounded() * 2) }
        let render = CGSize(width: even(pieces[0].0.size.width), height: even(pieces[0].0.size.height))

        var instructions: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero, overlays: [DrawingPainter.Overlay] = [], quiet: [(ClosedRange<Double>, Float)] = []
        for (i, (piece, v, a, _)) in pieces.enumerated() {
            let extras = segments[i].extras, sound = try await a?.load(.timeRange), first = cursor; var dark: [ClosedRange<Double>] = []
            func copy(_ range: CMTimeRange) throws {
                guard range.duration > .zero else { return }
                try vTrack.insertTimeRange(range, of: v, at: cursor)
                if let a, let sound {
                    let r = range.intersection(sound)
                    if r.duration.seconds > 0 { try aTrack.insertTimeRange(r, of: a, at: cursor + (r.start - range.start)) }
                }
                cursor = cursor + range.duration
            }
            // A sliver of the frame, stretched. The sliver is far shorter than a frame, so the next frame can't get in.
            var from = piece.range.start; let sliver = CMTime(value: 200, timescale: 1_000_000)
            let changes = extras.freezes(from: segments[i].start, to: segments[i].end).map { (at: $0.at, freeze: Optional($0), out: Cutout?.none) } + extras.removed.filter { $0.to > segments[i].start && $0.from < segments[i].end }.map { (at: $0.from, freeze: Freeze?.none, out: Optional($0)) }
            for change in changes.sorted(by: { $0.at < $1.at }) {
                if let c = change.out {
                    // A hair early on both sides, so the frame at the cut is the first one after it. Not at the start of the clip, where that hair would show.
                    let hair = CMTime(value: 500, timescale: 1_000_000), at = { (t: Double) in TrimModel.timeRange(t, t + 1).start }, a = min(max(from, at(max(0, c.from)) - hair), piece.range.end), leads = cursor == first && a <= from && !c.gap
                    let b = c.to >= segments[i].end ? piece.range.end : min(max(from, leads ? at(c.to) : at(c.to) - hair), piece.range.end)
                    try copy(CMTimeRange(start: from, end: a))
                    if c.gap, b > a { let span = cursor.seconds...(cursor + (b - a)).seconds; dark.append(span); quiet.append((span, 0)); try copy(CMTimeRange(start: a, end: b)) }   // painted black by the renderer
                    from = b; continue
                }
                guard let f = change.freeze else { continue }
                let at = min(max(from, TrimModel.timeRange(f.at, f.at + 1).start), piece.range.end - sliver), held = CMTime(seconds: f.seconds, preferredTimescale: 1_000_000)
                if (at - from).seconds > 0.001 { try copy(CMTimeRange(start: from, end: at)) }
                try vTrack.insertTimeRange(CMTimeRange(start: at, duration: sliver), of: v, at: cursor)
                vTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: sliver), toDuration: held)
                quiet.append((cursor.seconds...(cursor + held).seconds, 0))
                cursor = cursor + held; from = at
            }
            try copy(CMTimeRange(start: from, end: piece.range.end))
            guard cursor > first else { throw VBError(message: "\(segments[i].url.lastPathComponent): everything in this clip was taken out.") }
            let length = (cursor - first).seconds
            for voice in extras.voices {
                let at = VoiceMix.offset(voice, extras, clipStart: segments[i].start), skip = max(0, -at), lasts = min(voice.length - skip, length - max(0, at))
                guard lasts > 0.01 else { continue }
                let asset = AVURLAsset(url: voice.url); assets.append(asset)
                guard FileManager.default.fileExists(atPath: voice.path), let spoken = try? await asset.loadTracks(withMediaType: .audio).first, let whole = try? await spoken.load(.timeRange) else {
                    throw VBError(message: "Can't read the voiceover \(voice.url.lastPathComponent). Put the file back, or remove that voiceover.")
                }
                guard let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw VBError(message: "Could not add the voiceover.") }
                let wanted = CMTimeRange(start: whole.start + CMTime(seconds: skip, preferredTimescale: 1_000_000), duration: CMTime(seconds: lasts, preferredTimescale: 1_000_000)).intersection(whole)
                let begins = first.seconds + max(0, at)
                try track.insertTimeRange(wanted, of: spoken, at: CMTime(seconds: begins, preferredTimescale: 1_000_000))
                if extras.sound != .keep { quiet.append((begins...(begins + wanted.duration.seconds), extras.sound.volume)) }
            }
            // orient, move to origin, scale to fit, centre
            let rect = CGRect(origin: .zero, size: piece.size)
            let oriented = CGRect(origin: .zero, size: piece.natural).applying(piece.transform)
            let scale = min(render.width / rect.width, render.height / rect.height)
            let t = piece.transform
                .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: (render.width - rect.width * scale) / 2,
                                                 y: (render.height - rect.height * scale) / 2))
            let shown = CGSize(width: rect.width * scale, height: rect.height * scale), began = segments[i].start
            overlays.append(.init(drawings: extras.shown(segments[i].drawings) + extras.captionDrawings(), picture: CGRect(x: (render.width - shown.width) / 2, y: (render.height - shown.height) / 2, width: shown.width, height: shown.height), natural: piece.natural,
                                  start: began, end: segments[i].end, offset: first.seconds - began, extras: extras, dark: dark))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
            layer.setTransform(t, at: first)
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: first, end: cursor)
            ins.layerInstructions = [layer]
            instructions.append(ins)
        }
        let mix = AVMutableAudioMix(); mix.inputParameters = [aTrack.segments.isEmpty ? nil : VoiceMix.shape(aTrack, quiet: quiet, length: cursor.seconds)].compactMap { $0 }
        if aTrack.segments.isEmpty { comp.removeTrack(aTrack) }

        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        let fps = maxFPS > 0 ? min(60, max(24, maxFPS)) : 30
        vc.frameDuration = fps == maxFPS ? Rotation.step(fps, step) : CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
        vc.instructions = instructions
        if drawn { DrawingPainter.add(overlays, to: vc) }
        return (comp, vc, mix.inputParameters.isEmpty ? nil : mix)
    }

    /// Section boundaries for splitting: the trim range cut at every marker inside it.
    static func splitRanges(start: Double, end: Double, markers: [Double], minLength: Double = 0.1) -> [(Double, Double)] {
        var edges = [start]
        for m in markers.sorted() where m < end - minLength && m - edges[edges.count - 1] >= minLength {
            edges.append(m)   // markers too close to the previous cut or the ends are ignored
        }
        edges.append(end)
        return zip(edges, edges.dropFirst()).map { ($0, $1) }
    }
}
