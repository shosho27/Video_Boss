import Foundation

/// The choices in the Export box. Most aim for a quality and let the size follow; the size limits do it the other way around.
struct ExportPreset: Identifiable, Equatable {
    enum Group: String, CaseIterable { case everyday = "Everyday", high = "High quality", upload = "YouTube and Vimeo", limit = "Size limit", editing = "Editing in Premiere" }
    enum Codec: Equatable { case h264, hevc, prores(Int) }
    let name: String, group: Group
    var side: Int?                 // longest side; nil keeps the video's own, or picks one for a size limit
    var topFPS: Double?            // nil keeps every frame
    var codec = Codec.h264, speed = "medium"
    var quality = 23.0             // constant quality: lower is better, 6 less is about twice the size
    var sound = 160                // kbps, stereo
    var limitMB: Double?           // 0: the number typed in the window
    var share = 1.0                // the most of the source's own video rate it may use; more only adds size, not detail
    var id: String { name }
    var isProRes: Bool { if case .prores = codec { true } else { false } }
    var ext: String { isProRes ? "mov" : "mp4" }

    static let small = ExportPreset(name: "Small 480p", group: .everyday, side: 854, topFPS: 30, quality: 22, sound: 128, share: 0.6)
    static let good = ExportPreset(name: "Good 720p", group: .everyday, side: 1280, topFPS: 30, share: 0.85)
    static let sharp = ExportPreset(name: "Sharp 1080p", group: .everyday, side: 1920, topFPS: 30, share: 0.95)
    static let ownSize = ExportPreset(name: "Your own size", group: .limit, topFPS: 30, limitMB: 0)
    static let all: [ExportPreset] = [
        small, good, sharp,
        ExportPreset(name: "HQ 720p", group: .high, side: 1280, topFPS: 60, speed: "slow", quality: 20, sound: 192, share: 1.1),
        ExportPreset(name: "HQ 1080p", group: .high, side: 1920, topFPS: 60, speed: "slow", quality: 20, sound: 192, share: 1.2),
        ExportPreset(name: "4K HEVC", group: .high, side: 3840, topFPS: 60, codec: .hevc, speed: "fast", quality: 22, sound: 192),
        ExportPreset(name: "Upload 720p", group: .upload, side: 1280, topFPS: 60, quality: 19, sound: 320, share: 1.5),
        ExportPreset(name: "Upload 1080p", group: .upload, side: 1920, topFPS: 60, quality: 19, sound: 320, share: 1.5),
        ExportPreset(name: "Upload 4K", group: .upload, side: 3840, topFPS: 60, quality: 20, sound: 320, share: 1.5),
        ExportPreset(name: "Under 10 MB", group: .limit, topFPS: 30, limitMB: 10),
        ExportPreset(name: "Under 25 MB", group: .limit, topFPS: 30, limitMB: 25),
        ownSize,
        ExportPreset(name: "ProRes 422", group: .editing, codec: .prores(2)),
        ExportPreset(name: "ProRes LT", group: .editing, codec: .prores(1)),
        ExportPreset(name: "ProRes Proxy", group: .editing, codec: .prores(0))]
    static func named(_ n: String?) -> ExportPreset? { all.first { $0.name == n } }
}

/// What Customize changes. Choosing a preset starts these over.
struct ExportChanges: Equatable {
    enum Quality: String, CaseIterable { case smaller = "Smaller file", normal = "Normal", better = "Better picture"; var step: Double { self == .normal ? 0 : self == .smaller ? 3 : -3 } }
    var side: Int?, fps = "", quality = Quality.normal, sound = true, twoPass = true
}

