import Foundation

/// One caption cue: when it starts and what is said.
struct CaptionLine: Equatable { let startMs: Int; let text: String }

/// Ported from the Android app (core/Captions.kt and TranscriptEngine.kt) so both apps read captions the same way.
enum Captions {
    private static let timing = try! NSRegularExpression(pattern: #"^\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})"#)

    private static func timingStart(_ line: String) -> String? {
        let ns = line as NSString
        guard let m = timing.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Parses WebVTT or SRT: timing line, then text lines, then a blank line.
    static func parseVttOrSrt(_ content: String) -> [CaptionLine] {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var out: [CaptionLine] = []
        var i = 0
        while i < lines.count {
            guard let start = timingStart(lines[i]) else { i += 1; continue }
            i += 1
            var text: [String] = []
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, timingStart(lines[i]) == nil {
                text.append(lines[i]); i += 1
            }
            let clean = cleanText(text.joined(separator: " "))
            if !clean.isEmpty { out.append(CaptionLine(startMs: parseTimestamp(start), text: clean)) }
        }
        return dedupeRolling(out)
    }

    /// "1:02:03.456", "02:03.456" or "00:02:03,456" to milliseconds.
    static func parseTimestamp(_ s: String) -> Int {
        var total = 0.0
        for p in s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":") {
            total = total * 60 + (Double(p) ?? 0)
        }
        return Int((total * 1000).rounded())
    }

    /// Strips markup and HTML entities, collapses whitespace.
    static func cleanText(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for _ in 0..<2 {  // sometimes double-encoded (&amp;#39;)
            s = s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&nbsp;", with: " ")
            let re = try! NSRegularExpression(pattern: "&#(\\d+);")
            let ns = s as NSString
            var result = ""; var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let code = Int(ns.substring(with: m.range(at: 1))).flatMap(UnicodeScalar.init).map { String(Character($0)) }
                result += code ?? ns.substring(with: m.range)
                last = m.range.location + m.range.length
            }
            s = result + ns.substring(from: last)
        }
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// YouTube's auto captions repeat each line as the next rolls in; keep each word once.
    static func dedupeRolling(_ lines: [CaptionLine]) -> [CaptionLine] {
        var out: [CaptionLine] = []
        for line in lines {
            guard let prev = out.last else { out.append(line); continue }
            if line.text == prev.text || prev.text.hasSuffix(line.text) { continue }
            if line.text.hasPrefix(prev.text) {
                let rest = String(line.text.dropFirst(prev.text.count)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { out.append(CaptionLine(startMs: line.startMs, text: rest)) }
                continue
            }
            out.append(line)
        }
        return out
    }

    /// One paragraph, or one "[m:ss] text" line per cue.
    static func format(_ lines: [CaptionLine], timestamps: Bool) -> String {
        timestamps ? lines.map { "[\(stamp($0.startMs))] \($0.text)" }.joined(separator: "\n")
                   : lines.map(\.text).joined(separator: " ").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    static func stamp(_ ms: Int) -> String {
        let s = ms / 1000, h = s / 3600, m = s % 3600 / 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
    }

    /// SRT built from cues; each ends when the next starts (last one lasts 3 s).
    static func srt(_ lines: [CaptionLine]) -> String {
        func t(_ ms: Int) -> String { String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000) }
        return lines.enumerated().map { i, l in
            let end = i + 1 < lines.count ? max(l.startMs + 1, lines[i + 1].startMs) : l.startMs + 3000
            return "\(i + 1)\n\(t(l.startMs)) --> \(t(end))\n\(l.text)\n"
        }.joined(separator: "\n")
    }

    static let readableExtensions: Set<String> = ["json3", "vtt", "srt"]

    /// Human-written English first, then YouTube's auto original (en-orig), then anything; JSON3 > VTT > SRT.
    static func pickSubtitleFile(_ names: [String]) -> String? {
        func ext(_ n: String) -> String { (n as NSString).pathExtension.lowercased() }
        func lang(_ n: String) -> String { ((n as NSString).deletingPathExtension as NSString).pathExtension.lowercased() }
        func langRank(_ n: String) -> Int {
            switch lang(n) {
            case "en": return 0
            case "en-us": return 1
            case "en-gb": return 2
            case "en-orig": return 4
            case let l where l.hasPrefix("en") || l.hasPrefix("eng"): return 3
            default: return 5
            }
        }
        func formatRank(_ n: String) -> Int { ext(n) == "json3" ? 0 : ext(n) == "vtt" ? 1 : 2 }
        return names.filter { readableExtensions.contains(ext($0)) }
            .min { (langRank($0), formatRank($0), $0) < (langRank($1), formatRank($1), $1) }
    }

    static func languageOf(_ name: String) -> String { ((name as NSString).deletingPathExtension as NSString).pathExtension }

    /// YouTube's JSON3 caption format: events[].segs[].utf8, start in tStartMs.
    static func parseJson3(_ data: Data) -> [CaptionLine] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return [] }
        return events.compactMap { e in
            guard let segs = e["segs"] as? [[String: Any]] else { return nil }
            let text = cleanText(segs.compactMap { $0["utf8"] as? String }.joined())
            return text.isEmpty ? nil : CaptionLine(startMs: (e["tStartMs"] as? Int) ?? 0, text: text)
        }
    }

