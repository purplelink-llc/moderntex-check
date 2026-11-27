import Foundation

public struct RTLAdvice: Equatable, Sendable, Identifiable {
    public enum Action: Equatable, Sendable { case switchToXeLaTeX, addRTLSetup }
    public let id: String
    public let message: String
    public let actions: [Action]
    public let isInformational: Bool
}

/// Non-blocking build guidance for documents that contain right-to-left text.
public enum RTLDiagnostics {

    /// The engine a fast build will use: the profile's fast engine when the main engine is latexmk
    /// (which takes its engine from the magic comment or the default), else the main engine.
    public static func effectiveEngine(_ profile: CompileProfile) -> CompileProfile.Engine {
        profile.engine == .latexmk ? profile.fastEngine : profile.engine
    }

    /// Package names loaded by `\usepackage` / `\RequirePackage` in `preamble`, comments ignored.
    public static func loadedPackages(in preamble: String) -> Set<String> {
        let stripped = stripComments(preamble)
        guard let re = try? NSRegularExpression(
            pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#) else { return [] }
        let ns = stripped as NSString
        var out = Set<String>()
        for m in re.matches(in: stripped, range: NSRange(location: 0, length: ns.length)) {
            for name in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                out.insert(name.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return out
    }

    /// Text before `\begin{document}` (bounded), for package detection.
    public static func preamble(of source: String, limit: Int = 100_000) -> String {
        let head = String(source.prefix(limit))
        if let r = head.range(of: "\\begin{document}") { return String(head[..<r.lowerBound]) }
        return head
    }

    static func stripComments(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            var escaped = false
            for idx in line.indices {
                let c = line[idx]
                if escaped { escaped = false; continue }
                if c == "\\" { escaped = true; continue }
                if c == "%" { return line[..<idx] }
            }
            return line
        }.joined(separator: "\n")
    }

    public static func advice(sourceText: String, engine: CompileProfile.Engine, preamble: String) -> [RTLAdvice] {
        guard RTLScript.containsRTLLettersOutsideComments(sourceText) else { return [] }
        if engine == .pdflatex || engine == .latexmk {
            return [RTLAdvice(id: "rtl-needs-unicode-engine",
                              message: String(localized: "This document contains right-to-left text. pdfLaTeX cannot typeset it. Use XeLaTeX or LuaLaTeX."),
                              actions: [.switchToXeLaTeX, .addRTLSetup], isInformational: false)]
        }
        let pkgs = loadedPackages(in: preamble)
        let hasLanguage = pkgs.contains("polyglossia") || pkgs.contains("babel") || pkgs.contains("bidi")
        var out: [RTLAdvice] = []
        if !hasLanguage {
            out.append(RTLAdvice(id: "rtl-no-language-package",
                                 message: String(localized: "This document has right-to-left text but loads no language package (polyglossia, babel or bidi)."),
                                 actions: [.addRTLSetup], isInformational: false))
        }
        if !(pkgs.contains("fontspec") || pkgs.contains("polyglossia") || pkgs.contains("babel")) {
            out.append(RTLAdvice(id: "rtl-no-fontspec",
                                 message: String(localized: "Choose a font that has the script you are writing in (fontspec, or \\babelfont with babel)."),
                                 actions: [.addRTLSetup], isInformational: false))
        }
        if engine == .lualatex, pkgs.contains("polyglossia"), !pkgs.contains("bidi") {
            out.append(RTLAdvice(id: "rtl-polyglossia-luatex",
                                 message: String(localized: "polyglossia with LuaLaTeX: check the polyglossia manual for bidirectional support; babel is the more current route for LuaLaTeX."),
                                 actions: [], isInformational: true))
        }
        return out
    }

    /// True if `codePoint` (the number in `U+05D0`) is a strong RTL character.
    public static func isRTLCodePoint(_ codePoint: UInt32) -> Bool {
        Unicode.Scalar(codePoint).map(RTLScript.isStrongRTL) ?? false
    }
}

/// Inserts or replaces the `% !TEX program = ...` magic comment that
/// `CompileProfileService.engineFromMagicComment` reads (first 20 lines only).
public enum RTLMagicComment {
    public static func settingEngine(_ engine: CompileProfile.Engine, in text: String) -> String {
        let program = engine.rawValue
        let newLine = "% !TEX program = \(program)"
        var lines = text.components(separatedBy: "\n")
        let pattern = #"^\s*%\s*!\s*TEX\s+(?:TS-)?program\s*="#
        for i in 0..<min(20, lines.count)
        where lines[i].range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            lines[i] = newLine
            return lines.joined(separator: "\n")
        }
        // A `%&format` line must stay first for TeX to read it.
        let at = (lines.first?.hasPrefix("%&") ?? false) ? 1 : 0
        lines.insert(newLine, at: at)
        return lines.joined(separator: "\n")
    }
}
