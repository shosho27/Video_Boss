import Foundation

struct PodcastEpisode { let show: String; let title: String; let audio: URL; let date: Date? }

/// Turns a Spotify or Apple Podcasts episode link (or a direct audio link) into the episode's public audio file.
/// Spotify's own audio is DRM-protected, so for Spotify we find the same episode in the show's public RSS feed
/// (show name from the Spotify page, feed address from Apple's podcast directory).
enum PodcastResolver {
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "ogg", "opus", "flac"]

    static func isPodcastLink(_ s: String) -> Bool {
        guard let u = URL(string: s), let host = u.host?.lowercased() else { return false }
        if host == "open.spotify.com" && (u.path.contains("/episode/") || u.path.contains("/show/")) { return true }
        if host == "podcasts.apple.com" { return true }
        return audioExtensions.contains(u.pathExtension.lowercased())
    }

    static func resolve(_ link: String, log: @escaping @Sendable (String) -> Void) async throws -> PodcastEpisode {
        guard let u = URL(string: link), let host = u.host?.lowercased() else { throw VBError(message: "That link isn't valid.") }
        if audioExtensions.contains(u.pathExtension.lowercased()) {
            return PodcastEpisode(show: "", title: u.deletingPathExtension().lastPathComponent, audio: u, date: nil)
        }
        if host == "open.spotify.com" { return try await spotify(u, log: log) }
        return try await apple(u, log: log)
    }

    // MARK: Spotify

    private static func spotify(_ u: URL, log: @escaping @Sendable (String) -> Void) async throws -> PodcastEpisode {
        guard u.path.contains("/episode/") else { throw VBError(message: "That's a show link. Open one episode in Spotify and copy its link.") }
        let clean = "https://open.spotify.com" + u.path   // drop ?si= tracking
        let oembed = try await Net.get("https://open.spotify.com/oembed?url=" + (clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clean))
        guard let title = (try JSONSerialization.jsonObject(with: oembed) as? [String: Any])?["title"] as? String else {
            throw VBError(message: "Spotify didn't say which episode that is.")
        }
        let page = String(decoding: try await Net.get(clean), as: UTF8.self)
        guard let show = match(#"Listen to this episode from (.+?) on Spotify"#, in: page).map(htmlDecode) else {
            throw VBError(message: "Couldn't read the show's name from Spotify.")
        }
        let date = match(#"name="music:release_date" content="([^"]+)""#, in: page).flatMap { ISO8601DateFormatter().date(from: $0) }
        log("Podcast: Spotify episode \"\(title)\" from \(show)")
        guard let feed = try await feedURL(forShow: show) else {
            throw VBError(message: "\(show) has no public feed (it may be a Spotify exclusive), so the episode can't be downloaded.")
        }
        log("Podcast: public feed \(feed)")
        let items = try await FeedParser.items(at: feed)
        guard let item = bestMatch(title: title, date: date, in: items) else {
            throw VBError(message: "Couldn't find \"\(title)\" in \(show)'s public feed. It may be Spotify-only.")
        }
        return PodcastEpisode(show: show, title: item.title, audio: item.audio, date: item.date)
    }

    /// Apple's podcast directory: the show whose name matches, or the first result.
    private static func feedURL(forShow show: String) async throws -> URL? {
        let term = show.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? show
        let data = try await Net.get("https://itunes.apple.com/search?media=podcast&entity=podcast&limit=10&term=\(term)")
        let results = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let pick = results.first { norm($0["collectionName"] as? String ?? "") == norm(show) } ?? results.first
        return (pick?["feedUrl"] as? String).flatMap(URL.init(string:))
    }

    // MARK: Apple Podcasts

    private static func apple(_ u: URL, log: @escaping @Sendable (String) -> Void) async throws -> PodcastEpisode {
        guard let showID = match(#"/id(\d+)"#, in: u.path) else { throw VBError(message: "That Apple Podcasts link has no show ID.") }
        guard let episodeID = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "i" })?.value else {
            throw VBError(message: "That's a show link. Open one episode in Apple Podcasts and copy its link.")
        }
        let data = try await Net.get("https://itunes.apple.com/lookup?id=\(showID)&entity=podcastEpisode&limit=200")
        let results = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let show = results.first { ($0["wrapperType"] as? String) == "track" }?["collectionName"] as? String ?? ""
        if let ep = results.first(where: { "\($0["trackId"] ?? "")" == episodeID }),
           let audio = (ep["episodeUrl"] as? String).flatMap(URL.init(string:)) {
            log("Podcast: Apple episode \"\(ep["trackName"] as? String ?? "")\" from \(show)")
            return PodcastEpisode(show: show, title: ep["trackName"] as? String ?? "Episode", audio: audio,
                                  date: (ep["releaseDate"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
        }
        // Older episode: find it in the show's feed by the title on the Apple page.
        guard let feed = (results.first?["feedUrl"] as? String).flatMap(URL.init(string:)) else { throw VBError(message: "This show has no public feed.") }
        let page = String(decoding: try await Net.get(u.absoluteString), as: UTF8.self)
        guard let title = match(#"<meta property="og:title" content="([^"]+)""#, in: page).map(htmlDecode) else {
            throw VBError(message: "Couldn't read the episode's title from Apple Podcasts.")
        }
        log("Podcast: Apple episode \"\(title)\" (searching the feed)")
        guard let item = bestMatch(title: title, date: nil, in: try await FeedParser.items(at: feed)) else {
            throw VBError(message: "Couldn't find \"\(title)\" in the show's feed.")
        }
        return PodcastEpisode(show: show, title: item.title, audio: item.audio, date: item.date)
    }

    // MARK: Any podcast web page (Libsyn, Podbean, Buzzsprout, show websites…)

    enum PageResult { case episode(PodcastEpisode), show(name: String, items: [FeedItem]), nothing }

    /// Reads a web page's code: an episode page names its audio file (for sharing on X/Facebook or in its player);
    /// a show page names the show's RSS feed. Pages with neither are left to the video route.
    static func inspectPage(_ link: String, log: @escaping @Sendable (String) -> Void) async throws -> PageResult {
        guard let base = URL(string: link) else { return .nothing }
        let html = String(decoding: try await Net.get(link).prefix(3_000_000), as: UTF8.self)
        let tags = metaTags(html)
        func meta(_ key: String) -> String? { tags[key.lowercased()].map(htmlDecode).flatMap { $0.isEmpty ? nil : $0 } }
        let site = meta("og:site_name")
        var title = meta("og:title") ?? match(#"(?is)<title[^>]*>(.*?)</title>"#, in: html).map(htmlDecode) ?? ""
        let feedHref = rssLink(html).flatMap { URL(string: htmlDecode($0), relativeTo: base)?.absoluteURL }
        var show = site ?? ""
        var feed: (show: String, items: [FeedItem])?
        if let feedHref {
            do { feed = try await FeedParser.feed(at: feedHref) } catch { log("Podcast page: feed failed (\(error.localizedDescription))") }
            if let f = feed, !f.show.isEmpty { show = f.show }
            log("Podcast page: feed \(feedHref) (\(feed?.items.count ?? 0) episodes)")
        }
        // "Show: Episode" or "Episode | Show" titles: keep just the episode.
        for sep in [": ", " | ", " - ", " – "] where !show.isEmpty {
            if title.hasPrefix(show + sep) { title = String(title.dropFirst(show.count + sep.count)) }
            if title.hasSuffix(sep + show) { title = String(title.dropLast(show.count + sep.count)) }
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isShowPage = title.isEmpty || norm(title) == norm(show)

        if !isShowPage, let audio = pageAudio(html, tags: tags, base: base) {
            log("Podcast page: episode \"\(title)\" audio \(audio.absoluteString)")
            let date = feed.flatMap { bestMatch(title: title, date: nil, in: $0.items) }?.date
            return .episode(PodcastEpisode(show: show, title: title, audio: audio, date: date))
        }
        guard let f = feed, !f.items.isEmpty else { return .nothing }
        if !isShowPage, let item = f.items.first(where: { norm($0.title) == norm(title) }) {
            log("Podcast page: found \"\(item.title)\" in the feed")
            return .episode(PodcastEpisode(show: show, title: item.title, audio: item.audio, date: item.date))
        }
        return .show(name: show.isEmpty ? (base.host ?? "Podcast") : show, items: f.items)
    }

    /// Every <meta> tag's property/name → content, lowercased keys.
    static func metaTags(_ html: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"(?is)<meta\s[^>]*>"#) else { return out }
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range, in: html) else { continue }
            let tag = String(html[r]); let a = attributes(tag)
            if let key = (a["property"] ?? a["name"])?.lowercased(), let content = a["content"], out[key] == nil { out[key] = content }
        }
        return out
    }

    static func attributes(_ tag: String) -> [String: String] {
        var a: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"([a-zA-Z:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#) else { return a }
        for m in re.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let k = Range(m.range(at: 1), in: tag) else { continue }
            let v = Range(m.range(at: 2), in: tag) ?? Range(m.range(at: 3), in: tag)
            a[tag[k].lowercased()] = v.map { String(tag[$0]) } ?? ""
        }
        return a
    }

    /// <link rel="alternate" type="application/rss+xml" href="…">
    static func rssLink(_ html: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?is)<link\s[^>]*>"#) else { return nil }
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range, in: html) else { continue }
            let a = attributes(String(html[r]))
            if (a["type"] ?? "").lowercased().contains("rss+xml"), let href = a["href"] { return href }
        }
        return nil
    }

    /// The episode's audio: share tags first, then the page's own player, then any link to an audio file.
    static func pageAudio(_ html: String, tags: [String: String], base: URL) -> URL? {
        func url(_ s: String?) -> URL? {
            guard let s = s.map(htmlDecode), !s.isEmpty, let u = URL(string: s, relativeTo: base)?.absoluteURL,
                  u.scheme?.hasPrefix("http") == true else { return nil }
            return u
        }
        func isAudio(_ u: URL) -> Bool { audioExtensions.contains(u.pathExtension.lowercased()) }
        if let u = url(tags["twitter:player:stream"]),
           isAudio(u) || (tags["twitter:player:stream:content_type"] ?? "").lowercased().hasPrefix("audio") { return u }
        for key in ["og:audio:secure_url", "og:audio:url", "og:audio"] { if let u = url(tags[key]) { return u } }
        if let re = try? NSRegularExpression(pattern: #"(?is)<(?:audio|source)\s[^>]*>"#) {
            for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r = Range(m.range, in: html) else { continue }
                if let u = url(attributes(String(html[r]))["src"]), isAudio(u) { return u }
            }
        }
        if let re = try? NSRegularExpression(pattern: #"https?://[^\s"'<>]+\.(?:mp3|m4a|aac)(?:\?[^\s"'<>]*)?"#, options: .caseInsensitive),
           let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let r = Range(m.range, in: html) {
            return url(String(html[r]))
        }
        return nil
    }

    // MARK: Matching

    static func norm(_ s: String) -> String {
        s.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ")
    }

    /// Exact title first, then one title containing the other; ties go to the episode nearest the date.
    static func bestMatch(title: String, date: Date?, in items: [FeedItem]) -> FeedItem? {
        let t = norm(title)
        var pool = items.filter { norm($0.title) == t }
        if pool.isEmpty { pool = items.filter { let n = norm($0.title); return !n.isEmpty && (n.contains(t) || t.contains(n)) } }
        guard let date else { return pool.first }
        return pool.min { abs(($0.date ?? .distantPast).timeIntervalSince(date)) < abs(($1.date ?? .distantPast).timeIntervalSince(date)) }
    }

    static func match(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    static func htmlDecode(_ s: String) -> String { Captions.cleanText(s) }
}