    static func isYouTube(_ url: String) -> Bool {
        guard let h = URL(string: url)?.host?.lowercased() else { return false }
        return h == "youtu.be" || h == "youtube.com" || h.hasSuffix(".youtube.com")
    }
}

/// Thrown when a link reads fine but has no captions, so the caller can fall back to Whisper.
struct NoCaptionsError: LocalizedError { var errorDescription: String? { "This video has no captions." } }

struct CaptionResult { let title: String; let language: String; let auto: Bool?; let method: String; let lines: [CaptionLine] }

/// Gets a link's captions as text without downloading the video: YouTube direct first, then yt-dlp.
enum CaptionFetcher {
    static func fetch(_ url: String, log: @escaping @Sendable (String) -> Void) async throws -> CaptionResult {
        if Captions.isYouTube(url) {
            do {
                let r = try await YouTubeDirect.fetch(url)
                log("Transcript: YouTube direct, \(r.lines.count) lines (\(r.language))")
                return r
            } catch {
                log("Transcript: YouTube direct failed (\(error.localizedDescription)); trying yt-dlp…")
            }
        }
        try Task.checkCancellation()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBoss-subs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let youtube = Captions.isYouTube(url)
        var res = try await ytdlpSubs(url, langs: youtube ? "en,en-orig,en-US,en-GB,-live_chat" : "en.*,eng.*", dir: work)
        var pick = Captions.pickSubtitleFile(res.files)
        if pick == nil && !youtube && res.code == 0 {
            log("Transcript: no English captions; trying any language…")
            res = try await ytdlpSubs(url, langs: "all,-live_chat", dir: work)
            pick = Captions.pickSubtitleFile(res.files)
        }
        guard let pick else {
            if res.code != 0 {
                let err = res.log.split(separator: "\n").last { $0.hasPrefix("ERROR") }.map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                throw VBError(message: String((err ?? "yt-dlp couldn't read this link.").prefix(220)))
            }
            throw NoCaptionsError()
        }
        let data = try Data(contentsOf: work.appendingPathComponent(pick))
        let lines = pick.lowercased().hasSuffix(".json3") ? Captions.parseJson3(data) : Captions.parseVttOrSrt(String(decoding: data, as: UTF8.self))
        guard !lines.isEmpty else { throw VBError(message: "Found captions, but they were empty.") }
        let lang = Captions.languageOf(pick)
        log("Transcript: yt-dlp, \(lines.count) lines from \(pick)")
        return CaptionResult(title: res.title ?? url, language: lang.replacingOccurrences(of: "-orig", with: ""),
                             auto: lang.hasSuffix("-orig") ? true : nil, method: "yt-dlp", lines: lines)
    }

