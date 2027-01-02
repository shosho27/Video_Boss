import SwiftUI

/// The selected video's markers as the chapters a saved clip will get, filling in while markers are dropped and notes typed.
struct ChapterSidebar: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    @ObservedObject var clock: PlayClock

    struct Row: Identifiable, Equatable { let time: Double, title: String, color: MarkerColor?, used: Bool; var id: Double { color == nil ? -1 : time } }

    /// Same numbering as `Chapters.list`: a saved video gets an extra chapter at its start when no marker is there.
    static func rows(_ item: TrimItem) -> [Row] {
        let inside = item.liveMarkers.filter { $0 >= item.start && $0 < item.end - TrimModelLimits.minLength }
        let opens = inside.first.map { $0 - item.start >= 0.5 } ?? false
        var n = opens ? 1 : 0, out: [Row] = []
        for m in item.liveMarkers {
            let used = inside.contains(m), note = item.info(m).note.trimmingCharacters(in: .whitespacesAndNewlines)
            if used {
                if opens, n == 1 { out.append(Row(time: item.start, title: "Chapter 1", color: nil, used: true)) }
                n += 1
            }
            out.append(Row(time: m, title: !note.isEmpty ? note : used ? "Chapter \(n)" : "Marker", color: item.info(m).color, used: used))
        }
        return out
    }

    var body: some View {
        let rows = Self.rows(item), count = rows.filter(\.used).count, now = rows.last { $0.time <= model.playhead + 0.01 }?.id
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Chapters").font(.headline)
                if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
            }
            if rows.isEmpty {
                Text("Press M to drop a marker. Each one shows here as a chapter, with its note.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) { ForEach(rows) { row($0, current: $0.id == now) } }
                    }
                    .onChange(of: now) { _, id in if let id { withAnimation { scroll.scrollTo(id) } } }
                    .onChange(of: rows.count) { _, _ in if let now { scroll.scrollTo(now) } }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ r: Row, current: Bool) -> some View {
        Button { model.seek(r.time) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(r.color?.color ?? .clear).stroke(r.color == nil ? Color.secondary : .clear).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.title).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    Text(TimeFormat.string(r.time) + (r.used ? "" : " · outside the trim")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4).padding(.horizontal, 6).contentShape(Rectangle())
            .background(current ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .opacity(r.used ? 1 : 0.55)
        }.buttonStyle(.plain)
            .help(r.color == nil ? "Saved videos get a chapter at their start" : r.used ? "Jump to this chapter" : "This marker is outside the trimmed range, so saved videos won't have it")
    }
}
