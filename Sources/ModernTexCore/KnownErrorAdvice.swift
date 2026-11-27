import Foundation

/// Exact, deterministic "what to do" steps for the LaTeX errors researchers hit most. Asked
/// before any model: an on-device model was seen answering "File not found" with its own
/// instructions' example, and then with the window's lines echoed back. For these classes
/// the right steps are known, name the line, and never depend on a model's mood.
public enum KnownErrorAdvice {

    /// One browsable entry for `ErrorReferenceView` — a short, human name for the error class,
    /// a one-line description of what it means, and the same fix steps `steps(message:...)`
    /// would return for a matching diagnostic. `sampleMessage` is fed back through `steps`
    /// (with a representative line/file/lineText) so the reference view and the reactive
    /// compile-time path can never drift apart: one table, two presentations.
    public struct Entry: Identifiable {
        public let id: String
        public let title: String
        public let summary: String
        public let sampleMessage: String
        public let sampleLineText: String?

        public var fixSteps: [String] {
            KnownErrorAdvice.steps(message: sampleMessage, line: 42, fileName: "main.tex", lineText: sampleLineText) ?? []
        }
    }

    /// Every known error/warning class, for a browsable "thesaurus" independent of any compile.
    public static let entries: [Entry] = [
        Entry(id: "missing-image", title: "Figure file not found",
              summary: "\\includegraphics names a file that isn't in the project.",
              sampleMessage: "LaTeX Error: File `figure1' not found.",
              sampleLineText: "\\includegraphics[width=0.8\\linewidth]{figure1}"),
        Entry(id: "missing-tex", title: "\\input or \\include file not found",
              summary: "A chapter or sub-file the document brings in doesn't exist at that path.",
              sampleMessage: "LaTeX Error: File `chapters/intro.tex' not found.",
              sampleLineText: "\\include{chapters/intro}"),
        Entry(id: "missing-bib", title: "Bibliography file not found",
              summary: "\\bibliography or \\addbibresource names a .bib file that isn't there.",
              sampleMessage: "Package biblatex Error: File 'refs.bib' not found.",
              sampleLineText: "\\addbibresource{refs.bib}"),
        Entry(id: "missing-package-file", title: "Package (.sty/.cls) not installed",
              summary: "A \\usepackage or \\documentclass names a package TeX Live doesn't have yet.",
              sampleMessage: "LaTeX Error: File `caption.sty' not found.",
              sampleLineText: "\\usepackage{caption}"),
        Entry(id: "bibtex-no-citation", title: "bibtex: I found no \\citation commands",
              summary: "bibtex ran but the .aux file has no citations for it to look up — often a biblatex/bibtex mismatch.",
              sampleMessage: "bibtex: I found no \\citation commands---while reading file main.aux",
              sampleLineText: nil),
        Entry(id: "bibtex-no-bibdata", title: "bibtex: I found no \\bibdata command",
              summary: "The document has no \\bibliography{…} command for bibtex to read.",
              sampleMessage: "bibtex: I found no \\bibdata command---while reading file main.aux",
              sampleLineText: nil),
        Entry(id: "bibtex-no-bibstyle", title: "bibtex: I found no \\bibstyle command",
              summary: "The document has no \\bibliographystyle{…} command telling bibtex how to format entries.",
              sampleMessage: "bibtex: I found no \\bibstyle command---while reading file main.aux",
              sampleLineText: nil),
        Entry(id: "empty-bibliography", title: "Empty bibliography",
              summary: "biblatex/biber found the .bib file but printed no entries.",
              sampleMessage: "LaTeX Warning: Empty bibliography on input line 42.",
              sampleLineText: nil),
        Entry(id: "biblatex-rerun", title: "biblatex: please rerun",
              summary: "biblatex/biber needs another compile pass to pick up recent citation changes.",
              sampleMessage: "Package biblatex Warning: Please rerun LaTeX.",
              sampleLineText: nil),
        Entry(id: "biblatex-error", title: "Package biblatex Error",
              summary: "biblatex rejected an option or a .bib entry it couldn't parse.",
              sampleMessage: "Package biblatex Error: Invalid or unknown option 'style=custom' in \\usepackage.",
              sampleLineText: "\\usepackage[style=custom]{biblatex}"),
        Entry(id: "biblatex-style-missing", title: "biblatex style not installed",
              summary: "style= names a bibliography style (such as sbl) that no installed package provides.",
              sampleMessage: "Package biblatex Error: Style 'sbl' not found.",
              sampleLineText: "\\usepackage[style=sbl]{biblatex}"),
        Entry(id: "dvi-driver-option", title: "Wrong DVI mode driver option (dvips)",
              summary: "A latex + dvips option such as [dvips] reached hyperref, but ModernTex builds a PDF directly.",
              sampleMessage: "Package hyperref Error: Wrong DVI mode driver option `dvips',",
              sampleLineText: "\\documentclass[dvips,t]{beamer}"),
        Entry(id: "babel-error", title: "Package babel Error",
              summary: "babel's language option is missing, misspelled, or clashes with another package.",
              sampleMessage: "Package babel Error: Unknown option `englsh'. Either you misspelled it",
              sampleLineText: "\\usepackage[englsh]{babel}"),
        Entry(id: "inputenc-error", title: "Package inputenc Error / Unicode character not set up",
              summary: "A typed character has no glyph pdfLaTeX's 8-bit engine can find.",
              sampleMessage: "Package inputenc Error: Unicode character é (U+00E9) not set up for use with LaTeX.",
              sampleLineText: "Caf\u{e9} society"),
        Entry(id: "undefined-control-sequence", title: "Undefined control sequence",
              summary: "A command is misspelled, or comes from a package that isn't loaded yet.",
              sampleMessage: "Undefined control sequence. l.40 The \\textbg",
              sampleLineText: "The \\textbg{key} question."),
        Entry(id: "undefined-control-sequence-package", title: "Undefined control sequence (needs a package)",
              summary: "The command is a real LaTeX command, just from a package that isn't \\usepackage'd.",
              sampleMessage: "Undefined control sequence.",
              sampleLineText: "\\toprule"),
        Entry(id: "missing-dollar", title: "Missing $ inserted",
              summary: "Math-only markup (_, ^, \\alpha, …) was used outside $…$.",
              sampleMessage: "Missing $ inserted.",
              sampleLineText: nil),
        Entry(id: "undefined-environment", title: "Environment undefined",
              summary: "\\begin{…} names an environment LaTeX doesn't know — usually a missing package or a typo.",
              sampleMessage: "LaTeX Error: Environment align undefined.",
              sampleLineText: nil),
        Entry(id: "mismatched-begin-end", title: "Mismatched \\begin/\\end",
              summary: "An \\end{…} closes a different environment than the one still open.",
              sampleMessage: "LaTeX Error: \\begin{itemize} on input line 12 ended by \\end{enumerate}.",
              sampleLineText: nil),
        Entry(id: "brace-balance", title: "Unbalanced braces",
              summary: "Missing } inserted, Extra }, Too many }'s, or a runaway argument.",
              sampleMessage: "Missing } inserted.",
              sampleLineText: nil),
        Entry(id: "missing-begin-document", title: "Missing \\begin{document}",
              summary: "Printable text (or a stray character) appears before \\begin{document}.",
              sampleMessage: "LaTeX Error: Missing \\begin{document}.",
              sampleLineText: nil),
        Entry(id: "preamble-only", title: "Can be used only in preamble",
              summary: "A \\usepackage or \\documentclass line appears after \\begin{document}.",
              sampleMessage: "LaTeX Error: Can be used only in preamble.",
              sampleLineText: nil),
        Entry(id: "option-clash", title: "Option clash for package",
              summary: "The same package is loaded twice with different options.",
              sampleMessage: "LaTeX Error: Option clash for package hyperref.",
              sampleLineText: nil),
        Entry(id: "paragraph-ended", title: "Paragraph ended before … was complete",
              summary: "A command's argument has a blank line inside it, which LaTeX reads as \\par.",
              sampleMessage: "Paragraph ended before \\caption was complete.",
              sampleLineText: nil),
        Entry(id: "illegal-unit", title: "Illegal unit of measure",
              summary: "A length is missing its unit (cm, pt, \\textwidth, …).",
              sampleMessage: "Illegal unit of measure (pt inserted).",
              sampleLineText: nil),
        Entry(id: "lonely-item", title: "Lonely \\item",
              summary: "\\item appears outside a list environment.",
              sampleMessage: "LaTeX Error: Lonely \\item--perhaps a missing list environment.",
              sampleLineText: nil),
        Entry(id: "missing-item", title: "Something's wrong--perhaps a missing \\item",
              summary: "A list has content before its first \\item, or has no items at all.",
              sampleMessage: "Something's wrong--perhaps a missing \\item.",
              sampleLineText: nil),
        Entry(id: "no-line-to-end", title: "There's no line here to end",
              summary: "\\\\ or \\newline appears with no paragraph text before it yet.",
              sampleMessage: "LaTeX Error: There's no line here to end.",
              sampleLineText: nil),
        Entry(id: "citation-undefined", title: "Citation … on page N undefined",
              summary: "A \\cite key isn't in the bibliography LaTeX resolved for this compile.",
              sampleMessage: "LaTeX Warning: Citation `smith2020' on page 3 undefined on input line 45.",
              sampleLineText: nil),
        Entry(id: "reference-undefined", title: "Reference … on page N undefined",
              summary: "A \\ref/\\pageref/\\eqref target has no matching \\label yet.",
              sampleMessage: "LaTeX Warning: Reference `fig:results' on page 3 undefined on input line 45.",
              sampleLineText: nil),
        Entry(id: "rerun-needed", title: "Rerun to get cross-references / citations right",
              summary: "Labels or citations changed since the last pass and need one more compile.",
              sampleMessage: "LaTeX Warning: Label(s) may have changed. Rerun to get cross-references right.",
              sampleLineText: nil),
        Entry(id: "font-tfm-not-found", title: "Font not loadable: Metric (TFM) file not found",
              summary: "TeX can't find the metric file for a font: its package isn't installed, or the font name is misspelled.",
              sampleMessage: "Font T1/phv/m/n/10=phvr8t at 10.0pt not loadable: Metric (TFM) file not found.",
              sampleLineText: nil),
        Entry(id: "font-system-not-found", title: "Font not loadable: installed font not found",
              summary: "XeLaTeX or LuaLaTeX can't find a font by that name on this Mac or in the TeX installation.",
              sampleMessage: "Font \\x=\"Minion Pro\" at 10.0pt not loadable: Metric (TFM) file or installed font not found.",
              sampleLineText: nil),
        Entry(id: "capacity-recursion", title: "TeX capacity exceeded (input stack, grouping levels)",
              summary: "A macro keeps calling itself, so TeX stops after thousands of nested calls. Almost never a real size limit.",
              sampleMessage: "TeX capacity exceeded, sorry [input stack size=10000].",
              sampleLineText: nil),
        Entry(id: "capacity-main-memory", title: "TeX capacity exceeded (main memory size)",
              summary: "TeX ran out of memory, usually from a very large TikZ or pgfplots figure or a macro that grows without end.",
              sampleMessage: "TeX capacity exceeded, sorry [main memory size=5000000].",
              sampleLineText: nil),
        Entry(id: "infinite-glue-split", title: "Infinite glue shrinkage (box being split, current page)",
              summary: "A \\vspace or \\vskip can shrink without limit, such as minus 1fill, which TeX does not allow where it breaks a page or column.",
              sampleMessage: "Infinite glue shrinkage found in box being split.",
              sampleLineText: nil),
        Entry(id: "infinite-glue-paragraph", title: "Infinite glue shrinkage found in a paragraph",
              summary: "A horizontal space inside a paragraph can shrink without limit, such as \\hspace{0pt minus 1fill}.",
              sampleMessage: "Infinite glue shrinkage found in a paragraph.",
              sampleLineText: nil),
        Entry(id: "font-shape", title: "Font shape not available",
              summary: "A bold, small-caps, or italic variant isn't available in the current font — cosmetic, not an error.",
              sampleMessage: "LaTeX Font Warning: Font shape `OT1/cmr/m/sc' undefined.",
              sampleLineText: nil),
        Entry(id: "float-specifier-changed", title: "Float specifier changed",
              summary: "A figure/table's placement hint (like [h]) couldn't be honored exactly.",
              sampleMessage: "LaTeX Warning: `h' float specifier changed to `ht'.",
              sampleLineText: nil),
        Entry(id: "float-too-large", title: "Float too large for page",
              summary: "A figure or table is wider or taller than the page can fit.",
              sampleMessage: "LaTeX Warning: Float too large for page by 42.0pt on input line 80.",
              sampleLineText: nil),
        Entry(id: "overfull-hbox", title: "Overfull \\hbox / \\vbox",
              summary: "Text or a box is too wide (or tall) and pokes past its boundary.",
              sampleMessage: "Overfull \\hbox (12.34pt too wide) in paragraph at lines 45--47",
              sampleLineText: nil),
        Entry(id: "underfull-hbox", title: "Underfull \\hbox / \\vbox",
              summary: "A line is stretched with more space than LaTeX likes, usually from few good break points.",
              sampleMessage: "Underfull \\hbox (badness 10000) in paragraph at lines 45--47",
              sampleLineText: nil),
    ]

