import Foundation

/// Deterministic, reproducible manuscript checks (no LLM). Each produces `DeterministicFinding`s
/// that fold into the review's "Verified checks" block and a standalone Tools panel. Pure functions
/// over the (flattened) `.tex` source — fully unit-testable.
public enum ManuscriptChecks {

    /// Run every manuscript-only deterministic check (reference reconciliation needs the .bib and is
    /// run separately by `ReferenceIntegrityChecker`).
    ///
    /// The word-level text checks read English: they run unchanged for an English document, are limited to
    /// letter-aware repeated words for other Latin-script languages, and are skipped for Chinese, Japanese and
    /// Korean text (`DocumentLanguage`, read from the preamble when `language` is not given).
    public static func all(_ manuscript: String, language: DocumentLanguage? = nil) -> [DeterministicFinding] {
        let clean = sanitize(manuscript)
        return StructureChecker.check(clean)
            + NumberChecker.check(clean)
            + OpenScienceChecker.check(clean)
            + TextChecker.check(clean, language: language ?? DocumentLanguage.detect(in: manuscript))
    }

    /// Remove the parts of a `.tex` source that must NOT be read as prose: LaTeX comments
    /// (unescaped `%` to end-of-line) and verbatim-like environments (code listings). Without this,
    /// every prose-level check fires on commented-out markup and source code — the dominant source
    /// of false positives. Idempotent, so it is safe for the per-checker entry points to re-apply.
    public static func sanitize(_ text: String) -> String {
        var t = text
        // No `contains` pre-checks: measured on macOS 27.2, one `String.contains` over 100 KB cost
        // about twice the regex pass it was meant to skip, which made sanitize 5x slower.
        for (_, re) in verbatimRegexes {
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length),
                                            withTemplate: " ")
        }
        // Strip inline/full-line comments: an unescaped % through end of line.
        t = commentRegex.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length),
                                                  withTemplate: "")
        return t
    }

    /// Compiled once. Compiling is cheap (about 8 us each), so this mainly keeps the patterns in one
    /// place; the real saving is that callers now sanitize a manuscript once per Health pass.
    private static let verbatimRegexes: [(String, NSRegularExpression)] =
        ["verbatim", "Verbatim", "lstlisting", "minted", "comment", "code"].map { env in
            // swiftlint:disable:next force_try
            (env, try! NSRegularExpression(
                pattern: #"\\begin\{"# + env + #"\*?\}[\s\S]*?\\end\{"# + env + #"\*?\}"#))
        }
    // swiftlint:disable:next force_try
    private static let commentRegex = try! NSRegularExpression(pattern: #"(?<!\\)%.*"#)

    /// The prose-only stream of a manuscript: `sanitize()`'s output, with math stripped and
    /// every non-prose command's brace arguments removed (citation keys, labels, URLs, `\input`
    /// paths, …). This is the ONE place that decides what counts as "words a person actually
    /// wrote" for a document-wide scan — `TextChecker` (repeated words, undefined acronyms) and
    /// `SpellingChecker` (the app-layer spelling report) both read from it, so a word excluded
    /// from one is excluded from the other; they cannot silently drift into disagreement.
    public static func proseStream(_ rawText: String) -> String {
        proseStream(fromSanitized: sanitize(rawText))
    }

    /// Same as `proseStream(_:)` but skips re-running `sanitize()` on text a caller has
    /// already sanitized — `sanitize()` is several full-document regex passes, and
    /// `TextChecker.check` needs the sanitized text for both this and `definedAcronyms`, so
    /// sharing one sanitize pass instead of two matters on very large manuscripts.
    fileprivate static func proseStream(fromSanitized sanitized: String) -> String {
        var prose = StatCheckService.stripMathDelimiters(sanitized)
        prose = prose.replacingOccurrences(
            of: #"\\(?:"# + TextChecker.nonProseCommands + #")\*?(?:\[[^\]]*\])?(?:\{[^{}]*\})+"#,
            with: " ", options: .regularExpression)
        return prose
    }

    // No compiled-pattern cache here: a benchmark found a locked dictionary lookup per call cost
    // more than compiling the pattern (about 8 us), so the checkers compile as they always did.
    static func matches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            }
        }
    }
}

