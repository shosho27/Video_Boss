import Foundation

func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], _ required: [String] = []) -> [String: Any] {
    ["name": name, "description": description,
     "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
}
let string = ["type": "string"]
let number = ["type": "number"]
let index = ["type": "integer", "minimum": 1] as [String: Any]
let segment: [String: Any] = ["type": "object", "properties": ["path": string, "start": number, "end": number, "turns": ["type": "integer", "minimum": 0, "maximum": 3, "description": "Optional clockwise quarter turns"] as [String: Any]],
                              "required": ["path", "start", "end"], "additionalProperties": false]
let tools = [
    tool("status", "Read current queue, source paths, ranges, duration, selection, export and transcript status."),
    tool("open_videos", "Add local video files to the live Trim & Prepare queue.", ["paths": ["type": "array", "items": string, "minItems": 1]], ["paths"]),
    tool("set_timeline", "Replace the edit queue with ordered source ranges in seconds. Repeated sources are allowed. Original files are preserved.", ["segments": ["type": "array", "items": segment, "minItems": 1]], ["segments"]),
    tool("select_clip", "Select a queued clip by its one-based index.", ["index": index], ["index"]),
    tool("seek", "Seek the selected source to a time in seconds.", ["seconds": number], ["seconds"]),
    tool("preview", "Open a live preview of the entire edited sequence in Video Boss."),
    tool("export", "Start exporting the current timeline as a new MP4 next to the first source. Poll status for progress and output."),
    tool("transcribe", "Start local transcription of an audio or video file. Poll status, then read_transcript for timed subtitles.", ["path": string], ["path"]),
    tool("read_transcript", "Read the latest transcript as SRT, with precise timestamps."),
    tool("cancel", "Cancel active editing export or transcription.")
]

func callApp(_ name: String, _ args: [String: Any]) throws -> [String: Any] {
    try MCPTransport.prepare()
    let id = UUID().uuidString
    let request = MCPTransport.directory.appendingPathComponent(id + ".request")
    let response = MCPTransport.directory.appendingPathComponent(id + ".response")
    defer { try? FileManager.default.removeItem(at: request); try? FileManager.default.removeItem(at: response) }
    try MCPTransport.encode(["name": name, "arguments": args]).write(to: request, options: .atomic)
    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline {
        if let data = try? Data(contentsOf: response) { return try MCPTransport.decode(data) }
        Thread.sleep(forTimeInterval: 0.1)
    }
    throw NSError(domain: "Video Boss MCP", code: 2, userInfo: [NSLocalizedDescriptionKey: "Video Boss did not respond. Open Video Boss and enable MCP in its header."])
}

func send(_ value: [String: Any]) {
    if let data = try? MCPTransport.encode(value), let line = String(data: data, encoding: .utf8) { print(line); fflush(stdout) }
}

if CommandLine.arguments.contains("--version") { print("Video Boss MCP 0.16.0"); exit(0) }

while let line = readLine() {
    guard let request = try? MCPTransport.decode(Data(line.utf8)) else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]); continue
    }
    guard let id = request["id"] else { continue }
    let method = request["method"] as? String ?? ""
    let params = request["params"] as? [String: Any] ?? [:]
    var result: [String: Any]
    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? "2025-06-18"
        let supported = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
        result = ["protocolVersion": supported.contains(requested) ? requested : "2025-06-18",
                  "capabilities": ["tools": ["listChanged": false]], "serverInfo": ["name": "Video Boss", "version": "0.16.0"]]
    case "ping": result = [:]
    case "tools/list": result = ["tools": tools]
    case "tools/call":
        let name = params["name"] as? String ?? ""
        do {
            guard tools.contains(where: { $0["name"] as? String == name }) else {
                throw NSError(domain: "Video Boss MCP", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unknown tool"])
            }
            let reply = try callApp(name, params["arguments"] as? [String: Any] ?? [:])
            let message = String(decoding: try MCPTransport.encode(reply), as: UTF8.self)
            result = ["content": [["type": "text", "text": message]], "isError": reply["error"] != nil]
        } catch {
            result = ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
        }
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]]); continue
    }
    send(["jsonrpc": "2.0", "id": id, "result": result])
}