    private static func ytdlpSubs(_ url: String, langs: String, dir: URL) async throws -> (title: String?, files: [String], code: Int32, log: String) {
        guard let ytdlp = Tools.find("yt-dlp") else { throw VBError(message: "yt-dlp is missing from Video Boss. Reinstall the app.") }
        let marker = "VBTITLE "
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ytdlp)
        p.environment = Tools.environment
        p.arguments = ["--ignore-config", "--no-playlist", "--no-simulate", "--no-colors", "--no-progress",
                       "--socket-timeout", "20", "--retries", "3",
                       "--skip-download", "--write-subs", "--write-auto-subs",
                       "--sub-langs", langs, "--sub-format", "json3/vtt/srt/best",
                       "-P", dir.path, "-o", "%(id)s", "--print", "\(marker)%(title,description,uploader)s", "--", url]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let out = await withTaskCancellationHandler {
            await Task.detached { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }.value
        } onCancel: { p.terminate() }
        p.waitUntilExit()
        try Task.checkCancellation()
        let title = out.split(separator: "\n").first { $0.hasPrefix(marker) }.map { String($0.dropFirst(marker.count)) }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return (title.flatMap { $0.isEmpty || $0 == "NA" ? nil : $0 }, files, p.terminationStatus, out)
    }
}

/// The YouTube Android client's player request returns caption tracks (same approach as the Android app).
enum YouTubeDirect {
    static let clientVersion = "20.10.38"
    static let userAgent = "com.google.android.youtube/\(clientVersion) (Linux; U; Android 14) gzip"

    static func videoID(_ input: String) -> String? {
        for pattern in [#"youtu\.be/([\w-]{11})"#, #"[?&]v=([\w-]{11})"#, #"/(?:shorts|embed|live|v)/([\w-]{11})"#] {
            if let r = input.range(of: pattern, options: .regularExpression) {
                let m = String(input[r]); return String(m.suffix(11))
            }
        }
        return nil
    }

    static func fetch(_ url: String, lang: String = "en") async throws -> CaptionResult {
        guard let id = videoID(url) else { throw VBError(message: "No video ID in that YouTube link.") }
        let body: [String: Any] = ["videoId": id, "context": ["client": ["clientName": "ANDROID", "clientVersion": clientVersion,
                                                                         "androidSdkVersion": 34, "hl": "en", "gl": "US"]]]
        let data = try await http("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", body: try JSONSerialization.data(withJSONObject: body))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw VBError(message: "Unexpected answer from YouTube.") }
        let title = ((root["videoDetails"] as? [String: Any])?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
        let tracks = (((root["captions"] as? [String: Any])?["playerCaptionsTracklistRenderer"] as? [String: Any])?["captionTracks"] as? [[String: Any]]) ?? []
        guard !tracks.isEmpty else {
            let why = (root["playabilityStatus"] as? [String: Any])?["reason"] as? String ?? ""
            throw VBError(message: why.isEmpty ? "No caption tracks." : "YouTube says: \(why)")
        }
        func code(_ t: [String: Any]) -> String { t["languageCode"] as? String ?? "" }
        func asr(_ t: [String: Any]) -> Bool { (t["kind"] as? String) == "asr" }
        let track = tracks.first { code($0) == lang && !asr($0) } ?? tracks.first { code($0) == lang }
            ?? tracks.first { code($0).hasPrefix(lang) } ?? tracks[0]
        guard let base = track["baseUrl"] as? String else { throw VBError(message: "Caption track has no address.") }
        let xml = String(decoding: try await http(base, body: nil), as: UTF8.self)
        let re = try NSRegularExpression(pattern: #"<(?:p|text)\b([^>]*)>([\s\S]*?)</(?:p|text)>"#)
        let ns = xml as NSString
        var lines: [CaptionLine] = []
        for m in re.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            let attrs = ns.substring(with: m.range(at: 1))
            var start = 0
            if let r = attrs.range(of: #"\bt="(\d+)""#, options: .regularExpression) {
                start = Int(attrs[r].filter(\.isNumber)) ?? 0
            } else if let r = attrs.range(of: #"\bstart="([\d.]+)""#, options: .regularExpression) {
                start = Int(((Double(attrs[r].dropFirst(7).dropLast()) ?? 0) * 1000))
            }
            let text = Captions.cleanText(ns.substring(with: m.range(at: 2)))
            if !text.isEmpty { lines.append(CaptionLine(startMs: start, text: text)) }
        }
        guard !lines.isEmpty else { throw VBError(message: "Caption track was empty.") }
        return CaptionResult(title: title, language: code(track), auto: asr(track), method: "YouTube direct", lines: lines)
    }

    private static func http(_ url: String, body: Data?) async throws -> Data {
        var req = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let body { req.httpMethod = "POST"; req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw VBError(message: "YouTube answered \(code)") }
        return data
    }
}
