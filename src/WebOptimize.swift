import Foundation

/// Web optimized: the index sits before the picture and sound, so a video starts playing online before it is all there.
/// Adding chapters writes a new index at the end, and this moves it back. Picture and sound are copied as they are.
enum WebOptimize {
    struct Box { var type: String, at: UInt64, size: UInt64 }

    static func boxes(_ url: URL) throws -> [Box] {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let end = try h.seekToEnd(); var at: UInt64 = 0, out: [Box] = []
        while at + 8 <= end {
            try h.seek(toOffset: at); guard let b = try h.read(upToCount: 16), b.count >= 8 else { break }
            var size = UInt64(number(b, 0, 4)); if size == 1, b.count == 16 { size = number(b, 8, 8) } else if size == 0 { size = end - at }
            guard size >= 8, at + size <= end else { throw VBError(message: "The file's index can't be read.") }
            out.append(Box(type: String(decoding: b[4..<8], as: UTF8.self), at: at, size: size)); at += size
        }
        return out
    }
    static func isOptimized(_ url: URL) -> Bool {
        guard let all = try? boxes(url), let index = all.firstIndex(where: { $0.type == "moov" }), let data = all.firstIndex(where: { $0.type == "mdat" }) else { return false }
        return index < data
    }

    static func apply(_ url: URL) throws {
        let all = try boxes(url); guard let index = all.first(where: { $0.type == "moov" }), let first = all.first(where: { $0.type == "mdat" }), index.at > first.at else { return }
        let from = try FileHandle(forReadingFrom: url); defer { try? from.close() }
        try from.seek(toOffset: index.at); guard var moov = try from.read(upToCount: Int(index.size)), moov.count == Int(index.size) else { throw VBError(message: "The file's index can't be read.") }
        // ftyp, the index, then the rest in its order without empty space
        let head = all.filter { $0.type == "ftyp" }, rest = all.filter { !["ftyp", "moov", "free", "skip", "wide"].contains($0.type) }
        var place = head.reduce(0) { $0 + $1.size } + index.size, moves: [(old: Box, new: UInt64)] = []
        for b in rest { moves.append((b, place)); place += b.size }
        try shift(&moov, 8, moov.count) { old in
            guard let m = moves.first(where: { old >= $0.old.at && old < $0.old.at + $0.old.size }) else { throw VBError(message: "The file's index points outside its data.") }
            return old - m.old.at + m.new
        }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".VideoBoss-\(UUID().uuidString).mp4"); FileManager.default.createFile(atPath: temp.path, contents: nil)
        do {
            let to = try FileHandle(forWritingTo: temp); defer { try? to.close() }
            func copy(_ b: Box) throws {
                try from.seek(toOffset: b.at); var left = b.size
                while left > 0 { try autoreleasepool { guard let d = try from.read(upToCount: Int(min(left, 8 << 20))), !d.isEmpty else { throw VBError(message: "The file ended early.") }; try to.write(contentsOf: d); left -= UInt64(d.count) } }
            }
            for b in head { try copy(b) }; try to.write(contentsOf: moov); for b in rest { try copy(b) }
            try to.synchronize()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch { try? FileManager.default.removeItem(at: temp); throw error }
    }

    /// Every chunk's place, in all tracks.
    private static func shift(_ d: inout Data, _ from: Int, _ to: Int, _ move: (UInt64) throws -> UInt64) throws {
        var at = from
        while at + 8 <= to {
            let size = Int(number(d, at, 4)), type = String(decoding: d[at + 4..<at + 8], as: UTF8.self); guard size >= 8, at + size <= to else { return }
            if ["trak", "mdia", "minf", "stbl"].contains(type) { try shift(&d, at + 8, at + size, move) } else if type == "stco" || type == "co64" {
                let wide = type == "co64" ? 8 : 4, n = Int(number(d, at + 12, 4)); guard at + 16 + n * wide <= at + size else { throw VBError(message: "The file's index is damaged.") }
                for i in 0..<n {
                    let p = at + 16 + i * wide, v = try move(number(d, p, wide)); guard wide == 8 || v <= UInt64(UInt32.max) else { throw VBError(message: "The file is too big to rearrange.") }
                    for k in 0..<wide { d[p + k] = UInt8(truncatingIfNeeded: v >> UInt64(8 * (wide - 1 - k))) }
                }
            }
            at += size
        }
    }
    private static func number(_ d: Data, _ at: Int, _ n: Int) -> UInt64 { d[d.startIndex + at..<d.startIndex + at + n].reduce(0) { $0 << 8 | UInt64($1) } }
}
