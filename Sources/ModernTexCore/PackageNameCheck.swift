import Foundation

/// What TeX Live says about a file a compile could not find.
public enum MissingPackageAvailability: Equatable, Sendable {
    /// TeX Live ships the file; these packages provide it.
    case inTeXLive(packages: [String])
    /// TeX Live's package database has no file by that name, so `tlmgr install` can only fail.
    /// Almost always a typo in `\usepackage`. `suggestion` is the closest known package name.
    case notInTeXLive(suggestion: String?)
    /// The database could not be asked (no tlmgr, no network, tlmgr failed).
    case unknown

    /// Whether offering `tlmgr install` makes sense. Unknown keeps the old behaviour: try it.
    public var isInstallable: Bool {
        if case .notInTeXLive = self { return false }
        return true
    }
}

/// Checks a missing `.sty` against TeX Live before the app offers to install it, and finds the
/// package the author probably meant when the name does not exist (`graphicsx` → `graphicx`).
///
/// Before this, a misspelled `\usepackage{graphicsx}` produced "1 missing package · Install All":
/// `tlmgr search --global --file /graphicsx.sty` answers with no package (exit 0), the resolver
/// fell back to the bare stem, and `tlmgr install graphicsx` failed.
public enum PackageNameCheck {

    /// The file name tlmgr is asked about for a `DiagnosticItem.missingPackage` value, which is a
    /// bare `.sty` stem ("graphicsx") or an already-suffixed style file ("sbl.bbx").
    public static func filename(forMissingPackage pkg: String) -> String {
        let lower = pkg.lowercased()
        if [".sty", ".cls", ".bbx", ".cbx", ".lua", ".bst"].contains(where: { lower.hasSuffix($0) }) { return pkg }
        return pkg + ".sty"
    }

    /// Classifies the output of `tlmgr search --global --file /<filename>`. `suggest` is only
    /// called when the name is not in TeX Live, so the index of known names is read lazily.
    public static func classify(searchOutput: String, succeeded: Bool, filename: String,
                                suggest: () -> String?) -> MissingPackageAvailability {
        guard succeeded else { return .unknown }
        let packages = MissingPackageResolver().packageNames(fromTlmgrSearch: searchOutput, forFile: filename)
        if !packages.isEmpty { return .inTeXLive(packages: packages) }
        // tlmgr reaching the repository prints this line. Without it, an exit status of 0 with no
        // packages is not proof of absence, so it is not treated as one.
        guard searchOutput.contains("package repository") else { return .unknown }
        return .notInTeXLive(suggestion: suggest())
    }

    // MARK: - Suggestion

    /// The known package name closest to `name`, or nil when nothing is close enough to be a typo.
    /// Names in `commonStyleNames` win ties, in their listed order, so `graphicsx` (one edit from
    /// both `graphicx` and `graphics`) suggests `graphicx`, which is what nearly everyone means.
    public static func suggestion(for name: String, among known: some Sequence<String>) -> String? {
        let query = name.lowercased()
        let limit: Int
        switch query.count {
        case ..<4: return nil          // "tkz" is one edit from too many things to mean any of them
        case 4...5: limit = 1
        default: limit = 2
        }
        var rank: [String: Int] = [:]
        for (i, n) in commonStyleNames.enumerated() where rank[n] == nil { rank[n] = i }

        var best: (name: String, distance: Int, rank: Int)?
        var seen = Set<String>()
        for candidate in commonStyleNames + Array(known) {
            guard seen.insert(candidate).inserted else { continue }
            let lower = candidate.lowercased()
            guard candidate != name, abs(lower.count - query.count) <= limit else { continue }
            let d = editDistance(query, lower)
            guard d <= limit else { continue }
            let r = rank[candidate] ?? Int.max
            if let b = best, (b.distance, b.rank, b.name) <= (d, r, candidate) { continue }
            best = (candidate, d, r)
        }
        return best?.name
    }

