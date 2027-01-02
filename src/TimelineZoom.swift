import SwiftUI
import AppKit
import AVFoundation

/// Which part of the video the timeline shows. Only for looking: nothing here changes an edit, and it isn't saved.
extension TrimItem {
    static let shortestView = 2.0   // seconds
    /// Played time, with the freezes in it, like everything on the timeline.
    var viewSpan: Double { marks.length / zoom }
    var viewEnd: Double { viewStart + viewSpan }
    var canZoomIn: Bool { marks.length / (zoom * 2) >= Self.shortestView }

    /// Twice or half as close. The white line stays where it is on the timeline, or moves to the middle if it was out of view.
    func zoomTimeline(_ closer: Bool, around p: Double) {
        guard closer ? canZoomIn : zoom > 1 else { return }
        let place = shows(p) ? (p - viewStart) / viewSpan : 0.5
        zoom = closer ? zoom * 2 : max(1, zoom / 2)
        lookAt(p - place * viewSpan)
    }
    /// Close enough to grab these freezes, or to tell several apart.
    func zoomIn(on freezes: [Freeze], width: Double) {
        guard let first = freezes.first, let last = freezes.last else { return }
        let m = marks, from = m.place(first.at), to = m.place(last.at) + last.seconds, short = freezes.map(\.seconds).min() ?? 1
        while canZoomIn, short / viewSpan * width < 80, freezes.count == 1 || (to - from) < viewSpan * 0.4 { zoom *= 2 }
        lookAt((from + to) / 2 - viewSpan / 2)
    }
    func lookAt(_ start: Double) { viewStart = min(max(0, start), max(0, marks.length - viewSpan)) }
    func inView(_ t: Double) -> Bool { shows(marks.place(t)) }
    func shows(_ p: Double) -> Bool { p >= viewStart - 1e-6 && p <= viewEnd + 1e-6 }
    func shows(_ from: Double, _ to: Double) -> Bool { to > viewStart && from < viewEnd }

    /// Turns the page while playing and goes along with jumps, but lets you look elsewhere while the video plays.
    func follow(from old: Double, to new: Double, playing: Bool) {
        guard zoom > 1, !shows(new), shows(old) || abs(new - old) > 0.5 || !playing else { return }
        lookAt(new - viewSpan * (playing && new > old ? 0.05 : 0.5))
    }
}

/// The strip's small pictures. Zoomed in, it fetches new ones for the part in view and shows the nearest old ones until they arrive.
struct TimelinePictures: View {
    @ObservedObject var item: TrimItem
    static let across = 12
    @State private var close: [Int: NSImage] = [:]
    @State private var closeZoom = 1.0

    private struct Wanted: Equatable { let zoom: Double, first: Int, duration: Double }

