import Foundation
import AVFoundation
import AppKit

/// Ported from the Android app's core (Preset.kt, PackageBuilder.kt, PdfWriter.kt) so both apps make the same PDFs.
struct SamplingSettings: Equatable {
    var fps: Double          // frames per second; 0.5 = one frame every 2 s
    var maxSide: Int         // each frame fits inside maxSide × maxSide
    var jpegQuality: Int     // FFmpeg-style -q:v scale, 2 = best, 31 = smallest

    static let minFPS = 0.05, maxFPS = 30.0, minSide = 320, maxSide = 4096, maxFrames = 5000

    var interval: Double { 1 / fps }
    func expectedFrames(_ duration: Double) -> Int { max(1, Int((duration * fps - 1e-9).rounded(.up))) }
    func expectedParts(_ duration: Double) -> Int { Int((Double(expectedFrames(duration)) / Double(FramesPDF.maxPages)).rounded(.up)) }

    func problem(duration: Double?) -> String? {
        if !fps.isFinite || fps < Self.minFPS || fps > Self.maxFPS { return "Frames per second must be between 0.05 and 30" }
        if maxSide < Self.minSide || maxSide > Self.maxSide { return "Resolution must be between 320 and 4096 px" }
        if jpegQuality < 2 || jpegQuality > 31 { return "JPEG quality must be between 2 (best) and 31 (smallest)" }
        if let d = duration, expectedFrames(d) > Self.maxFrames {
            return "That would be \(expectedFrames(d)) frames; the limit is \(Self.maxFrames). Lower the frames per second."
        }
        return nil
    }

    /// Approximate mapping of the -q:v scale to macOS's JPEG compression factor.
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

struct PdfFrame { let file: URL; let width: Int; let height: Int; let caption: String }

enum FramesPDF {
    static let maxBytes = 28 * 1024 * 1024
    static let maxPages = 100
    static let pageOverhead = 700, documentOverhead = 1500

    static func timestampDecimals(_ interval: Double) -> Int {
        if abs(interval - interval.rounded()) < 1e-6 { return 0 }
        return interval >= 0.1 ? 1 : 2
    }

    static func formatTimestamp(_ seconds: Double, decimals: Int = 0) -> String {
        let safe = max(0, seconds)
        let scale = Int(pow(10, Double(decimals)))
        var whole = Int((safe + 1e-9).rounded(.down))
        var frac = max(0, Int(((safe - Double(whole)) * Double(scale)).rounded()))
        if frac >= scale { whole += 1; frac = 0 }
        let base = String(format: "%02d:%02d:%02d", whole / 3600, whole % 3600 / 60, whole % 60)
        return decimals > 0 ? base + "." + String(format: "%0\(decimals)d", frac) : base
    }

    static func fpsLabel(_ fps: Double) -> String {
        var s = String(format: "%.2f", fps)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) { s.removeLast() }
        return s
    }