struct FeedItem { let title: String; let audio: URL; let date: Date? }

/// Reads <item> title, pubDate and enclosure from an RSS feed.
final class FeedParser: NSObject, XMLParserDelegate {
    private var items: [FeedItem] = []
    private var inItem = false, text = "", title = "", pub = "", audio: URL?, channel = ""

    static func items(at url: URL) async throws -> [FeedItem] { try await feed(at: url).items }

    /// The show's name and its episodes that have audio.
    static func feed(at url: URL) async throws -> (show: String, items: [FeedItem]) {
        let data = try await Net.get(url.absoluteString)
        let p = FeedParser(); let x = XMLParser(data: data); x.delegate = p
        guard x.parse() || !p.items.isEmpty else { throw VBError(message: "Couldn't read the podcast feed.") }
        return (p.channel, p.items)
    }

    private static let rfc822: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"; return f
    }()

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "item" { inItem = true; title = ""; pub = ""; audio = nil }
        if inItem, name == "enclosure", let u = attributes["url"] { audio = URL(string: u) }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if !inItem, name == "title", channel.isEmpty { channel = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard inItem else { return }
        switch name {
        case "title" where title.isEmpty: title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "pubDate": pub = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "item":
            inItem = false
            if let audio { items.append(FeedItem(title: title, audio: audio, date: Self.rfc822.date(from: pub))) }
        default: break
        }
    }
}

