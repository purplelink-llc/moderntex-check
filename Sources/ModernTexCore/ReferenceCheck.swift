import Foundation

/// Live warnings for `\ref{}` and `\cite{}` keys that nothing in the project defines (a typo, a renamed label, a
/// citation missing from the .bib). Pure: the editor supplies the text and the defined keys, and marks what comes back.
///
/// It stays quiet whenever it cannot be sure: keys built by macros, labels from another document (`\externaldocument`),
/// a project with no bibliography loaded, and very large files are not checked.
public enum ReferenceCheck {
    /// Settings key for "Mark undefined references and citations". On unless the writer turns it off.
    public static let enabledKey = "moderntex.editor.markUndefinedReferences"

    /// Files over this size (UTF-16 units) are not checked while typing.
    public static let maxLength = 2_000_000

    public enum Kind: Sendable, Equatable { case reference, citation }

    /// One key inside the braces of a `\ref` or `\cite`, with the range of the key alone (not the braces or commas).
    public struct Use: Sendable, Equatable {
        public let key: String
        public let range: NSRange
        public let kind: Kind
        public init(key: String, range: NSRange, kind: Kind) { self.key = key; self.range = range; self.kind = kind }
    }

    /// The reference commands whose argument is a label. `\hyperref` takes its label in `[...]`, so it is left out.
    private static let refPattern = try! NSRegularExpression(
        pattern: #"\\(?:ref|eqref|cref|Cref|crefrange|Crefrange|autoref|Autoref|nameref|Nameref|pageref|cpageref|Cpageref|vref|Vref|labelcref|namecref|nameCref|zcref|zref)\*?\{([^{}]*)\}"#
    )
    private static let labelPattern = try! NSRegularExpression(pattern: #"\\label(?:\[[^\]]*\])?\{([^{}]+)\}"#)
    /// `label=fig:x` inside an option list (listings, tcolorbox, cleveref's `\begin{equation}[label=...]` styles).
    private static let optionLabelPattern = try! NSRegularExpression(pattern: #"[\[,]\s*label\s*=\s*\{?([A-Za-z0-9:._\-/+]+)\}?"#)
    private static let bibitemPattern = try! NSRegularExpression(pattern: #"\\bibitem(?:\[[^\]]*\])?\{([^{}]+)\}"#)
    /// A `\label` whose argument is built by a macro or parameter (`\label{sec:\thesection}`, `\label{#1}`): the
    /// labels cannot be known without compiling, so references are not checked.
    private static let builtLabelPattern = try! NSRegularExpression(pattern: ##"\\label\{[^{}]*[\\#][^{}]*\}"##)

    /// Every key used in `text`, split at commas, skipping `%` comment lines and keys no check can decide (macros,
    /// parameters, `*` as in `\nocite{*}`).
    public static func uses(in text: String) -> [Use] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var result: [Use] = []
        func collect(_ regex: NSRegularExpression, _ kind: Kind) {
            for m in regex.matches(in: text, range: full) {
                let arg = m.range(at: 1)
                guard arg.location != NSNotFound, !isCommented(ns, at: m.range.location) else { continue }
                result.append(contentsOf: keys(in: ns, argument: arg).map { Use(key: $0.0, range: $0.1, kind: kind) })
            }
        }
        collect(refPattern, .reference)
        collect(LaTeXPatterns.cite, .citation)
        return result.sorted { $0.range.location < $1.range.location }
    }

    /// The labels and `\bibitem` keys defined in `text` (comment lines skipped).
    public static func definitions(in text: String) -> (labels: Set<String>, bibitems: Set<String>) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        func gather(_ regex: NSRegularExpression) -> Set<String> {
            var out: Set<String> = []
            for m in regex.matches(in: text, range: full) where !isCommented(ns, at: m.range.location) {
                out.insert(ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces))
            }
            return out
        }
        let bibitems = gather(bibitemPattern).reduce(into: Set<String>()) { acc, raw in
            raw.split(separator: ",").forEach { acc.insert($0.trimmingCharacters(in: .whitespaces)) }
        }
        return (gather(labelPattern).union(gather(optionLabelPattern)), bibitems)
    }

    /// True when references in this project cannot be checked from its own text: labels built by macros, labels
    /// imported from another document, or labels made by a counter-and-label package the editor does not read.
    public static func referencesUncheckable(in text: String) -> Bool {
        if text.contains("\\externaldocument") || text.contains("\\zexternaldocument") { return true }
        let ns = text as NSString
        return builtLabelPattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// The uses whose key is not defined. `bibKeys` nil means no bibliography is loaded, so citations are not checked;
    /// `labels` nil means references cannot be checked.
    public static func missing(_ uses: [Use], labels: Set<String>?, bibKeys: Set<String>?) -> [Use] {
        uses.filter { use in
            switch use.kind {
            case .reference: return labels.map { !$0.contains(use.key) } ?? false
            case .citation: return bibKeys.map { !$0.contains(use.key) } ?? false
            }
        }
    }

    /// The defined key closest to `key`, when it is close enough to be the one meant (a typo or a changed prefix):
    /// at most a quarter of the key's length in edits, and at least 2. Ties go to the alphabetically first.
    public static func suggestion(for key: String, in candidates: Set<String>) -> String? {
        let limit = max(2, key.count / 4)
        let k = Array(key)
        var best: (String, Int)?
        for c in candidates.sorted() where abs(c.count - key.count) <= limit {
            let d = distance(k, Array(c), limit: limit)
            if d <= limit, d < (best?.1 ?? .max) { best = (c, d) }
        }
        return best?.0
    }

    // MARK: Helpers

    private static func keys(in ns: NSString, argument: NSRange) -> [(String, NSRange)] {
        var out: [(String, NSRange)] = []
        var start = argument.location
        let end = NSMaxRange(argument)
        func flush(_ stop: Int) {
            var a = start, b = stop
            while a < b, isSpace(ns.character(at: a)) { a += 1 }
            while b > a, isSpace(ns.character(at: b - 1)) { b -= 1 }
            guard b > a else { return }
            let r = NSRange(location: a, length: b - a)
            let key = ns.substring(with: r)
            guard key != "*", !key.contains("\\"), !key.contains("#") else { return }
            out.append((key, r))
        }
        var i = argument.location
        while i < end {
            if ns.character(at: i) == 0x2C { flush(i); start = i + 1 }
            i += 1
        }
        flush(end)
        return out
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    /// True when an unescaped `%` comes before `location` on its line.
    public static func isCommented(_ ns: NSString, at location: Int) -> Bool {
        var i = location - 1
        var sawPercentAt: Int?
        while i >= 0 {
            let c = ns.character(at: i)
            if c == 0x0A { break }
            if c == 0x25 { sawPercentAt = i }
            i -= 1
        }
        guard var p = sawPercentAt else { return false }
        // The first % on the line decides; an escaped \% does not start a comment.
        while true {
            var slashes = 0, j = p - 1
            while j >= 0, ns.character(at: j) == 0x5C { slashes += 1; j -= 1 }
            if slashes % 2 == 0 { return true }
            var next = p + 1
            while next < location, ns.character(at: next) != 0x25 { next += 1 }
            guard next < location else { return false }
            p = next
        }
    }

    /// Levenshtein distance, giving up (returning limit + 1) once every path is over `limit`.
    static func distance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            var rowMin = cur[0]
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                rowMin = min(rowMin, cur[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
