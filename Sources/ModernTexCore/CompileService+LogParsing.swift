import Foundation

// Log parsing, kept in its own file so the free moderntex-check server (scripts/mcp-check) can ship it
// without the rest of the compile pipeline. A pure move from CompileService.swift; keep it self-contained.
extension CompileService {
    public func parseLog(_ log: String, projectDir: URL) -> [DiagnosticItem] {
        parseLog(lines: log.components(separatedBy: "\n"), projectDir: projectDir)
    }

    /// "Citation 'x' undefined" alone reads as a key missing from the .bib file. When biblatex
    /// also asks for biber (or bibtex) to run, the key is usually fine: the bibliography step has
    /// not run, so no citation can be defined yet. A customer checked his key for typos because
    /// the panel said "Citation key missing in .bib file" while biber had never run.
    static func explainingPendingBibliography(_ items: [DiagnosticItem], lines: [String]) -> [DiagnosticItem] {
        let tool: String? = lines.contains { $0.contains("Please (re)run Biber") } ? "biber"
            : lines.contains { $0.contains("Please (re)run BibTeX") } ? "bibtex" : nil
        guard let tool else { return items }
        return items.map { item in
            let lower = item.message.lowercased()
            let isCitation = lower.contains("citation") && lower.contains("undefined")
            let isEmpty = lower.contains("empty bibliography")
            guard item.severity == .warning, isCitation || isEmpty else { return item }
            let plain = String(localized: "The bibliography step (\(tool)) has not run yet, so citations show as their keys and the bibliography is empty. Run a Full build; if this stays, open Raw Log and look for the \(tool) lines.")
            return DiagnosticItem(severity: item.severity, message: item.message, plainMessage: plain,
                                  file: item.file, line: item.line, rawLog: item.rawLog, column: item.column,
                                  missingPackage: item.missingPackage, needsTexInstall: item.needsTexInstall)
        }
    }

    /// True when latexmk ran nothing because a rule failed on an earlier invocation (see
    /// `failureDiagnostics`, case 1b). The caller reruns once with `forceProcessing`.
    public static func isStaleLatexmkFailure(_ rawLog: String) -> Bool {
        rawLog.contains("gave an error in previous invocation of latexmk")
    }

    /// The rule latexmk refused to rerun, as it names it ("biber main", "bibtex main",
    /// "makeindex main.idx"), or nil. latexmk 4.88 prints
    /// `  biber main: gave an error in previous invocation of latexmk.` in its collected summary.
    static func staleLatexmkRule(in logLines: [String]) -> String? {
        for line in logLines {
            guard let r = line.range(of: ": gave an error in previous invocation of latexmk") else { continue }
            let rule = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            if !rule.isEmpty { return rule }
        }
        return nil
    }

    /// latexmk prints every engine pass. Warnings from a pass before biber ("Citation undefined",
    /// "Please (re)run Biber") are fixed by the later passes, but parsing the whole output showed
    /// them after a clean build. TeX's own diagnostics are read from the last engine pass only;
    /// latexmk's and biber's failures are still read from the whole output (failureDiagnostics).
    /// Output with no `Running '<engine>` line (a bare engine) is returned whole.
    /// The lines of the last TeX run in a script's output: from the last engine banner
    /// ("This is LuaHBTeX, Version ...", "This is pdfTeX ...") on, else the last latexmk-style
    /// "Running 'engine" pass, else everything.
    static func lastTeXRun(_ lines: [String]) -> ArraySlice<String> {
        if let start = lines.lastIndex(where: { $0.hasPrefix("This is ") && $0.contains("TeX") }) {
            return lines[start...]
        }
        return lastEnginePass(lines)
    }

    static func lastEnginePass(_ lines: [String]) -> ArraySlice<String> {
        let engines: Set<String> = ["pdflatex", "lualatex", "xelatex", "latex", "lualatex-dev", "pdflatex-dev", "xelatex-dev"]
        guard let start = lines.lastIndex(where: { line in
            guard line.hasPrefix("Running '") else { return false }
            let program = line.dropFirst("Running '".count).prefix { $0 != " " && $0 != "'" }
            return engines.contains(String(program.split(separator: "/").last ?? ""))
        }) else { return lines[...] }
        return lines[start...]
    }

