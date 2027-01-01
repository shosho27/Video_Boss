import Foundation
import AVFoundation
import AppKit

/// Sampling settings and presets ported from the Android app's core (Preset.kt) so both apps sample the same way.
struct SamplingSettings: Equatable {
    var fps: Double          // frames per second; 0.5 = one frame every 2 s
    var maxSide: Int         // each frame fits inside maxSide × maxSide
    var jpegQuality: Int     // FFmpeg-style -q:v scale, 2 = best, 31 = smallest

    static let minFPS = 0.05, maxFPS = 30.0, minSide = 320, maxSide = 4096, maxFrames = 5000

    var interval: Double { 1 / fps }
    func expectedFrames(_ duration: Double) -> Int { max(1, Int((duration * fps - 1e-9).rounded(.up))) }

    func problem(duration: Double?) -> String? {
        if !fps.isFinite || fps < Self.minFPS || fps > Self.maxFPS { return "Frames per second must be between 0.05 and 30" }
        if maxSide < Self.minSide || maxSide > Self.maxSide { return "Resolution must be between 320 and 4096 px" }
        if jpegQuality < 2 || jpegQuality > 31 { return "JPEG quality must be between 2 (best) and 31 (smallest)" }
        if let d = duration, expectedFrames(d) > Self.maxFrames {
            return "That would be \(expectedFrames(d)) frames; the limit is \(Self.maxFrames). Lower the frames per second."
        }
        return nil
    }

    /// Approximate mapping of the -q:v scale to macOS's JPEG compression factor (JPEG only).
    var compressionFactor: Double { min(0.95, max(0.1, 0.95 - Double(jpegQuality - 2) * 0.035)) }
}

enum SamplingPreset: String, CaseIterable, Identifiable {
    case tiny = "Tiny", balanced = "Balanced", detailed = "Detailed", motion = "Motion"
    var id: String { rawValue }
    var settings: SamplingSettings {
        switch self {
        case .tiny: return SamplingSettings(fps: 0.2, maxSide: 960, jpegQuality: 8)
        case .balanced: return SamplingSettings(fps: 0.5, maxSide: 1280, jpegQuality: 5)
        case .detailed: return SamplingSettings(fps: 1, maxSide: 1600, jpegQuality: 3)
        case .motion: return SamplingSettings(fps: 2, maxSide: 1280, jpegQuality: 5)
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png = "PNG", jpeg = "JPEG"
    var id: String { rawValue }
    var ext: String { self == .png ? "png" : "jpg" }
}

enum FrameExport {
    static func formatTimestamp(_ seconds: Double, decimals: Int = 0) -> String {
        let safe = max(0, seconds)
        let scale = Int(pow(10, Double(decimals)))
        var whole = Int((safe + 1e-9).rounded(.down))
        var frac = max(0, Int(((safe - Double(whole)) * Double(scale)).rounded()))
        if frac >= scale { whole += 1; frac = 0 }
        let base = String(format: "%02d-%02d-%02d", whole / 3600, whole % 3600 / 60, whole % 60)
        return decimals > 0 ? base + "." + String(format: "%0\(decimals)d", frac) : base
    }

    static func timestampDecimals(_ interval: Double) -> Int {
        if abs(interval - interval.rounded()) < 1e-6 { return 0 }
        return interval >= 0.1 ? 1 : 2
    }

    /// Rough size of one frame, for estimates only (real size depends on the picture).
    static func estimatedBytes(width: Int, height: Int, format: ImageFormat, fullQuality: Bool, jpegQuality: Int) -> Double {
        let px = Double(width * height)
        switch format {
        case .png: return px * 1.2
        case .jpeg: return px * (fullQuality || jpegQuality <= 2 ? 0.35 : max(0.05, 0.3 - Double(jpegQuality - 2) * 0.01))
        }
    }

    static func fpsLabel(_ fps: Double) -> String {
        var s = String(format: "%.2f", fps)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) { s.removeLast() }
        return s
    }

    static func encode(_ cg: CGImage, as format: ImageFormat, jpegQuality: Int) throws -> Data {
        let rep = NSBitmapImageRep(cgImage: cg)
        let data: Data?
        switch format {
        case .png: data = rep.representation(using: .png, properties: [:])
        case .jpeg:
            let factor = SamplingSettings(fps: 1, maxSide: 320, jpegQuality: jpegQuality).compressionFactor
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: factor])
        }
        guard let data else { throw VBError(message: "Could not encode the image.") }
        return data
    }

    private static func generator(_ source: URL, maxSide: Int?) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        gen.appliesPreferredTrackTransform = true
        if let maxSide { gen.maximumSize = CGSize(width: maxSide, height: maxSide) }
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return gen
    }

    /// Saves the exact frame at `time`, full resolution, as "name frame HH-MM-SS.s.ext" in `dir`.
    static func saveFrame(source: URL, time: Double, format: ImageFormat, jpegQuality: Int, dir: URL, turns: Int = 0, drawings: [Drawing] = []) async throws -> URL {
        let (raw, actual) = try await generator(source, maxSide: nil).image(at: CMTime(seconds: time, preferredTimescale: 600))
        let cg = try DrawingPainter.stamp(drawings, at: time, on: Rotation.rotate(raw, turns: turns))
        let stem = source.deletingPathExtension().lastPathComponent
        var name = "\(stem) frame \(formatTimestamp(actual.seconds, decimals: 2))", n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).\(format.ext)").path) {
            name = "\(stem) frame \(formatTimestamp(actual.seconds, decimals: 2)) \(n)"; n += 1
        }
        let out = dir.appendingPathComponent("\(name).\(format.ext)")
        try encode(cg, as: format, jpegQuality: jpegQuality).write(to: out)
        return out
    }

    /// Samples frames inside [start, end) into a new folder of images named by source time.
    /// Removes the folder on failure or cancellation. Returns the folder.
    /// `fullQuality`: frames at the video's own resolution (Max side ignored) and best JPEG quality.
    static func export(source: URL, start: Double, end: Double, settings: SamplingSettings, format: ImageFormat,
                       fullQuality: Bool = false, turns: Int = 0, drawings: [Drawing] = [], folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let count = settings.expectedFrames(end - start)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gen = generator(source, maxSide: fullQuality ? nil : settings.maxSide)
        let quality = fullQuality ? 2 : settings.jpegQuality
        let stem = source.deletingPathExtension().lastPathComponent
        let startDecimals = start > 0 && start != start.rounded(.down) ? 1 : 0
        let decimals = max(timestampDecimals(settings.interval), startDecimals)
        do {
            for i in 0..<count {
                try Task.checkCancellation()
                let t = start + Double(i) * settings.interval
                let (raw, _) = try await gen.image(at: CMTime(seconds: min(t, end - 0.001), preferredTimescale: 600))
                let cg = try DrawingPainter.stamp(drawings, at: t, on: Rotation.rotate(raw, turns: turns))
                let file = folder.appendingPathComponent(String(format: "%@ %04d %@.%@", stem, i + 1, formatTimestamp(t, decimals: decimals), format.ext))
                try encode(cg, as: format, jpegQuality: quality).write(to: file)
                progress(Double(i + 1) / Double(count))
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return folder
    }
}