/// Everything about one file that is about to be made.
struct ExportPlan {
    enum Rate: Equatable { case quality(Double), size(Double), prores(Int) }   // size: bytes the file must stay under
    var preset: ExportPreset, width = 0, height = 0
    var side: Int?                 // nil: not resized
    var fps: Double?               // nil: every frame as it comes
    var rate = Rate.quality(23), video = 0.0   // bits a second: exact for a size, a guess for a quality
    var sound = 0, mono = false, twoPass = true
    var most = 0.0                 // for a quality: about the most bits a second worth spending on this source, 0 when unknown
    var seconds = 0.0, bytes = 0.0, text = "", warning: String?, problem: String?

    static let standards = [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60]
    static let leastVideo = 80_000.0, most = 50_000.0

    @MainActor static func make(_ p: ExportPreset, _ c: ExportChanges, ownMB: Double, for item: TrimItem) -> ExportPlan {
        var o = ExportPlan(preset: p); let clip = item.savedLength, w = item.width > 0 ? item.width : 1280, h = item.height > 0 ? item.height : 720, longest = max(w, h), src = item.fps > 0 ? item.fps : 30
        o.seconds = clip; o.twoPass = c.twoPass
        func stop(_ why: String) -> ExportPlan { o.problem = why; o.text = why; return o }
        if clip < 0.5 { return stop("The clip would be shorter than half a second") }
        let typed = c.fps.trimmingCharacters(in: .whitespaces), cap = Double(typed.replacingOccurrences(of: ",", with: "."))
        if !typed.isEmpty { guard let cap, cap >= 1, cap <= 120 else { return stop("The frame rate must be a number from 1 to 120, or blank to keep it") } }

        // Sound: never more than the source has, except that editing gets it uncompressed
        o.mono = item.channels == 1
        if c.sound, item.channels != 0 {
            let has = item.soundBPS > 0 ? [64, 96, 128, 160, 192, 256, 320].first { Double($0 * 1000) >= item.soundBPS * 0.98 } ?? 320 : 320
            o.sound = p.isProRes ? 1536 : min(p.sound, has, o.mono ? 128 : 320)
        }
        // Frames: whole steps, so 59.94 becomes 29.97 and motion stays even
        func slowed(_ top: Double) -> Double? { src <= top + 0.5 ? nil : src >= 47 && src / (src / top - 0.02).rounded(.up) >= 23 ? src / (src / top - 0.02).rounded(.up) : top }
        if let cap { o.fps = cap < src - 0.01 ? cap : nil } else if let top = p.topFPS { o.fps = slowed(top) }
        if p.isProRes, o.fps == nil { o.fps = standards.first { $0 >= src - 0.05 } ?? src }   // Premiere wants an even frame rate
        var side = min(c.side ?? p.side ?? longest, longest)

        if let limit = p.limitMB {
            let mb = limit > 0 ? limit : ownMB
            guard mb.isFinite, mb >= 0.1, mb <= most else { return stop("The size must be between 0.1 and 50,000 MB") }
            let total = (mb * 1_000_000 - 20_000) * 8 * (c.twoPass ? 0.975 : 0.93) / clip
            if o.sound > 0 { o.sound = min(o.sound, total > 2_500_000 ? 160 : total > 1_000_000 ? 96 : total > 300_000 ? 64 : 32); if o.sound <= 64 { o.mono = true } }
            o.video = total - Double(o.sound * 1000)
            guard o.video >= leastVideo else {
                let least = (leastVideo + 32_000) * clip / 8 / 0.93 / 1_000_000 + 0.1
                return stop(String(format: "%g MB is too small for %@. Use at least %.0f MB, or trim more.", mb, TimeFormat.string(clip), least.rounded(.up)))
            }
            if item.videoBPS > 0 { o.video = min(o.video, item.videoBPS * 1.5) }
            o.rate = .size(mb * 1_000_000)
            if c.side == nil || typed.isEmpty {
                let best = AutoPlan.choose(width: w, height: h, sourceFPS: o.fps ?? src, bitrate: o.video, fixedSide: c.side.map { min($0, longest) }, keepFPS: !typed.isEmpty)
                side = best.side; if typed.isEmpty, best.fps < (o.fps ?? src) - 0.01 { o.fps = best.fps }
                if !best.clean { o.warning = "That's small for this length, so the picture will be soft. Trim more or raise the size." }
            } else if o.video / (Double(side * side) * Double(min(w, h)) / Double(longest) * (o.fps ?? src)) < 0.03 { o.warning = "That's very little for this resolution. Trim more, lower it or raise the size." }
        }
        let scale = Double(side) / Double(longest)
        o.side = side < longest ? side : nil; o.width = Int((Double(w) * scale / 2).rounded()) * 2; o.height = Int((Double(h) * scale / 2).rounded()) * 2
        let pixels = Double(o.width * o.height), rate = o.fps ?? src
        switch p.codec {
        case .prores(let kind): o.rate = .prores(kind); o.video = pixels * rate * [0.724, 1.641, 2.365][kind]
        case .h264 where p.limitMB == nil, .hevc where p.limitMB == nil:
            let q = p.quality + c.quality.step; o.rate = .quality(q)
            o.video = 0.0835 * pow(2, (23 - q) / 6) * pow(921_600 / pixels, 0.25) * pow(30 / max(15, rate), 0.35) * pixels * rate * (p.codec == .hevc ? 1.1 : 1)
            // With a floor, so drawings on a nearly empty picture stay crisp
            if item.videoBPS > 0 { o.most = max(item.videoBPS * p.share, pixels * rate * 0.015); o.video = min(o.video, o.most) }
        default: break
        }
        o.bytes = (o.video + Double(o.sound * 1000)) * clip / 8; if case .size(let most) = o.rate { o.bytes = min(o.bytes, most) }
        let size = ByteCountFormatter.string(fromByteCount: Int64(o.bytes), countStyle: .file), fps = (rate * 100).rounded() / 100
        let kind = p.isProRes ? "ProRes .mov" : p.codec == .hevc ? "HEVC .mp4" : "H.264 .mp4"
        o.text = "\(o.width)×\(o.height) · \(String(format: "%g", fps)) fps · \(kind)\(p.isProRes ? "" : ", web optimized") · "
        if case .size(let most) = o.rate { o.text += o.bytes < most * 0.9 ? "about \(size)" : String(format: "under %g MB", most / 1_000_000) } else { o.text += "about \(size)" + (p.isProRes ? "" : ", depending on the picture") }
        if let want = c.side ?? p.side, want > longest { o.text += ". Kept at the video's own size" }
        return o
    }
}

