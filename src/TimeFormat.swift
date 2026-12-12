import Foundation

enum TimeFormat {
    /// 75.25 -> "1:15.2" (or "1:01:15.2" past an hour)
    static func string(_ t: Double) -> String {
        let t = max(0, t)
        let whole = Int(t), tenth = Int((t - Double(whole)) * 10)
        let h = whole / 3600, m = whole % 3600 / 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d.%d", h, m, s, tenth) : String(format: "%d:%02d.%d", m, s, tenth)
    }

    /// Accepts "75", "75.5", "1:15", "1:15.5", "1:01:15.5". Returns nil if it can't parse.
    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (i, p) in parts.enumerated() {
            guard let v = Double(p), v >= 0 else { return nil }
            if i < parts.count - 1 && v != v.rounded() { return nil }
            total = total * 60 + v
        }
        return total
    }
}
