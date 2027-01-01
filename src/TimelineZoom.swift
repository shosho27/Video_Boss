import SwiftUI
import AppKit
import AVFoundation

/// Which part of the video the timeline shows. Only for looking: nothing here changes an edit, and it isn't saved.
extension TrimItem {
    static let shortestView = 2.0   // seconds
    var viewSpan: Double { max(0.001, duration) / zoom }
    var viewEnd: Double { viewStart + viewSpan }
    var canZoomIn: Bool { duration / (zoom * 2) >= Self.shortestView }

    /// Twice or half as close. The frame on screen stays where it is on the timeline, or moves to the middle if it was out of view.
    func zoomTimeline(_ closer: Bool, around t: Double) {
        guard closer ? canZoomIn : zoom > 1 else { return }
        let place = inView(t) ? (t - viewStart) / viewSpan : 0.5
        zoom = closer ? zoom * 2 : max(1, zoom / 2)
        lookAt(t - place * viewSpan)
    }
    func lookAt(_ start: Double) { viewStart = min(max(0, start), max(0, duration - viewSpan)) }
    func inView(_ t: Double) -> Bool { t >= viewStart - 1e-6 && t <= viewEnd + 1e-6 }

    /// Turns the page while playing and goes along with jumps, but lets you look elsewhere while the video plays.
    func follow(from old: Double, to new: Double, playing: Bool) {
        guard zoom > 1, !inView(new), inView(old) || abs(new - old) > 0.5 || !playing else { return }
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

    var body: some View {
        GeometryReader { geo in
            let each = item.viewSpan / Double(Self.across), width = geo.size.width / CGFloat(Self.across)
            let first = Int((item.viewStart / each).rounded(.down)), last = min(Self.across * Int(item.zoom) - 1, first + Self.across)
            ZStack(alignment: .topLeading) {
                Color.gray.opacity(0.3)
                if first <= last, !item.thumbnails.isEmpty {
                    ForEach(first...last, id: \.self) { k in
                        Image(nsImage: picture(k, each)).resizable().aspectRatio(contentMode: .fill).frame(width: width + 0.5, height: geo.size.height).clipped()
                            .offset(x: CGFloat((Double(k) * each - item.viewStart) / item.viewSpan) * geo.size.width)
                    }
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
                .task(id: Wanted(zoom: item.zoom, first: first, duration: item.duration)) { await load(first, last, each) }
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

/// − and +, and a bar that shows which part is in view and can be dragged along the video.
struct TimelineZoomBar: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @State private var grabbed: Double?

    var body: some View {
        HStack(spacing: 6) {
            Button { item.zoomTimeline(false, around: model.playhead) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
                .disabled(item.zoom <= 1).help("Show more of the video (− or [)").accessibilityLabel("Zoom timeline out")
            Text("\(Int(item.zoom))×").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 34).help("How close the timeline is")
            Button { item.zoomTimeline(true, around: model.playhead) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }
                .disabled(!item.canZoomIn).help("Zoom in on the frame on screen (+ or ])").accessibilityLabel("Zoom timeline in")
            GeometryReader { geo in
                let w = geo.size.width, grip = max(28, w / item.zoom), room = max(0.001, item.duration - item.viewSpan)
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
            }.frame(height: 16)
        }.controlSize(.small).disabled(item.duration == 0)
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
