import Foundation

/// Catches a cross-reference whose own words disagree with what it points at: "Figure~\ref{tab:results}"
/// where `tab:results` labels a table. LaTeX prints the table's number, so the sentence reads
/// "Figure 3" and the reader looks for a figure that does not exist. Nothing in the compile log
/// mentions it.
///
/// The kind of a label comes from where it sits: the environment it is inside (figure, table,
/// equation, algorithm), else the sectioning command just before it. A label with neither is
/// judged by its prefix (`fig:`, `tab:`, `eq:`, `sec:`, `alg:`), and one with no recognisable kind
/// is left alone. Only the plain `\ref` and `\eqref` after a kind word are checked: `\cref` and
/// `\autoref` write the word themselves.
public enum ReferenceKindChecker {

    enum Kind: String {
        case figure, table, equation, section, algorithm

        /// The noun as it appears in a sentence; `rawValue` stays the English identifier.
        var noun: String {
            switch self {
            case .figure: return String(localized: "figure")
            case .table: return String(localized: "table", comment: "Noun: a table in a document")
            case .equation: return String(localized: "equation")
            case .section: return String(localized: "section", comment: "Noun: a section of a document")
            case .algorithm: return String(localized: "algorithm")
            }
        }
    }

    public static func check(_ rawText: String) -> [DeterministicFinding] {
        let text = ManuscriptChecks.sanitize(rawText)
        let kinds = labelKinds(in: text)
        guard !kinds.isEmpty else { return [] }

        var out: [DeterministicFinding] = []
        var seen = Set<String>()
        let pattern = #"\b(Figures?|Figs?\.?|Tables?|Tabs?\.?|Equations?|Eqs?\.?|Sections?|Secs?\.?|Algorithms?|Alg\.?)(?:~|\s)+\\(?:ref|eqref)\{([^}]+)\}"#
        for m in ManuscriptChecks.matches(pattern, in: text) where m.count > 2 {
            guard let said = wordKind(m[1]), let actual = kinds[m[2]], said != actual else { continue }
            let snippet = m[0]
            guard seen.insert(snippet).inserted else { continue }
            out.append(.init(
                kind: "structure", severity: "warning",
                summary: String(localized: "“\(m[1]) \\ref{\(m[2])}” points to a \(actual.noun)"),
                detail: String(localized: "The word says \(said.noun), but \\label{\(m[2])} belongs to a \(actual.noun), so the printed number is a \(actual.noun)’s. Change the word or the label."),
                sourceSnippet: snippet))
        }
        return out
    }

    /// Figures and tables whose label no `\ref` mentions: a reader meets them with no sentence
    /// pointing there. One `info` finding naming up to five, since a draft often has a few.
    public static func unreferencedFloats(in rawText: String, referenced: Set<String>) -> [DeterministicFinding] {
        let text = ManuscriptChecks.sanitize(rawText)
        let kinds = labelKinds(in: text)
        let loose = kinds.filter { ($0.value == .figure || $0.value == .table) && !referenced.contains($0.key) }
        guard !loose.isEmpty else { return [] }
        let names = loose.keys.sorted()
        let shown = names.prefix(5).joined(separator: ", ")
        let more = names.count > 5 ? String(localized: ", and \(names.count - 5) more") : ""
        return [.init(kind: "structure", severity: "info",
                      summary: String(localized: "\(names.count) figure or table label(s) never referenced"),
                      detail: String(localized: "No \\ref points to: \(shown)\(more). Journals usually expect every figure and table to be mentioned in the text."),
                      sourceSnippet: names.first)]
    }

    static func wordKind(_ word: String) -> Kind? {
        let w = word.lowercased()
        if w.hasPrefix("fig") { return .figure }
        if w.hasPrefix("tab") { return .table }
        if w.hasPrefix("eq") { return .equation }
        if w.hasPrefix("sec") { return .section }
        if w.hasPrefix("alg") { return .algorithm }
        return nil
    }

    private static let environmentKinds: [String: Kind] = [
        "figure": .figure, "subfigure": .figure, "wrapfigure": .figure, "sidewaysfigure": .figure,
        "table": .table, "subtable": .table, "wraptable": .table, "sidewaystable": .table,
        "equation": .equation, "align": .equation, "gather": .equation, "multline": .equation,
        "eqnarray": .equation, "flalign": .equation,
        "algorithm": .algorithm, "algorithm2e": .algorithm,
    ]

    private static let sectioning = #"\\(?:part|chapter|section|subsection|subsubsection|paragraph|subparagraph)\*?(?:\[[^\]]*\])?\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}"#

    /// Label name → kind, for every label whose kind can be told.
    static func labelKinds(in text: String) -> [String: Kind] {
        let ns = text as NSString
        guard let tokens = try? NSRegularExpression(pattern:
            #"\\begin\{([A-Za-z0-9*]+)\}|\\end\{([A-Za-z0-9*]+)\}|"# + sectioning + #"|\\label\{([^}]+)\}"#) else { return [:] }
        var stack: [String] = []
        var lastSectionEnd = -1_000
        var result: [String: Kind] = [:]
        for m in tokens.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range(at: 1).location != NSNotFound {
                stack.append(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "*", with: ""))
            } else if m.range(at: 2).location != NSNotFound {
                let name = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: "*", with: "")
                if let i = stack.lastIndex(of: name) { stack.removeSubrange(i...) }
            } else if m.range(at: 3).location != NSNotFound {
                let label = ns.substring(with: m.range(at: 3))
                if let env = stack.reversed().first(where: { environmentKinds[$0] != nil }) {
                    result[label] = environmentKinds[env]
                } else if m.range.location - lastSectionEnd < 120 {
                    result[label] = .section
                } else if let byPrefix = prefixKind(label) {
                    result[label] = byPrefix
                }
            } else {
                lastSectionEnd = NSMaxRange(m.range)
            }
        }
        return result
    }

    static func prefixKind(_ label: String) -> Kind? {
        let head = label.lowercased().split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        switch head {
        case "fig", "figure": return .figure
        case "tab", "table", "tbl": return .table
        case "eq", "eqn", "equation": return .equation
        case "sec", "section", "subsec", "chap", "ch": return .section
        case "alg", "algorithm": return .algorithm
        default: return nil
        }
    }
}