    /// Optimal-string-alignment distance: insertions, deletions, substitutions and adjacent
    /// transpositions each cost one, so `grpahicx` is one edit from `graphicx`, not two.
    public static func editDistance(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var d = Array(repeating: Array(repeating: 0, count: t.count + 1), count: s.count + 1)
        for i in 0...s.count { d[i][0] = i }
        for j in 0...t.count { d[0][j] = j }
        for i in 1...s.count {
            for j in 1...t.count {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, s[i - 1] == t[j - 2], s[i - 2] == t[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[s.count][t.count]
    }

    /// Widely used packages, most-meant first where two are one edit apart. Seeds suggestions on
    /// systems whose TeX tree has no readable `ls-R`; the installed tree adds the rest.
    public static let commonStyleNames: [String] = [
        "graphicx", "graphics", "amsmath", "amssymb", "amsthm", "amsfonts", "mathtools", "hyperref",
        "xcolor", "color", "geometry", "booktabs", "tabularx", "longtable", "multirow", "array",
        "caption", "subcaption", "float", "natbib", "biblatex", "cleveref", "url", "xurl",
        "inputenc", "fontenc", "babel", "csquotes", "microtype", "lmodern", "times", "mathptmx",
        "tikz", "pgfplots", "listings", "minted", "algorithm", "algorithmic", "algorithmicx",
        "algpseudocode", "algorithm2e", "enumitem", "setspace", "fancyhdr", "titlesec", "tocloft",
        "appendix", "siunitx", "threeparttable", "makecell", "rotating", "pdflscape", "lscape",
        "wrapfig", "placeins", "afterpage", "authblk", "footmisc", "soul", "ulem", "comment",
        "xspace", "ifthen", "etoolbox", "calc", "verbatim", "fancyvrb", "upquote", "textcomp",
        "bm", "bbm", "dsfont", "mathrsfs", "physics", "units", "nicefrac", "xfrac", "cancel",
        "lipsum", "blindtext", "todonotes", "changes", "framed", "mdframed", "tcolorbox",
        "fontspec", "unicode-math", "polyglossia", "parskip", "indentfirst", "titling", "abstract",
        "nomencl", "glossaries", "acronym", "imakeidx", "makeidx", "hypcap", "bookmark",
        "pdfpages", "epstopdf", "svg", "adjustbox", "dcolumn", "colortbl", "hhline", "arydshln",
        "diagbox", "tabu", "ltxtable", "supertabular", "chngcntr", "amsbsy", "stmaryrd",
        "eucal", "palatino", "helvet", "courier", "newtxtext", "newtxmath", "libertine",
        "sectsty", "marginnote", "sidecap", "floatrow", "endfloat", "lineno", "datetime",
        "datetime2", "fixltx2e", "ragged2e", "multicol", "balance", "cite", "doi", "orcidlink",
        "accents", "esint", "mhchem", "chemfig", "tikz-cd", "forest", "qtree", "circuitikz",
    ]

    // MARK: - Installed names (a local index, no network)

    /// The `.sty` stems listed in a TeX tree's `ls-R` database (kpathsea's file index). Directory
    /// lines end in `:`; every other non-empty line is a file name.
    public static func styleNames(fromLsR text: String, fileExtension ext: String = "sty") -> Set<String> {
        let suffix = "." + ext
        var names = Set<String>()
        text.enumerateLines { line, _ in
            guard line.hasSuffix(suffix), !line.contains("/") else { return }
            names.insert(String(line.dropLast(suffix.count)))
        }
        return names
    }

    /// Reads the `ls-R` of each root. Roots are passed in (never discovered here) so tests can
    /// point this at a temporary folder instead of a real TeX install.
    public static func installedStyleNames(texmfRoots: [URL]) -> Set<String> {
        var names = Set<String>()
        for root in texmfRoots {
            let lsR = root.appendingPathComponent("ls-R")
            guard let text = try? String(contentsOf: lsR, encoding: .utf8) else { continue }
            names.formUnion(styleNames(fromLsR: text))
        }
        return names
    }

    /// The `texmf-dist` folder for a TeX bin directory: `<root>/bin/<arch>` → `<root>/texmf-dist`.
    /// MacTeX's `/Library/TeX/texbin` is a symlink into the dated tree, so symlinks are resolved.
    public static func texmfRoots(forTexBin bin: String) -> [URL] {
        let resolved = URL(fileURLWithPath: bin).resolvingSymlinksInPath()
        let root = resolved.deletingLastPathComponent().deletingLastPathComponent()
        return [root.appendingPathComponent("texmf-dist")]
    }

    // MARK: - The source edit

    /// `\usepackage[opts]{a,b}` / `\RequirePackage{…}`, capturing the name list.
    private static let usePackage = try! NSRegularExpression(
        pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\]\s*)?\{([^}]*)\}"#)

    /// 1-based line of the first uncommented `\usepackage` that names `name`.
    public static func usePackageLine(naming name: String, in content: String) -> Int? {
        for (i, line) in content.components(separatedBy: "\n").enumerated()
        where renamingPackage(name, to: name, inLine: line) != nil {
            return i + 1
        }
        return nil
    }

    /// `line` with `from` replaced by `to` inside a `\usepackage{…}` name list, leaving options,
    /// sibling names and spacing alone. Nil when the line does not load `from` (a comment does not).
    public static func renamingPackage(_ from: String, to: String, inLine line: String) -> String? {
        let code = line.firstUncommentedPercent.map { String(line[..<$0]) } ?? line
        let ns = code as NSString
        for m in usePackage.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            let listRange = m.range(at: 1)
            var parts = ns.substring(with: listRange).components(separatedBy: ",")
            guard let idx = parts.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == from }) else { continue }
            parts[idx] = parts[idx].replacingOccurrences(of: from, with: to)
            let newCode = ns.replacingCharacters(in: listRange, with: parts.joined(separator: ","))
            return newCode + line.dropFirst(code.count)
        }
        return nil
    }
}

