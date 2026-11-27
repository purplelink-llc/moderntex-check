import Foundation

/// Deterministic reconciliation of in-text `\cite` keys against the bibliography: undefined
/// citations, orphan (uncited) references, duplicate keys/DOIs, missing required fields, and
/// implausible years. Pure over (manuscript text, bibliography) — fully testable.
public enum ReferenceIntegrityChecker {

    /// Minimal bibliography record (app maps its BibEntry into this).
    public struct BibRef: Sendable {
        public let key: String
        public let type: String          // e.g. "article", "book"
        public let hasAuthor: Bool
        public let hasTitle: Bool
        public let year: String?
        public let doi: String?
        public init(key: String, type: String, hasAuthor: Bool, hasTitle: Bool,
                    year: String?, doi: String?) {
            self.key = key; self.type = type; self.hasAuthor = hasAuthor
            self.hasTitle = hasTitle; self.year = year; self.doi = doi
        }
    }

    /// Extract all cite keys referenced in the text (natbib/biblatex commands, comma-separated).
    /// Comments are stripped first so a commented-out `\cite` neither suppresses an orphan warning
    /// nor manufactures a phantom citation.
    public static func citedKeys(in manuscript: String) -> Set<String> {
        citedKeys(inSanitized: ManuscriptChecks.sanitize(manuscript))
    }

    /// `citedKeys(in:)` for text that is already sanitized.
    public static func citedKeys(inSanitized text: String) -> Set<String> {
        // Open families rather than a hand-listed alternation: the old list knew neither apacite
        // (\citeA, \citeNP, \shortcite — what APA-style LaTeX authors actually write) nor the
        // capitalized biblatex forms, so an entire bibliography could be reported as uncited.
        let cmds = #"\\(?:[Cc]ite[A-Za-z]*|[Ss]hortcite[A-Za-z]*|[Nn]ocite|[Pp]arencite[A-Za-z]*|[Tt]extcite[A-Za-z]*|[Aa]utocite[A-Za-z]*|[Ff]ootcite[A-Za-z]*|[Ff]ootfullcite|[Ss]martcite[A-Za-z]*|[Ss]upercite|[Nn]otecite|[Vv]olcite|[Ff]ullcite)\*?(?:\[[^\]]*\])*\{([^}]+)\}"#
        var keys = Set<String>()
        for m in ManuscriptChecks.matches(cmds, in: text) where m.count > 1 {
            for k in m[1].split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
            where !k.isEmpty && k != "*" {
                keys.insert(k)
            }
        }
        return keys
    }

    public static func check(manuscript: String, bib: [BibRef], currentYear: Int = thisYear) -> [DeterministicFinding] {
        check(sanitized: ManuscriptChecks.sanitize(manuscript), bib: bib, currentYear: currentYear)
    }

    /// `check(manuscript:bib:currentYear:)` for text that is already sanitized.
    public static func check(sanitized clean: String, bib: [BibRef], currentYear: Int = thisYear) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []
        let cited = citedKeys(inSanitized: clean)
        // \nocite{*} pulls every entry into the bibliography — orphan warnings would be noise.
        let nociteAll = !ManuscriptChecks.matches(#"\\nocite\{\s*\*\s*\}"#, in: clean).isEmpty
        let bibByKey = Dictionary(bib.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let bibKeys = Set(bib.map(\.key))

        // Undefined citations — cited but not in the bibliography.
        for key in cited.subtracting(bibKeys).sorted() {
            let suggestion = NameSuggestion.closest(to: key, in: bibKeys)
            let detail = suggestion.map { String(localized: "No \(key) entry in the bibliography — renders as ‘[?]’. Did you mean \($0)?") }
                ?? String(localized: "No \(key) entry in the bibliography — renders as ‘[?]’.")
            out.append(.init(kind: "citation", severity: "error",
                summary: String(localized: "Undefined citation: \\cite{\(key)}"),
                detail: detail,
                sourceSnippet: key))
        }

        // Orphan references — in the bibliography but never cited (suppressed by \nocite{*}).
        if !bib.isEmpty && !nociteAll {
            let orphans = bibKeys.subtracting(cited)
            if !orphans.isEmpty {
                let list = orphans.sorted().prefix(12).joined(separator: ", ")
                out.append(.init(kind: "citation", severity: "info",
                    summary: String(localized: "\(orphans.count) uncited reference(s) in the .bib"),
                    detail: orphans.count > 12 ? String(localized: "Never \\cite'd: \(list), ….") : String(localized: "Never \\cite'd: \(list).")))
            }
        }

        // Duplicate keys.
        var keyCounts: [String: Int] = [:]
        for b in bib { keyCounts[b.key, default: 0] += 1 }
        for (key, count) in keyCounts where count > 1 {
            out.append(.init(kind: "citation", severity: "error",
                summary: String(localized: "Duplicate BibTeX key: \(key) (\(count)×)"), detail: String(localized: "Cite keys must be unique.")))
        }

        // Duplicate DOIs (same work under two keys).
        var doiKeys: [String: [String]] = [:]
        for b in bib { if let d = b.doi?.lowercased(), !d.isEmpty { doiKeys[d, default: []].append(b.key) } }
        for (doi, keys) in doiKeys where keys.count > 1 {
            out.append(.init(kind: "citation", severity: "warning",
                summary: String(localized: "Duplicate reference (same DOI): \(keys.sorted().joined(separator: ", "))"),
                detail: String(localized: "DOI \(doi) appears under multiple keys.")))
        }

        // Missing required fields + implausible years (only for cited entries to limit noise).
        for key in cited.intersection(bibKeys).sorted() {
            guard let b = bibByKey[key] else { continue }
            var missing: [String] = []
            if !b.hasAuthor { missing.append("author") }
            if !b.hasTitle { missing.append("title") }
            if (b.year ?? "").isEmpty { missing.append("year") }
            if !missing.isEmpty {
                out.append(.init(kind: "citation", severity: "warning",
                    summary: String(localized: "Incomplete reference [\(key)]: missing \(missing.joined(separator: ", "))"),
                    detail: String(localized: "Required fields for @\(b.type) are missing.")))
            }
            if let ys = b.year, let y = Int(ys.prefix(4)), (y < 1500 || y > currentYear + 1) {
                out.append(.init(kind: "citation", severity: "warning",
                    summary: String(localized: "Implausible year in [\(key)]: \(y)"),
                    detail: String(localized: "Year is in the future or implausibly old.")))
            }
        }
        return out
    }

    public static var thisYear: Int { Calendar.current.component(.year, from: Date()) }
}
