import Foundation

/// The part of a project's `latexmkrc` / `.latexmkrc` that ModernTex can honour without running it.
///
/// latexmk runs with `-norc` (see `CompileProfile.commandLine`): an rc file is Perl, and letting
/// latexmk read it lets a downloaded project execute code on the first build. But many university
/// thesis templates keep their class and style files in a subfolder and use the rc file only to
/// put that folder on TeX's search path, e.g. the Georgia State CAS dissertation:
///
///     ensure_path( 'TEXINPUTS', './Styles//' );
///
/// With `-norc` that line is lost and the build stops on "File `gsudiss.cls' not found". This type
/// reads the file as TEXT and accepts a narrow, inert subset, one statement per line:
///
/// - `ensure_path('TEXINPUTS' | 'BIBINPUTS' | 'BSTINPUTS', '<relative path>[//]', ...);`
/// - `$ENV{'TEXINPUTS'} = '<relative>[:<relative>...]:' . ($ENV{'TEXINPUTS'} || '');`
///   (the same three variables; the `. $ENV{...}` tail and its `||`/`//` default are optional)
/// - `$pdf_mode = 1|4|5;` (read by `CompileProfileService.engineFromLatexmkrc`)
///
/// Every path must be relative, free of `..`, made of plain characters (no `$`, `@`, backslash,
/// quote, `:`, `~`, `{`), and must resolve, symlinks followed, to a folder inside the project.
/// Nothing is ever evaluated: a line that does anything else, or a path that fails a check, is not
/// honoured and is listed in `ignoredLines` so the build can say so.
///
/// The variables only change where TeX, BibTeX and biber LOOK for files. Reading is not a new
/// capability (a document can already `\input` an absolute path); nothing here names a program or
/// a place to write.
public struct LatexmkrcSettings: Equatable, Sendable {

    public static let searchVariables = ["TEXINPUTS", "BIBINPUTS", "BSTINPUTS"]

    /// Project-relative folders per variable, in file order, normalised to `./<path>` with a
    /// trailing `//` kept (kpathsea's "and every subfolder").
    public var searchPaths: [String: [String]] = [:]
    /// Code lines (not blank, not comments) that were not honoured, trimmed, in file order.
    public var ignoredLines: [String] = []
    /// The rc file these came from, nil when the project has none.
    public var fileName: String?

    public init() {}

    /// The variables to set on a TeX, latexmk, biber or bibtex process whose working directory is
    /// the project folder. The project's folders come first; the inherited value, or an empty
    /// element when there is none, keeps kpathsea's default search path after them.
    public func environment(inheriting base: [String: String]) -> [String: String] {
        var env: [String: String] = [:]
        for variable in Self.searchVariables {
            guard let paths = searchPaths[variable], !paths.isEmpty else { continue }
            env[variable] = paths.joined(separator: ":") + ":" + (base[variable] ?? "")
        }
        return env
    }

    /// The same folders as absolute paths, for a process that does NOT run in the project folder
    /// (bibtex run inside a separate output directory). Empty when the project's own location holds
    /// a character kpathsea reads specially, since such a path cannot be quoted.
    public func absoluteEnvironment(projectDir: URL, inheriting base: [String: String]) -> [String: String] {
        let root = projectDir.standardizedFileURL.path
        guard LatexmkrcParser.isKpathseaSafe(root) else { return [:] }
        var copy = self
        for (variable, paths) in searchPaths {
            copy.searchPaths[variable] = paths.map { root + "/" + $0.dropFirst(2) }
        }
        return copy.environment(inheriting: base)
    }
}

public enum LatexmkrcParser {

    /// latexmk's own names for a project rc file, in the order it reads them.
    public static let fileNames = ["latexmkrc", ".latexmkrc"]

    /// Reads the rc files in `projectDir` (the folder latexmk runs in). Never executes them.
    public static func load(projectDir: URL) -> LatexmkrcSettings {
        var merged = LatexmkrcSettings()
        for name in fileNames {
            let url = projectDir.appendingPathComponent(name)
            // A huge file is not a search-path rc file; do not read megabytes on every build.
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  (attrs[.size] as? Int ?? 0) <= 256 * 1024,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parsed = parse(text, projectDir: projectDir)
            for (variable, paths) in parsed.searchPaths {
                merged.searchPaths[variable, default: []].append(contentsOf: paths)
            }
            merged.ignoredLines.append(contentsOf: parsed.ignoredLines)
            merged.fileName = merged.fileName ?? name
        }
        return merged
    }

