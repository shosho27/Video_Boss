import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Videos that are open or were just saved somewhere in Video Boss, so another tab can use them without opening them again.
extension AppState {
    struct SharedGroup: Identifiable { let id: String; let files: [URL] }

    /// Files from everywhere except `tab`, newest first, each listed once.
    func shared(except tab: Int) -> [SharedGroup] {
        var seen = Set<String>()
        func group(_ name: String, _ files: [URL]) -> SharedGroup? {
            let fresh = files.filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.standardizedFileURL.path).inserted }
            return fresh.isEmpty ? nil : SharedGroup(id: name, files: fresh)
        }
        let videos = { (files: [URL]) in tab == 2 ? files.filter(Self.canTrim) : files }
        var groups = [group("Downloaded", videos(downloads))]
        if tab != 1 { groups.append(group("In Transcript", videos([transcript.source].compactMap { $0 }))) }
        if tab != 2 {
            groups.append(group("In Trim & Prepare", trim.items.filter { $0.loadError == nil }.map(\.url)))
        }
        groups.append(group("Saved clips", clips.filter(Self.canTrim)))
        return groups.compactMap { $0 }
    }
    /// Audio files and pictures can't be trimmed; anything else is worth trying.
    static func canTrim(_ file: URL) -> Bool {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &folder), !folder.boolValue else { return false }
        guard let type = UTType(filenameExtension: file.pathExtension) else { return true }
        return !type.conforms(to: .audio) && !type.conforms(to: .image)
    }
    func remember(_ file: URL, in list: ReferenceWritableKeyPath<AppState, [URL]>) {
        self[keyPath: list].removeAll { $0 == file }
        self[keyPath: list].insert(file, at: 0)
    }
    func sendToTrim(_ file: URL) { pendingTrim = [file]; tab = 2 }
    func sendToTranscript(_ file: URL) { pendingTranscript = file; tab = 1 }
}

/// A menu of the other tabs' videos.
struct SharedVideosMenu: View {
    @ObservedObject var app: AppState
    @ObservedObject var trim: TrimModel
    @ObservedObject var transcript: TranscriptModel
    let tab: Int
    let pick: (URL) -> Void
    init(app: AppState, tab: Int, pick: @escaping (URL) -> Void) {
        self.app = app; trim = app.trim; transcript = app.transcript; self.tab = tab; self.pick = pick
    }
    var body: some View {
        let groups = app.shared(except: tab)
        Menu("From another tab") {
            ForEach(groups) { group in
                Section(group.id) {
                    ForEach(group.files, id: \.self) { file in Button(file.lastPathComponent) { pick(file) } }
                }
            }
        }
        .fixedSize().disabled(groups.isEmpty)
        .help(groups.isEmpty ? "Videos you download or open in another tab show up here" : "Use a video from another tab")
    }
}