// MARK: - A. Structure: cross-references, duplicate labels, placeholders, float hygiene

public enum StructureChecker {

    public static func check(_ rawText: String) -> [DeterministicFinding] {
        check(sanitized: ManuscriptChecks.sanitize(rawText))
    }

    /// Same as `check(_:)` for text that already went through `ManuscriptChecks.sanitize`,
    /// so a caller that runs several checkers sanitizes the manuscript once.
    public static func check(sanitized text: String) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []

        // Labels (and duplicate detection).
        let labelMatches = ManuscriptChecks.matches(#"\\label\{([^}]+)\}"#, in: text)
        var labelCounts: [String: Int] = [:]
        for m in labelMatches where m.count > 1 { labelCounts[m[1], default: 0] += 1 }
        let labels = Set(labelCounts.keys)
        for (label, count) in labelCounts where count > 1 {
            out.append(.init(kind: "structure", severity: "error",
                summary: String(localized: "Duplicate \\label{\(label)} (defined \(count)×)"),
                detail: String(localized: "Multiple labels with the same name resolve ambiguously.")))
        }

        // References to undefined labels (single-arg ref commands; \cref/\autoref take comma lists).
        let undefined = referencedKeys(in: text).filter { !labels.contains($0) }
        for key in undefined.sorted() {
            let suggestion = NameSuggestion.closest(to: key, in: labels)
            let detail = suggestion.map { String(localized: "No matching \\label{\(key)} found — this renders as ‘??’. Did you mean \\label{\($0)}?") }
                ?? String(localized: "No matching \\label{\(key)} found — this renders as ‘??’.")
            out.append(.init(kind: "structure", severity: "error",
                summary: String(localized: "Reference to undefined label: \\ref{\(key)}"),
                detail: detail,
                sourceSnippet: key))
        }

        // Placeholders / leftovers.
        let placeholders: [(String, String)] = [
            (#"\\todo\b"#, "\\todo"), (#"\bTODO\b"#, "TODO"), (#"\bFIXME\b"#, "FIXME"),
            (#"\bTKTK\b"#, "TKTK"), (#"\bXXX\b"#, "XXX"), (#"\[CITATION\]"#, "[CITATION]"),
            (#"\[ref\]"#, "[ref]"), (#"(?i)lorem ipsum"#, "lorem ipsum"),
        ]
        for (pat, name) in placeholders {
            let n = ManuscriptChecks.matches(pat, in: text).count
            if n > 0 {
                out.append(.init(kind: "structure", severity: "warning",
                    summary: String(localized: "Leftover placeholder: \(name) (\(n)×)"),
                    detail: String(localized: "Remove placeholder/TODO text before submission.")))
            }
        }

        // Float hygiene: figure/table environments missing \caption or \label.
        out += floatChecks(text)

        // A "Figure" that points at a table, and the like.
        out += ReferenceKindChecker.check(text)

        // Figures and tables the text never mentions.
        out += ReferenceKindChecker.unreferencedFloats(in: text, referenced: referencedKeys(in: text))
        return out
    }

    /// Every label name a cross-reference command mentions: `\ref`, `\eqref`, `\autoref`, the
    /// `\cref` family with comma lists, and the two-argument range forms.
    static func referencedKeys(in text: String) -> Set<String> {
        var keys = Set<String>()
        let refMatches = ManuscriptChecks.matches(
            #"\\(?:eqref|autoref|[cC]ref|labelcref|namecref|nameref|pageref|vpageref|vref|subref|ref)\*?\{([^}]+)\}"#,
            in: text)
        for m in refMatches where m.count > 1 {
            for key in m[1].split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !key.isEmpty {
                keys.insert(key)
            }
        }
        // Range refs take two brace args: \crefrange{a}{b}, \crefrange*, \Crefrange.
        for m in ManuscriptChecks.matches(#"\\[cC]refrange\*?\{([^}]+)\}\{([^}]+)\}"#, in: text) where m.count > 2 {
            for key in [m[1], m[2]] where !key.isEmpty { keys.insert(key) }
        }
        return keys
    }

    private static func floatChecks(_ text: String) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []
        for env in ["figure", "table"] {
            let blocks = ManuscriptChecks.matches(
                #"\\begin\{"# + env + #"\*?\}([\s\S]*?)\\end\{"# + env + #"\*?\}"#, in: text)
            var missingCaption = 0, missingLabel = 0
            for b in blocks where b.count > 1 {
                if !b[1].contains("\\caption") { missingCaption += 1 }
                if !b[1].contains("\\label") { missingLabel += 1 }
            }
            if missingCaption > 0 {
                out.append(.init(kind: "structure", severity: "warning",
                    summary: String(localized: "\(missingCaption) \(env)(s) without a \\caption"),
                    detail: String(localized: "Every \(env) should have a caption.")))
            }
            if missingLabel > 0 {
                out.append(.init(kind: "structure", severity: "info",
                    summary: String(localized: "\(missingLabel) \(env)(s) without a \\label"),
                    detail: String(localized: "Add \\label so the \(env) can be \\ref'd.")))
            }
        }
        return out
    }
}

// MARK: - B. Numbers: percentage arithmetic, impossible values

public enum NumberChecker {

    public static func check(_ text: String) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []
        let t = StatCheckService.stripMathDelimiters(ManuscriptChecks.sanitize(text))

        // "X of Y (Z%)" or "X/Y (Z%)" — verify Z ≈ 100·X/Y.
        for m in ManuscriptChecks.matches(#"(\d+)\s*(?:/|of)\s*(\d+)\s*\(\s*(\d+(?:\.\d+)?)\s*\\?%\s*\)"#, in: t) {
            guard m.count > 3, let x = Double(m[1]), let y = Double(m[2]), let z = Double(m[3]), y > 0 else { continue }
            let actual = 100 * x / y
            if abs(actual - z) > 1.0 {   // >1 percentage-point discrepancy
                out.append(.init(kind: "numbers", severity: "warning",
                    summary: String(localized: "Percentage mismatch: \(m[0])"),
                    detail: String(format: "%.0f/%.0f = %.1f%%, not %.1f%%.", x, y, actual, z)))
            }
        }

        // Impossible p-values. Deliberately high-precision to avoid flagging a variable named p (a
        // hyperparameter, an ℓ_p norm, pressure P): require a lowercase `p` not part of a larger
        // identifier or command, only treat `p = …` as a point estimate, and only call >1 impossible
        // when the value is written with a decimal (p-values essentially always are).
        // `_`/`^`/`{` are excluded too: `$\ell_p = 2.0$` and `$\|x\|_p = 3.0$` survive
        // `stripMathDelimiters` as `\ell_p = 2.0`, and a norm subscript is not a probability.
        for m in ManuscriptChecks.matches(#"(?<![\\A-Za-z_^{])p\s*([=<>])\s*(\d*\.?\d+)"#, in: t) {
            guard m.count > 2 else { continue }
            let op = m[1], raw = m[2]
            guard let p = Double(raw.hasPrefix(".") ? "0" + raw : raw) else { continue }
            if op == "=" && p > 1 && raw.contains(".") {
                out.append(.init(kind: "numbers", severity: "error",
                    summary: String(localized: "Impossible p-value: \(m[0])"), detail: String(localized: "A probability cannot exceed 1.")))
            } else if op == "=" && p == 0 {
                out.append(.init(kind: "numbers", severity: "warning",
                    summary: String(localized: "p reported as 0: \(m[0])"), detail: String(localized: "Report as p < .001 rather than p = 0.")))
            }
        }

        // Other impossible quantities.
        for m in ManuscriptChecks.matches(#"accuracy\s*(?:of|reached|=|:)?\s*(\d+(?:\.\d+)?)\s*\\?%"#, in: t, options: [.caseInsensitive]) {
            if m.count > 1, let v = Double(m[1]), v > 100 {
                out.append(.init(kind: "numbers", severity: "error",
                    summary: String(localized: "Accuracy > 100%: \(m[0])"), detail: String(localized: "Accuracy cannot exceed 100%.")))
            }
        }
        return out
    }
}

// MARK: - D. Open-science statement presence + RRID

public enum OpenScienceChecker {

    struct Signal { let name: String; let patterns: [String] }

    static let signals: [Signal] = [
        .init(name: String(localized: "data availability"), patterns: [#"data (are|is) available"#, #"availability statement"#,
            #"osf\.io"#, #"github\.com"#, #"zenodo"#, #"dryad"#, #"figshare"#, #"supplementary (data|material)"#]),
        .init(name: String(localized: "code availability"), patterns: [#"code (is|are) available"#, #"github\.com"#, #"source code"#,
            #"replication (package|code)"#]),
        .init(name: String(localized: "ethics / IRB approval"), patterns: [#"\bIRB\b"#, #"ethics (committee|approval|board)"#,
            #"institutional review board"#, #"informed consent"#, #"\bIACUC\b"#]),
        .init(name: String(localized: "funding statement"), patterns: [#"funded by"#, #"funding"#, #"\bgrant\b"#, #"supported by"#]),
        .init(name: String(localized: "conflict-of-interest statement"), patterns: [#"conflict(s)? of interest"#,
            #"competing interests"#, #"no conflicts"#, #"declare no"#]),
        .init(name: String(localized: "preregistration"), patterns: [#"prereg"#, #"pre-?registered"#, #"aspredicted"#,
            #"registration number"#, #"clinicaltrials\.gov"#]),
    ]

    public static func check(_ rawText: String) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []
        let text = ManuscriptChecks.sanitize(rawText)
        for s in signals {
            let present = s.patterns.contains { !ManuscriptChecks.matches($0, in: text, options: [.caseInsensitive]).isEmpty }
            if !present {
                out.append(.init(kind: "openscience", severity: "info",
                    summary: String(localized: "No \(s.name) detected"),
                    detail: String(localized: "Many venues require an explicit \(s.name); add one if applicable.")))
            }
        }
        // RRID format validation when present: a registry prefix, underscore, then an identifier.
        // The shape (prefix_id) matters more than the exact prefix, so accept any alphanumeric prefix
        // to avoid flagging legitimate registries (Addgene, RGD, ZFIN, FlyBase, …) as malformed.
        for m in ManuscriptChecks.matches(#"RRID:\s*(\S+)"#, in: text) where m.count > 1 {
            if ManuscriptChecks.matches(#"^[A-Za-z]+_[A-Za-z0-9.:-]+$"#, in: m[1]).isEmpty {
                out.append(.init(kind: "openscience", severity: "warning",
                    summary: String(localized: "Malformed RRID: \(m[0])"),
                    detail: String(localized: "Expected form RRID:AB_####, RRID:SCR_####, RRID:Addgene_####, etc.")))
            }
        }
        return out
    }
}

// MARK: - E. Text: repeated words, duplicate sentences, undefined acronyms

public enum TextChecker {

    // LaTeX commands whose brace arguments are identifiers (keys, labels, URLs, paths), NOT prose —
    // their contents must be removed before scanning for acronyms or repeated words. Public because
    // the app-side prose linter must strip exactly the same set (and keep `\emph{...}` prose).
    public static let nonProseCommands =
        "cite|citep|citet|citeauthor|citeyear|citeyearpar|parencite|textcite|autocite|footcite|"
        + "citealp|citealt|nocite|fullcite|smartcite|supercite|citenum|"
        + "ref|eqref|autoref|cref|Cref|labelcref|nameref|namecref|pageref|vref|vpageref|subref|crefrange|Crefrange|"
        + "label|gls|Gls|glspl|acs|acl|acf|ac|acrshort|acrlong|url|href|nameref|"
        + "input|include|includegraphics|bibliography|bibliographystyle|usepackage|documentclass|"
        + "newacronym|DeclareAcronym|acro"

    /// Acronyms the manuscript itself already defines — parenthetical form (`Necessary Condition
    /// Analysis (NCA)`) or a glossary/acronym package declaration (`\newacronym`,
    /// `\DeclareAcronym`, `\acro`). Public so the app-layer spelling dictionary can seed itself
    /// with exactly the jargon this checker already knows not to flag, rather than re-deriving
    /// the same regexes a second time.
    public static func definedAcronyms(in rawText: String) -> Set<String> {
        definedAcronyms(inSanitized: ManuscriptChecks.sanitize(rawText))
    }

    /// Same as `definedAcronyms(in:)` but skips re-sanitizing text a caller (namely
    /// `check(_:)` below) has already sanitized — see `proseStream(fromSanitized:)`.
    fileprivate static func definedAcronyms(inSanitized sanitized: String) -> Set<String> {
        var defined = Set(ManuscriptChecks.matches(#"\(([A-Z][A-Za-z]{1,5})\)"#, in: sanitized)
            .compactMap { $0.count > 1 ? $0[1].uppercased() : nil })
        for p in [#"\\newacronym\*?(?:\[[^\]]*\])?\{[^}]*\}\{([A-Za-z]{2,6})\}"#,
                  #"\\(?:DeclareAcronym|acro)\{([A-Za-z]{2,6})\}"#] {
            for m in ManuscriptChecks.matches(p, in: sanitized) where m.count > 1 { defined.insert(m[1].uppercased()) }
        }
        return defined
    }

    public static func check(_ rawText: String, language: DocumentLanguage = .english) -> [DeterministicFinding] {
        var out: [DeterministicFinding] = []
        // No spaces between words, so neither a repeated word nor an acronym is a thing to look for.
        if language.script == .cjk { return out }
        let sanitized = ManuscriptChecks.sanitize(rawText)
        // Definitions must be harvested BEFORE we strip command args (which deletes the acronym tokens).
        // Both calls share `sanitized` — computing it twice here (once per helper) used to mean
        // every `check()` ran the full sanitize regex pass twice over the whole manuscript.
        let defined = definedAcronyms(inSanitized: sanitized)
        let prose = ManuscriptChecks.proseStream(fromSanitized: sanitized)

        // Repeated consecutive words ("the the") — same-line only, so it never crosses a sentence
        // boundary (a word ending one sentence and starting the next is not a typo).
        var repeated = Set<String>()
        // English keeps the ASCII pattern; another Latin-script language reads any letters ("der der", "été été").
        let repeatedPattern = language.isEnglish ? #"\b([a-zA-Z]{2,})[ \t]+\1\b"# : #"\b(\p{L}{2,})[ \t]+\1\b"#
        for m in ManuscriptChecks.matches(repeatedPattern, in: prose, options: [.caseInsensitive]) {
            if m.count > 1, !["that", "had", "very"].contains(m[1].lowercased()) { repeated.insert(m[1].lowercased()) }
        }
        for w in repeated.sorted() {
            out.append(.init(kind: "text", severity: "warning",
                summary: String(localized: "Repeated word: “\(w) \(w)”"), detail: String(localized: "Likely a typo.")))
        }

        // Acronyms used but never defined (parenthetical or glossary-package form).
        let acronyms = Set(ManuscriptChecks.matches(#"\b([A-Z]{2,6})\b"#, in: prose).compactMap { $0.count > 1 ? $0[1] : nil })
        let common: Set<String> = ["AND", "THE", "FOR", "NCA", "OK", "USA", "UK", "EU", "AI", "ML",
                                    "II", "III", "IV", "VI", "VII", "PDF", "HTML", "JSON", "API", "URL"]
        let undefinedAcr = acronyms.subtracting(defined).subtracting(common).filter { $0.count >= 3 }
        if !undefinedAcr.isEmpty {
            let list = undefinedAcr.sorted().prefix(10).joined(separator: ", ")
            out.append(.init(kind: "text", severity: "info",
                summary: String(localized: "Acronyms used without a parenthetical definition: \(list)"),
                detail: String(localized: "Define each acronym at first use, e.g. ‘Necessary Condition Analysis (NCA)’.")))
        }
        return out
    }
}

// MARK: - F. Prose quality: wordy phrases, overused emphasis words, passive voice

/// Deterministic, regex-only prose-quality hints — no LLM. `severity: "info"` throughout, and
/// off by default at the app layer (`moderntex.checks.proseQuality`): unlike spelling/grammar,
/// these are style opinions, not errors, and the riskiest of the two (passive voice) is
/// legitimate, correct register in a methods section ("the sample was drawn from…"). Every
/// detector here is frequency- or blocklist-gated rather than flagging on first use, so a single
/// legitimate instance in an otherwise-normal document never produces a finding — the goal is to
/// catch prose that leans on a crutch throughout, not to nag about one word choice.
public enum ProseQualityChecker {

    /// Fixed, unambiguous wordy constructions with a strictly shorter equivalent — unlike weasel
    /// words below, these are flagged on every occurrence: there is no legitimate academic
    /// register where "due to the fact that" is the right choice over "because".
    static let wordyPhrases: [(phrase: String, suggestion: String)] = [
        ("in order to", "to"),
        ("due to the fact that", "because"),
        ("owing to the fact that", "because"),
        ("in spite of the fact that", "although"),
        ("at this point in time", "now"),
        ("in the event that", "if"),
        ("with regard to", "regarding"),
        ("for the purpose of", "to"),
        ("on a regular basis", "regularly"),
        ("a large number of", "many"),
        ("a small number of", "few"),
        ("in the majority of cases", "usually"),
    ]

    /// Emphasis words that read as filler when overused; a single instance is normal prose.
    static let weaselWords = ["very", "clearly", "obviously", "significantly", "arguably", "basically"]

    /// Common regular-verb passive construction: an auxiliary followed by a past participle.
    /// Deliberately simple (per spec: "a regex for common constructions", not a parser) — it
    /// will also match some non-passive false positives (e.g. "is indeed"); acceptable because
    /// this detector only ever produces an AGGREGATE finding gated by density (see below), never
    /// a per-instance one, so a handful of false matches barely move the ratio.
    private static let passivePattern = #"\b(?:is|are|was|were|been|being)\s+\w+ed\b"#

    /// English only: the phrase lists, emphasis words and the passive pattern are English. For any other
    /// document language the result is empty (`language` is read from the preamble when the caller has it).
    public static func check(_ prose: String, language: DocumentLanguage = .english) -> [DeterministicFinding] {
        guard language.isEnglish else { return [] }
        var out: [DeterministicFinding] = []

        for (phrase, suggestion) in wordyPhrases {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: phrase) + #"\b"#
            let count = ManuscriptChecks.matches(pattern, in: prose, options: [.caseInsensitive]).count
            guard count > 0 else { continue }
            out.append(.init(kind: "prose", severity: "info",
                summary: count > 1 ? String(localized: "Wordy phrase: “\(phrase)” → “\(suggestion)” (\(count)×)")
                    : String(localized: "Wordy phrase: “\(phrase)” → “\(suggestion)”"),
                detail: String(localized: "A more direct phrasing reads better and rarely loses meaning.")))
        }

        let wordCount = max(prose.split { $0.isWhitespace }.count, 1)
        for word in weaselWords {
            let count = ManuscriptChecks.matches(#"\b"# + word + #"\b"#, in: prose, options: [.caseInsensitive]).count
            // Gated on both a raw floor (never fires for one incidental use) and a per-1000-words
            // rate, so the same raw count reads differently in a two-page note vs. a full paper.
            let perThousand = Double(count) / Double(wordCount) * 1000
            guard count >= 3, perThousand >= 3 else { continue }
            out.append(.init(kind: "prose", severity: "info",
                summary: String(localized: "Frequent use of “\(word)” (\(count)×)"),
                detail: String(localized: "Appears more often than typical academic prose; consider trimming some instances for emphasis to land.")))
        }

        // Passive voice: ONE aggregate finding, never per-sentence — see the doc comment above.
        // Threshold is deliberately high and requires a real sample size, because correct
        // academic register (especially methods sections) is often 40-50% passive on its own.
        let sentenceCount = max(ManuscriptChecks.matches(#"[.!?]+\s"#, in: prose).count, 1)
        let passiveCount = ManuscriptChecks.matches(passivePattern, in: prose, options: [.caseInsensitive]).count
        let passiveRatio = Double(passiveCount) / Double(sentenceCount)
        if sentenceCount >= 8, passiveRatio >= 0.65 {
            out.append(.init(kind: "prose", severity: "info",
                summary: String(localized: "Passive voice is heavily used (roughly \(Int((passiveRatio * 100).rounded()))% of sentences)"),
                detail: String(localized: "Passive voice is normal in a methods section — this only flags unusually dense, sustained use across the document.")))
        }

        return out
    }
}