private extension String {
    /// Index of the first `%` that starts a comment (not `\%`).
    var firstUncommentedPercent: String.Index? {
        var escaped = false
        for i in indices {
            let c = self[i]
            if c == "%" && !escaped { return i }
            escaped = (c == "\\") && !escaped
        }
        return nil
    }
}

/// Session cache in front of `tlmgr search`. The search reaches the network and takes seconds,
/// and the same missing file is reported on every Live pass until the source changes.
public actor MissingPackageLookup {
    /// Runs `tlmgr search --global --file /<filename>`; nil when there is no tlmgr to run.
    public typealias Search = @Sendable (_ filename: String) async -> (output: String, succeeded: Bool)?

    private let search: Search
    private let knownNames: @Sendable () -> Set<String>
    private var cache: [String: MissingPackageAvailability] = [:]
    private var known: Set<String>?

    public init(search: @escaping Search, knownNames: @escaping @Sendable () -> Set<String>) {
        self.search = search
        self.knownNames = knownNames
    }

    public func availability(of filename: String) async -> MissingPackageAvailability {
        if let cached = cache[filename] { return cached }
        guard let result = await search(filename) else { return Self.builtInAnswer(for: filename) }
        if let cached = cache[filename] { return cached }   // a concurrent lookup finished first
        let stem = (filename as NSString).deletingPathExtension
        let isStyle = (filename as NSString).pathExtension.lowercased() == "sty"
        let availability = PackageNameCheck.classify(
            searchOutput: result.output, succeeded: result.succeeded, filename: filename) {
                guard isStyle else { return nil }
                return PackageNameCheck.suggestion(for: stem, among: loadKnown())
            }
        // A failed search (offline) is worth asking again later; a definite answer is not.
        guard availability != .unknown else { return Self.builtInAnswer(for: filename) }
        cache[filename] = availability
        return availability
    }

    /// Without an answer from tlmgr (none installed, offline), a bibliography style the app
    /// knows still gets its package named. Not cached, so a later online lookup can replace it.
    static func builtInAnswer(for filename: String) -> MissingPackageAvailability {
        BibtexStylePackages.package(forFile: filename).map { .inTeXLive(packages: [$0]) } ?? .unknown
    }

    private func loadKnown() -> Set<String> {
        if let known { return known }
        let names = knownNames()
        known = names
        return names
    }
}
