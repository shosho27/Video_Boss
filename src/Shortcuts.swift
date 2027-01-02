import SwiftUI

/// Help → Keyboard Shortcuts.
struct ShortcutsMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("Keyboard Shortcuts") { openWindow(id: ShortcutsView.id) }.keyboardShortcut("/") }
}

struct ShortcutsView: View {
    static let id = "shortcuts"
    static let groups: [(String, [(String, String)])] = [
        ("Playing", [("Space", "Play or pause the range"), ("J  K  L", "Back, pause, play. J or L again goes faster, up to 8×"), ("←  →", "One frame back or forward. With Shift, 10 frames")]),
        ("Trimming and markers", [("I  O", "Start or end the clip at this frame"), ("M", "Add a marker"), ("↑  ↓", "Previous or next marker")]),
        ("Cutting", [("⌘K", "Cut at this frame. After two cuts, the piece between them is selected"), ("C", "Razor: click the timeline to cut there. V or Esc puts it away"), ("Delete", "Take out the selected piece and close the gap"), ("⌥ Delete", "Take it out and leave a gap")]),
        ("Timeline", [("−  +  or  [  ]", "Zoom out or in")]),
        ("Drawings", [("H", "Show or hide the panel with colors, sizes and lists"), ("Double-click", "Type in a text on the video"), ("Delete", "Remove the selected drawing or freeze"), ("Esc", "Put the tool away, or select nothing"), ("⌘Z", "Undo the last change to drawings, freezes, voiceovers or captions")]),
        ("Projects", [("⌘O", "Open a project"), ("⌘S", "Save the project"), ("⇧⌘S", "Save it under another name")]),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.groups, id: \.0) { name, keys in
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.headline)
                    ForEach(keys, id: \.0) { k in
                        HStack(alignment: .firstTextBaseline, spacing: 12) { Text(k.0).monospaced().frame(width: 120, alignment: .leading); Text(k.1).foregroundStyle(.secondary) }
                    }
                }
            }
            Text("These work in Trim & Prepare, except while you type in a box.  ·  Video Boss \(AppInfo.version)").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width: 520, alignment: .leading)
    }
}
