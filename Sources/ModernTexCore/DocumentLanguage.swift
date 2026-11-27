import Foundation

/// The language a LaTeX document is written in, read from its preamble. Used to switch off checks that only
/// make sense for English prose (weasel words, passive voice, repeated-word and acronym checks) and to pick
/// CJK-aware counting.
///
/// A parse only; nothing is run. The rule, in order:
/// 1. `\setmainlanguage{x}` (polyglossia) or the main babel language (`main=x`, else the last language option)
///    names the language. English dialects count as English.
/// 2. Otherwise a CJK package or class (ctex, ctexart..., xeCJK, luatexja, CJKutf8, jsarticle, jlreq, ...) says the
///    document is CJK.
/// 3. Otherwise English: a preamble that says nothing is treated as English, as before.
public struct DocumentLanguage: Equatable, Sendable {
    public enum Script: Equatable, Sendable { case latin, cjk }

    /// The language name as the document spells it (`ngerman`, `japanese`), or `english` when nothing was found.
    public let name: String
    public let isEnglish: Bool
    /// `cjk` for Chinese, Japanese and Korean documents: no spaces between words.
    public let script: Script
    /// What the author wrote that decided it (`babel option ngerman`), for the notice in the UI.
    public let evidence: String?

    public static let english = DocumentLanguage(name: "english", isEnglish: true, script: .latin, evidence: nil)

    static let englishNames: Set<String> = [
        "english", "american", "usenglish", "british", "ukenglish", "canadian", "australian", "newzealand",
        "en", "en-us", "en-gb", "en-au", "en-ca", "en-nz", "american-english", "british-english",
    ]
    static let cjkNames: Set<String> = [
        "japanese", "chinese", "chinese-simplified", "chinese-traditional", "chinese-hans", "chinese-hant",
        "korean", "ja", "zh", "ko", "schinese", "tchinese",
    ]
    static let cjkPackages: Set<String> = [
        "ctex", "xecjk", "luatexja", "luatexja-fontspec", "luatexja-preset", "cjk", "cjkutf8", "xetexko",
        "zhspacing", "zhnumber", "ctexsize",
    ]
    static let cjkClasses: Set<String> = [
        "ctexart", "ctexrep", "ctexbook", "ctexbeamer", "jsarticle", "jsbook", "jsreport", "ujarticle", "ujbook",
        "ujreport", "jlreq", "ltjsarticle", "ltjsbook", "ltjsreport", "ltjarticle", "ltjbook", "ltjreport",
        "bxjsarticle", "bxjsbook", "bxjsreport", "bxjsarticle", "jarticle", "jbook", "jreport", "tarticle",
    ]

    /// What the UI says when the English-only style checks are off for this document; nil for English.
    public var styleChecksNotice: String? {
        guard !isEnglish else { return nil }
        let what = evidence ?? name
        return String(localized: "This document is not in English (\(what)). The style checks that only suit English (weak words, passive voice, long sentences, wordy phrases) are off.")
    }

    private static let babelPattern = try! NSRegularExpression(
        pattern: #"\\usepackage\s*\[([^\]]*)\]\s*\{\s*babel\s*\}"#)
    private static let mainLanguagePattern = try! NSRegularExpression(
        pattern: #"\\setmainlanguage\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    private static let classPattern = try! NSRegularExpression(
        pattern: #"\\documentclass\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    private static let packagePattern = try! NSRegularExpression(
        pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)

    /// The language of a document's text, from its preamble (everything before `\begin{document}`).
    public static func detect(in text: String) -> DocumentLanguage {
        let pre = PreambleEngineHint.preamble(of: text)
        let ns = pre as NSString
        let all = NSRange(location: 0, length: ns.length)

        func make(_ raw: String, _ evidence: String) -> DocumentLanguage {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if englishNames.contains(name) {
                return DocumentLanguage(name: name, isEnglish: true, script: .latin, evidence: evidence)
            }
            return DocumentLanguage(name: name, isEnglish: false, script: cjkNames.contains(name) ? .cjk : .latin,
                                    evidence: evidence)
        }

        if let m = mainLanguagePattern.firstMatch(in: pre, range: all), m.numberOfRanges > 1 {
            let name = ns.substring(with: m.range(at: 1))
            if !name.isEmpty { return make(name, "\\setmainlanguage{\(name.trimmingCharacters(in: .whitespaces))}") }
        }
        if let m = babelPattern.firstMatch(in: pre, range: all), m.numberOfRanges > 1 {
            let options = ns.substring(with: m.range(at: 1)).split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if let main = options.first(where: { $0.lowercased().hasPrefix("main=") }) {
                return make(String(main.dropFirst(5)), "babel option \(main)")
            }
            // Options that are not language names (`shorthands=off`, `provide=*`) contain "=".
            if let last = options.last(where: { !$0.contains("=") }) {
                return make(last, "babel option \(last)")
            }
        }

        if let m = classPattern.firstMatch(in: pre, range: all), m.numberOfRanges > 1 {
            let cls = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if cjkClasses.contains(cls.lowercased()) {
                return DocumentLanguage(name: "cjk", isEnglish: false, script: .cjk, evidence: "document class \(cls)")
            }
        }
        for m in packagePattern.matches(in: pre, range: all) where m.numberOfRanges > 1 {
            for raw in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if cjkPackages.contains(name.lowercased()) {
                    return DocumentLanguage(name: "cjk", isEnglish: false, script: .cjk, evidence: "package \(name)")
                }
            }
        }
        return .english
    }
}
