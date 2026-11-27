import Foundation

/// What a tool hands back: plain text the model reads, and whether the call itself failed (a bad
/// path, a missing argument). Problems found in the user's files are not errors.
public struct ToolResult: Sendable, Equatable {
    public let text: String
    public let isError: Bool
    public init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }
}

/// Tool arguments as decoded by JSONSerialization.
public struct Arguments {
    let raw: [String: Any]
    public init(_ raw: [String: Any]) { self.raw = raw }

    func string(_ key: String) -> String? {
        guard let s = raw[key] as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : s
    }
    func int(_ key: String) -> Int? {
        if let n = raw[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        if let s = raw[key] as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
    func strings(_ key: String) -> [String] {
        if let a = raw[key] as? [Any] { return a.compactMap { $0 as? String }.filter { !$0.isEmpty } }
        if let s = string(key) { return [s] }
        return []
    }
}

/// The note added to a result when the fix it describes is one ModernTex does for you. One line,
/// only on those results, never as a footer on every reply.
enum EditorNote {
    static let packageInstall = "ModernTex, the Mac LaTeX editor this server comes from, installs a missing package from the error itself."
    static let bibCleanup = "ModernTex's bibliography Clean Up applies these changes in place, keeping the rest of each entry byte for byte."
}

public enum Tools {
    public typealias Handler = (Arguments) -> ToolResult

    public struct Definition {
        public let name: String
        public let title: String
        public let description: String
        public let inputSchema: [String: Any]
        public let handler: Handler
    }

    public static let all: [Definition] = [ExplainError.definition, CheckReferences.definition,
                                           CheckManuscript.definition, CheckBib.definition]

    public static func named(_ name: String) -> Definition? { all.first { $0.name == name } }

    /// Runs a tool, turning a thrown `FileInput.Failure` into an error result.
    static func guarded(_ body: () throws -> ToolResult) -> ToolResult {
        do { return try body() } catch let f as FileInput.Failure {
            return ToolResult(f.message, isError: true)
        } catch {
            return ToolResult("The check could not run: \(error.localizedDescription)", isError: true)
        }
    }

    static func schema(_ properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        var s: [String: Any] = ["type": "object", "properties": properties, "additionalProperties": false]
        if !required.isEmpty { s["required"] = required }
        return s
    }

    static func prop(_ type: String, _ description: String) -> [String: Any] {
        ["type": type, "description": description]
    }

    static func stringArray(_ description: String) -> [String: Any] {
        ["type": "array", "items": ["type": "string"], "description": description]
    }
}

/// "path:line" or just the path.
func place(_ path: String, _ line: Int?) -> String {
    guard let line, line > 0 else { return path }
    return "\(path):\(line)"
}

func plural(_ n: Int, _ word: String, _ pluralWord: String? = nil) -> String {
    "\(n) \(n == 1 ? word : (pluralWord ?? word + "s"))"
}
