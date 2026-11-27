import Foundation

/// A reproducible, source-backed finding produced WITHOUT an LLM (statcheck, citation verify).
/// Rendered in a visually distinct "Verified" section that outranks LLM opinion.
public struct DeterministicFinding: Sendable, Identifiable {
    public let id = UUID()
    public let kind: String          // "statcheck" | "citation" | "spelling" | "grammar" | ...
    public let severity: String      // "error" | "warning" | "ok"
    public let summary: String
    public let detail: String
    /// Exact, verbatim source text this finding is about — when present, a caller can locate it
    /// with a plain substring search (e.g. `AppState.revealInEditor(_:)`) without this struct
    /// needing to carry a line number, which would only be meaningful against one specific
    /// version of one specific file. `nil` for findings with no single source anchor.
    public let sourceSnippet: String?
    public init(kind: String, severity: String, summary: String, detail: String, sourceSnippet: String? = nil) {
        self.kind = kind; self.severity = severity; self.summary = summary; self.detail = detail
        self.sourceSnippet = sourceSnippet
    }
}