/// For a size limit: the highest resolution, and the highest frame rate that still leaves enough bits per pixel.
/// Sharpness beats smoothness: the frame rate drops (to 15) before the resolution does. Never upscales.
enum AutoPlan {
    static let ladder = [3840, 2560, 1920, 1280, 960, 854, 640, 480]
    static let clean = 0.06   // bits per pixel

    static func choose(width w: Int, height h: Int, sourceFPS: Double, bitrate: Double, fixedSide: Int? = nil, keepFPS: Bool = false) -> (side: Int, fps: Double, clean: Bool) {
        let longest = max(w, h), ratio = Double(min(w, h)) / Double(longest), top = min(longest, ladder[0])
        let rungs = fixedSide.map { [$0] } ?? (ladder.filter { $0 < top } + [top]).sorted(by: >)
        let frames = keepFPS ? [sourceFPS] : [sourceFPS] + [24.0, 15].filter { $0 < sourceFPS - 0.5 }
        for side in rungs { for f in frames where bitrate / (Double(side * side) * ratio * f) >= clean { return (side, f, true) } }
        return (rungs.last!, frames.last!, false)
    }
}

/// What ffmpeg is told.
struct ExportCommand {
    let plan: ExportPlan, input: URL, start: Double, seconds: Double
    var turns = 0, drawings: [DrawingPainter.Patch] = [], shown = CGSize.zero

