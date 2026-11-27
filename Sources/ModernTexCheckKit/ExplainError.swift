import Foundation
import ModernTexCore

/// `explain_error`: reads a TeX build log (or a single error message) and says, for each error and
/// warning, where it is and how to fix it. The log parser and the 42 known-error fixes are the ones
/// ModernTex shows in its own error list; the wording is made editor-neutral by `Neutralizer`.
enum ExplainError {
    static let definition = Tools.Definition(
        name: "explain_error",
        title: "Explain a LaTeX error",
        description: """
        Explain the errors and warnings in a LaTeX build log, or one pasted error message, with \
        concrete fix steps. Pass the log text, or the absolute path to a .log or .blg file. For each \
        problem it gives the source file and line, the matching log line, the source line's text when \
        it can read it, and the steps that fix that class of error (undefined control sequences, \
        missing files and packages, runaway arguments, biber and bibtex failures, font and capacity \
        errors, and more). Reads files only; never compiles and needs no TeX install.
        """,
        inputSchema: Tools.schema([
            "log": Tools.prop("string", "The build log text, or a single error message such as \"! Undefined control sequence.\""),
            "log_path": Tools.prop("string", "Absolute path to a .log, .blg or .txt file. Used when log is not given."),
            "source_path": Tools.prop("string", "Absolute path to the root .tex file, so source lines can be quoted and relative file names resolved."),
            "line": Tools.prop("integer", "Source line of a single pasted message, when the message has no l.<n> line."),
            "file": Tools.prop("string", "Source file name of a single pasted message."),
            "max_items": Tools.prop("integer", "Most problems to report, errors first (default 15, at most 100)."),
        ]),
        handler: run)

    static func run(_ args: Arguments) -> ToolResult {
        Tools.guarded {
            let logText: String
            var folder: URL?
            if let log = args.string("log") {
                logText = log
            } else if let path = args.string("log_path") {
                let read = try FileInput.read(path, as: .log)
                logText = read.text
                folder = read.url.deletingLastPathComponent()
            } else {
                return ToolResult("Pass log (the log text or an error message) or log_path (an absolute path to a .log file).", isError: true)
            }
            var source: (url: URL, text: String)?
            if let sp = args.string("source_path") {
                source = try FileInput.read(sp, as: .tex)
                folder = source!.url.deletingLastPathComponent()
            }
            let limit = min(max(args.int("max_items") ?? 15, 1), 100)
            // A pasted log has no project: /var/empty (always empty on macOS) means no file resolves.
            let projectDir = folder ?? URL(fileURLWithPath: "/var/empty", isDirectory: true)
            let items = CompileService().parseLog(logText, projectDir: projectDir)
            if items.isEmpty {
                return single(logText, args: args, source: source)
            }
            return report(items, logText: logText, projectDir: projectDir, source: source, limit: limit)
        }
    }

    /// No `!` error or LaTeX warning in the text: treat it as one pasted message.
    static func single(_ text: String, args: Arguments, source: (url: URL, text: String)?) -> ToolResult {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^!\s*"#, with: "", options: .regularExpression)
        let line = args.int("line")
        let fileName = args.string("file") ?? source?.url.lastPathComponent ?? "the document"
        let lineText = line.flatMap { n in source.flatMap { TexProject.lineText(n, in: $0.text) } }
        guard message.count <= 4000,
              let steps = KnownErrorAdvice.steps(message: message, line: line ?? 0, fileName: fileName, lineText: lineText)
        else {
            return ToolResult("""
            No TeX error or LaTeX warning was found in this text, and it does not match a known error class. \
            Pass the whole .log file (log_path), which holds the "!" error lines and the l.<n> source lines \
            this tool reads.
            """)
        }
        var out = ["Error: \(message.components(separatedBy: "\n").first ?? message)"]
        if let line, line > 0 { out.append("Where: \(place(fileName, line))") }
        if let lineText, !lineText.isEmpty { out.append("Source: \(lineText)") }
        var editorHelps = false
        out.append("Fix:")
        for step in steps {
            let r = Neutralizer.rewrite(step)
            editorHelps = editorHelps || r.editorHelps
            if !r.text.isEmpty { out.append("- \(r.text)") }
        }
        if editorHelps { out.append(EditorNote.packageInstall) }
        return ToolResult(out.joined(separator: "\n"))
    }

