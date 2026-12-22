import Foundation

/// Files shared by the app and its MCP helper. VB_MCP_DIR lets checks use a temporary folder.
enum MCPTransport {
    // "MCP 2": 0.16.0 answers requests in "MCP", so the two versions never pick up each other's.
    static let directory = ProcessInfo.processInfo.environment["VB_MCP_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Video Boss/MCP 2", isDirectory: true)
    static var clients: URL { directory.appendingPathComponent("Clients", isDirectory: true) }
    static var jobs: URL { directory.appendingPathComponent("Jobs", isDirectory: true) }

    static func prepare() throws {
        for folder in [directory, clients, jobs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// Held by the one open Video Boss that answers agents. Returns nil when another process or window holds it.
    static func claim() -> Int32? {
        let fd = open(directory.appendingPathComponent("app.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        close(fd); return nil
    }
    static func release(_ fd: Int32) { flock(fd, LOCK_UN); close(fd) }

    static func encode(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func decode(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Video Boss MCP", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected a JSON object"])
        }
        return value
    }
}