/// Downloads a file with progress into a folder, named after the episode.
enum PodcastDownload {
    static func fetch(_ ep: PodcastEpisode, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var ext = ep.audio.pathExtension.lowercased()
        if !PodcastResolver.audioExtensions.contains(ext) { ext = "mp3" }
        let base = DownloadName.sanitize(ep.show.isEmpty ? ep.title : "\(ep.show) - \(ep.title)").prefix(150)
        var name = String(base), n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).\(ext)").path) { name = "\(base) \(n)"; n += 1 }
        let dest = folder.appendingPathComponent("\(name).\(ext)")
        var req = URLRequest(url: Net.secure(ep.audio), timeoutInterval: 60)
        req.setValue("VideoBoss", forHTTPHeaderField: "User-Agent")
        let tmp: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                let task = Net.session.downloadTask(with: req) { file, resp, err in
                    if let err { c.resume(throwing: err); return }
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard let file, (200..<300).contains(code) else { c.resume(throwing: VBError(message: "The podcast server answered \(code).")); return }
                    let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    do { try FileManager.default.moveItem(at: file, to: keep); c.resume(returning: keep) } catch { c.resume(throwing: error) }
                }
                let obs = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
                objc_setAssociatedObject(task, "vbObs", obs, .OBJC_ASSOCIATION_RETAIN)
                Holder.current = task
                task.resume()
            }
        } onCancel: { Holder.current?.cancel() }
        try FileManager.default.moveItem(at: tmp, to: dest)
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dest.path)   // temp files are owner-only
        return dest
    }
    private enum Holder { nonisolated(unsafe) static var current: URLSessionDownloadTask? }
}
