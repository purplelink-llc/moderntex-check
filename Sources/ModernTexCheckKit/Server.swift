import Foundation

/// A Model Context Protocol server over stdio: one JSON-RPC message per line in, one per line out.
/// Hand-rolled on JSONSerialization, so the binary needs nothing beyond Foundation and Core.
public final class Server {
    public static let name = "moderntex-check"
    public static let title = "ModernTex Check"
    public static let version = "1.0.0"

    /// Newest first. A client asking for one of these gets it back; anything else gets the newest.
    public static let protocolVersions = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    public static let instructions = """
    Read-only checks for LaTeX projects on this Mac. explain_error turns a build log or error \
    message into the file, line and fix steps; check_references finds \\ref and \\cite keys with no \
    definition; check_manuscript runs rule-based checks on structure, numbers and package names; \
    check_bib reports duplicate and incomplete BibTeX entries. Paths must be absolute. Nothing is \
    written, nothing is compiled, and no TeX installation is needed. The checks are the ones \
    ModernTex, a LaTeX editor for macOS from Purplelink LLC, runs inside the editor.
    """

    public init() {}

    /// Handles one line of input. Returns the reply line, or nil for a notification (or a blank line).
    public func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return encode(error: -32700, message: "Parse error", id: NSNull())
        }
        if let batch = object as? [Any] {
            // Batches were dropped from the protocol in 2025-06-18; older clients may still send one.
            let replies = batch.compactMap { handle(message: $0) }
            guard !replies.isEmpty else { return nil }
            return serialize(replies)
        }
        return handle(message: object).map(serialize)
    }

    func handle(message: Any) -> [String: Any]? {
        guard let msg = message as? [String: Any], msg["jsonrpc"] as? String == "2.0",
              let method = msg["method"] as? String else {
            let id = (message as? [String: Any])?["id"] ?? NSNull()
            // A response from the client (it has no method) needs no reply.
            if let m = message as? [String: Any], m["method"] == nil, m["result"] != nil || m["error"] != nil { return nil }
            return errorObject(-32600, "Invalid Request", id: id)
        }
        let id = msg["id"]
        let params = msg["params"] as? [String: Any] ?? [:]
        guard let id, !(id is NSNull) else { return nil }   // notifications: initialized, cancelled, ...

        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String
            let version = asked.flatMap { Self.protocolVersions.contains($0) ? $0 : nil } ?? Self.protocolVersions[0]
            return result([
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": Self.name, "title": Self.title, "version": Self.version],
                "instructions": Self.instructions,
            ], id: id)
        case "ping":
            return result([:], id: id)
        case "tools/list":
            return result(["tools": Tools.all.map(Self.describe)], id: id)
        case "tools/call":
            guard let name = params["name"] as? String else {
                return errorObject(-32602, "tools/call needs a tool name.", id: id)
            }
            guard let tool = Tools.named(name) else {
                return errorObject(-32602, "Unknown tool: \(name). Tools: \(Tools.all.map(\.name).joined(separator: ", ")).", id: id)
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let r = tool.handler(Arguments(args))
            return result(["content": [["type": "text", "text": r.text]], "isError": r.isError], id: id)
        case "resources/list":
            return result(["resources": []], id: id)
        case "prompts/list":
            return result(["prompts": []], id: id)
        default:
            return errorObject(-32601, "Method not found: \(method)", id: id)
        }
    }

    static func describe(_ t: Tools.Definition) -> [String: Any] {
        [
            "name": t.name,
            "title": t.title,
            "description": t.description,
            "inputSchema": t.inputSchema,
            "annotations": [
                "title": t.title,
                "readOnlyHint": true,
                "destructiveHint": false,
                "idempotentHint": true,
                "openWorldHint": false,
            ],
        ]
    }

    func result(_ value: [String: Any], id: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": value]
    }

    func errorObject(_ code: Int, _ message: String, id: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    func encode(error code: Int, message: String, id: Any) -> String {
        serialize(errorObject(code, message, id: id))
    }

    func serialize(_ object: Any) -> String {
        // withoutEscapingSlashes keeps paths readable; JSON output is always one line.
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
        }
        return s
    }

    /// Reads stdin until EOF, writing each reply as one line and flushing it at once.
    public func run(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) {
        var buffer = Data()
        let newline = UInt8(ascii: "\n")
        func emit(_ line: String) {
            output.write(Data((line + "\n").utf8))
        }
        while true {
            let chunk = input.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let i = buffer.firstIndex(of: newline) {
                let lineData = buffer[buffer.startIndex..<i]
                buffer.removeSubrange(buffer.startIndex...i)
                let line = String(decoding: lineData, as: UTF8.self)
                if let reply = handle(line: line) { emit(reply) }
            }
        }
        if !buffer.isEmpty, let reply = handle(line: String(decoding: buffer, as: UTF8.self)) { emit(reply) }
    }
}
