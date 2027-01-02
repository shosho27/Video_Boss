import SwiftUI
import AppKit

/// Plays over freezes with J, K and L, and times them.
@MainActor func go() {
    setvbuf(stdout, nil, _IONBF, 0); let nsapp = NSApplication.shared; nsapp.setActivationPolicy(.accessory)
    var bad = 0; func check(_ n: String, _ ok: Bool, _ more: Any = "") { print(ok ? "ok  " : "FAIL", n, more); if !ok { bad += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    Task { @MainActor in
        let t = TrimModel(); t.player.isMuted = true; t.add([URL(fileURLWithPath: CommandLine.arguments[1])]); while t.items[0].duration == 0 { await wait(0.05) }; let item = t.items[0]; t.select(item.id); await wait(0.5)
        // J and L: every speed holds, and the hold goes by as fast as the rest
        item.extras.freezes = [Freeze(at: 3, seconds: 2)]; let mark = 3.0
        /// As fast as a person can. macOS's player now and then stays put when its speed changes several times in one instant, with or without freezes.
        @MainActor func press(_ n: Int, _ way: Float) async { for k in 0..<n { if k > 0 { await wait(0.1) }; t.shuttle(way) } }
        @MainActor func shuttled(from: Double, _ presses: Int, _ way: Float, during: (() -> Void)? = nil, after: Double = 0.5, until: Double = 5) async -> (held: Double, at: Double, line: [Double], end: Double, rate: Float) {
            t.seek(from); await wait(0.4); await press(presses, way); let began = Date(); var on: Date?, off: Date?, at = -1.0, line: [Double] = [], did = false
            while Date().timeIntervalSince(began) < until, off == nil {
                line.append(t.position); if t.frozen != nil, on == nil { on = Date() }; if on != nil, t.frozen == nil { off = Date() }
                if let on, off == nil { at = t.playhead; if !did, let during, Date().timeIntervalSince(on) >= after { did = true; during() } }
                await wait(0.005)
            }
            await wait(0.15); let r = t.player.rate, end = t.playhead; t.stopPlayback(); await wait(0.05); return (on.map { (off ?? Date()).timeIntervalSince($0) } ?? 0, at, line, end, r)
        }
        for (presses, rate) in [(1, 1.0), (2, 2), (3, 4), (4, 8)] {
            let f = await shuttled(from: 1, presses, 1); check("L at \(Int(rate))× holds on a freeze and goes on", abs(f.held - 2 / rate) < 0.15 && abs(f.at - mark) < 0.001 && f.rate == Float(rate) && f.end > mark && zip(f.line, f.line.dropFirst()).allSatisfy { $1 >= $0 - 0.05 }, (f.held, f.at, f.end, f.rate))
            let b = await shuttled(from: mark + 1.5, presses, -1); check("J at \(Int(rate))× too", abs(b.held - 2 / rate) < 0.15 && abs(b.at - mark) < 0.001 && b.rate == -Float(rate) && b.end < mark && zip(b.line, b.line.dropFirst()).allSatisfy { $1 <= $0 + 0.05 }, (b.held, b.at, b.end, b.rate))
        }
        let quick = await shuttled(from: 2.5, 1, 1, during: { t.shuttle(1) }); check("L during a freeze speeds up the rest of it", abs(quick.held - 1.25) < 0.15 && quick.rate == 2, (quick.held, quick.rate))
        let turn = await shuttled(from: 2.5, 1, 1, during: { t.shuttle(-1) }); check("J during a freeze goes back out of it", abs(turn.held - 1) < 0.15 && turn.rate == -1 && turn.end < mark, (turn.held, turn.rate, turn.end))
        let halt = await shuttled(from: 2.5, 2, 1, during: { t.stopPlayback() }, after: 0.3); check("K stops on it", abs(halt.held - 0.3) < 0.1 && halt.rate == 0 && abs(halt.end - mark) < 0.001, (halt.held, halt.rate, halt.end))
        t.seek(mark); await wait(0.4); t.shuttle(-1); await wait(0.3); check("J from the frozen frame just goes back", t.frozen == nil && t.playhead < mark - 0.1, t.playhead); t.stopPlayback()
        t.seek(1); await wait(0.4); t.shuttle(1); await wait(0.3); t.seek(mark + 0.5); var caught = false; for _ in 0..<40 { await wait(0.01); if t.frozen != nil { caught = true } }; check("jumping past one doesn't hold", !caught && t.playhead > mark + 0.6, t.playhead)
        t.seek(mark - 0.4); for _ in 0..<80 { await wait(0.01); if t.frozen != nil { caught = true } }; check("jumping back before one does", caught, t.playhead); t.stopPlayback()
        item.extras.freezes[0].seconds = 1; item.extras.freezes.append(Freeze(at: mark + 0.3, seconds: 1)); var seen = Set<UUID>(); t.seek(1); await wait(0.4); await press(4, 1); let since = Date(); while Date().timeIntervalSince(since) < 4, seen.count < 2 { await wait(0.005); if let f = t.frozen { seen.insert(f) } }; check("two close together both hold at 8×", seen.count == 2, (seen.count, t.playhead)); t.stopPlayback(); item.extras.freezes.removeLast()
        // L right after a jump, before the player has got there
        var missed = 0, early = 0; for _ in 0..<5 { t.seek(mark + 2); await wait(0.15); t.seek(mark - 0.3); t.shuttle(1); let b = Date(); while Date().timeIntervalSince(b) < 3, t.frozen == nil { await wait(0.005) }; if t.frozen == nil { missed += 1 } else if Date().timeIntervalSince(b) < 0.2 { early += 1 }; t.stopPlayback() }
        check("L right after a jump holds on the next freeze, in time", missed == 0 && early == 0, (missed, early))
        print(bad == 0 ? "PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    nsapp.run()
}
MainActor.assumeIsolated { go() }