    /// Parses rc text. `projectDir` is used to check that every folder exists inside the project.
    public static func parse(_ text: String, projectDir: URL) -> LatexmkrcSettings {
        var settings = LatexmkrcSettings()
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            // No accepted statement can contain `#` (paths may not), so a `#` starts a comment.
            let code = String(trimmed.prefix { $0 != "#" }).trimmingCharacters(in: .whitespaces)
            if isPdfMode(code) { continue }
            if let (variable, paths) = searchPathStatement(code),
               let accepted = validated(paths, projectDir: projectDir) {
                settings.searchPaths[variable, default: []].append(contentsOf: accepted)
                continue
            }
            settings.ignoredLines.append(trimmed)
        }
        return settings
    }

    // MARK: - Statements

    static func isPdfMode(_ code: String) -> Bool {
        code.range(of: #"^\$pdf_mode\s*=\s*[1-5]\s*;?$"#, options: .regularExpression) != nil
    }

    private static let variableAlternation = LatexmkrcSettings.searchVariables.joined(separator: "|")

    /// `ensure_path('VAR', 'p1', "p2");` with nothing else on the line.
    private static let ensurePathPattern = try! NSRegularExpression(pattern:
        #"^ensure_path\s*\(\s*(['"])("# + variableAlternation + #")\1\s*((?:,\s*(?:'[^'"]*'|"[^'"]*")\s*)+),?\s*\)\s*;?$"#)

    /// `$ENV{'VAR'} = 'p1:p2:' [. ( $ENV{'VAR'} [|| ''] )];` where the literal is the only value taken.
    private static let envAssignPattern = try! NSRegularExpression(pattern:
        #"^\$ENV\s*\{\s*(['"]?)("# + variableAlternation + #")\1\s*\}\s*=\s*(?:'([^'"]*)'|"([^'"]*)")"#
        + #"(?:\s*\.\s*(\(?)\s*\$ENV\s*\{\s*(['"]?)\2\6\s*\}\s*(?:(?:\|\||//)\s*(?:''|"")\s*)?(\)?))?\s*;?$"#)

    private static let quotedPattern = try! NSRegularExpression(pattern: #"'([^'"]*)'|"([^'"]*)""#)

    /// The variable and raw paths of an accepted statement, before any path check.
    static func searchPathStatement(_ code: String) -> (String, [String])? {
        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)
        let text = { (r: NSRange) -> String? in r.location == NSNotFound ? nil : ns.substring(with: r) }
        if let m = ensurePathPattern.firstMatch(in: code, range: full) {
            let variable = ns.substring(with: m.range(at: 2))
            let list = ns.substring(with: m.range(at: 3)) as NSString
            let paths = quotedPattern.matches(in: list as String, range: NSRange(location: 0, length: list.length)).map {
                list.substring(with: $0.range(at: 1).location != NSNotFound ? $0.range(at: 1) : $0.range(at: 2))
            }
            return (variable, paths)
        }
        if let m = envAssignPattern.firstMatch(in: code, range: full) {
            // `( $ENV{..}` with no closing `)`, or the reverse, is not this form.
            guard (text(m.range(at: 5)) ?? "").isEmpty == (text(m.range(at: 7)) ?? "").isEmpty else { return nil }
            let variable = ns.substring(with: m.range(at: 2))
            let literal = text(m.range(at: 3)) ?? text(m.range(at: 4)) ?? ""
            // Empty elements (`a::b`, a trailing `:`) stand for the default path, which is always kept.
            return (variable, literal.split(separator: ":").map(String.init))
        }
        return nil
    }

    // MARK: - Paths

    /// Letters, digits, space and `_ . / + -`. Leaves out everything Perl interpolates in a
    /// double-quoted string (`$ @ \`) and everything kpathsea reads specially (`: ; $ ! { } , ~`).
    private static let allowedPathCharacters: CharacterSet =
        CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _./+-"))

    static func isKpathseaSafe(_ path: String) -> Bool {
        !path.isEmpty && path.unicodeScalars.allSatisfy { allowedPathCharacters.contains($0) }
    }

    /// All of `paths`, normalised, or nil when any one fails: a statement is honoured whole or not
    /// at all, so the notice never hides half of a line.
    static func validated(_ paths: [String], projectDir: URL) -> [String]? {
        guard !paths.isEmpty else { return nil }
        var out: [String] = []
        for path in paths {
            guard let normalised = validatedPath(path, projectDir: projectDir) else { return nil }
            out.append(normalised)
        }
        return out
    }

    static func validatedPath(_ raw: String, projectDir: URL) -> String? {
        var path = raw.trimmingCharacters(in: .whitespaces)
        guard isKpathseaSafe(path), !path.hasPrefix("/") else { return nil }
        let recursive = path.hasSuffix("//")
        while path.hasSuffix("/") { path.removeLast() }
        // A `//` anywhere else is a kpathsea subdirectory pattern, not a plain folder.
        guard !path.contains("//") else { return nil }
        let components = path.split(separator: "/").filter { $0 != "." }
        guard !components.contains("..") else { return nil }
        let relative = components.joined(separator: "/")

        // Real containment: resolve symlinks on both sides, as `isSafeOutputDirectory` does. A
        // folder named Styles that is a symlink to /usr/local passes every textual test.
        let root = projectDir.standardizedFileURL.resolvingSymlinksInPath().path
        let target = (relative.isEmpty ? projectDir : projectDir.appendingPathComponent(relative))
            .standardizedFileURL.resolvingSymlinksInPath().path
        guard target == root || target.hasPrefix(root + "/") else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target, isDirectory: &isDir), isDir.boolValue else { return nil }

        return (relative.isEmpty ? "." : "./" + relative) + (recursive ? "//" : "")
    }
}
