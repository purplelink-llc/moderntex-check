import Foundation

/// Expands `\input{...}` / `\include{...}` so a manuscript split across files is reviewed as a
/// whole. Pure: the caller supplies a `resolve` closure mapping a referenced name to its content
/// (returning nil if it can't be found), which keeps file IO out of core and makes this testable.
public enum LatexInputResolver {

    private static let pattern = try! NSRegularExpression(
        pattern: #"\\(?:input|include)\s*\{([^}]+)\}"#)

    /// Recursively inline included files. `maxDepth` and a visited-set guard against cycles.
    /// Unresolvable includes are left as-is (the reviewer still sees the command).
    public static func expand(_ content: String,
                              resolve: (String) -> String?,
                              maxDepth: Int = 8) -> String {
        expand(content, resolve: resolve, depth: maxDepth, visited: [])
    }

    private static func expand(_ content: String, resolve: (String) -> String?,
                               depth: Int, visited: Set<String>) -> String {
        guard depth > 0 else { return content }
        let ns = content as NSString
        let matches = pattern.matches(in: content, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return content }
        var result = ""
        var cursor = 0
        for m in matches {
            result += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !visited.contains(name), let included = resolve(name) {
                result += expand(included, resolve: resolve, depth: depth - 1, visited: visited.union([name]))
            } else {
                result += ns.substring(with: m.range)   // leave unresolved/cyclic include verbatim
            }
            cursor = m.range.location + m.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }
}
