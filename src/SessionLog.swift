import Foundation
import AppKit

/// Session log shown in every tab; Copy log puts the full text on the clipboard.
@MainActor
final class SessionLog: ObservableObject {
    @Published private(set) var lines: [String] = []
    private let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    func add(_ message: String) {
        lines.append("[\(stamp.string(from: Date()))] \(message)")
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