    /// TeX breaks every log line at 79 characters. A `-file-line-error` message that starts with
    /// a long package path is cut mid-word (`hyperref.sty:4072: Packag` / `e hyperref Error: ...`),
    /// so the message is rejoined before it is read. Only those lines are touched.
    static func rejoinWrappedFileLineErrors(_ lines: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if line.count >= 79,
               LaTeXPatterns.logFileLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                var joins = 0
                while line.count >= 79, joins < 3, i + 1 < lines.count {
                    let next = lines[i + 1]
                    if next.isEmpty || next.hasPrefix("(") || next.hasPrefix("!") || next.hasPrefix("l.") { break }
                    line += next
                    i += 1
                    joins += 1
                }
            }
            out.append(line)
            i += 1
        }
        return out
    }

    func parseLog(lines rawLines: [String], projectDir: URL) -> [DiagnosticItem] {
        let lines = Self.rejoinWrappedFileLineErrors(rawLines)
        var items: [DiagnosticItem] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]

            if let luaError = parseLuaModuleError(at: i, in: lines, projectDir: projectDir) {
                items.append(luaError)
            } else if line.hasPrefix("!") {
                var errorMsg = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                var filePath: String? = nil
                var lineNum: Int? = nil
                var rawExcerpt = line

                // Plain TeX errors put "l.N" on the very next line, but the
                // "! LaTeX Error:" family emits "See the LaTeX manual...",
                // "Type H <return>..." and a blank line first — scan ahead a
                // few lines (stopping at the next error) so those diagnostics
                // keep their line numbers and click-to-jump works.
                var j = i + 1
                while j < lines.count, j <= i + 6 {
                    let next = lines[j]
                    if next.hasPrefix("!") { break }
                    if j == i + 1 { rawExcerpt += "\n" + next }
                    if next.hasPrefix("l.") {
                        let parts = next.dropFirst(2).components(separatedBy: " ")
                        lineNum = Int(parts.first ?? "")
                        break
                    }
                    j += 1
                }

                if let fileRange = findNearestFile(before: i, in: lines, projectDir: projectDir) {
                    filePath = fileRange
                }

                var plainMsg = translateError(errorMsg)
                if let font = errorMsg.contains("Package fontspec Error") ? Self.missingFontName(in: lines, from: i)
                                                                          : Self.notLoadableFontName(in: errorMsg) {
                    let item = Self.fontNotFoundItem(font: font, at: filePath, line: lineNum, rawLog: rawExcerpt,
                                                     projectDir: projectDir)
                    errorMsg = item.message
                    plainMsg = item.plainMessage
                    filePath = item.file
                    lineNum = item.line
                    if items.contains(where: { $0.message == errorMsg && $0.line == lineNum }) { i += 1; continue }
                }

                // Extract the package name from "File `caption.sty' not found."
                // so DiagnosticsPanel can offer a one-click tlmgr install.
                var missingPackage: String? = nil
                if errorMsg.contains("not found"),
                   let backtick = errorMsg.range(of: "`"),
                   let dotSty   = errorMsg.range(of: ".sty'") {
                    let nameStart = errorMsg.index(after: backtick.lowerBound)
                    if nameStart < dotSty.lowerBound {
                        missingPackage = String(errorMsg[nameStart..<dotSty.lowerBound])
                    }
                }
                if missingPackage == nil {
                    missingPackage = Self.missingStyleFile(in: errorMsg, projectDir: projectDir)
                }
                if missingPackage == nil {
                    missingPackage = MissingPackageResolver.luaModuleFile(in: errorMsg)
                }

                items.append(DiagnosticItem(
                    severity: .error,
                    message: errorMsg,
                    plainMessage: plainMsg,
                    file: filePath,
                    line: lineNum,
                    rawLog: rawExcerpt,
                    column: nil,
                    missingPackage: missingPackage
                ))
                // NB: do not advance `i` here — the single `i += 1` at the end of the loop handles
                // it. An extra increment here skipped the line immediately after every `!` error, so
                // two consecutive `!` errors (or an error followed by a warning) dropped the second.

            } else if line.contains("Warning:") || line.contains("warning:") {
                let msg = line.trimmingCharacters(in: .whitespaces)
                var lineNum: Int? = nil
                if let range = line.range(of: #"input line (\d+)"#, options: .regularExpression) {
                    let numStr = line[range].components(separatedBy: " ").last ?? ""
                    lineNum = Int(numStr)
                }
                let plain = translateWarning(msg)
                items.append(DiagnosticItem(
                    severity: .warning,
                    message: msg,
                    plainMessage: plain,
                    file: nil,
                    line: lineNum,
                    rawLog: line,
                    column: nil
                ))

            } else if line.contains("Overfull") || line.contains("Underfull") {
                let msg = line.trimmingCharacters(in: .whitespaces)
                var lineNum: Int? = nil
                if let match = line.range(of: #"at lines (\d+)"#, options: .regularExpression) {
                    lineNum = Int(line[match].components(separatedBy: " ").last ?? "")
                }
                items.append(DiagnosticItem(
                    severity: .warning,
                    message: msg,
                    plainMessage: translateWarning(msg),
                    file: nil,
                    line: lineNum,
                    rawLog: line,
                    column: nil
                ))

            } else if line.hasSuffix(":") == false, let fileLineError = parseFileLineError(line, projectDir: projectDir) {
                if let font = Self.missingFontName(in: lines, from: i) ?? Self.notLoadableFontName(in: fileLineError.message) {
                    let item = Self.fontNotFoundItem(font: font, at: fileLineError.file, line: fileLineError.line,
                                                     rawLog: fileLineError.rawLog, projectDir: projectDir)
                    // XeTeX prints the same error once per font command and again on later passes.
                    if !items.contains(where: { $0.message == item.message && $0.line == item.line }) { items.append(item) }
                } else {
                    items.append(fileLineError)
                }
            }
            i += 1
        }

        return Self.explainingPendingBibliography(Self.lendFollowOnLocations(items, projectDir: projectDir),
                                                  lines: lines)
    }

    /// pdflatex's last words after an error it cannot recover from in nonstop mode: `Emergency
    /// stop.`, `==> Fatal error occurred, no output PDF file produced!`, `job aborted`. They are
    /// the consequence of the error before them, never a separate problem to fix.
    public static func isFollowOnError(_ message: String) -> Bool {
        let m = message.trimmingCharacters(in: .whitespaces)
        return m.hasPrefix("Emergency stop") || m.contains("==> Fatal error occurred")
            || m.localizedCaseInsensitiveContains("job aborted")
    }

    /// A `! LaTeX Error: File `x.sty' not found.` is followed by TeX's prompt and then the
    /// emergency stop, so the scan for its `l.N` line meets the next `!` (or, with
    /// -file-line-error, `./main.tex:3: Emergency stop.`) first and the real error is left with no
    /// file or line, while the follow-on carries both. Anything that shows "the error at line N"
    /// then named the emergency stop instead of the missing file. Give the real error the
    /// follow-on's location; for a missing package, the `\usepackage` line itself, since TeX has
    /// already read ahead to the next line when it gives up.
    static func lendFollowOnLocations(_ items: [DiagnosticItem], projectDir: URL) -> [DiagnosticItem] {
        var out = items
        var lastReal: Int?
        for i in out.indices where out[i].severity == .error {
            guard isFollowOnError(out[i].message) else { lastReal = i; continue }
            guard let r = lastReal, out[r].line == nil, let line = out[i].line else { continue }
            let real = out[r]
            let file = real.file ?? out[i].file
            var refined = line
            if let pkg = real.missingPackage, PackageNameCheck.filename(forMissingPackage: pkg) == pkg + ".sty",
               let file, let text = try? String(contentsOf: projectDir.appendingPathComponent(file), encoding: .utf8),
               let usepackage = PackageNameCheck.usePackageLine(naming: pkg, in: text) {
                refined = usepackage
            }
            out[r] = DiagnosticItem(severity: real.severity, message: real.message, plainMessage: real.plainMessage,
                                    file: file, line: refined, rawLog: real.rawLog, column: real.column,
                                    missingPackage: real.missingPackage, needsTexInstall: real.needsTexInstall)
            lastReal = nil
        }
        return out
    }

    /// `[\directlua]:1: module 'x' not found:` or `<path>.lua:7: module 'x' not found:`, which LuaTeX
    /// prints without a leading `!`. A Lua module a package needs is not installed; the fix is the
    /// TeX Live package that ships `x.lua`, so the diagnostic carries `missingPackage = "x.lua"`.
    /// A `.lua` path outside the project (a TeX Live file) gets no file or line, like any package file.
    private static let luaModuleLine = try! NSRegularExpression(
        pattern: #"^(?:\[\\directlua\]|(.+\.lua)):(\d+): (module '([A-Za-z0-9_\-]+)' not found:)"#)

    private func parseLuaModuleError(at index: Int, in lines: [String], projectDir: URL) -> DiagnosticItem? {
        let line = lines[index]
        guard line.contains("module '"),
              let m = Self.luaModuleLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let msgRange = Range(m.range(at: 3), in: line), let nameRange = Range(m.range(at: 4), in: line)
        else { return nil }
        let name = String(line[nameRange])
        let message = String(line[msgRange])
        var file: String? = nil
        var lineNum: Int? = nil
        if let pathRange = Range(m.range(at: 1), in: line) {
            let path = String(line[pathRange])
            // Relative names must also exist in the project: a name TeX printed relative to some
            // other directory is not clickable here.
            let exists = path.hasPrefix("/")
                || FileManager.default.fileExists(atPath: projectDir.appendingPathComponent(path).path)
            if exists, Self.isInsideProject(path, projectDir: projectDir) {
                file = path
                lineNum = Range(m.range(at: 2), in: line).flatMap { Int(line[$0]) }
            }
        } else {
            // `[\directlua]`: the document called require(); TeX reports `l.N` a few lines later.
            file = findNearestFile(before: index, in: lines, projectDir: projectDir)
            var j = index + 1
            while j < lines.count, j <= index + 30, !lines[j].hasPrefix("!") {
                if lines[j].hasPrefix("l.") {
                    lineNum = Int(lines[j].dropFirst(2).prefix { $0.isNumber })
                    break
                }
                j += 1
            }
        }
        let plain = String(localized: "A Lua module that LuaLaTeX needs, \(name), is not installed. Install the TeX Live package that provides \(name).lua (the install button does this), then build again.")
        return DiagnosticItem(severity: .error, message: message, plainMessage: plain, file: file, line: lineNum,
                              rawLog: line, column: nil, missingPackage: "\(name).lua")
    }

    private func parseFileLineError(_ line: String, projectDir: URL) -> DiagnosticItem? {
        let pattern = LaTeXPatterns.logFileLine
        let range = NSRange(line.startIndex..., in: line)
        guard let match = pattern.firstMatch(in: line, range: range) else { return nil }

        let rawFile = Range(match.range(at: 1), in: line).map { String(line[$0]) }
        let msg = Range(match.range(at: 3), in: line).map { String(line[$0]) } ?? ""
        // An error raised inside TeX's own packages (/usr/local/texlive/.../hyperref.sty:4072) is
        // reported, but not as a place in the user's document: its line means nothing to them, and
        // a file there would offer click-to-open and "Fix with AI" on the installation's own files.
        let file = rawFile.flatMap { Self.isInsideProject($0, projectDir: projectDir) ? $0 : nil }
        let lineNum = file == nil ? nil : Range(match.range(at: 2), in: line).flatMap { Int(line[$0]) }

        return DiagnosticItem(
            severity: msg.lowercased().contains("warning") ? .warning : .error,
            message: msg,
            plainMessage: translateError(msg),
            file: file,
            line: lineNum,
            rawLog: line,
            column: nil,
            missingPackage: Self.missingStyleFile(in: msg, projectDir: projectDir)
        )
    }

    /// True when `path` (as a TeX log prints it) is a file of the project: relative paths are, and
    /// an absolute path is when it resolves under `projectDir`. Symlinks are resolved on both sides
    /// so /tmp and /private/tmp compare equal.
    public static func isInsideProject(_ path: String, projectDir: URL) -> Bool {
        // Lua and TeX shorten a long chunk name to `...tail.lua`: that is a tree file whose head was
        // cut off, never a project path.
        if path.hasPrefix("...") { return false }
        guard path.hasPrefix("/") else { return !path.hasPrefix("../") && !path.contains("/../") }
        let root = normalized(projectDir)
        let target = normalized(URL(fileURLWithPath: path))
        return target == root || target.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    /// resolvingSymlinksInPath leaves a path that does not exist alone and drops "/private" from
    /// one that does, so /tmp and /private/tmp are folded together by hand.
    private static func normalized(_ url: URL) -> String {
        var p = url.resolvingSymlinksInPath().standardizedFileURL.path
        for top in ["/private/tmp", "/private/var", "/private/etc"] where p == top || p.hasPrefix(top + "/") {
            p = String(p.dropFirst("/private".count))
        }
        return p
    }

    /// `Package biblatex Error: Style 'sbl' not found.` names a style file (`sbl.bbx`) that lives
    /// in a CTAN package. Returned so the Install button can ask tlmgr for whichever package
    /// ships it. A style the project carries itself is not missing, so it returns nil.
    static func missingStyleFile(in message: String, projectDir: URL) -> String? {
        guard message.contains("biblatex Error"),
              let r = message.range(of: #"Style ['`]([^'`]+)['`] not found"#, options: .regularExpression)
        else { return nil }
        let style = message[r]
            .replacingOccurrences(of: "Style ", with: "")
            .replacingOccurrences(of: " not found", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "'`"))
        guard !style.isEmpty, !style.contains("/") else { return nil }
        let local = projectDir.appendingPathComponent("\(style).bbx").path
        return FileManager.default.fileExists(atPath: local) ? nil : "\(style).bbx"
    }

    private static let nearestFilePattern = LaTeXPatterns.logTexFile

    private func findNearestFile(before index: Int, in lines: [String], projectDir: URL) -> String? {
        let startIdx = max(0, index - 20)
        for i in stride(from: index, through: startIdx, by: -1) {
            let line = lines[i]
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            if let match = Self.nearestFilePattern.firstMatch(in: line, range: fullRange),
               match.numberOfRanges > 1,
               let captureRange = Range(match.range(at: 1), in: line) {
                return String(line[captureRange])
            }
        }
        return nil
    }

    /// The font name in fontspec's `The font "X" cannot be found` message, read from the lines that
    /// follow a `Package fontspec Error:` line (the text is wrapped after `(fontspec)` prefixes).
    static func missingFontName(in lines: [String], from index: Int) -> String? {
        guard lines[index].contains("Package fontspec Error") else { return nil }
        for j in index..<min(lines.count, index + 4) {
            if let r = lines[j].range(of: #"The font "([^"]+)" cannot be found"#, options: .regularExpression) {
                let quoted = lines[j][r]
                guard let open = quoted.firstIndex(of: "\""), let close = quoted.lastIndex(of: "\""), open < close
                else { return nil }
                return String(quoted[quoted.index(after: open)..<close])
            }
        }
        return nil
    }

    /// XeTeX's follow-on to a missing fontspec font: `Font TU/DavidCLM(0)/m/n/10="David CLM/OT" at
    /// 10.0pt not loadable: Metric (TFM) file or installed font not found.` Returns `David CLM`, so
    /// it folds into the fontspec error instead of counting as a second error at `\begin{document}`.
    static func notLoadableFontName(in message: String) -> String? {
        guard message.contains("not loadable"),
              let r = message.range(of: #"="([^"]+?)(?:/[A-Z]{2,3})?" at "#, options: .regularExpression)
        else { return nil }
        var name = String(message[r].dropFirst(2).dropLast(5))
        if let slash = name.lastIndex(of: "/"), name[name.index(after: slash)...].allSatisfy({ $0.isUppercase }) {
            name = String(name[..<slash])
        }
        return name.isEmpty ? nil : name
    }

    /// fontspec loads fonts when `\begin{document}` starts, so TeX reports the missing font there.
    /// The line that asked for it is the first uncommented line of the same file that names the
    /// font; when none does (the request is in another file), the reported line stays.
    static func fontNotFoundItem(font: String, at file: String?, line: Int?, rawLog: String?,
                                 projectDir: URL) -> DiagnosticItem {
        var requested = line
        if let file, let text = try? String(contentsOf: projectDir.appendingPathComponent(file), encoding: .utf8) {
            requested = fontRequestLine(font: font, in: text) ?? line
        }
        return DiagnosticItem(
            severity: .error,
            message: "Package fontspec Error: The font \"\(font)\" cannot be found",
            plainMessage: String(localized: "Font \(font) is not installed. Install it on this Mac, or change the font name where the document sets it."),
            file: file, line: requested, rawLog: rawLog, column: nil)
    }

    /// 1-based number of the first line before `\begin{document}` that has `font` in braces or
    /// quotes and is not a comment. Nil if there is none.
    static func fontRequestLine(font: String, in text: String) -> Int? {
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("%") { continue }
            if trimmed.contains("\\begin{document}") { return nil }
            if raw.contains("{\(font)}") || raw.contains("\"\(font)\"") { return i + 1 }
        }
        return nil
    }

    private func translateError(_ msg: String) -> String {
        let lower = msg.lowercased()
        if lower.contains("undefined control sequence") {
            return "Unknown LaTeX command. Check for typos in command name."
        } else if lower.contains("missing $ inserted") {
            // The single most common LaTeX error, and it is not about braces at all. The old
            // catch-all `missing … inserted` rule sent people hunting for an unmatched brace.
            return "Math-only markup outside math mode. Something like _ ^ \\alpha or \\frac "
                 + "needs $…$ around it — or an earlier $ was never closed."
        } else if lower.contains("missing number") {
            return "A number or length was expected here. Check for an empty or malformed "
                 + "argument, such as \\vspace{} or a length missing its unit."
        } else if lower.contains("missing \\endcsname inserted") {
            return "A command name was built from something that is not a name — often a stray "
                 + "\\ inside \\newcommand, or a \\csname without a matching \\endcsname."
        } else if lower.contains("missing \\right") {
            return "\\left has no matching \\right. Every \\left needs one, even \\right."
        } else if lower.contains("missing \\endgroup inserted") {
            return "A group was left open — often an environment that ends before its contents do."
        } else if lower.contains("missing") && lower.contains("inserted") {
            // Only the genuinely brace-shaped ones reach here now.
            return "Missing brace or bracket. Check for unmatched { } or [ ]."
        } else if lower.contains("undefined references") || lower.contains("reference") && lower.contains("undefined") {
            return "Reference not found. Run a full compile or check \\label spelling."
        } else if lower.contains("citation") && lower.contains("undefined") {
            return "Citation key not found in bibliography."
        } else if lower.contains("capacity exceeded") {
            // "! TeX capacity exceeded, sorry [input stack size=10000]." reads like "the document
            // is too big"; it is nearly always a macro that calls itself.
            if lower.contains("main memory") {
                return "TeX ran out of memory. Usually a very large TikZ/pgfplots figure, "
                     + "or a macro that calls itself."
            }
            return "TeX ran out of room, almost always because a macro calls itself without end."
        } else if lower.contains("infinite glue shrinkage") {
            // "! Infinite glue shrinkage found in box being split." and its siblings: a space
            // with "minus 1fil" or "minus 1fill". TeX has already made it finite and continued.
            return "A space can shrink without limit (minus 1fil or minus 1fill). "
                 + "Give it a finite shrink, such as minus 1pt, or use \\vfill."
        } else if lower.contains("not loadable") {
            // "! Font … not loadable: Metric (TFM) file not found." is about a font, not a project
            // file; the generic "check file path" line below sent people looking in the wrong place.
            return "A font could not be loaded. Its font package is not installed in TeX, "
                 + "or the font name is misspelled."
        } else if lower.contains("file not found") || lower.contains("no such file") {
            return "File not found. Check file path and name."
        } else if lower.contains("environment") && lower.contains("undefined") {
            return "Unknown environment name. Check \\begin{...} spelling."
        } else if lower.contains("wrong dvi mode driver option") || lower.contains("backend request inconsistent with engine") {
            // A leftover from a latex + dvips workflow: `\documentclass[dvips]{beamer}` hands the
            // driver to hyperref, graphics, xcolor and pgf, and a PDF engine refuses it.
            return "The document asks for a DVI driver (usually dvips) that cannot be used when "
                 + "building a PDF directly. Delete dvips, dvipdfm or dvipdfmx from the options of "
                 + "\\documentclass (and of hyperref, graphicx or xcolor) and rebuild."
        } else if lower.contains("biblatex error"), lower.contains("style"), lower.contains("not found") {
            return "biblatex cannot find this bibliography style, so it is not installed. "
                 + "Use the Install button to fetch it, or check the spelling of style= in \\usepackage[...]{biblatex}."
        } else if lower.contains("package") {
            return "Package error. Check \\usepackage{} declarations."
        } else if lower.contains("misplaced") {
            return "Command used in wrong context."
        } else if lower.contains("runaway argument") {
            return "Runaway argument — likely a missing closing brace }."
        }
        return msg
    }

    private func translateWarning(_ msg: String) -> String {
        let lower = msg.lowercased()
        if lower.contains("overfull") { return "Text overflows the margin (overfull \\hbox)." }
        if lower.contains("underfull") { return "Too much space in line (underfull \\hbox)." }
        if lower.contains("reference") && lower.contains("undefined") { return "Cross-reference not resolved yet." }
        if lower.contains("citation") && lower.contains("undefined") { return "Citation key missing in .bib file." }
        if lower.contains("multiply defined") { return "Label defined more than once." }
        if lower.contains("no \\author") { return "No \\author command found." }
        if lower.contains("empty bibliography") { return "Bibliography is empty." }
        return msg
    }
}