    /// Steps for `message` (TeX's own text) at `line` of `fileName`, or nil when the error is
    /// not one of the known classes. `lineText` is the source line, used to quote the
    /// offending command or argument. Some classes below have no meaningful source line (a
    /// bibtex-stage failure, a font substitution) — `line`/`fileName` are simply unused there.
    public static func steps(message: String, line: Int, fileName: String, lineText: String?) -> [String]? {
        let m = message
        let at = "line \(line) of \(fileName)"

        if let file = capture(#"[Ff]ile [`']([^'`]+)['`] not found"#, in: m) ?? capture(#"[Cc]annot find (?:image )?file ['"`]?([^"'`\s]+)"#, in: m) {
            let ext = (file as NSString).pathExtension.lowercased()
            let isTex = ext == "tex" || ((lineText ?? "").contains("\\input") || (lineText ?? "").contains("\\include{"))
            let isBib = ext == "bib" || (lineText ?? "").contains("bibresource") || (lineText ?? "").contains("\\bibliography{")
            let isPackage = ext == "sty" || ext == "cls"
            if isBib {
                return ["Line \(line) expects a bibliography file named \(file). Put that .bib file in the project folder (next to the root .tex), or change the name on \(at) to the .bib file you have.",
                        "Rebuild with Compile (Full) so the bibliography step runs."]
            }
            if isTex {
                return ["Line \(line) brings in \(file), and there is no such file. Create it in the project folder, or change the name in the \\input / \\include on \(at) to the file you meant.",
                        "Paths are relative to the root .tex file, so a chapter in a folder is \\include{chapters/one}, not \\include{one}."]
            }
            if isPackage {
                return ["Line \(line) needs the package \(file), which is not installed on this system.",
                        "Use the Install \(file) button on this diagnostic to fetch it automatically via tlmgr, or open Tools ▸ Manage TeX Packages and search for it there.",
                        "If the feature it provides isn't actually needed, remove or comment out \\usepackage{…} on \(at) instead."]
            }
            return ["Line \(line) places a figure file named \(file), and no file with that name (as .pdf, .png, .jpg or .eps) is in the project folder or in a folder named by \\graphicspath.",
                    "Either add the image file there, or change {\(file)} on \(at) to the name of an image that exists. A file name with spaces needs quotes: \\includegraphics{\"my figure.png\"}.",
                    "If the image is being drawn later, wrap the line in a comment (% at the start) so the rest of the document builds meanwhile."]
        }
        if m.contains("I found no \\citation") {
            return ["bibtex ran but found no \\cite (or \\nocite) commands in the compiled .aux file, so it has nothing to look up.",
                    "This is the classic biblatex/bibtex mismatch: if the preamble loads \\usepackage{biblatex} and uses \\addbibresource{…}, the bibliography step must be biber, not bibtex — check the bibliography tool in Compile Profile.",
                    "If plain bibtex is intended, make sure at least one \\cite{key} (or \\nocite{key}) appears before \\end{document}, then run Compile (Full) so bibtex sees it."]
        }
        if m.contains("I found no \\bibdata") {
            return ["bibtex could not find a \\bibliography{…} command naming a .bib file, so it has nothing to read from.",
                    "Add \\bibliography{references} (the .bib file's name, no extension) near \\end{document} — or, if the document uses biblatex, switch the compile's bibliography tool to biber, which reads \\addbibresource{…} instead.",
                    "Then run Compile (Full) so the bibliography step runs again with the command in place."]
        }
        if m.contains("I found no \\bibstyle") {
            return ["bibtex could not find a \\bibliographystyle{…} command, which tells it how to format the reference list.",
                    "Add \\bibliographystyle{plain} (or another style the document expects, e.g. apalike, ieeetr) before \\bibliography{…}.",
                    "biblatex documents don't use this command at all — if that's the case here, switch the compile's bibliography tool to biber instead of bibtex."]
        }
        if m.contains("Empty bibliography") {
            return ["biblatex/biber found the bibliography file but printed no entries — the citations in the text didn't match any key, or nothing was cited before \\printbibliography.",
                    "Check that each \\cite{key} matches an entry's key exactly in the .bib file (case matters for biblatex), and that \\printbibliography comes after those citations.",
                    "Run Compile (Full) so biber reruns and picks up any citations added since the last full build."]
        }
        if m.contains("Package biblatex Warning: Please") || m.contains("run Biber") {
            return ["biblatex/biber needs another compile pass to pick up the citations or bibliography changes from this one.",
                    "Run Compile (Full) — a fast compile only runs the LaTeX engine, not the biber step biblatex needs.",
                    "If this keeps reappearing, check that the compile profile actually runs biber (not bibtex) for a biblatex document."]
        }
        if let style = capture(#"Package biblatex Error: Style [`']([^'`]+)['`] not found"#, in: m) {
            return ["biblatex cannot find a bibliography style named \(style), so \(style).bbx is not installed. Most styles ship as their own CTAN package, usually named biblatex-\(style).",
                    "Use the Install button on this diagnostic to fetch it with tlmgr, then run Compile (Full). The same package also provides the matching citation style (\(style).cbx).",
                    "If the style is yours, put \(style).bbx and \(style).cbx next to the root .tex file. If the name is a typo, correct style= on \(at)."]
        }
        if m.contains("Wrong DVI mode driver option") || m.contains("Backend request inconsistent with engine") {
            let driver = capture(#"driver option [`']([^'`]+)['`]"#, in: m) ?? "dvips"
            return ["The document asks for the \(driver) driver, which belongs to a latex + dvips + ps2pdf workflow. ModernTex builds the PDF directly, and a PDF engine chooses its own driver.",
                    "Delete \(driver) from the options of \\documentclass near the top of the root .tex file, for example \\documentclass[\(driver),t]{beamer} becomes \\documentclass[t]{beamer}. Do the same if it appears in \\usepackage[…]{hyperref}, graphicx, xcolor or geometry.",
                    "If the file really needs latex + dvips (PostScript-only figures, pstricks), set the engine to latex with dvips in Compile Profile instead."]
        }
        if let reason = capture(#"Package biblatex Error: ([^\n.]+)"#, in: m) {
            return ["biblatex reports: \(reason).",
                    "This is usually a \\usepackage[options]{biblatex} typo (style, backend, sorting) — check the option names against biblatex's documentation.",
                    "If the log names a .bib entry instead, fix that entry's syntax, then run Compile (Full) so biber reprocesses the bibliography."]
        }
        if let reason = capture(#"Package babel Error: ([^\n.]+)"#, in: m) {
            return ["babel reports: \(reason).",
                    "Check \\usepackage[language]{babel} in the preamble names a language babel knows (e.g. english, french, ngerman) and is spelled correctly.",
                    "If two packages both set the document language (babel and polyglossia, or a document class that loads babel itself), load only one."]
        }
        if m.contains("Package inputenc Error") || (m.contains("Unicode character") && m.contains("not set up")) {
            let ch = capture(#"Unicode character (.+?) \(U\+"#, in: m)
            if let hex = capture(#"\(U\+([0-9A-Fa-f]{4,6})\)"#, in: m), let cp = UInt32(hex, radix: 16),
               RTLDiagnostics.isRTLCodePoint(cp) {
                return ["Line \(line) has a right-to-left character\(ch.map { " (\($0))" } ?? "") that pdfLaTeX cannot typeset.",
                        "Switch the compile engine to XeLaTeX or LuaLaTeX (Compile Profile, or a `% !TEX program = xelatex` comment in the first lines of the root file).",
                        "Then load a language package: polyglossia (\\setmainlanguage{arabic} or hebrew, with \\newfontfamily) or babel with a \\babelprovide line and \\babelfont."]
            }
            return ["Line \(line) has a character\(ch.map { " (\($0))" } ?? "") that pdfLaTeX's 8-bit engine has no glyph mapping for.",
                    "Add \\usepackage[utf8]{inputenc} and \\usepackage[T1]{fontenc} to the preamble — this covers most accented Latin letters.",
                    "For anything that still fails (emoji, rare symbols), either replace it with the LaTeX command for that symbol, or switch the compile engine to XeLaTeX or LuaLaTeX in Compile Profile, both of which read UTF-8 natively."]
        }
        if m.contains("Undefined control sequence") {
            let cmd = capture(#"(\\[A-Za-z@]+)"#, in: m) ?? capture(#"(\\[A-Za-z@]+)"#, in: lineText ?? "")
            if let cmd, let pkg = commandPackages[cmd] {
                return ["Line \(line) uses \(cmd), which comes from the \(pkg) package — it isn't loaded yet.",
                        "Add \\usepackage{\(pkg)} to the preamble, before \\begin{document}.",
                        "If \(cmd) doesn't behave as expected afterward, check the exact spelling against \(pkg)'s own documentation — some packages use a similarly named command."]
            }
            let what = cmd.map { "\($0)" } ?? "a command"
            return ["Line \(line) uses \(what), which is not defined at that point. Check the spelling against the command you meant (\\textbf, \\emph, \\cite, \\ref are the usual ones).",
                    "If it comes from a package, add the matching \\usepackage line to the preamble, before \\begin{document}.",
                    "If it is your own macro, define it first: \\newcommand{\(cmd ?? "\\name")}{…} in the preamble."]
        }
        if m.contains("Missing $ inserted") {
            return ["Line \(line) has a math-only character (_, ^, or a command such as \\alpha) outside math mode.",
                    "Wrap the expression in $…$ on \(at), or write the character literally: \\_ for an underscore, \\^{} for a caret, \\& for an ampersand.",
                    "Underscores in file names and URLs are the usual cause; \\url{…} or \\path{…} (package url) handle those."]
        }
        if let env = capture(#"Environment ([A-Za-z*]+) undefined"#, in: m) {
            let hint = envPackages[env].map { " (\(env) comes from the \($0) package)" } ?? ""
            return ["Line \(line) begins an environment named \(env) that the document does not know\(hint).",
                    "Check the spelling in \\begin{\(env)} on \(at); if it is a package's environment, add \\usepackage{\(envPackages[env] ?? "…")} to the preamble before \\begin{document}."]
        }
        if let pair = captureTwo(#"\\begin\{([A-Za-z*]+)\} on input line (\d+) ended by \\end\{([A-Za-z*]+)\}"#, in: m) {
            return ["Line \(line) has \\end{\(pair.2)}, but the environment still open is \(pair.0), begun on line \(pair.1).",
                    "Either change \\end{\(pair.2)} on \(at) to \\end{\(pair.0)}, or add the missing \\end{\(pair.0)} before it."]
        }
        if m.contains("Missing } inserted") || m.contains("Extra }") || m.contains("Too many }'s") || m.contains("Runaway argument") || m.contains("Missing { inserted") {
            return ["The braces around \(at) do not balance: every \\command{ needs its closing }.",
                    "Count { and } on line \(line) and the line before it; a % ending a line can also hide a closing brace.",
                    "For a literal brace in text write \\{ or \\}."]
        }
        if m.contains("Missing \\begin{document}") {
            return ["Something on \(at) is printable text or a stray character, but \\begin{document} has not appeared yet.",
                    "Move that text below \\begin{document}, or if the line is a package option, check it for a typo — an unmatched ] or } above it is the usual cause."]
        }
        if m.contains("Can be used only in preamble") {
            return ["Line \(line) has a command (usually \\usepackage or \\documentclass) that must come before \\begin{document}.",
                    "Move the line from \(at) up into the preamble."]
        }
        if let pkg = capture(#"Option clash for package ([A-Za-z0-9-]+)"#, in: m) {
            return ["The package \(pkg) is loaded twice with different options (once may be by the document class or another package).",
                    "Remove the \\usepackage[…]{\(pkg)} on \(at), or move the options to \\PassOptionsToPackage{…}{\(pkg)} placed before \\documentclass."]
        }
        if m.contains("Paragraph ended before") {
            let cmd = capture(#"before (\\[A-Za-z@]+) was complete"#, in: m) ?? "the command"
            return ["An argument of \(cmd) starting around \(at) has a blank line inside it, which ends the paragraph before the closing }.",
                    "Remove the blank line inside the braces, or close the argument before it; for a multi-paragraph argument use \\par instead of a blank line."]
        }
        if m.contains("Illegal unit of measure") {
            return ["A length on \(at) is missing its unit: write 2cm, 0.8\\textwidth or 10pt, not a bare number."]
        }
        if m.contains("Lonely \\item") {
            return ["Line \(line) has \\item outside a list. Put it inside \\begin{itemize} … \\end{itemize} (or enumerate), or remove it."]
        }
        if m.contains("Something's wrong--perhaps a missing \\item") {
            return ["The list around \(at) starts with content before its first \\item, or is empty. Put \\item at the start of each entry, and give the list at least one."]
        }
        if m.contains("There's no line here to end") {
            return ["Line \(line) has \\\\ (or \\newline) where there is no paragraph text before it yet — often right after \\begin{…}, \\item, or another \\\\.",
                    "Remove the stray \\\\ on \(at), or put some text (or \\hbox{}) before it if a forced blank line is really needed there."]
        }
        if let key = capture(#"Citation `([^']+)' on page \d+ undefined"#, in: m) {
            return ["Line \(line) cites \(key), but that key isn't in the bibliography LaTeX resolved for this compile.",
                    "Check the key is spelled exactly as in the .bib entry (case matters for biblatex), and that \\bibliography{…} or \\addbibresource{…} on the right file is in the preamble.",
                    "If the key and file are both correct, run Compile (Full) — a newly added citation needs the bibliography tool to run again before it resolves."]
        }
        if let key = capture(#"Reference `([^']+)' on page \d+ undefined"#, in: m) {
            return ["Line \(line) references \(key) with \\ref, \\pageref or \\eqref, but no \\label{\(key)} has been compiled yet.",
                    "Check the label is spelled exactly the same at both ends — labels are case-sensitive.",
                    "If the label does exist, compile again; \\label positions are only known after a full pass writes them to the .aux file."]
        }
        if m.contains("undefined references") || m.contains("Label(s) may have changed") || m.contains("Citation(s) may have changed") {
            return ["Some \\ref or \\cite targets were not resolved yet. LaTeX writes label and citation positions to the .aux file during a pass, then reads them back on the next one — a first compile after adding a new \\label or \\cite always shows this.",
                    "Compile again (Compile (Full) if the document uses biblatex/biber, since the bibliography step needs its own extra pass) and the warning should clear.",
                    "If it is still there after two full compiles, check that the \\label{…} or citation key actually exists and is spelled the same everywhere it is used."]
        }
        // "! Font \x=name at 10.0pt not loadable: Metric (TFM) file not found." (pdfTeX; a 79-column
        // log can wrap it mid-word, so match on "not loadable"), "...: Bad metric (TFM) file.",
        // "...: Metric (TFM) file or installed font not found." (XeTeX) and "...: metric data not
        // found or bad." (LuaTeX).
        if m.contains("not loadable") && (m.contains("Font ") || m.contains("TFM") || m.contains("metric")) {
            let font = capture(#"Font \S+?=(.+?)(?: at [0-9.]+pt| scaled [0-9]+)? not loadable"#, in: m)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            let named = font.map { "the font \($0)" } ?? "a font"
            let whereText = line > 0 ? " (asked for on \(at))" : ""
            if m.contains("installed font") || m.contains("metric data not found") {
                return ["XeLaTeX/LuaLaTeX could not find \(named)\(whereText), either as a font installed on this Mac or as a TeX font. Usually the name does not match the installed font exactly, or the font is not installed.",
                        "Check the exact family name in Font Book, including spaces and capitals, and use it as written: \\setmainfont{TeX Gyre Pagella}. You can also give the file name instead: \\setmainfont{texgyrepagella-regular.otf}.",
                        "If the font is not on this Mac, install it (double-click the .otf or .ttf file to add it to Font Book), or install the TeX package that ships it with tlmgr, then compile again."]
            }
            let cause = m.contains("Bad metric") && !m.contains("not found")
                ? "its metric (.tfm) file is damaged, which usually means a half-finished or broken install of the font package."
                : "its metric (.tfm) file is not in the TeX installation. Usually the font package that provides it is not installed, or the font name is misspelled."
            let file = font.map { "\($0).tfm" } ?? "<name>.tfm"
            return ["TeX could not load \(named)\(whereText): \(cause)",
                    "Install (or reinstall) the font package: open Tools ▸ Manage TeX Packages and search for it, or use TeX Live Utility. In Terminal, tlmgr search --global --file \(file) names the package to tlmgr install.",
                    "Only if you copied font files into a texmf folder by hand: run mktexlsr so TeX finds them, and updmap-user --enable Map=<font>.map if the font came with a .map file. A tlmgr install does both for you.",
                    "If the name comes from your own \\font, \\fontfamily or \\DeclareFontShape line, check its spelling. To use a font installed on this Mac instead, switch the engine to XeLaTeX or LuaLaTeX in Compile Profile and load it with \\usepackage{fontspec} and \\setmainfont{Font Name}."]
        }
        // "! TeX capacity exceeded, sorry [input stack size=10000]." and its siblings: grouping
        // levels, save size, main memory size, pool size, number of strings, hash size, buffer
        // size. The bracket names the table that filled up, and the advice differs by table.
        if m.contains("capacity exceeded") {
            let what = capture(#"\[([^=\]]+)="#, in: m)?.trimmingCharacters(in: .whitespaces) ?? ""
            let whereText = line > 0 ? " on \(at)" : ""
            let limits = "Raising TeX's limits in texmf.cnf is rarely the right fix: a macro that calls itself fills any limit, and the change only applies on this Mac, so coauthors and journals still fail."
            switch what {
            case "input stack size", "grouping levels", "parameter stack size", "text input levels":
                let cause = what == "grouping levels"
                    ? "Each call opened a { or \\begingroup that never closed, and TeX allows 255 open at once."
                    : "TeX stops after 10,000 nested calls."
                return ["TeX stopped with \"\(what)\"\(whereText). This almost always means a macro calls itself without end, not that the document is too big. \(cause)",
                        "Look at the command named just above l.\(line > 0 ? String(line) : "N") in the log and at its definition. A common cause is redefining a command in terms of itself, such as \\renewcommand{\\foo}{\\foo x} or \\renewcommand{\\section}{…\\section…}.",
                        "To extend an existing command, save the original first and call the copy: \\NewCommandCopy{\\oldfoo}{\\foo} then \\renewcommand{\\foo}{\\oldfoo x}. For grouping levels, also check for a { or \\begin{…} inside a macro that is never closed.",
                        limits]
            case "save size":
                return ["TeX stopped with \"save size\"\(whereText): too many local changes are waiting inside one group, often a loop that defines or sets something on each pass, or a macro that calls itself inside a group.",
                        "If a loop sets values inside a group, make those assignments \\global or close the group sooner. If a macro calls itself, find the definition named just above the l. line in the log and give it a way to stop.",
                        limits]
            case "main memory size":
                return ["TeX ran out of main memory\(whereText). The usual causes are a very large TikZ or pgfplots figure (thousands of data points) or a macro that keeps growing, such as \\def\\a{x\\a} expanded inside \\edef.",
                        "For a large plot: reduce the data (pgfplots each nth point=10 or a coarser samples=) or externalize it with \\usetikzlibrary{external} and \\tikzexternalize, which needs shell escape on in Compile Profile. Or include the figure as a PDF made once.",
                        "Or switch the engine to LuaLaTeX in Compile Profile: it allocates memory as needed and usually builds large figures that pdfLaTeX cannot.",
                        "If the log shows \"Runaway definition?\" or your own macro just above the l. line, it is a macro that calls itself: fix its definition. " + limits]
            case "pool size", "number of strings", "hash size":
                return ["TeX ran out of room for command names and strings (\"\(what)\")\(whereText). Usually a loop builds a new command name on each pass with \\csname, or a package is loaded many times.",
                        "Look at the loop or macro named just above the l. line in the log and reuse one name instead of creating thousands. Remove duplicate \\usepackage lines.",
                        "Switching to LuaLaTeX does not help here: its tables for command names are about the same size. " + limits]
            case "buffer size":
                return ["TeX stopped with \"buffer size\"\(whereText): a single line in an input file is too long. This usually comes from a generated file, such as a data table or a .bib entry with no line breaks.",
                        "Open the file that was being read (named just before the error in the log) and break the long line into several lines.",
                        limits]
            default:
                return ["TeX ran out of an internal table\(what.isEmpty ? "" : " (\"\(what)\")")\(whereText). Most often a macro calls itself without end, or a loop never stops.",
                        "Look at the command named just above the l. line in the log and at its definition, and give it a way to stop.",
                        limits]
            }
        }
        // "! Infinite glue shrinkage found in box being split." and its siblings ("… in a
        // paragraph", "… on current page", "… inserted from \skip253"). TeX has already made the
        // shrink finite and carried on, so the PDF usually builds; the cause is a "minus 1fil" or
        // "minus 1fill" component. TeX reports where the paragraph or page ended, not where the
        // glue was written, so the steps say to look at earlier lines too.
        if m.contains("Infinite glue shrinkage") {
            let whereText = line > 0 ? " (TeX names \(at), where it noticed; the space itself is often a few lines earlier)" : ""
            let finite = "Give the space a finite shrink instead, such as \\vspace{0pt minus 1pt}, or drop the minus part. If you wanted the space to push things apart, use \\vfill or \\vspace{\\fill}, which stretch but never shrink."
            let proceed = "TeX made the shrink finite and kept going, so the PDF may look fine. Fixing it still matters: the next page or column break around that space can come out wrong."
            if m.contains("in a paragraph") {
                return ["A horizontal space inside a paragraph can shrink without limit\(whereText). Look for \\hspace or \\hskip with minus 1fil or minus 1fill, for example \\hspace{0pt minus 1fill}, or \\hss used in running text.",
                        "Give it a finite shrink, such as \\hspace{0pt minus 2pt}, or remove the minus part. To push text to the right edge, use \\hfill, which stretches but never shrinks. \\hss belongs only inside \\hbox to … or \\makebox.",
                        proceed]
            }
            if m.contains("inserted from") {
                let reg = capture(#"(\\skip\d+)"#, in: m) ?? "\\skip"
                return ["The space TeX puts above footnotes, margin notes or floats (\(reg)) can shrink without limit\(whereText). It is usually set in the preamble or by a package, as \\skip\\footins=… minus 1fil or \\setlength{\\skip\\footins}{… minus 1fill}.",
                        "Find that setting and give it a finite shrink, such as \\setlength{\\skip\\footins}{10pt plus 4pt minus 2pt}, or remove the minus part. If a package set it, check that package's options for the footnote spacing.",
                        proceed]
            }
            let context = m.contains("box being split")
                ? "TeX was splitting a box (multicols, a framed box, or \\vsplit)"
                : "TeX was breaking the page"
            return ["\(context), and a vertical space in it can shrink without limit\(whereText). Look for \\vspace{0pt minus 1fill}, \\vskip 0pt minus 1fil or \\vss there, often in a minipage, multicols or a macro you defined.",
                    finite,
                    proceed]
        }
        if m.contains("Font shape") || m.contains("font shapes were not available") {
            return ["A font style used in the document (small caps, a particular weight, or a bold+italic combination) is not available in the current font, so LaTeX substituted the closest one it has. This is informational, not an error.",
                    "If the substitution is visible in the PDF, switch to a font family that includes the missing shape, or drop that emphasis where it appears.",
                    "This warning never stops the compile — check the PDF at the location named in the log before spending time on it."]
        }
        if m.contains("float specifier changed") {
            return ["A figure or table's placement option (like [h] for \"here\") could not be honored exactly, so LaTeX substituted a looser one. This is informational, not an error.",
                    "If the float still lands somewhere wrong in the PDF, add \\usepackage{float} and use [H] for \"exactly here\", or move the float nearer the text that refers to it."]
        }
        if m.contains("Float too large") {
            return ["A figure or table is wider or taller than the page can fit with the current margins.",
                    "Scale it down: \\includegraphics[width=\\textwidth]{…} for an image, or \\resizebox{\\textwidth}{!}{…} around a table.",
                    "For a genuinely oversized table, use \\begin{sidewaystable} (rotating package) or split it across two floats."]
        }
        if m.contains("Overfull \\hbox") || m.contains("Overfull \\vbox") {
            return ["Text is wider than its line (or a box taller than its column) and pokes past the boundary — LaTeX could not find a good break point.",
                    "\\usepackage{microtype} fixes most of these with near-invisible spacing adjustments. For a long unbreakable word or URL, wrap it in \\url{…} (package url) or add a manual hyphenation point with \\-.",
                    "This is a warning, not an error — the PDF still builds. Check whether the overflow is actually visible in the affected paragraph before spending time on it."]
        }
        if m.contains("Underfull \\hbox") || m.contains("Underfull \\vbox") {
            return ["A line has more space stretched between words than LaTeX likes, usually in justified text with few good break points.",
                    "\\usepackage{microtype} usually fixes this too. For one stubborn paragraph, reword it slightly, or bracket it with \\sloppy … \\fussy to loosen the spacing threshold.",
                    "This is a warning, not an error — a slightly loose line is often invisible in the PDF; check before spending time on it."]
        }
        return nil
    }

    static let envPackages: [String: String] = [
        "align": "amsmath", "align*": "amsmath", "gather": "amsmath", "gather*": "amsmath", "multline": "amsmath",
        "multline*": "amsmath", "cases": "amsmath", "subequations": "amsmath", "algorithm": "algorithm",
        "algorithmic": "algorithmic", "algorithmicx": "algorithmicx", "tikzpicture": "tikz", "longtable": "longtable",
        "tabularx": "tabularx", "subfigure": "subcaption", "lstlisting": "listings", "minted": "minted",
        "theorem": "amsthm", "proof": "amsthm", "abstract": "abstract", "wrapfigure": "wrapfig", "sidewaystable": "rotating",
    ]

    /// Commands that are real LaTeX (package) commands rather than typos — an undefined-control-
    /// sequence hit on one of these means "add the package", not "check your spelling."
    static let commandPackages: [String: String] = [
        "\\toprule": "booktabs", "\\midrule": "booktabs", "\\bottomrule": "booktabs",
        "\\citep": "natbib", "\\citet": "natbib", "\\citeauthor": "natbib", "\\citeyear": "natbib",
        "\\SI": "siunitx", "\\si": "siunitx", "\\num": "siunitx", "\\ang": "siunitx",
        "\\includepdf": "pdfpages", "\\multirow": "multirow", "\\checkmark": "amssymb",
        "\\tikz": "tikz", "\\sout": "ulem", "\\ce": "mhchem",
        "\\DeclareMathOperator": "amsmath", "\\FloatBarrier": "placeins",
        "\\subfloat": "subcaption", "\\rowcolor": "colortbl", "\\cellcolor": "colortbl",
        "\\href": "hyperref",
    ]

    static func capture(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        for i in 1..<m.numberOfRanges where m.range(at: i).location != NSNotFound {
            return String(text[Range(m.range(at: i), in: text)!])
        }
        return nil
    }
    static func captureTwo(_ pattern: String, in text: String) -> (String, String, String)? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges == 4 else { return nil }
        func g(_ i: Int) -> String { String(text[Range(m.range(at: i), in: text)!]) }
        return (g(1), g(2), g(3))
    }
}
