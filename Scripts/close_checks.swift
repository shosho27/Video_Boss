import SwiftUI
import AppKit

/// Starts the real app and closes its window the way the red button does, answering its questions.
MainActor.assumeIsolated {
    setvbuf(stdout, nil, _IONBF, 0); let video = URL(fileURLWithPath: CommandLine.arguments[1]); var bad = 0
    func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    Task { @MainActor in
        @MainActor func found() -> (NSWindow, CloseGuard.Watcher)? { for w in NSApp.windows where w.isVisible { if let c = w.contentView, let g = all(c.superview ?? c).compactMap({ $0 as? CloseGuard.Watcher }).first { return (w, g) } }; return nil }
        /// What a click on the Dock icon does when no window is open.
        @MainActor func open() async { _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp); for _ in 0..<50 where found()?.1.model == nil || found()?.0.isVisible != true { await wait(0.1) } }
        await wait(1); if found() == nil { await open() }
        guard let (w, g) = found(), let t = g.model else { print("FAIL no window", NSApp.windows.map { ($0.title, $0.isVisible, type(of: $0)) }, NSApp.activationPolicy().rawValue, NSApp.delegate as Any, NSApp.isRunning); exit(1) }
        NSApp.setActivationPolicy(.accessory); w.setFrameOrigin(NSPoint(x: -4000, y: 0)); await wait(0.5)
        check("the guard is in place", w.delegate === g, w.delegate as Any)
        var asked: [String] = [], answer = NSApplication.ModalResponse.alertSecondButtonReturn; t.ask.save = { _, about in asked.append(about); return answer }
        t.player.isMuted = true; t.add([video]); while t.items[0].duration == 0 { await wait(0.05) }; t.items[0].markers = [4]; await wait(0.3)
        w.performClose(nil); await wait(0.3); check("closing with unsaved edits asks, and Cancel keeps it open", asked.count == 1 && asked[0].contains("until you quit") && w.isVisible, asked)
        check("so does quitting", NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateCancel && asked.last!.contains("lost by quitting"), asked)
        w.setContentSize(NSSize(width: 1000, height: 800)); await wait(0.3); check("the window still works", w.isVisible && w.delegate === g)
        answer = .alertThirdButtonReturn; w.performClose(nil); await wait(0.5); check("Don't Save closes it and keeps the edits until quitting", asked.count == 3 && !w.isVisible && t.hasUnsavedWork && t.items[0].markers == [4], asked.count)
        await open(); guard found() != nil else { print("FAIL no second window"); exit(1) }
        let (x, h) = found()!; x.setFrameOrigin(NSPoint(x: -4000, y: 0)); check("opened again, the edits are there", x.isVisible && h.model === t && t.items[0].markers == [4])
        let file = video.deletingLastPathComponent().appendingPathComponent("Close.videoboss"); answer = .alertFirstButtonReturn; try! t.save(to: file); t.items[0].markers = [4, 6]; x.performClose(nil); await wait(0.5)
        check("Save saves, then closes", asked.count == 4 && !x.isVisible && !t.hasUnsavedWork && (try! String(contentsOf: file, encoding: .utf8)).contains("\"time\" : 6"), asked.count)
        await open(); let y = found()!.0; y.performClose(nil); await wait(0.5); check("nothing unsaved: no question", asked.count == 4 && !y.isVisible)
        check("nor when quitting", NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateNow && asked.count == 4)
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    VideoBossApp.main()
}
