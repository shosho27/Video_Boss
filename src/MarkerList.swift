import SwiftUI

enum MarkerColor: String, CaseIterable, Identifiable {
    case cyan = "Cyan", red = "Red", orange = "Orange", green = "Green", blue = "Blue", purple = "Purple", pink = "Pink"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .cyan: .cyan; case .red: .red; case .orange: .orange; case .green: .green
        case .blue: .blue; case .purple: .purple; case .pink: .pink
        }
    }
}

struct MarkerInfo: Equatable {
    var color = MarkerColor.cyan, note = ""
    var isPlain: Bool { self == MarkerInfo() }
}

extension TrimItem {
    func info(_ t: Double) -> MarkerInfo { markerInfo[t] ?? MarkerInfo() }
    func setInfo(_ t: Double, _ change: (inout MarkerInfo) -> Void) {
        var i = info(t); change(&i); markerInfo[t] = i.isPlain ? nil : i
    }
}

/// One row per marker: color, time (click to jump), note and remove. Scrolls once there are more than a few.
struct MarkerList: View {
    @ObservedObject var item: TrimItem
    @ObservedObject var model: TrimModel
    private let row = 26.0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(item.liveMarkers, id: \.self) { m in
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(MarkerColor.allCases) { c in
                                Button { item.setInfo(m) { $0.color = c } } label: {
                                    if item.info(m).color == c { Label(c.rawValue, systemImage: "checkmark") } else { Text(c.rawValue) }
                                }
                            }
                        } label: { Text("●").foregroundStyle(item.info(m).color.color) }
                            .controlSize(.small).frame(width: 40).help("Marker color: \(item.info(m).color.rawValue)").accessibilityLabel("Marker color, \(item.info(m).color.rawValue)")
                        Button(TimeFormat.string(m)) { model.seek(m) }.buttonStyle(.link).monospacedDigit().help("Jump to this marker")
                        TextField("Add a note", text: Binding(get: { item.info(m).note }, set: { v in item.setInfo(m) { $0.note = v } }))
                            .textFieldStyle(.roundedBorder).controlSize(.small)
                            .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }   // gives the editing keys back
                        Button { model.removeMarker(m) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove marker")
                    }.frame(height: row)
                }
            }.padding(.trailing, 6)
        }.frame(height: min(Double(item.liveMarkers.count), 8.5) * row)
    }
}