    /// pass 0 is the only one. With two, the first only looks at the video and writes `stats`.
    func arguments(to out: String, pass: Int = 0, stats: URL? = nil, quality: Double? = nil, bitrate: Double? = nil, sample: (at: Double, seconds: Double)? = nil) -> [String] {
        var tail: [String] = [], p = plan.preset
        if let side = plan.side { tail.append("scale=w=\(side):h=\(side):force_original_aspect_ratio=decrease:force_divisible_by=2") } else { tail.append("scale=trunc(iw/2)*2:trunc(ih/2)*2") }
        tail.append("setsar=1"); if let fps = plan.fps { tail.append(String(format: "fps=%.5f", fps)) }
        let turn = Rotation.ffmpegFilter(turns: turns), rest = tail.joined(separator: ",")
        let from = start + (sample?.at ?? 0)
        var a = ["-hide_banner", "-loglevel", "warning", "-nostdin", "-y"]
        if from > 0 { a += ["-ss", String(format: "%.3f", from)] }
        a += ["-i", input.path]
        for d in drawings where sample == nil { a += ["-i", d.file.path] }
        a += ["-t", String(format: "%.3f", sample?.seconds ?? seconds)]
        if drawings.isEmpty || sample != nil { a += ["-map", "0:v:0", "-vf", (turn.map { $0 + "," } ?? "") + rest] } else {
            // Drawn at the picture's full size, after the turn and before shrinking, in the video's own color system.
            let matrix = min(shown.width, shown.height) >= 720 ? "bt709" : "bt601"
            var graph = "[0:v:0]" + (turn.map { $0 + "," } ?? "") + "scale=\(Int(shown.width)):\(Int(shown.height)),setsar=1[v0]"
            for (i, d) in drawings.enumerated() {
                graph += ";[\(i + 1):v]scale=out_color_matrix=\(matrix):out_range=tv,format=yuva420p[d\(i)]"
                graph += String(format: ";[v%d][d%d]overlay=x=%d:y=%d:enable='gte(t,%.4f)*lt(t,%.4f)'[v%d]", i, i, d.x, d.y, d.start, d.end, i + 1)
            }
            a += ["-filter_complex", graph + ";[v\(drawings.count)]\(rest)[out]", "-map", "[out]"]
        }
        let quiet = pass == 1 || sample != nil || plan.sound == 0
        if !quiet { a += ["-map", "0:a:0?"] }
        if case .prores(let kind) = plan.rate {
            a += ["-c:v", "prores_ks", "-profile:v", "\(kind)", "-vendor", "apl0", "-pix_fmt", "yuv422p10le"]
        } else {
            p.codec == .hevc ? (a += ["-c:v", "libx265", "-preset", p.speed, "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1", "-x265-params", "log-level=error"]) : (a += ["-c:v", "libx264", "-preset", p.speed, "-profile:v", "high", "-pix_fmt", "yuv420p"])
            if p.group == .upload { a += ["-force_key_frames", "expr:gte(t,n_forced*2)"] }   // sites cut videos up themselves
            if case .quality(let q) = plan.rate { a += ["-crf", String(format: "%.2f", quality ?? q)] } else {
                let b = Int(bitrate ?? plan.video); a += ["-b:v", "\(b)", "-maxrate", "\(pass == 0 ? b * 3 / 2 : b * 3)", "-bufsize", "\(pass == 0 ? b * 2 : b * 4)"]
            }
            if pass > 0, let stats { a += ["-pass", "\(pass)", "-passlogfile", stats.path] }
        }
        if quiet { a.append("-an") } else if p.isProRes { a += ["-c:a", "pcm_s16le"] } else { a += ["-c:a", "aac", "-b:a", "\(plan.sound)k", "-ac", plan.mono ? "1" : "2"] }
        if pass == 1 { return a + ["-progress", "pipe:1", "-f", "null", "/dev/null"] }
        if !p.isProRes, sample == nil { a += ["-movflags", "+faststart"] }
        return a + ["-progress", "pipe:1", out]
    }
}
