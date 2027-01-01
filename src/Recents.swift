import SwiftUI

/// Projects Shane opened or saved himself, newest first. Ones an AI app opens aren't added.
@MainActor final class RecentProjects: ObservableObject {
    static let shared = RecentProjects(), most = 10
    private let store: UserDefaults
    @Published private(set) var files: [URL]

    init(store: UserDefaults = .standard) {
        self.store = store
        files = (store.stringArray(forKey: "recentProjects") ?? []).map { URL(fileURLWithPath: $0) }
    }
    func add(_ url: URL) { files = Array(([url] + files.filter { $0.path != url.path }).prefix(Self.most)); save() }
    func remove(_ url: URL) { files.removeAll { $0.path == url.path }; save() }
    func clear() { files = []; save() }
    private func save() { store.set(files.map(\.path), forKey: "recentProjects") }

    /// The folder is added when two projects share a name.
    func title(_ url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        return files.filter { $0.lastPathComponent == url.lastPathComponent }.count > 1 ? "\(name) — \(url.deletingLastPathComponent().lastPathComponent)" : name
    }
}

struct RecentProjectsMenu: View {
    @ObservedObject var recents = RecentProjects.shared
    let open: (URL) -> Void
    var body: some View {
        Menu("Open Recent") {
            ForEach(recents.files, id: \.path) { f in Button(recents.title(f)) { open(f) } }
            if !recents.files.isEmpty { Divider() }
            Button("Clear Menu") { recents.clear() }.disabled(recents.files.isEmpty)
        }
    }
}
