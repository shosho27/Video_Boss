import Foundation

/// Ported from the Android app's core (CompressSettings.kt / AutoPlan.kt) so both apps size files the same way.
struct CompressSettings {
    var targetMB: Double = CompressSettings.defaultTargetMB
    var maxSide: Int = 1280
    var fps: Double? = nil          // nil = keep the source rate
    var includeAudio = true         // mono AAC 64 kbps when on

    static let defaultTargetMB = 9.5
    static let maxTargetMB = 50_000.0   // a three-hour game at 1080p needs about 7,000
    static let audioBPS = 64_000.0
    static let minVideoBPS = 100_000.0
    static let sizeHeadroom = 0.92

    /// Video bitrate (bits/s) that should land the whole file at about targetMB, with headroom.
    func videoBitrate(clipSeconds clip: Double) -> Double {
        guard clip > 0 else { return Self.minVideoBPS }
        let totalBits = targetMB * 1024 * 1024 * 8 * Self.sizeHeadroom
        return max(Self.minVideoBPS, totalBits / clip - (includeAudio ? Self.audioBPS : 0))
    }

    func problem(clipSeconds: Double) -> String? {
        if !targetMB.isFinite || targetMB < 0.5 || targetMB > Self.maxTargetMB { return "Target size must be between 0.5 and 50,000 MB" }
        if maxSide < 240 || maxSide > 4096 { return "Longest side must be between 240 and 4096 px" }
        if let f = fps, !f.isFinite || f < 1 || f > 60 { return "Frame rate must be between 1 and 60, or blank to keep it" }
        if clipSeconds < 0.5 { return "The clip would be shorter than half a second" }
        return nil
    }

    func qualityWarning(clipSeconds: Double) -> String? {
        let pps = Double(maxSide) * (Double(maxSide) * 9 / 16) * (fps ?? 30)
        return videoBitrate(clipSeconds: clipSeconds) / pps < 0.03
            ? "Very low bitrate for this size. Trim more, lower the resolution or raise the target." : nil
    }
}

struct CompressPlan {
    let maxSide: Int
    let fps: Double
    let videoBitrate: Double
    let meetsQualityTarget: Bool

    var description: String {
        let f = fps == fps.rounded() ? String(Int(fps)) : String(format: "%.1f", fps)
        return String(format: "%d px long side at %@ fps, about %.1f Mbps video", maxSide, f, videoBitrate / 1e6)
    }
}

/// Picks the highest resolution, and the highest frame rate that still leaves enough bits per pixel.
/// Sharpness beats smoothness: frame rate drops (to 15) before resolution does. Never upscales.
enum AutoPlan {
    static let ladder = [3840, 2560, 1920, 1280, 960, 854, 640, 480]
    static let bppX264 = 0.08

    static func choose(width: Int, height: Int, sourceFPS: Double, clipSeconds: Double,
                       settings: CompressSettings, bpp: Double = bppX264) -> CompressPlan {
        let bitrate = settings.videoBitrate(clipSeconds: clipSeconds)
        let w = width > 0 && height > 0 ? width : 1280, h = width > 0 && height > 0 ? height : 720
        let srcMax = max(w, h)
        let ratio = Double(min(w, h)) / Double(srcMax)
        let top = min(srcMax, ladder[0])
        let rungs = (ladder.filter { $0 < top } + [top]).sorted(by: >)
        let srcFps = (1.0...120.0).contains(sourceFPS) ? sourceFPS : 30
        let topFps = min(srcFps, 30)
        var fpsOptions: [Double] = []
        for f in [topFps, 24, 15] where f <= topFps + 1e-9 && !fpsOptions.contains(f) { fpsOptions.append(f) }
        for rung in rungs {
            let pixels = Double(rung) * (Double(rung) * ratio).rounded()
            for f in fpsOptions where bitrate / (pixels * f) >= bpp {
                return CompressPlan(maxSide: rung, fps: f, videoBitrate: bitrate, meetsQualityTarget: true)
            }
        }
        return CompressPlan(maxSide: rungs.last!, fps: fpsOptions.last!, videoBitrate: bitrate, meetsQualityTarget: false)
    }
}