    static func report(_ all: [DiagnosticItem], logText: String, projectDir: URL,
                       source: (url: URL, text: String)?, limit: Int) -> ToolResult {
        var seen = Set<String>()
        let items = all.filter { seen.insert("\($0.severity.rawValue)|\($0.message)|\($0.file ?? "")|\($0.line ?? -1)").inserted }
            .enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
        let errors = items.filter { $0.severity == .error }.count
        let warnings = items.filter { $0.severity == .warning }.count
        let notes = items.count - errors - warnings

        var counts: [String] = []
        if errors > 0 { counts.append(plural(errors, "error")) }
        if warnings > 0 { counts.append(plural(warnings, "warning")) }
        if notes > 0 { counts.append(plural(notes, "note")) }
        var out = ["Found \(counts.joined(separator: ", ")) in the log."]
        if items.count > limit { out[0] += " Showing the first \(limit), errors first." }

        let logLines = logText.components(separatedBy: "\n")
        var fileCache: [String: String] = [:]
        var editorHelps = false
        for (i, item) in items.prefix(limit).enumerated() {
            out.append("")
            let label = item.severity == .error ? "Error" : item.severity == .warning ? "Warning" : "Note"
            out.append("\(i + 1). \(label): \(item.message)")
            var whereParts: [String] = []
            if let file = item.file { whereParts.append(place(file, item.line)) }
            else if let line = item.line, line > 0 { whereParts.append("line \(line)") }
            if let idx = BuildLogLocator.lineIndex(message: item.message, excerpt: item.rawLog, sourceLine: item.line,
                                                   file: item.file, in: logLines) {
                whereParts.append("log line \(idx + 1)")
            }
            if !whereParts.isEmpty { out.append("   Where: \(whereParts.joined(separator: ", "))") }
            let lineText = item.line.flatMap { n in
                sourceText(for: item.file, projectDir: projectDir, source: source, cache: &fileCache)
                    .flatMap { TexProject.lineText(n, in: $0) }
            }
            if let lineText, !lineText.isEmpty { out.append("   Source: \(lineText)") }

            let steps = KnownErrorAdvice.steps(message: item.message, line: item.line ?? 0,
                                               fileName: item.file ?? "the document", lineText: lineText)
                ?? [item.plainMessage]
            var fix: [String] = []
            for step in steps {
                let r = Neutralizer.rewrite(step)
                editorHelps = editorHelps || r.editorHelps || item.missingPackage != nil
                if !r.text.isEmpty, r.text != item.message { fix.append(r.text) }
            }
            if !fix.isEmpty {
                out.append("   Fix:")
                out.append(contentsOf: fix.map { "   - \($0)" })
            }
        }
        if editorHelps { out.append(""); out.append(EditorNote.packageInstall) }
        return ToolResult(out.joined(separator: "\n"))
    }

    /// The source text for a diagnostic's file: the given root when the names match, else the file
    /// resolved inside the project folder. Only TeX source files are read.
    static func sourceText(for file: String?, projectDir: URL, source: (url: URL, text: String)?,
                           cache: inout [String: String]) -> String? {
        guard let file else { return source?.text }
        let relative = file.hasPrefix("./") ? String(file.dropFirst(2)) : file
        if let source, file == source.url.path || relative == source.url.lastPathComponent {
            return source.text
        }
        guard source != nil else { return nil }   // without a source_path there is no folder to trust
        let url: URL
        if file.hasPrefix("/") {
            url = URL(fileURLWithPath: file).standardizedFileURL
            guard url.path.hasPrefix(projectDir.standardizedFileURL.path + "/") else { return nil }
        } else if let resolved = TexProject.resolve(relative, in: projectDir) {
            url = resolved
        } else { return nil }
        if let hit = cache[url.path] { return hit }
        guard (try? FileInput.check(url, as: .tex)) != nil, let text = try? FileInput.text(at: url) else { return nil }
        cache[url.path] = text
        return text
    }
}
