import Foundation
import ModernTexCheckKit

// ModernTex Check: a read-only MCP server over stdio. Logic lives in ModernTexCheckKit.
let arguments = CommandLine.arguments.dropFirst()
if arguments.contains("--version") || arguments.contains("-v") {
    print("\(Server.name) \(Server.version)")
    exit(0)
}
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    \(Server.title) \(Server.version)
    A read-only Model Context Protocol server for LaTeX projects. It speaks JSON-RPC over stdin and
    stdout; add it to an MCP client (Claude Code, Claude Desktop, Cursor and others) rather than
    running it by hand.

    Tools: explain_error, check_references, check_manuscript, check_bib.
    Nothing is written, nothing is compiled, and no TeX installation is needed.

    Example (Claude Code):
      claude mcp add moderntex-check -- \(CommandLine.arguments[0])
    """)
    exit(0)
}
if let unknown = arguments.first {
    FileHandle.standardError.write(Data("moderntex-check: unknown option \(unknown). Try --help.\n".utf8))
    exit(64)
}
Server().run()