enum CompressCommand {
    /// ffmpeg arguments matching the Android app's encoder settings (libx264 veryfast, capped VBR, mono AAC).
    static func arguments(input: URL, output: URL, start: Double, clipSeconds: Double,
                          maxSide: Int, fps: Double?, bitrate: Double, includeAudio: Bool, turns: Int = 0, drawings: [DrawingPainter.Patch] = [], shown: CGSize = .zero) -> [String] {
        var filter = (Rotation.ffmpegFilter(turns: turns).map { $0 + "," } ?? "") + "scale=w=\(maxSide):h=\(maxSide):force_original_aspect_ratio=decrease:force_divisible_by=2"
        if let fps { filter += String(format: ",fps=%.3f", fps) }
        let b = Int(bitrate)
        var args = ["-hide_banner", "-loglevel", "warning", "-nostdin", "-y"]
        if start > 0 { args += ["-ss", String(format: "%.3f", start)] }
        args += ["-i", input.path]
        for d in drawings { args += ["-i", d.file.path] }
        args += ["-t", String(format: "%.3f", clipSeconds)]
        if drawings.isEmpty { args += ["-map", "0:v:0", "-vf", filter] } else {
            // Drawn at the picture's full size, after the turn and before shrinking, in the video's own color system.
            let matrix = min(shown.width, shown.height) >= 720 ? "bt709" : "bt601"
            var graph = "[0:v:0]" + (Rotation.ffmpegFilter(turns: turns).map { $0 + "," } ?? "") + "scale=\(Int(shown.width)):\(Int(shown.height)),setsar=1[v0]"
            for (i, d) in drawings.enumerated() {
                graph += ";[\(i + 1):v]scale=out_color_matrix=\(matrix):out_range=tv,format=yuva420p[d\(i)]"
                graph += String(format: ";[v%d][d%d]overlay=x=%d:y=%d:enable='gte(t,%.4f)*lt(t,%.4f)'[v%d]", i, i, d.x, d.y, d.start, d.end, i + 1)
            }
            let rest = filter.components(separatedBy: "scale=w=").last.map { "scale=w=" + $0 } ?? filter   // the turn is already done
            args += ["-filter_complex", graph + ";[v\(drawings.count)]\(rest)[out]", "-map", "[out]"]
        }
        if includeAudio { args += ["-map", "0:a:0?"] }
        args += ["-c:v", "libx264", "-preset", "veryfast", "-profile:v", "high", "-pix_fmt", "yuv420p",
                 "-b:v", "\(b)", "-maxrate", "\(b * 3 / 2)", "-bufsize", "\(b * 2)"]
        args += includeAudio ? ["-c:a", "aac", "-b:a", "64k", "-ac", "1"] : ["-an"]
        args += ["-movflags", "+faststart", "-progress", "pipe:1", output.path]
        return args
    }
}

/// Known-usable outputs: the size each needs so H.264 stays clean (AutoPlan's 0.08 bits per pixel per frame).
struct QualityTier: Identifiable, Equatable {
    let name: String
    let longSide: Int
    let fps: Double
    var id: String { name }

    static let small = QualityTier(name: "Small", longSide: 854, fps: 24)
    static let good = QualityTier(name: "Good", longSide: 1280, fps: 30)
    static let sharp = QualityTier(name: "Sharp", longSide: 1920, fps: 30)

    /// Tiers that fit the source (never upscale). A source smaller than every tier gets one "Original" tier.
    static func available(width: Int, height: Int, sourceFPS: Double) -> [QualityTier] {
        let srcMax = max(width, height)
        guard srcMax > 0 else { return [small, good, sharp] }
        let fit = [small, good, sharp].filter { $0.longSide <= srcMax }
        if !fit.isEmpty { return fit }
        let f = sourceFPS > 0 ? min(sourceFPS, 30) : 30
        return [QualityTier(name: "Original", longSide: srcMax, fps: f)]
    }

    func shortSide(width: Int, height: Int) -> Int {
        let srcMax = max(width, height), srcMin = min(width, height)
        let ratio = srcMax > 0 && srcMin > 0 ? Double(srcMin) / Double(srcMax) : 9.0 / 16.0
        return Int((Double(longSide) * ratio).rounded())
    }

    /// Frame rate used: the tier's, but never above the source's.
    func effectiveFPS(sourceFPS: Double) -> Double { sourceFPS > 0 ? min(fps, sourceFPS) : fps }

    /// The most of the source's own video rate this tier may use, so compressing always makes the file smaller.
    private var sourceShare: Double { self == .small ? 0.6 : self == .good ? 0.75 : 0.9 }

    /// MB target that gives this tier clean quality for a clip, rounded up to 0.1 MB (at least 0.5). A source that is already
    /// heavily compressed (`sourceBPS`, 0 when unknown) has no more detail to keep, so its rate sets the limit.
    func targetMB(width: Int, height: Int, sourceFPS: Double, clipSeconds: Double, includeAudio: Bool, sourceBPS: Double = 0) -> Double {
        let pixels = Double(longSide) * Double(shortSide(width: width, height: height))
        let clean = pixels * effectiveFPS(sourceFPS: sourceFPS) * AutoPlan.bppX264
        let videoBPS = sourceBPS > 0 ? max(CompressSettings.minVideoBPS, min(clean, sourceBPS * sourceShare)) : clean
        let totalBits = (videoBPS + (includeAudio ? CompressSettings.audioBPS : 0)) * clipSeconds
        let mb = totalBits / 8 / 1_048_576 / CompressSettings.sizeHeadroom
        return max(0.5, (mb * 10).rounded(.up) / 10)
    }

    func label(width: Int, height: Int, sourceFPS: Double) -> String {
        let f = effectiveFPS(sourceFPS: sourceFPS)
        return "\(shortSide(width: width, height: height))p\(f == f.rounded() ? String(Int(f)) : String(format: "%.1f", f))"
    }
}