    /// Groups consecutive frames so every group fits within maxBytes and maxPages.
    static func split(_ sizes: [Int], maxBytes: Int = maxBytes, maxPages: Int = maxPages) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var start = 0, bytes = documentOverhead
        for i in sizes.indices {
            let cost = sizes[i] + pageOverhead
            let pages = i - start
            if pages > 0 && (bytes + cost > maxBytes || pages >= maxPages) {
                groups.append(start..<i); start = i; bytes = documentOverhead
            }
            bytes += cost
        }
        if !sizes.isEmpty { groups.append(start..<sizes.count) }
        return groups
    }

    /// One frame per page; each JPEG embedded byte for byte (DCTDecode); captions in built-in Helvetica.
    static func write(_ frames: [PdfFrame], to out: URL) throws {
        let pageWidth = 612.0, captionHeight = 28.0
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out); defer { try? h.close() }
        var count = 0
        func put(_ d: Data) throws { try h.write(contentsOf: d); count += d.count }
        func text(_ s: String) throws { try put(s.data(using: .isoLatin1, allowLossyConversion: true)!) }
        func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
        }
        let pageID = { (i: Int) in 4 + i * 3 }, contentID = { (i: Int) in 5 + i * 3 }, imageID = { (i: Int) in 6 + i * 3 }
        var offsets = [Int](repeating: 0, count: 3 + frames.count * 3 + 1)
        func obj(_ id: Int, _ body: () throws -> Void) throws { offsets[id] = count; try text("\(id) 0 obj\n"); try body(); try text("endobj\n") }

        try put(Data("%PDF-1.4\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 0x0A]))
        try obj(1) { try text("<< /Type /Catalog /Pages 2 0 R >>\n") }
        try obj(2) { try text("<< /Type /Pages /Kids [\(frames.indices.map { "\(pageID($0)) 0 R" }.joined(separator: " "))] /Count \(frames.count) >>\n") }
        try obj(3) { try text("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\n") }
        for (i, f) in frames.enumerated() {
            let imageHeight = pageWidth * Double(f.height) / Double(f.width)
            let content = "q \(Int(pageWidth)) 0 0 \(fmt(imageHeight)) 0 \(Int(captionHeight)) cm /Im0 Do Q\nBT /F1 12 Tf 10 10 Td (\(esc(f.caption))) Tj ET\n"
            let contentData = content.data(using: .isoLatin1, allowLossyConversion: true)!
            let jpeg = try Data(contentsOf: f.file)
            try obj(pageID(i)) {
                try text("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(Int(pageWidth)) \(fmt(imageHeight + captionHeight))] /Resources << /Font << /F1 3 0 R >> /XObject << /Im0 \(imageID(i)) 0 R >> >> /Contents \(contentID(i)) 0 R >>\n")
            }
            try obj(contentID(i)) { try text("<< /Length \(contentData.count) >>\nstream\n"); try put(contentData); try text("endstream\n") }
            try obj(imageID(i)) {
                try text("<< /Type /XObject /Subtype /Image /Width \(f.width) /Height \(f.height) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length \(jpeg.count) >>\nstream\n")
                try put(jpeg); try text("\nendstream\n")
            }
        }
        let xref = count
        try text("xref\n0 \(offsets.count)\n0000000000 65535 f \n")
        for id in 1..<offsets.count { try text(String(format: "%010d 00000 n \n", offsets[id])) }
        try text("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
    }

    /// Extracts frames inside [start, end) and writes them as one or more PDFs next to `outDir/base`.
    /// `progress` gets 0...1. Returns the PDFs in order. Cleans up on failure or cancellation.
    static func make(source: URL, start: Double, end: Double, settings: SamplingSettings, outDir: URL, base: String,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> [URL] {
        let clip = end - start
        let count = settings.expectedFrames(clip)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBoss-frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let asset = AVURLAsset(url: source)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: settings.maxSide, height: settings.maxSide)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let title = source.deletingPathExtension().lastPathComponent
        let startDecimals = start > 0 && start != start.rounded(.down) ? 1 : 0
        let decimals = max(timestampDecimals(settings.interval), startDecimals)

        var frames: [PdfFrame] = []
        for i in 0..<count {
            try Task.checkCancellation()
            let t = start + Double(i) * settings.interval
            let (cg, _) = try await gen.image(at: CMTime(seconds: min(t, end - 0.001), preferredTimescale: 600))
            let rep = NSBitmapImageRep(cgImage: cg)
            guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: settings.compressionFactor]) else {
                throw VBError(message: "Could not encode frame \(i + 1).")
            }
            let file = work.appendingPathComponent(String(format: "f%05d.jpg", i))
            try jpeg.write(to: file)
            frames.append(PdfFrame(file: file, width: cg.width, height: cg.height,
                                   caption: "\(title) | \(formatTimestamp(t, decimals: decimals)) | frame \(i + 1) of \(count)"))
            progress(0.9 * Double(i + 1) / Double(count))
        }

        let sizes = try frames.map { try ($0.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        if let big = sizes.firstIndex(where: { $0 + documentOverhead + pageOverhead > maxBytes }) {
            throw VBError(message: String(format: "Frame %d alone is %.2f MB, over the 28 MB PDF part limit. Lower the resolution or raise the JPEG quality number.", big + 1, Double(sizes[big]) / 1_048_576))
        }
        let groups = split(sizes)
        var written: [URL] = []
        do {
            for (n, range) in groups.enumerated() {
                try Task.checkCancellation()
                let name = groups.count == 1 ? "\(base).pdf" : "\(base)_part\(n + 1)of\(groups.count).pdf"
                let out = outDir.appendingPathComponent(name)
                written.append(out)
                try write(Array(frames[range]), to: out)
                let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size > maxBytes {
                    throw VBError(message: String(format: "PDF part %d reached %.2f MB, over the 28 MB limit. Lower the resolution or raise the JPEG quality number.", n + 1, Double(size) / 1_048_576))
                }
                progress(0.9 + 0.1 * Double(n + 1) / Double(groups.count))
            }
        } catch {
            written.forEach { try? FileManager.default.removeItem(at: $0) }
            throw error
        }
        return written
    }
}
