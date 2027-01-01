import Foundation
import AVFoundation

/// One trimmed piece of a source video.
struct Segment: Sendable {
    let url: URL
    let start: Double
    let end: Double
    var turns = 0   // extra clockwise quarter turns
    var markers: [ProjectFile.Marker] = []
    var drawings: [Drawing] = []
}

enum Combiner {
    /// Drawings are added only for export; macOS can't play them back live.
    /// Joins segments end to end. Every segment is scaled to fit the first segment's frame
    /// (aspect kept, black bars), so mixed sizes and orientations line up. Missing audio stays silent.
    static func build(_ segments: [Segment], forExport: Bool = false) async throws -> (AVMutableComposition, AVMutableVideoComposition) {
        guard !segments.isEmpty else { throw VBError(message: "Nothing to combine.") }
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VBError(message: "Could not create the combined video.")
        }

        struct Piece { let range: CMTimeRange; let transform: CGAffineTransform; let natural: CGSize; let size: CGSize }
        var pieces: [(Piece, AVAssetTrack, AVAssetTrack?, URL)] = []
        var maxFPS: Float = 0
        var assets: [AVURLAsset] = []   // tracks only weakly reference their asset; keep them alive
        defer { _ = assets }
        for seg in segments {
            let asset = AVURLAsset(url: seg.url)
            assets.append(asset)
            guard let v = try await asset.loadTracks(withMediaType: .video).first else {
                throw VBError(message: "\(seg.url.lastPathComponent) has no video macOS can read.")
            }
            let a = try await asset.loadTracks(withMediaType: .audio).first
            let (natural, preferred, trackRange, fps) = try await v.load(.naturalSize, .preferredTransform, .timeRange, .nominalFrameRate)
            let transform = preferred.concatenating(Rotation.transform(turns: seg.turns))
            maxFPS = max(maxFPS, fps)
            let wanted = TrimModel.timeRange(seg.start, seg.end)
            let range = wanted.intersection(trackRange)
            guard range.duration.seconds > 0.05 else { throw VBError(message: "\(seg.url.lastPathComponent): the trimmed range is empty.") }
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            pieces.append((Piece(range: range, transform: transform, natural: natural, size: CGSize(width: abs(rect.width), height: abs(rect.height))), v, a, seg.url))
        }

        func even(_ x: CGFloat) -> CGFloat { max(2, (x / 2).rounded() * 2) }
        let render = CGSize(width: even(pieces[0].0.size.width), height: even(pieces[0].0.size.height))

        var instructions: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero, overlays: [DrawingPainter.Overlay] = []
        for (i, (piece, v, a, _)) in pieces.enumerated() {
            try vTrack.insertTimeRange(piece.range, of: v, at: cursor)
            if let a {
                let aRange = piece.range.intersection(try await a.load(.timeRange))
                if aRange.duration.seconds > 0 { try aTrack.insertTimeRange(aRange, of: a, at: cursor + (aRange.start - piece.range.start)) }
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
            let shown = CGSize(width: rect.width * scale, height: rect.height * scale), from = piece.range.start.seconds
            overlays.append(.init(drawings: segments[i].drawings, picture: CGRect(x: (render.width - shown.width) / 2, y: (render.height - shown.height) / 2, width: shown.width, height: shown.height),
                                  start: from, end: piece.range.end.seconds, offset: cursor.seconds - from))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
            layer.setTransform(t, at: cursor)
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: cursor, duration: piece.range.duration)
            ins.layerInstructions = [layer]
            instructions.append(ins)
            cursor = cursor + piece.range.duration
        }
        if aTrack.segments.isEmpty { comp.removeTrack(aTrack) }

        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        let fps = maxFPS > 0 ? min(60, max(24, maxFPS)) : 30
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
        vc.instructions = instructions
        if forExport { try DrawingPainter.add(overlays, to: vc) }
        return (comp, vc)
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
