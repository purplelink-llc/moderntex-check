import Foundation

/// The TeX engine a project's preamble needs, read from what it loads, for a project that names
/// no engine itself (no `% !TEX program` line, no engine-setting latexmkrc, no saved profile).
///
/// Before this, such a project always got pdfLaTeX. The University of Florida thesis template
/// starts with `\DocumentMetadata{... tagging=on}` and says only in a comment that it needs
/// LuaLaTeX; ModernTex built it with pdfTeX, which produced a PDF without the tagging UF requires
/// and gave no hint why. A fontspec preamble fared worse: pdfTeX stops with "requires either XeTeX
/// or LuaTeX".
///
/// The choice:
/// - XeLaTeX when the preamble loads a XeTeX-only package (xeCJK, bidi, xltxtra, ...) or sets an
///   RTL language through polyglossia, whose right-to-left support comes from the XeTeX-only
///   `bidi` package.
/// - LuaLaTeX when it loads a LuaTeX-only package or uses `\directlua`, starts with
///   `\DocumentMetadata` (the LaTeX team's tagged-PDF work targets LuaLaTeX; pdfTeX cannot tag
///   maths), or loads fontspec, unicode-math or polyglossia. Those run under both Unicode engines,
///   and LuaLaTeX is the one the LaTeX team now recommends.
/// - Nothing (keep the default) when the document branches on the engine itself (`\ifxetex`,
///   `\iftutex`, `\ifPDFTeX`, ...): it was written to build under pdfLaTeX too.
///
/// A local `.cls` named by `\documentclass` and local `.sty` files loaded by the root are read as
/// well, since university classes often load fontspec themselves. All of this is a parse; nothing
/// in the project is run.
public struct PreambleEngineHint: Equatable {
    public let engine: CompileProfile.Engine
    /// Plain sentence naming the evidence, for the engine picker: "exampleMasterFile.tex starts
    /// with \DocumentMetadata ...".
    public let reason: String

    public init(engine: CompileProfile.Engine, reason: String) {
        self.engine = engine
        self.reason = reason
    }

    static let xetexOnlyPackages: Set<String> = [
        "xecjk", "xltxtra", "xunicode", "bidi", "xepersian", "zhspacing", "xetexko", "xeindex",
        "xesearch", "xgreek", "xevlna",
    ]
    static let luatexOnlyPackages: Set<String> = [
        "luacode", "luatexbase", "luaotfload", "luamplib", "luacolor", "lua-ul", "luatexja",
        "luatexja-fontspec", "luamml", "lua-visual-debug", "luatextra", "luainputenc", "selnolig",
        "luabidi", "lua-widow-control",
    ]
    /// Classes written for upLaTeX (Japanese): jsclasses (with the `uplatex` option) and the ujclasses.
    static let uplatexClasses: Set<String> = ["jsarticle", "jsbook", "jsreport", "ujarticle", "ujbook", "ujreport"]
    /// ctex classes: Chinese typesetting, run under XeLaTeX with the Mac fonts.
    static let ctexClasses: Set<String> = ["ctexart", "ctexrep", "ctexbook", "ctexbeamer"]
    static let unicodeEnginePackages: Set<String> = ["fontspec", "unicode-math", "polyglossia"]
    static let rtlLanguages: Set<String> = [
        "arabic", "hebrew", "farsi", "persian", "urdu", "syriac", "sindhi", "uyghur", "divehi",
    ]

