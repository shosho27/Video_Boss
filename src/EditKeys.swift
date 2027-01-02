import AVFoundation
import AppKit
import SwiftUI

/// Editing keys for Trim & Prepare: J/K/L, I/O, M, + and − or the brackets, and the arrows. Typing in a text field is left alone.
struct EditKeys: NSViewRepresentable {
    let model: TrimModel
    let active: Bool
    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.model = model; v.active = active; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.model = model; v.active = active }

    final class Catcher: NSView {
        weak var model: TrimModel?
        var active = false {
            didSet { if active && !oldValue { DispatchQueue.main.async { [weak self] in self?.leaveTextField() } } }
        }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                if event.type == .leftMouseDown { MainActor.assumeIsolated { self?.clicked(event) }; return event }
                return MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        /// A text field keeps the keyboard until something else takes it, so a click anywhere else gives the keys back to editing.
        private func clicked(_ event: NSEvent) {
            guard active, let window, event.window === window, let content = window.contentView else { return }
            var view = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
            while let v = view { if v is NSTextField || v is NSText { return }; view = v.superview }
            leaveTextField()
        }
        private func leaveTextField() {
            guard let window, window.attachedSheet == nil, window.firstResponder is NSText else { return }
            window.makeFirstResponder(nil)
        }

        /// True when the key was one of ours, so nothing else acts on it.
        private func handle(_ event: NSEvent) -> Bool {
            guard active, let window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText),
                  let model, model.selected.map({ $0.duration > 0 }) == true else { return false }
            let held = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if held == .command, event.charactersIgnoringModifiers?.lowercased() == "z" { return model.undoDrawing() }
            if held == .command, event.charactersIgnoringModifiers?.lowercased() == "k" { if !event.isARepeat { model.cut() }; return true }
            if held.isEmpty, [51, 117].contains(event.keyCode) { return model.removeDrawing(model.selectedDrawing) || model.removeFreeze(model.chosenFreeze?.id) || model.removePiece(gap: false) }
            if held == .option, [51, 117].contains(event.keyCode) { return model.removePiece(gap: true) }
            if held.isEmpty, event.keyCode == 53, model.drawingTool != nil || model.razor || model.selectedDrawing != nil || model.selectedFreeze != nil || model.selectedPiece != nil { model.drawingTool = nil; model.razor = false; model.selectedPiece = nil; model.selectedDrawing = nil; model.selectedFreeze = nil; return true }
            if event.keyCode == 123 || event.keyCode == 124, held.isSubset(of: .shift) {
                model.step((event.keyCode == 124 ? 1 : -1) * (held.contains(.shift) ? 10 : 1))
                return true
            }
            // + is Shift-= on most keyboards, so = counts too. With Command works as well, as in other apps.
            if held.isSubset(of: [.shift, .command]), let c = event.charactersIgnoringModifiers, ["+", "=", "-", "_", "[", "]"].contains(c) {
                model.selected?.zoomTimeline(["+", "=", "]"].contains(c), around: model.position); return true
            }
            // Up and down belong to the video list when there are no markers to move between.
            if held.isEmpty, event.keyCode == 125 || event.keyCode == 126, model.selected?.markers.isEmpty == false { model.goToMarker(event.keyCode == 125 ? 1 : -1); return true }
            guard held.isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(), ["j", "k", "l", "i", "o", "m", "h", "c", "v"].contains(key) else { return false }
            guard !event.isARepeat else { return true }   // holding L shouldn't race up to full speed
            switch key {
            case "h": UserDefaults.standard.set(!(UserDefaults.standard.object(forKey: "panelShown") as? Bool ?? true), forKey: "panelShown")
            case "c": if !model.busy { model.toggleRazor() }
            case "v": model.razor = false; model.drawingTool = nil
            case "j": model.shuttle(-1)
            case "k": model.stopPlayback()
            case "l": model.shuttle(1)
            case "i": model.markIn()
            case "m": model.playhead = model.now; model.addMarker()
            default: model.markOut()
            }
            return true
        }
    }
}

extension TrimModel {
    static let topSpeed: Float = 8
    /// The player's own time; `playhead` can trail it by a twentieth of a second while playing.
    fileprivate var now: Double { let t = player.currentTime().seconds; return t.isFinite ? t : playhead }

    /// L plays forward and J backward. Pressing the same key again doubles the speed, up to 8×. Unlike Play range,
    /// this runs through the whole video, so the out point can be set later than it is now. Freezes go by at the same speed.
    func shuttle(_ direction: Float) {
        guard let current = player.currentItem else { return }
        stopAtRangeEnd(nil)
        let was = frozen == nil ? player.rate : frozenRate, rate = was * direction > 0 ? direction * min(abs(was) * 2, Self.topSpeed) : direction
        if rate < 0, !current.canPlayReverse { status = "macOS can't play this video backward. Use the left arrow to step back."; return }
        if frozen == nil { player.rate = rate } else { live?.change(rate) }
    }

    /// Moves by whole frames, pausing first.
    func step(_ frames: Int) {
        guard let current = player.currentItem else { return }
        stopPlayback()
        if let item = selected, item.fps > 0, !item.extras.ripples.isEmpty {   // over what was taken out
            let plain = playhead + Double(frames) / item.fps, hair = 0.002; var t = plain
            if frames > 0 { for c in item.extras.ripples where c.from > playhead - hair && c.from <= t + hair { t += c.to - c.from } }
            else { for c in item.extras.ripples.reversed() where c.to <= playhead + hair && t < c.to - hair { t -= c.to - c.from } }
            if t != plain { seek(min(max(0, t + hair), item.duration)); return }
        }
        current.step(byCount: frames)
        playhead = now
    }

    /// Down goes to the next marker and up to the one before. The video keeps playing if it was.
    func goToMarker(_ direction: Int) {
        guard let item = selected else { return }
        // While playing, a marker that just went by is skipped, so pressing up twice goes back two.
        let before = player.rate == 0 ? 0.02 : 1
        guard let m = direction > 0 ? item.liveMarkers.first(where: { $0 > playhead + 0.02 }) : item.liveMarkers.last(where: { $0 < playhead - before }) else {
            status = direction > 0 ? "No marker after this." : "No marker before this."; return
        }
        seek(m)
        let note = item.info(m).note; status = "Marker at \(TimeFormat.string(m))" + (note.isEmpty ? "" : " · \(note)")
    }

    /// I: the range starts at the frame on screen. An out point that would fall before it moves to the end of the video.
    func markIn() {
        guard let item = selected else { return }
        let t = min(max(0, now), item.duration - Self.minLength)
        let end = item.end < t + Self.minLength ? item.duration : item.end; guard item.leaves(t, end) else { status = "Nothing would be left."; return }
        item.end = end
        item.start = max(0, t)
        status = "In point at \(TimeFormat.string(item.start))"
    }

    /// O: the range ends after the frame on screen, so that frame is kept. An in point that would fall after it moves to the start.
    func markOut() {
        guard let item = selected else { return }
        let t = min(item.duration, max(now + (item.fps > 0 ? 1 / item.fps : 0), Self.minLength))
        let start = item.start > t - Self.minLength ? 0 : item.start; guard item.leaves(start, t) else { status = "Nothing would be left."; return }
        item.start = start
        item.end = t
        status = "Out point at \(TimeFormat.string(item.end))"
    }
}
