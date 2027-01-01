import Foundation
import AVFoundation
import CoreGraphics

/// Rotation in clockwise quarter turns (0–3), applied on top of the video's own orientation.
enum Rotation {
    static func label(_ turns: Int) -> String { turns == 0 ? "Not rotated" : "Rotated \(turns * 90)° clockwise" }

    static func transform(turns: Int) -> CGAffineTransform {
        CGAffineTransform(rotationAngle: CGFloat(((turns % 4) + 4) % 4) * .pi / 2)
    }

    /// A video composition that shows `asset`'s first video track turned clockwise by `turns` quarter turns.
    static func videoComposition(for asset: AVAsset, turns: Int) async throws -> AVMutableVideoComposition {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VBError(message: "This video has no picture macOS can read.")
        }
        let (natural, preferred, fps, step) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration)
        let duration = try await asset.load(.duration)
        let full = preferred.concatenating(transform(turns: turns))
        let rect = CGRect(origin: .zero, size: natural).applying(full)
        let t = full.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        func even(_ x: CGFloat) -> CGFloat { max(2, (x / 2).rounded() * 2) }
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(t, at: .zero)
        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, duration: duration)
        ins.layerInstructions = [layer]
        let vc = AVMutableVideoComposition()
        vc.renderSize = CGSize(width: even(abs(rect.width)), height: even(abs(rect.height)))
        vc.frameDuration = Self.step(fps, step)
        vc.instructions = [ins]
        return vc
    }

    /// The video's own step, so 29.97 stays 29.97. Uneven frame rates fall back to the average.
    static func step(_ fps: Float, _ step: CMTime) -> CMTime {
        fps > 0 && step.isNumeric && abs(step.seconds * Double(fps) - 1) < 0.02 ? step : CMTime(value: 1, timescale: CMTimeScale(max(1, (fps > 0 ? fps : 30).rounded())))
    }

    /// What a saved clip needs on top of the video itself; nil when it is saved as it is.
    static func render(_ asset: AVAsset, turns: Int, drawings: [Drawing], start: Double, end: Double) async throws -> AVMutableVideoComposition? {
        let used = drawings.filter { $0.end > start && $0.start < end }
        guard turns != 0 || !used.isEmpty else { return nil }
        let vc = try await videoComposition(for: asset, turns: turns)
        let natural = try await asset.loadTracks(withMediaType: .video)[0].load(.naturalSize)
        DrawingPainter.add([.init(drawings: used, picture: CGRect(origin: .zero, size: vc.renderSize), natural: natural, start: start, end: end, offset: 0)], to: vc)
        return vc
    }

    /// ffmpeg filter for the turn, or nil for none (ffmpeg has already applied the file's own orientation).
    static func ffmpegFilter(turns: Int) -> String? {
        switch ((turns % 4) + 4) % 4 {
        case 1: return "transpose=1"
        case 2: return "hflip,vflip"
        case 3: return "transpose=2"
        default: return nil
        }
    }

    static func rotate(_ image: CGImage, turns: Int) -> CGImage {
        let n = ((turns % 4) + 4) % 4
        if n == 0 { return image }
        let w = image.width, h = image.height
        let (cw, ch) = n == 2 ? (w, h) : (h, w)
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        // CGContext is y-up, so a clockwise turn is a negative angle.
        ctx.translateBy(x: CGFloat(cw) / 2, y: CGFloat(ch) / 2)
        ctx.rotate(by: -CGFloat(n) * .pi / 2)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage() ?? image
    }
}
