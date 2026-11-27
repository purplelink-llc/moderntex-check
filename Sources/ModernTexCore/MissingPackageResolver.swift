import Foundation

/// Detects missing TeX inputs (`.sty`/`.cls`) referenced in a compile log so the app can
/// auto-install the corresponding TeX Live package and recompile. Pure log parsing — the
/// filename→package mapping (`tlmgr search`) and installation are handled by `TexSetupService`.
public final class MissingPackageResolver {

    public init() {}

    public enum Kind: String, Sendable {
        case style   // .sty  (\usepackage)
        case `class` // .cls  (\documentclass)
        case lua     // .lua  (a Lua module a LuaLaTeX package requires)
    }

    public struct MissingItem: Equatable, Hashable, Sendable {
        public let filename: String   // e.g. "tikz.sty"
        public let kind: Kind
        /// Best-effort package guess (filename without extension). The authoritative mapping
        /// comes from `tlmgr search --global --file`, but this is a useful fallback/seed.
        public var guessedPackage: String {
            (filename as NSString).deletingPathExtension
        }
        public init(filename: String, kind: Kind) {
            self.filename = filename
            self.kind = kind
        }
    }

    // Matches the canonical TeX "file not found" diagnostics, e.g.:
    //   ! LaTeX Error: File `tikz.sty' not found.
    //   ! LaTeX Error: File `IEEEtran.cls' not found.
    //   LaTeX Error: File `foo.sty' not found
    private static let fileNotFound = try! NSRegularExpression(
        pattern: #"File [`'"]([^`'"]+\.(sty|cls))['"] not found"#)

    // LuaTeX reports a missing Lua module as, for example:
    //   ...unibidi-lua-interface.lua:7: module 'luakeyval' not found:
    // The module name is the file `luakeyval.lua`. Plain names only; a dotted name would be a path.
    private static let luaModuleNotFound = try! NSRegularExpression(
        pattern: #"module ['"]([A-Za-z0-9_\-]+)['"] not found"#)

    //   Package biblatex Error: Style 'sbl' not found.
    private static let styleNotFound = try! NSRegularExpression(
        pattern: #"biblatex Error: Style [`']([A-Za-z0-9_\-]+)['`] not found"#)

    //   I couldn't open style file agsm.bst        (bibtex, via latexmk's output)
    private static let bstNotFound = try! NSRegularExpression(
        pattern: #"I couldn't open style file ([A-Za-z0-9_.\-]+\.bst)"#)

    // kpathsea/pdftex style: `! kpathsea: ... tikz.sty` is less reliable, so we focus on the
    // canonical LaTeX message above, which is emitted for both .sty and .cls.

    /// The `NAME.lua` file for a `module 'NAME' not found` message, or nil if `message` has none.
    public static func luaModuleFile(in message: String) -> String? {
        let ns = message as NSString
        guard let m = luaModuleNotFound.firstMatch(in: message, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1)) + ".lua"
    }

    /// Extract the set of missing `.sty`/`.cls` inputs from a compile log, de-duplicated and
    /// preserving first-seen order.
    public func missingItems(in log: String, projectDir: URL? = nil) -> [MissingItem] {
        let ns = log as NSString
        var seen = Set<String>()
        var items: [MissingItem] = []
        for m in Self.fileNotFound.matches(in: log, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let filename = ns.substring(with: m.range(at: 1))
            guard seen.insert(filename).inserted else { continue }
            let kind: Kind = filename.lowercased().hasSuffix(".cls") ? .class : .style
            items.append(MissingItem(filename: filename, kind: kind))
        }
        // TeX wraps log lines at 79 characters, which can cut `module 'luakeyval' not found:` in two.
        let unwrapped = CompileService.rejoinWrappedFileLineErrors(log.components(separatedBy: "\n"))
            .joined(separator: "\n")
        let uns = unwrapped as NSString
        for m in Self.luaModuleNotFound.matches(in: unwrapped, range: NSRange(location: 0, length: uns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let name = uns.substring(with: m.range(at: 1))
            // The project's own Lua module (`require("mymod")` with mymod.lua beside the document)
            // is not a TeX Live package.
            if let dir = projectDir, FileManager.default.fileExists(atPath: dir.appendingPathComponent(name + ".lua").path) { continue }
            let filename = name + ".lua"
            guard seen.insert(filename).inserted else { continue }
            items.append(MissingItem(filename: filename, kind: .lua))
        }
        // biblatex reports an uninstalled style as `Style 'sbl' not found`, not as a file. The
        // style is a `.bbx` file, so tlmgr is asked for whichever package ships it.
        for m in Self.styleNotFound.matches(in: log, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let filename = ns.substring(with: m.range(at: 1)) + ".bbx"
            guard seen.insert(filename).inserted else { continue }
            items.append(MissingItem(filename: filename, kind: .style))
        }
        // bibtex names a missing `\bibliographystyle` file. agsm.bst ships in TeX Live's
        // `harvard` package, so the file, not its stem, is what tlmgr is asked about.
        for m in Self.bstNotFound.matches(in: log, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges > 1 else { continue }
            let filename = ns.substring(with: m.range(at: 1))
            guard seen.insert(filename).inserted else { continue }
            items.append(MissingItem(filename: filename, kind: .style))
        }
        return items
    }

    /// Convenience: true when the log contains at least one resolvable missing package.
    public func hasMissingPackages(in log: String) -> Bool {
        !missingItems(in: log).isEmpty
    }

    /// Parse the package name(s) from `tlmgr search --global --file "/name.sty"` output.
    /// tlmgr prints lines like:
    ///   tikz:
    ///       texmf-dist/tex/latex/pgf/frontendlayer/tikz.sty
    /// The package is the line ending in ':' with no leading whitespace.
    ///
    /// A package that carries the file only under `doc/` or `source/` (an example copy) is not
    /// the one to install: `IEEEtran.bst` is listed first under `confproc`, whose copy is an
    /// example, and only then under `ieeetran`. Such packages are dropped when a package installs
    /// the file for real, and kept last otherwise.
    public func packageNames(fromTlmgrSearch output: String, forFile filename: String) -> [String] {
        var real: [String] = []
        var docOnly: [String] = []
        let base = "/" + filename
        var current: String? = nil
        for line in output.components(separatedBy: .newlines) {
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") && line.hasSuffix(":") {
                current = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            } else if line.contains(base) || line.hasSuffix("/" + filename) {
                guard let pkg = current else { continue }
                let path = line.trimmingCharacters(in: .whitespaces)
                let isExample = path.contains("texmf-dist/doc/") || path.contains("texmf-dist/source/")
                if isExample {
                    if !docOnly.contains(pkg) { docOnly.append(pkg) }
                } else if !real.contains(pkg) {
                    real.append(pkg)
                }
            }
        }
        return real.isEmpty ? docOnly : real
    }
}