    private struct Tile: Identifiable { let id: String, k: Int, x: CGFloat, cut: CGFloat, width: CGFloat }
    /// The pictures sit on the video's own time, so they slide over when a freeze grows. One with a freeze in it is cut in two.
    private func tiles(_ each: Double, _ w: CGFloat) -> [Tile] {
        let m = item.marks, scale = w / CGFloat(item.viewSpan); var out: [Tile] = [], from = 0.0, shift = 0.0
        for (n, f) in (m.freezes.map { ($0.at, $0.seconds) } + [(item.duration, 0.0)] as [(Double, Double)]).enumerated() {
            let a = max(from, item.viewStart - shift), b = min(f.0, item.viewEnd - shift)
            if b > a {
                for k in Int(a / each)...max(Int(a / each), Int((b / each).rounded(.up)) - 1) {
                    let l = max(a, Double(k) * each), r = min(b, Double(k + 1) * each); guard r > l else { continue }
                    out.append(Tile(id: "\(n)-\(k)", k: k, x: CGFloat(l + shift - item.viewStart) * scale, cut: CGFloat(l - Double(k) * each) * scale, width: CGFloat(r - l) * scale))
                }
            }
            from = f.0; shift += f.1
        }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            let each = max(0.001, item.duration) / Double(Self.across) / item.zoom, full = CGFloat(each / item.viewSpan) * geo.size.width
            let list = item.duration > 0 ? tiles(each, geo.size.width) : [], first = list.first?.k ?? 0, last = list.last?.k ?? -1
            ZStack(alignment: .topLeading) {
                Color.gray.opacity(0.3)
                if !item.thumbnails.isEmpty {
                    ForEach(list) { t in
                        Image(nsImage: picture(t.k, each)).resizable().aspectRatio(contentMode: .fill).frame(width: full + 0.5, height: geo.size.height).clipped()
                            .offset(x: -t.cut).frame(width: t.width + 0.5, alignment: .leading).clipped().offset(x: t.x)
                    }
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
                .task(id: Wanted(zoom: item.zoom, first: first, duration: item.duration)) { await load(first, min(last, first + Self.across + 1), each) }
        }
    }

    private func picture(_ k: Int, _ each: Double) -> NSImage {
        if item.zoom > 1, closeZoom == item.zoom, let i = close[k] { return i }
        let n = item.thumbnails.count
        return item.thumbnails[min(n - 1, max(0, Int((Double(k) + 0.5) * each / max(0.001, item.duration) * Double(n))))]
    }

    private func load(_ first: Int, _ last: Int, _ each: Double) async {
        if closeZoom != item.zoom { close = [:]; closeZoom = item.zoom }
        guard item.zoom > 1, item.duration > 0, first <= last else { return }
        do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }   // not for every step on the way
        if close.count > 300 { close = close.filter { (first...last).contains($0.key) } }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: item.url)), slack = CMTime(seconds: each / 2, preferredTimescale: 600)
        gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 240, height: 240)
        gen.requestedTimeToleranceBefore = slack; gen.requestedTimeToleranceAfter = slack
        for k in first...last where close[k] == nil {
            let image = try? await gen.image(at: CMTime(seconds: (Double(k) + 0.5) * each, preferredTimescale: 600)).image
            if Task.isCancelled { return }
            if let image { close[k] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)) }
        }
    }
}

struct TimelineZoomButtons: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    var body: some View {
        HStack(spacing: 4) {
            Button { item.zoomTimeline(false, around: model.position) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
                .disabled(item.zoom <= 1).help("Show more of the video (− or [)").accessibilityLabel("Zoom timeline out")
            Text("\(Int(item.zoom))×").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 34).help("How close the timeline is")
            Button { item.zoomTimeline(true, around: model.position) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }
                .disabled(!item.canZoomIn).help("Zoom in on the frame on screen (+ or ])").accessibilityLabel("Zoom timeline in")
        }
    }
}

/// Shows which part of the video is in view, and can be dragged along it.
struct TimelineBar: View {
    @ObservedObject var item: TrimItem
    @State private var grabbed: Double?
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, grip = max(28, w / item.zoom), room = max(0.001, item.marks.length - item.viewSpan)
            ZStack(alignment: .leading) {
                Capsule().fill(.gray.opacity(0.2))
                if item.zoom > 1 { Capsule().fill(.gray.opacity(grabbed == nil ? 0.6 : 0.9)).frame(width: grip).offset(x: CGFloat(item.viewStart / room) * (w - grip)) }
            }.frame(height: 8).frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    guard item.zoom > 1, w > grip else { return }
                    let left = CGFloat(item.viewStart / room) * (w - grip)   // grab it where it was touched, or bring it to the click
                    if grabbed == nil { grabbed = (left...(left + grip)).contains(g.startLocation.x) ? g.startLocation.x - left : grip / 2 }
                    item.lookAt(Double((g.location.x - (grabbed ?? 0)) / (w - grip)) * room)
                }.onEnded { _ in grabbed = nil })
                .help("Drag to move along the video")
        }.frame(height: 12).disabled(item.duration == 0)
    }
}

/// Sideways scrolling over the timeline moves it along. Up and down still scrolls the page.
struct SidewaysScroll: NSViewRepresentable {
    let item: TrimItem
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.item = item }
    final class Catcher: NSView {
        weak var item: TrimItem?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.scrolled(e) ?? false } ? nil : e }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
        private func scrolled(_ e: NSEvent) -> Bool {
            guard let item, item.zoom > 1, let window, e.window === window, !isHiddenOrHasHiddenAncestor, visibleRect.contains(convert(e.locationInWindow, from: nil)),
                  abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) else { return false }
            item.lookAt(item.viewStart - e.scrollingDeltaX * (e.hasPreciseScrollingDeltas ? 1 : 10) / max(1, bounds.width) * item.viewSpan); return true
        }
    }
}