    private static let packagePattern = try! NSRegularExpression(
        pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    private static let classPattern = try! NSRegularExpression(
        pattern: #"\\documentclass\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    private static let languagePattern = try! NSRegularExpression(
        pattern: #"\\set(?:main|other)languages?\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)
    /// Conditionals a document uses to build under several engines.
    private static let engineConditional = try! NSRegularExpression(
        pattern: #"\\if(?:xetex|XeTeX|luatex|LuaTeX|PDFTeX|pdftex|tutex|xetexorluatex)(?![A-Za-z])|\\sys_if_engine_|\\ifdefined\s*\\(?:directlua|XeTeXrevision)"#)

    /// What one file's text says. Internal, for tests.
    struct Evidence: Equatable {
        var xetexOnly: [String] = []
        var luatexOnly: [String] = []
        var unicode: [String] = []
        var rtlLanguage: String?
        var documentMetadata = false
        var branchesOnEngine = false
        var documentClass: String?
        var packages: [String] = []
    }

    /// The text with comments removed, cut at `\begin{document}`.
    static func preamble(of text: String) -> String {
        var out = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let code = stripComment(line)
            if let r = code.range(of: "\\begin{document}") {
                out += code[..<r.lowerBound]
                break
            }
            out += code
            out += "\n"
        }
        return out
    }

    /// Drops everything from the first `%` that is not escaped as `\%`.
    static func stripComment(_ line: Substring) -> String {
        var result = ""
        var backslashes = 0
        for ch in line {
            if ch == "%" && backslashes % 2 == 0 { break }
            backslashes = ch == "\\" ? backslashes + 1 : 0
            result.append(ch)
        }
        return result
    }

    static func evidence(in text: String) -> Evidence {
        let pre = preamble(of: text)
        let ns = pre as NSString
        let all = NSRange(location: 0, length: ns.length)
        var e = Evidence()
        for m in packagePattern.matches(in: pre, range: all) where m.numberOfRanges > 1 {
            for raw in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                e.packages.append(name)
                let lower = name.lowercased()
                if xetexOnlyPackages.contains(lower) { e.xetexOnly.append(name) }
                if luatexOnlyPackages.contains(lower) { e.luatexOnly.append(name) }
                if unicodeEnginePackages.contains(lower) { e.unicode.append(name) }
            }
        }
        if pre.contains("\\directlua") { e.luatexOnly.append("\\directlua") }
        if let m = classPattern.firstMatch(in: pre, range: all), m.numberOfRanges > 1 {
            e.documentClass = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for m in languagePattern.matches(in: pre, range: all) where m.numberOfRanges > 1 {
            for raw in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                let lang = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if rtlLanguages.contains(lang) { e.rtlLanguage = e.rtlLanguage ?? lang }
            }
        }
        e.documentMetadata = pre.range(of: #"\\DocumentMetadata\s*\{"#, options: .regularExpression) != nil
        e.branchesOnEngine = engineConditional.firstMatch(in: pre, range: all) != nil
        return e
    }

    /// The engine for a root file's text plus the texts of the local class and style files it
    /// loads (`supporting`, by file name). Pure, for tests.
    public static func detect(rootName: String, rootText: String,
                              supporting: [(name: String, text: String)] = []) -> PreambleEngineHint? {
        let root = evidence(in: rootText)
        let files = [(name: rootName, e: root)] + supporting.map { (name: $0.name, e: evidence(in: $0.text)) }

        let xe = files.first { !$0.e.xetexOnly.isEmpty }
        let lua = files.first { !$0.e.luatexOnly.isEmpty }
        switch (xe, lua) {
        case let (xe?, nil):
            return PreambleEngineHint(engine: .xelatex,
                                      reason: "\(xe.name) loads \(xe.e.xetexOnly[0]), which runs only under XeLaTeX.")
        case let (nil, lua?):
            let what = lua.e.luatexOnly[0]
            return PreambleEngineHint(engine: .lualatex,
                                      reason: "\(lua.name) \(what.hasPrefix("\\") ? "uses" : "loads") \(what), which runs only under LuaLaTeX.")
        case (.some, .some):
            return nil   // contradictory: leave the choice to the author
        case (nil, nil):
            break
        }

        if let cls = root.documentClass?.lowercased() {
            if uplatexClasses.contains(cls) {
                return PreambleEngineHint(engine: .uplatex,
                                          reason: "\(rootName) uses the Japanese class \(cls), which is built for upLaTeX (uplatex and dvipdfmx). Give it the uplatex class option.")
            }
            if ctexClasses.contains(cls) {
                return PreambleEngineHint(engine: .xelatex,
                                          reason: "\(rootName) uses the Chinese class \(cls), which ModernTex builds with XeLaTeX and the system fonts.")
            }
        }
        if !files.contains(where: { $0.e.branchesOnEngine }),
           let ctex = files.first(where: { $0.e.packages.contains { $0.lowercased() == "ctex" } }) {
            return PreambleEngineHint(engine: .xelatex,
                                      reason: "\(ctex.name) loads ctex (Chinese), which ModernTex builds with XeLaTeX and the system fonts.")
        }
        if root.documentMetadata {
            return PreambleEngineHint(engine: .lualatex,
                                      reason: "\(rootName) starts with \\DocumentMetadata (a tagged PDF), and full tagging needs LuaLaTeX.")
        }
        // Unicode-font packages run under both XeLaTeX and LuaLaTeX. A document that tests the
        // engine was written to build under pdfLaTeX as well, so it keeps the default.
        guard !files.contains(where: { $0.e.branchesOnEngine }),
              let uni = files.first(where: { !$0.e.unicode.isEmpty }) else { return nil }
        let usesPolyglossia = files.contains { $0.e.unicode.contains { $0.lowercased() == "polyglossia" } }
        if usesPolyglossia, let rtl = files.lazy.compactMap({ $0.e.rtlLanguage }).first {
            return PreambleEngineHint(engine: .xelatex,
                                      reason: "The document sets \(rtl) through polyglossia, whose right-to-left support needs XeLaTeX.")
        }
        return PreambleEngineHint(engine: .lualatex,
                                  reason: "\(uni.name) loads \(uni.e.unicode[0]), which needs LuaLaTeX or XeLaTeX.")
    }

    /// Reads the root file and the local `.cls`/`.sty` files it names (beside the root only,
    /// 512 KB at most each), then calls `detect`.
    public static func detect(rootTexURL: URL) -> PreambleEngineHint? {
        guard let rootText = readSmall(rootTexURL) else { return nil }
        let dir = rootTexURL.deletingLastPathComponent()
        let e = evidence(in: rootText)
        var names: [String] = []
        if let cls = e.documentClass { names.append(cls + ".cls") }
        names += e.packages.map { $0 + ".sty" }
        var supporting: [(name: String, text: String)] = []
        for name in names.prefix(40) where !name.contains("/") {
            if let text = readSmall(dir.appendingPathComponent(name)) { supporting.append((name, text)) }
        }
        return detect(rootName: rootTexURL.lastPathComponent, rootText: rootText, supporting: supporting)
    }

    private static func readSmall(_ url: URL) -> String? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= 512_000 else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8))
            ?? (try? String(contentsOf: url, encoding: .isoLatin1))
    }
}
