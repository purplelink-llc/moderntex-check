import Foundation

/// The fix steps in ModernTexCore were written for the editor's own panels ("run Compile (Full)",
/// "open Raw Log", "the Install button on this diagnostic"). An agent calling this server has none
/// of those, so the wording is rewritten here into steps that work with any TeX setup. Core stays
/// as it is: the app keeps its wording, and this file owns the translation.
public enum Neutralizer {

    /// Terms that must never reach a tool result: they name app UI the reader does not have.
    public static let bannedTerms = [
        "Compile Profile", "Compile (Full)", "Tools ▸", "button", "Raw Log", "ModernTex",
        "this diagnostic", "chip", "Full build",
    ]

    public struct Result: Equatable, Sendable {
        public let text: String
        /// True when the original step leaned on an editor feature (one-click package install),
        /// so the caller may add a single line saying ModernTex does it.
        public let editorHelps: Bool
    }

    // Order matters: the specific sentences first, then the general terms they contain.
    private static let regexRewrites: [(NSRegularExpression, String)] = [
        (#"Use the Install (\S+) button on this diagnostic to fetch it automatically via tlmgr, or open Tools ▸ Manage TeX Packages and search for it there\."#,
         "Install it with tlmgr: in Terminal, tlmgr search --global --file $1 names the package, then sudo tlmgr install <package>. TeX Live Utility does the same in a window."),
        (#"Use the Install button on this diagnostic to fetch it with tlmgr"#,
         "Install the package that provides it with tlmgr or TeX Live Utility"),
        (#"open Tools ▸ Manage TeX Packages and search for it, or use TeX Live Utility"#,
         "use TeX Live Utility or tlmgr"),
        (#"Run a Full build again: ModernTex adds latexmk's -g option so (\S+) runs once more and its real error is shown here\."#,
         "Run latexmk again with its -g option so $1 runs once more and shows its real error."),
        (#"ModernTex builds the PDF directly, and a PDF engine chooses its own driver"#,
         "pdfLaTeX, XeLaTeX and LuaLaTeX build the PDF directly and choose their own driver"),
        (#"but ModernTex builds a PDF directly"#, "but a PDF engine builds the PDF directly"),
        (#"Compile again \(Compile \(Full\) if"#, "Compile again (with latexmk if"),
        (#"a fast compile only runs the LaTeX engine, not"#, "a single LaTeX run skips"),
        (#"\(Compile Profile, or a"#, "(in your editor's build settings, or a"),
        (#"in Compile Profile"#, "in your editor's build settings"),
        (#"Compile \(Full\)"#, "latexmk"),
        (#"[Oo]pen Raw Log and read"#, "Read"),
        (#"open Raw Log and look for"#, "look in the log for"),
        (#"([Cc])heck the Raw Log tab for"#, "$1heck the log for"),
        (#"the Raw Log tab"#, "the log"),
        (#"Raw Log"#, "log"),
        (#"Run a Full build"#, "Run a full build with latexmk"),
        (#"Full build"#, "full build"),
        (#"\bLine 0 "#, "The document "),
        (#"\bline 0 of "#, "the line in "),
        (#"\bon line 0\b"#, "in the document"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    public static func rewrite(_ text: String) -> Result {
        let editorHelps = text.contains("Install") && text.contains("button")
        var out = text
        for (re, template) in regexRewrites {
            out = re.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: (out as NSString).length),
                                              withTemplate: template)
        }
        // Anything the table missed: drop the sentence rather than send app UI to the reader.
        if bannedTerms.contains(where: out.contains) {
            let sentences = out.components(separatedBy: ". ")
            let kept = sentences.filter { s in !bannedTerms.contains(where: s.contains) }
            out = kept.joined(separator: ". ")
            if !out.isEmpty, !out.hasSuffix("."), text.hasSuffix(".") { out += "." }
        }
        return Result(text: out, editorHelps: editorHelps)
    }
}
