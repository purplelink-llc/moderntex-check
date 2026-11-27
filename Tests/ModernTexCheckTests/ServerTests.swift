import Testing
import Foundation
@testable import ModernTexCheckKit

@Suite struct ServerTests {
    let server = Server()

    func reply(_ line: String) throws -> [String: Any] {
        let out = try #require(server.handle(line: line))
        #expect(!out.contains("\n"))
        return try #require(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
    }

    @Test func initializeEchoesKnownVersion() throws {
        let r = try reply(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        let result = try #require(r["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "moderntex-check")
        #expect(result["instructions"] is String)
    }

    @Test func initializeFallsBackToNewest() throws {
        let r = try reply(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect((r["result"] as? [String: Any])?["protocolVersion"] as? String == Server.protocolVersions[0])
        #expect(r["id"] as? String == "a")
    }

    @Test func notificationsGetNoReply() {
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle(line: #"{"jsonrpc":"2.0","id":5,"result":{}}"#) == nil)
        #expect(server.handle(line: "   ") == nil)
    }

    @Test func errorCodes() throws {
        #expect(((try reply("not json"))["error"] as? [String: Any])?["code"] as? Int == -32700)
        #expect(((try reply(#"{"jsonrpc":"2.0","id":1,"method":"nope"}"#))["error"] as? [String: Any])?["code"] as? Int == -32601)
        #expect(((try reply(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"write_file"}}"#))["error"] as? [String: Any])?["code"] as? Int == -32602)
        #expect(((try reply(#"{"id":1,"method":"ping"}"#))["error"] as? [String: Any])?["code"] as? Int == -32600)
    }

    @Test func toolsListHasFourReadOnlyTools() throws {
        let r = try reply(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = try #require((r["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["explain_error", "check_references", "check_manuscript", "check_bib"])
        for t in tools {
            let a = try #require(t["annotations"] as? [String: Any])
            #expect(a["readOnlyHint"] as? Bool == true)
            #expect(a["destructiveHint"] as? Bool == false)
            #expect(a["openWorldHint"] as? Bool == false)
            let schema = try #require(t["inputSchema"] as? [String: Any])
            #expect(schema["type"] as? String == "object")
            #expect((t["description"] as? String)?.contains("ModernTex") == false)
        }
    }

    @Test func toolCallReturnsTextContent() throws {
        let r = try reply(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"check_references","arguments":{"tex":"\\label{a}\\ref{b}"}}}"#)
        let result = try #require(r["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == false)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "text")
        #expect((content.first?["text"] as? String)?.contains("\"b\"") == true)
    }

    @Test func badArgumentsAreToolErrorsNotProtocolErrors() throws {
        let r = try reply(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"check_bib","arguments":{"path":"relative.bib"}}}"#)
        #expect((r["result"] as? [String: Any])?["isError"] as? Bool == true)
    }

    /// The built binary, driven over real pipes the way an MCP client runs it.
    @Test func binaryOverStdio() throws {
        guard let binary = Self.binary() else {
            Issue.record("moderntex-check binary not found next to the test bundle"); return
        }
        let p = Process()
        p.executableURL = binary
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        let lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"explain_error","arguments":{"log":"! Undefined control sequence.","line":3}}}"#,
        ]
        input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        let replies = String(decoding: data, as: UTF8.self).split(separator: "\n")
        #expect(replies.count == 2)
        #expect(replies.first?.contains("\"2025-11-25\"") == true)
        #expect(replies.last?.contains("Undefined control sequence") == true)
    }

    static func binary() -> URL? {
        var dirs = Bundle.allBundles.map { $0.bundleURL.deletingLastPathComponent() }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dirs.append(root.appendingPathComponent(".build/debug"))
        return dirs.map { $0.appendingPathComponent("moderntex-check") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
