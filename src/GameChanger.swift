import Foundation
import SwiftUI
import WebKit
import AppKit

/// One video found on a GameChanger (web.gc.com) page: an HLS playback address plus the
/// short-lived CloudFront cookies GameChanger issues with it.
struct GCVideo: Identifiable, Hashable {
    let id: String
    let url: String
    var cookies: [String: String]
    var duration: Double?
    var endedAt: Date?
    var selected = false

    var kind: String {
        if url.contains("/video-archive/uploaded/full-event/") { return "Full game (uploaded)" }
        if url.contains("/streams/") { return "Full game (stream)" }
        if url.contains("/clips/") { return "Clip" }
        return "Video"
    }

    var durationText: String? {
        guard var d = duration, d > 0 else { return nil }
        if d > 86_400 { d /= 1000 }   // some payloads give milliseconds
        return TimeFormat.string(d).components(separatedBy: ".").first
    }

    var dateText: String? {
        endedAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
    }
}

/// GameChanger support. yt-dlp has no GameChanger extractor and the videos need a signed-in
/// account, so Video Boss shows the page in its own web view (the sign-in is kept in Video Boss's
/// WebKit storage), watches the JSON the page loads for playback addresses and their cookies, and
/// hands the picked videos to yt-dlp.
@MainActor
final class GameChanger: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = GameChanger()

    /// Safari's user agent, used by the web view and by yt-dlp so both look like the same browser.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    static let home = URL(string: "https://web.gc.com/")!

    static func handles(_ link: String) -> Bool {
        guard let host = URL(string: link)?.host?.lowercased() else { return false }
        return host == "gc.com" || host.hasSuffix(".gc.com")
    }

    @Published var videos: [GCVideo] = []
    @Published var pageURL: URL?
    @Published var targetURL: URL?
    @Published var lastMessage = ""

    var log: SessionLog?
    weak var downloader: DownloadModel?
    var onDownload: (([GCVideo], String) -> Void)?

    private var info: [String: [String: Any]] = [:]
    private var playback: [String: (url: String, cookies: [String: String])] = [:]
    private var window: NSWindow?
    private var urlObservation: NSKeyValueObservation?
    private var lastPath = ""

    lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // persistent: the sign-in survives relaunches
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.hookScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(WeakHandler(self), name: "videoBoss")
        config.userContentController = ucc
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = Self.userAgent
        wv.navigationDelegate = self
        urlObservation = wv.observe(\.url, options: [.new]) { [weak self] wv, _ in
            let u = wv.url
            Task { @MainActor in self?.urlChanged(u) }
        }
        return wv
    }()

    // MARK: Window

    /// Opens a GameChanger page (or the home page to sign in) in Video Boss's GameChanger window.
    func open(_ url: URL, log: SessionLog?) {
        self.log = log
        if url != Self.home { targetURL = url }
        reset()
        say("GameChanger: opening \(url.absoluteString)")
        showWindow()
        webView.load(URLRequest(url: url))
    }

    func goToTarget() { if let t = targetURL { reset(); webView.load(URLRequest(url: t)) } }

    private func showWindow() {
        if let w = window, let dl = downloader {
            w.contentView = NSHostingView(rootView: GCWindowView(gc: self, dl: dl))
        }
        if window == nil, let dl = downloader {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 860),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Video Boss — GameChanger"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: GCWindowView(gc: self, dl: dl))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func signOut() {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let gc = records.filter { $0.displayName.lowercased().contains("gc.com") }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: gc) {
                Task { @MainActor in
                    self.say("GameChanger: signed out (\(gc.count) site records removed)")
                    self.reset(); self.webView.load(URLRequest(url: Self.home))
                }
            }
        }
    }

    // MARK: Capture

    private func reset() { info = [:]; playback = [:]; videos = [] }

    private func urlChanged(_ url: URL?) {
        pageURL = url
        let path = url?.path ?? ""
        if path != lastPath, !lastPath.isEmpty, !path.hasPrefix(lastPath), !lastPath.hasPrefix(path) { reset() }
        lastPath = path
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let body = d["body"] as? String,
              let data = body.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { return }
        let before = playback.count
        walk(json, parentID: nil)
        rebuild()
        if playback.count > before {
            let path = (d["url"] as? String).flatMap { URL(string: $0)?.path } ?? "?"
            say("GameChanger: found \(playback.count - before) video(s) in \(path)")
        }
    }

    private func walk(_ value: Any, parentID: String?) {
        if let a = value as? [Any] { a.forEach { walk($0, parentID: parentID) }; return }
        guard let o = value as? [String: Any] else { return }
        let ownID = (o["id"] as? String) ?? (o["clip_id"] as? String) ?? (o["id"] as? Int).map(String.init)
        let id = ownID ?? parentID
        if let ownID { info[ownID, default: [:]].merge(o) { _, new in new } }
        for key in ["url", "playback_url", "playbackUrl"] {
            guard let u = o[key] as? String, Self.isMedia(u), let id else { continue }
            var cookies: [String: String] = [:]
            for (k, v) in (o["cookies"] as? [String: Any]) ?? [:] { if let s = v as? String { cookies[k] = s } }
            if cookies.isEmpty, let old = playback[id], old.url == u { cookies = old.cookies }
            playback[id] = (u, cookies)
        }
        for (_, child) in o where child is [Any] || child is [String: Any] { walk(child, parentID: id) }
    }

    private static func isMedia(_ s: String) -> Bool {
        s.hasPrefix("https://") && (s.contains(".m3u8") || s.lowercased().contains(".mp4"))
    }

    private func rebuild() {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        let chosen = Set(videos.filter(\.selected).map(\.id))
        var list: [GCVideo] = []
        var seen = Set<String>()
        for (id, p) in playback where !seen.contains(p.url) {
            seen.insert(p.url)
            let meta = info[id] ?? [:]
            let dur = (meta["duration"] as? Double) ?? (meta["duration"] as? Int).map(Double.init)
                ?? (meta["duration_seconds"] as? Double)
            let endStr = (meta["ended_at"] as? String) ?? (meta["endedAt"] as? String) ?? (meta["created_at"] as? String)
            let ended = endStr.flatMap { iso.date(from: $0) ?? isoPlain.date(from: $0) }
            list.append(GCVideo(id: id, url: p.url, cookies: p.cookies, duration: dur, endedAt: ended, selected: chosen.contains(id)))
        }
        // Longest first, so the full game sits at the top above short clips.
        videos = list.sorted { ($0.duration ?? 0, $0.id) > ($1.duration ?? 0, $1.id) }
    }

    // MARK: Download

    /// Team name from a web.gc.com/teams/<id>/<slug>/… link, e.g. "2026 Winter C 1 Owatonna Freshman Huskies".
    var baseName: String {
        let parts = (targetURL ?? pageURL)?.pathComponents ?? []
        if let i = parts.firstIndex(of: "teams"), parts.count > i + 2 {
            return parts[i + 2].replacingOccurrences(of: "-", with: " ").capitalized
        }
        return "GameChanger video"
    }

    func downloadSelected() {
        let picked = videos.filter(\.selected)
        guard !picked.isEmpty else { return }
        // Fill in cookies the page set through the browser instead of the JSON (domain match on the media host).
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { all in
            Task { @MainActor in
                let ready = picked.map { v -> GCVideo in
                    var v = v
                    guard let host = URL(string: v.url)?.host?.lowercased() else { return v }
                    for c in all where host == c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        || host.hasSuffix(c.domain.lowercased().hasPrefix(".") ? c.domain.lowercased() : "." + c.domain.lowercased()) {
                        if v.cookies[c.name] == nil { v.cookies[c.name] = c.value }
                    }
                    return v
                }
                self.say("GameChanger: downloading \(ready.count) video(s)")
                self.onDownload?(ready, self.baseName)
            }
        }
    }

    private func say(_ m: String) { lastMessage = m; log?.add(m) }

    // MARK: Navigation

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        say("GameChanger: page failed: \(error.localizedDescription)")
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        say("GameChanger: page failed: \(error.localizedDescription)")
    }

    /// Wraps fetch and XMLHttpRequest so JSON that mentions playback reaches Video Boss.
    static let hookScript = #"""
    (function () {
      if (window.__videoBossHooked) return; window.__videoBossHooked = true;
      const interesting = /m3u8|playback|CloudFront|thumbnail_url|"duration"/;
      const send = (url, body) => {
        try {
          if (typeof body !== 'string' || body.length > 8e6 || !interesting.test(body)) return;
          window.webkit.messageHandlers.videoBoss.postMessage({ url: String(url || ''), body: body });
        } catch (e) {}
      };
      const origFetch = window.fetch;
      window.fetch = async function () {
        const r = await origFetch.apply(this, arguments);
        try {
          if ((r.headers.get('content-type') || '').includes('json')) r.clone().text().then(t => send(r.url, t)).catch(() => {});
        } catch (e) {}
        return r;
      };
      const open = XMLHttpRequest.prototype.open, sendX = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this.__vbURL = u; return open.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function () {
        this.addEventListener('load', function () {
          try {
            const u = this.responseURL || this.__vbURL;
            if (this.responseType === '' || this.responseType === 'text') send(u, this.responseText);
            else if (this.responseType === 'json' && this.response) send(u, JSON.stringify(this.response));
          } catch (e) {}
        });
        return sendX.apply(this, arguments);
      };
    })();
    """#
}

/// Breaks the WKUserContentController → handler retain cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ t: any WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct GCWindowView: View {
    @ObservedObject var gc: GameChanger
    @ObservedObject var dl: DownloadModel

    private var selectedCount: Int { gc.videos.filter(\.selected).count }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Back") { gc.webView.goBack() }
                Button("Reload") { gc.webView.reload() }
                Button("Go to video page") { gc.goToTarget() }.disabled(gc.targetURL == nil)
                    .help("Opens the link you pasted, e.g. after signing in")
                Text(gc.pageURL?.absoluteString ?? "").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Sign out") { gc.signOut() }
            }.padding(8)
            WebViewHost(webView: gc.webView)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(gc.videos.isEmpty
                     ? "No videos found yet. Sign in if GameChanger asks, then open the game's Videos tab (Go to video page)."
                     : "Videos on this page: \(gc.videos.count). Tick the ones to download.")
                    .font(.headline)
                if !gc.videos.isEmpty {
                    List {
                        ForEach($gc.videos) { $v in
                            Toggle(isOn: $v.selected) {
                                HStack {
                                    Text(v.kind).bold()
                                    if let d = v.durationText { Text(d) }
                                    if let t = v.dateText { Text(t).foregroundStyle(.secondary) }
                                    Spacer()
                                    Text(v.cookies.isEmpty ? "no access cookies" : "ready").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }.frame(height: min(180, CGFloat(gc.videos.count) * 28 + 16))
                }
                HStack {
                    Button("Select all") { for i in gc.videos.indices { gc.videos[i].selected = true } }.disabled(gc.videos.isEmpty)
                    Button("Select none") { for i in gc.videos.indices { gc.videos[i].selected = false } }.disabled(gc.videos.isEmpty)
                    Spacer()
                    Button("Download selected (\(selectedCount))") { gc.downloadSelected() }
                        .buttonStyle(.borderedProminent).disabled(selectedCount == 0)
                }
                if dl.isRunning || dl.progress > 0 {
                    HStack {
                        ProgressView(value: dl.progress).frame(maxWidth: 260)
                        Text(dl.status).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        Button("Cancel") { dl.cancel() }.disabled(!dl.isRunning)
                        Button("Show in Finder") { dl.reveal() }.disabled(dl.savedFile == nil)
                    }
                }
                HStack {
                    Text("Video Boss v\(AppInfo.version)").foregroundStyle(.secondary)
                    Text(gc.lastMessage).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button("Copy log") { gc.log?.copy() }.controlSize(.small)
                }.font(.caption)
            }.padding(10)
        }.frame(minWidth: 760, minHeight: 600)
    }
}
