import Foundation
import OSLog

/// Persisted per-project compile configuration. Saved to `.moderntex/profile.json`.
public struct CompileProfile: Codable, Equatable {

    public enum Engine: String, Codable, CaseIterable, Identifiable {
        case pdflatex
        case xelatex
        case lualatex
        case latexmk
        /// Japanese: upLaTeX makes DVI, which `dvipdfmx` turns into the PDF. Always driven through latexmk
        /// (`-latex=uplatex -pdfdvi`), also in Fast and Live builds, because a bare `uplatex` writes no PDF.
        case uplatex
        public var id: String { rawValue }
    }

    public var engine: Engine = .latexmk
    public var fastEngine: Engine = .pdflatex
    public var liveDelaySeconds: Double = 1.5
    public var extraFlags: [String] = []
    public var biber: Bool = false
    public var shellEscape: Bool = false
    public var outputDirectory: String? = nil  // relative to project; nil = same as root
    /// Which R function weaves an Rnw root. Ignored for `.tex` roots. The Rscript path is NOT here:
    /// it is an executable, so it lives in UserDefaults like `allowShellEscape`'s trust.
    public var weave: WeaveEngineChoice = .automatic
    /// knitr keeps an R error in the output and carries on (reported as a warning). When true the
    /// build stops at the chunk instead. Only makes a build stricter, so it is safe in the profile.
    public var stopOnRErrors: Bool = false

    public static let `default` = CompileProfile()

    public init() {}

    /// Every key is optional so a profile saved before a field existed still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = try c.decodeIfPresent(Engine.self, forKey: .engine) ?? .latexmk
        fastEngine = try c.decodeIfPresent(Engine.self, forKey: .fastEngine) ?? .pdflatex
        liveDelaySeconds = try c.decodeIfPresent(Double.self, forKey: .liveDelaySeconds) ?? 1.5
        extraFlags = try c.decodeIfPresent([String].self, forKey: .extraFlags) ?? []
        biber = try c.decodeIfPresent(Bool.self, forKey: .biber) ?? false
        shellEscape = try c.decodeIfPresent(Bool.self, forKey: .shellEscape) ?? false
        outputDirectory = try c.decodeIfPresent(String.self, forKey: .outputDirectory)
        weave = try c.decodeIfPresent(WeaveEngineChoice.self, forKey: .weave) ?? .automatic
        stopOnRErrors = try c.decodeIfPresent(Bool.self, forKey: .stopOnRErrors) ?? false
    }

    /// Concrete command line for a given mode.
    /// `texBinDir` is the discovered TeX install root — e.g. /Library/TeX/texbin
    /// on MacTeX, /opt/homebrew/bin on Apple Silicon Homebrew, /usr/local/bin on Intel.
    ///
    /// `allowShellEscape` is a machine-local trust decision passed by the caller, NOT a
    /// value read from the (possibly untrusted) project profile. `-shell-escape` enables
    /// TeX's `\write18`, i.e. arbitrary shell execution during compile, so a downloaded or
    /// cloned project must never be able to turn it on by shipping `shellEscape: true` in
    /// `.moderntex/profile.json`. The profile's `shellEscape` only takes effect when the
    /// user has explicitly granted shell-escape for this project on this machine.
    /// TeX code run before the root file is read: how "compile this chapter only"
    /// (`\includeonly{ch2}`) and "draft" (`\PassOptionsToPackage{draft}{graphicx}`) work
    /// without touching the user's source. latexmk takes it as `-pretex`; a bare engine gets
    /// it as the first argument with `-jobname` pinned to the root's name so the outputs keep
    /// their names. Composed by the app, never read from the project file.
    public struct Pretex: Equatable, Sendable {
        public let code: String
        public init(code: String) { self.code = code }

        /// Chapter names come from file names; anything outside this set is refused so the
        /// code can never carry a shell or TeX-level surprise.
        public static func includeOnly(_ chapter: String) -> Pretex? {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-./"))
            guard !chapter.isEmpty, chapter.unicodeScalars.allSatisfy({ allowed.contains($0) }),
                  !chapter.hasPrefix("/"), !chapter.split(separator: "/").contains("..") else { return nil }
            return Pretex(code: "\\includeonly{\(chapter)}")
        }
        public static let draft = Pretex(code: "\\PassOptionsToPackage{draft}{graphicx}")

        /// Opts a compile into PDF/UA-style structure tagging (screen-reader-readable headings,
        /// paragraphs, and maths) via the LaTeX kernel's `\DocumentMetadata` mechanism.
        ///
        /// NOT `\DocumentMetadata{tagged}` — that bare key does not exist on current TeX Live
        /// (confirmed against a real TeX Live 2026 install: pdfTeX reports
        /// "The key 'document/metadata/tagged' is unknown and is being ignored" and ships a PDF
        /// with no `/StructTreeRoot` at all, i.e. silently untagged). `testphase=latest` is the
        /// long-standing latex-lab key that actually activates tagging — verified against the same
        /// install: the log reports "Package tagpdf Info: Finalizing the tagging structure" and the
        /// PDF catalog carries `/StructTreeRoot`, `/MarkInfo`, and `/Lang`.
        public static let taggedPDF = Pretex(code: "\\DocumentMetadata{testphase=latest}")

        public static func combined(_ parts: [Pretex]) -> Pretex? {
            parts.isEmpty ? nil : Pretex(code: parts.map(\.code).joined())
        }

        /// A bare engine reads the root through `\input{"<path>"}`, so the path is TeX source.
        /// A `"` would end the quoted name and anything after it would run as TeX; the other
        /// specials break tokenizing in ways that are harder to predict. Such a path gets no
        /// pretex at all (the caller compiles the whole document instead). latexmk passes the
        /// path as a plain argument and is never affected.
        public static func isSafeRootPath(_ path: String) -> Bool {
            let banned = CharacterSet(charactersIn: "\"\\{}%#^~$&").union(.controlCharacters).union(.newlines)
            return !path.isEmpty && !path.unicodeScalars.contains { banned.contains($0) }
        }
        /// Whether `commandLine` will honor a pretex for this engine and root.
        public static func isSupported(engine: Engine, rootPath: String) -> Bool {
            engine == .latexmk || isSafeRootPath(rootPath)
        }
    }

    /// The Live caches a Fast or Live pass may use (see `FormatCache` and `FigureCache`): the
    /// dumped preamble format (`-fmt=` argument, no `.fmt`) and, optionally, the figure map.
    /// Set by the app only, behind the "section windows" setting, never read from a project.
    public struct LiveCache: Equatable, Sendable {
        public let format: String
        public let figmap: String?
        public init(format: String, figmap: String? = nil) {
            self.format = format
            self.figmap = figmap
        }
        /// Both paths become TeX source or an engine option, so they get the root-path check
        /// and no spaces.
        public var isSafe: Bool {
            Pretex.isSafeRootPath(format) && !format.contains(" ") && format.hasPrefix("/")
                && (figmap.map { Pretex.isSafeRootPath($0) && !$0.contains(" ") && $0.hasPrefix("/") } ?? true)
        }
        /// Pretexes that must act before the preamble (graphicx draft, \DocumentMetadata) cannot
        /// work with a format that already ran it; `\includeonly` still can.
        public static func allows(_ pretex: Pretex?) -> Bool {
            guard let code = pretex?.code else { return true }
            return code != Pretex.draft.code && !code.contains(Pretex.draft.code)
                && !code.contains("\\DocumentMetadata")
        }
    }

    /// `rootArgument` is the token the engine receives for the main file; it defaults to
    /// `rootPath`. The compile service passes the bare file name, because it runs the engine
    /// inside the project folder, and a full path breaks TeX whenever a folder name holds a
    /// character TeX treats specially. iCloud Drive is the common case: its folder is
    /// `Library/Mobile Documents/com~apple~CloudDocs`, and `~` ends the file name for a bare
    /// engine (`I can't find file …/Mobile Documents/com`) while latexmk refuses the name outright.
    /// `rootPath` still locates the project for the output-directory containment check.
    public func commandLine(rootPath: String, mode: CompileMode, texBinDir: String = "/usr/local/bin",
                            allowShellEscape: Bool = false, pretex: Pretex? = nil,
                            rootArgument: String? = nil,
                            externalOutputDirectory: URL? = nil,
                            forceProcessing: Bool = false,
                            useProjectLatexmkrc: Bool = false,
                            liveCache: LiveCache? = nil,
                            tuning: CompileTuning = .off) -> [String] {
        let rootArg = rootArgument ?? rootPath
        let texBin = texBinDir
        // A Full build always goes through latexmk, which runs biber or bibtex, makeindex and the
        // extra passes a document needs. Choosing LuaLaTeX or XeLaTeX as the Full engine picks
        // latexmk's engine; it used to run that engine once, bare, so biber never ran and every
        // \autocite printed its key in bold with no error (a customer's SBL thesis, 2026-10-14).
        let activeEngine: Engine
        let latexmkFlavor: Engine
        switch mode {
        case .fast, .live:
            // upLaTeX has no PDF output of its own: latexmk runs uplatex and dvipdfmx.
            activeEngine = fastEngine == .uplatex ? .latexmk : fastEngine
            latexmkFlavor = fastEngine
        case .full:
            activeEngine = .latexmk
            latexmkFlavor = engine == .latexmk ? fastEngine : engine
        }

        var args: [String] = []
        switch activeEngine {
        case .pdflatex, .xelatex, .lualatex:
            args.append("\(texBin)/\(activeEngine.rawValue)")
        case .latexmk, .uplatex:
            // (`.uplatex` never reaches here as the active engine; it is latexmk with a flavor.)
            args.append("\(texBin)/latexmk")
            // latexmk reads `latexmkrc`/`.latexmkrc` from its working directory — which is the
            // project directory — and *evaluates them as Perl* before doing anything else. A
            // downloaded or cloned project can therefore execute arbitrary code on first compile
            // with no `-shell-escape`, no `\write18`, and no user interaction. `-norc` must be the
            // first argument so it takes effect before any rc file is considered. Projects that
            // legitimately need rc behaviour (e.g. `$pdf_mode = 5`) express it through the profile's
            // `fastEngine` instead — see ProjectDetector.engineFromLatexmkrc. Search folders an rc
            // file adds (`ensure_path('TEXINPUTS', './Styles//')`) are read as text by
            // LatexmkrcParser and passed as environment variables by CompileService.
            //
            // The one exception is `useProjectLatexmkrc`: a machine-local trust decision the user
            // made for this project and whose file contents still match (see `LatexmkrcTrust`). Like
            // `allowShellEscape` it is a parameter from the app, never a field of this profile, so a
            // project cannot switch it on from `.moderntex/profile.json`. Full builds only: Fast and
            // Live passes keep `-norc`, because they run unattended on every typing pause.
            if !(useProjectLatexmkrc && mode == .full) { args.append("-norc") }
            // latexmk records a rule that failed (biber, bibtex, makeindex) in .fdb_latexmk and
            // then runs nothing on later invocations: "Nothing to do" plus "gave an error in
            // previous invocation of latexmk", exit 12, no real error anywhere. -g makes it
            // process the document again, so the rule runs and its own error is shown.
            if forceProcessing { args.append("-g") }
            switch latexmkFlavor {
            case .xelatex: args.append("-xelatex")
            case .lualatex: args.append("-lualatex")
            case .uplatex:
                // latexmk's pdf_mode 3 (DVI, then $dvipdf). Set on the command line, not in a latexmkrc, so
                // `-norc` stays. The two options are constants; nothing from the project reaches them.
                args.append(contentsOf: ["-pdfdvi", "-latex=uplatex", "-e", "$dvipdf = q(dvipdfmx %O -o %D %S);"])
            default: args.append("-pdf")
            }
        }
        args.append("-interaction=nonstopmode")
        args.append(tuning.uncompressedSynctex ? "-synctex=-1" : "-synctex=1")
        args.append("-file-line-error")
        // Preview passes only (Live, Fast): a PDF nobody archives, so skip the deflate work. Full
        // builds, Export and Submit never get it.
        var compressionCode = ""
        if tuning.previewCompression0, mode != .full, Pretex.isSafeRootPath(rootArg) {
            switch activeEngine {
            case .pdflatex: compressionCode = "\\pdfcompresslevel=0 "
            case .lualatex: compressionCode = "\\pdfvariable compresslevel=0 "
            case .xelatex: args.append("-output-driver=xdvipdfmx -q -E -z 0")
            case .latexmk, .uplatex: break
            }
        }
        // Only honor shell-escape when the caller has granted machine-local trust for this
        // project (see doc comment). The profile boolean alone is insufficient — it may have
        // arrived with an untrusted downloaded/cloned project.
        if shellEscape && allowShellEscape { args.append("-shell-escape") }
        // latexmk auto-detects biber from biblatex's .bcf file; `-bibtex-cond1` only
        // affects when *bibtex* runs and actively breaks biber setups, so when the
        // user selects biber we simply let latexmk's detection do its job.
        if !biber, activeEngine == .latexmk { args.append("-bibtex-cond1") }
        // Confine the output directory to a relative subpath of the project. A malicious profile
        // could otherwise set an absolute path or `../…` to write aux/log/pdf (and, with shell-escape,
        // generated files) anywhere the user can write.
        // `rootPath` is the main .tex file, so its parent is the project directory the compile
        // runs in. Passing it turns the shape check into a real containment check.
        let projectDir = URL(fileURLWithPath: rootPath).deletingLastPathComponent()
        if let dir = outputDirectory, !dir.isEmpty,
           Self.isSafeOutputDirectory(dir, projectDir: projectDir) {
            args.append("-output-directory=\(dir)")
        } else if let external = externalOutputDirectory {
            // A folder the APP chose (never one read from the project): a build kept out of a
            // cloud-synced tree. See `ExternalBuildLocation`.
            args.append("-output-directory=\(external.path)")
        }
        // Sanitize extra flags — the profile can come from an untrusted project file, so only allow
        // well-formed engine flags (no shell metacharacters, no spaces, must start with '-') AND
        // reject engine flags whose *semantics* are dangerous even when well-formed.
        args.append(contentsOf: extraFlags.filter { Self.isSafeFlag($0) })
        // Live caches: a bare engine pass, not a Full build, no shell escape, a pretex that does
        // not need to run before the preamble, and safe paths. Anything else builds as before.
        if let liveCache, mode != .full, liveCache.isSafe, LiveCache.allows(pretex),
           [.pdflatex, .xelatex, .lualatex].contains(activeEngine),
           !(shellEscape && allowShellEscape), Pretex.isSafeRootPath(rootArg) {
            args.insert("-fmt=" + liveCache.format, at: 1)
            let jobname = ((rootPath as NSString).lastPathComponent as NSString).deletingPathExtension
            args.append("-jobname=" + jobname)
            let figmap = liveCache.figmap.map { "\\input{\"" + $0 + "\"}" } ?? ""
            args.append(compressionCode + (pretex?.code ?? "") + figmap + "\\mtxlivebody{\"" + rootArg + "\"}")
            return args
        }
        if let pretex {
            switch activeEngine {
            case .latexmk:
                args.append("-usepretex")
                args.append("-pretex=" + pretex.code)
                // Pin the job name explicitly. bare pdfTeX derives \jobname from the first file
                // it \input-s when its command-line argument starts with a backslash rather than a
                // filename (exactly what -usepretex constructs) — normally that is the root itself,
                // but a pretex whose OWN code loads files before the root changes that. Confirmed
                // experimentally: \DocumentMetadata{…} (see `taggedPDF` above) \RequirePackages a
                // support chain first, so without this the job silently became
                // "documentmetadata-support" instead of the root's name, latexmk could not find its
                // own aux/log/pdf ("No log file was found... Errors, so I did not complete making
                // targets"), and the compile reported a failure despite the engine pass succeeding.
                // latexmk forwards its own -jobname to the engine it drives, so pinning it here is
                // a no-op for draft/includeonly (which never \input anything themselves and already
                // land on the root's name) and a real fix for any pretex that does.
                let jobname = ((rootPath as NSString).lastPathComponent as NSString).deletingPathExtension
                args.append("-jobname=" + jobname)
                args.append(rootArg)
            default:
                guard Pretex.isSafeRootPath(rootArg) else { args.append(rootArg); break }
                let jobname = ((rootPath as NSString).lastPathComponent as NSString).deletingPathExtension
                args.append("-jobname=" + jobname)
                args.append(compressionCode + pretex.code + "\\input{\"" + rootArg + "\"}")
            }
        } else if !compressionCode.isEmpty {
            let jobname = ((rootPath as NSString).lastPathComponent as NSString).deletingPathExtension
            args.append("-jobname=" + jobname)
            args.append(compressionCode + "\\input{\"" + rootArg + "\"}")
        } else {
            args.append(rootArg)
        }
        return args
    }

    /// Boolean (no-value) engine/latexmk flags that cannot name a program, a path, or a job
    /// identity. Anything not listed here is rejected.
    private static let allowedBooleanFlags: Set<String> = [
        // engine behaviour
        "halt-on-error", "file-line-error", "no-file-line-error", "draftmode",
        "etex", "no-etex", "src-specials", "recorder", "norecorder",
        // latexmk verbosity / control
        "quiet", "silent", "verbose", "time", "norc", "f", "g", "gg", "cd", "cd-",
        // NOT "use-make": it makes latexmk shell out to `make`, which executes the project's own
        // Makefile. That is arbitrary code execution from a project file, i.e. exactly what this
        // allowlist exists to prevent — it was admitted here by mistake because it *looks* like a
        // build-mode selector. "nouse-make" only disables that behaviour, so it stays.
        "nouse-make",
        // latexmk output-mode selectors (these select a *built-in* mode, they do not name a command)
        "pdf", "dvi", "ps", "pdfdvi", "pdfps", "pdfxe", "pdflua", "xelatex", "lualatex",
        // latexmk bibliography mode selectors
        "bibtex", "nobibtex", "bibtex-cond", "bibtex-cond1",
    ]

    /// Value-bearing flags, each paired with a pattern its value must fully match. The value
    /// patterns are closed enumerations or bare digits — never a free-form path or command.
    private static let allowedValuedFlags: [String: String] = [
        "interaction":    #"^(batchmode|nonstopmode|scrollmode|errorstopmode)$"#,
        "synctex":        #"^-?[0-9]{1,2}$"#,
        "max-print-line": #"^[0-9]{1,6}$"#,
        "output-format":  #"^(pdf|dvi)$"#,
    ]

    /// Capability allowlist for engine flags supplied via `extraFlags`.
    ///
    /// `extraFlags` is decoded verbatim from `.moderntex/profile.json` inside the project, so it is
    /// attacker-controlled for any downloaded, cloned, or ZIP-imported manuscript. A *denylist* of
    /// dangerous spellings cannot work here: TeX and latexmk expose many flags whose value names a
    /// program to execute (`-lua=`, `-pdflatex=`, `-bibtex=`, `-output-driver=`, `-view=`) or a
    /// directory to write into (`-outdir=`, `-auxdir=`, `-deps-out=`), and new ones arrive with
    /// every TeX Live release. Enumerating the safe capabilities is the only closed policy.
    ///
    /// Rules: the flag must be shape-clean; a flag with `=` must name an allowed valued flag AND
    /// its value must fully match that flag's pattern; a flag without `=` must name an allowed
    /// boolean flag. Everything else is rejected.
    public static func isSafeFlag(_ flag: String) -> Bool {
        guard flag.range(of: #"^-{1,2}[A-Za-z0-9][A-Za-z0-9=:_./-]*$"#, options: .regularExpression) != nil else {
            return false
        }
        // Check and emit must agree. The check lowercased while `commandLine` appended the
        // ORIGINAL token, so `-GG` was validated as `gg` and handed to the engine as `-GG` —
        // a flag nobody had actually approved. Require the name to be lowercase already.
        let rawName = flag.drop(while: { $0 == "-" })
        let name = rawName.lowercased()
        guard rawName == name else { return false }
        let base = String(name.prefix(while: { $0 != "=" }))
        // Belt-and-suspenders: never allow anything shell-escape-shaped through, whatever the list says.
        if base.contains("shell") || base.contains("write18") { return false }

        if let eq = name.firstIndex(of: "=") {
            let value = String(name[name.index(after: eq)...])
            guard let pattern = allowedValuedFlags[base] else { return false }
            return value.range(of: pattern, options: .regularExpression) != nil
        }
        return allowedBooleanFlags.contains(base)
    }

    /// True when `dir` is a safe, project-relative output directory: not absolute, no `..`
    /// component, no leading `~`. Confines compile output to inside the project tree.
    /// - Parameter projectDir: when supplied, the candidate is additionally resolved on disk and
    ///   required to stay inside the project. Omitting it performs the string-shape check only.
    ///
    /// The string check alone is not sufficient. It rejects `/abs` and `..`, but a *symlink* named
    /// `build` whose target is elsewhere passes every textual test and still redirects writes off
    /// the tree. That matters more than it first appears: TeX's `\openout` lets the DOCUMENT choose
    /// the filename, so a hostile project needs no `-shell-escape` to write an attacker-named file
    /// with attacker-chosen content anywhere the user can write — a LaunchAgent plist, for
    /// instance. ZIP import strips symlinks, but `git clone`, AirDrop and Finder-unzip do not.
    public static func isSafeOutputDirectory(_ dir: String, projectDir: URL? = nil) -> Bool {
        if dir.hasPrefix("/") || dir.hasPrefix("~") { return false }
        let components = dir.split(separator: "/", omittingEmptySubsequences: true)
        if components.contains("..") { return false }

        guard let projectDir else { return true }
        // Resolve BOTH sides: the project itself may sit under a symlinked volume, and comparing a
        // resolved candidate against an unresolved root would reject legitimate setups.
        let root = projectDir.standardizedFileURL.resolvingSymlinksInPath().path
        let resolved = projectDir.appendingPathComponent(dir)
            .standardizedFileURL.resolvingSymlinksInPath().path
        return resolved == root || resolved.hasPrefix(root + "/")
    }
}

/// Loads/saves CompileProfile from `.moderntex/profile.json`.
public final class CompileProfileService {
    private let fm = FileManager.default

    public init() {}

    private func profileURL(projectURL: URL) -> URL {
        projectURL.appendingPathComponent(".moderntex/profile.json")
    }

    /// Convenience for callers that only have a directory (and for tests).
    public static func load(dir: URL, rootTexURL: URL? = nil) -> CompileProfile {
        CompileProfileService().load(projectURL: dir, rootTexURL: rootTexURL)
    }

    /// `rootTexURL` lets a fresh project pick up the standard `% !TEX program = xelatex`
    /// magic comment TeXShop/TeXworks/TeXstudio/VS Code LaTeX Workshop all honor — without it,
    /// a fontspec/polyglossia thesis that only ever names its engine that way silently got
    /// plain pdflatex and a "requires XeTeX or LuaTeX" fatal error on first open, with no
    /// visible way to fix it (reported: a KOMA-Script scrbook using fontspec + polyglossia).
    public func load(projectURL: URL, rootTexURL: URL? = nil) -> CompileProfile {
        let url = profileURL(projectURL: projectURL)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let profile = try? JSONDecoder().decode(CompileProfile.self, from: data) else {
            // No explicit profile. The magic comment is the per-document, editor-agnostic
            // signal and wins when present; a `latexmkrc`'s `$pdf_mode` (a build-tool default,
            // not a per-document directive) is the fallback. We never let latexmk *execute*
            // that file (see `-norc` in commandLine) — reading its `$pdf_mode` integer is inert.
            var derived = CompileProfile.default
            if let root = rootTexURL, let engine = Self.engineFromMagicComment(rootTexURL: root) {
                derived.fastEngine = engine
            } else if let engine = Self.engineFromLatexmkrc(projectURL: projectURL) {
                derived.fastEngine = engine
            } else if let root = rootTexURL, let hint = PreambleEngineHint.detect(rootTexURL: root) {
                // Last: what the preamble loads (fontspec, \DocumentMetadata, xeCJK, ...).
                derived.fastEngine = hint.engine
            }
            return derived
        }
        return profile
    }

    /// Why the engine was picked from the preamble, when it was: the project has no saved
    /// profile, no `% !TEX program` line and no engine-setting latexmkrc, and the preamble
    /// needs a Unicode engine. The engine picker shows this so the author can change it.
    public func preambleEngineHint(projectURL: URL, rootTexURL: URL?) -> PreambleEngineHint? {
        guard let root = rootTexURL,
              !fm.fileExists(atPath: profileURL(projectURL: projectURL).path),
              Self.engineFromMagicComment(rootTexURL: root) == nil,
              Self.engineFromLatexmkrc(projectURL: projectURL) == nil else { return nil }
        return PreambleEngineHint.detect(rootTexURL: root)
    }

    /// TeX engine named by a `% !TEX program = xelatex` (or `TS-program`) magic comment on the
    /// root file — the mechanism TeXShop, TeXworks, TeXstudio, and VS Code's LaTeX Workshop all
    /// read to auto-select an engine, restricted (as those tools do) to near the top of the
    /// file so a stray match deep in the document can't hijack the engine choice.
    public static func engineFromMagicComment(rootTexURL: URL) -> CompileProfile.Engine? {
        guard let text = try? String(contentsOf: rootTexURL, encoding: .utf8) else { return nil }
        let firstLines = text.components(separatedBy: .newlines).prefix(20).joined(separator: "\n")
        guard let r = firstLines.range(of: #"(?im)^\s*%\s*!\s*TEX\s+(?:TS-)?program\s*=\s*(\S+)"#,
                                       options: .regularExpression) else { return nil }
        let program = firstLines[r].split(separator: "=").last.map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        } ?? ""
        switch program {
        case "xelatex": return .xelatex
        case "lualatex": return .lualatex
        case "pdflatex": return .pdflatex
        case "uplatex": return .uplatex
        default: return nil   // e.g. plain "latex" or "platex" (dvi) has no engine equivalent here
        }
    }

    /// TeX engine implied by a project `latexmkrc`'s `$pdf_mode`, or nil if absent/unrecognised.
    /// latexmk's mapping: 1 = pdflatex, 4 = lualatex, 5 = xelatex. Modes 2 (ps2pdf) and 3 (dvipdf)
    /// have no direct engine equivalent here and fall back to the default.
    ///
    /// This is a *parse*, never an evaluation — the file is Perl and must never be run.
    public static func engineFromLatexmkrc(projectURL: URL) -> CompileProfile.Engine? {
        let fm = FileManager.default
        for name in ["latexmkrc", ".latexmkrc"] {
            let url = projectURL.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            // Ignore commented-out lines so `# $pdf_mode = 5;` in docs doesn't win.
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") { continue }
                // Japanese setup: `$latex = 'uplatex ...'; $pdf_mode = 3;`. Read as text, never evaluated.
                if line.range(of: #"\$latex\s*=\s*['"]\s*uplatex\b"#, options: .regularExpression) != nil { return .uplatex }
                guard let r = line.range(of: #"\$pdf_mode\s*=\s*([1-5])"#, options: .regularExpression)
                else { continue }
                guard let digit = line[r].last, let mode = Int(String(digit)) else { continue }
                switch mode {
                case 1: return .pdflatex
                case 4: return .lualatex
                case 5: return .xelatex
                default: return nil
                }
            }
        }
        return nil
    }

    /// True when the project ships a latexmkrc with directives beyond what `LatexmkrcParser`
    /// honours (`$pdf_mode` and project-relative search folders). Those are deliberately not run
    /// (`-norc`), and a Full build lists them in Build Results.
    public static func hasUnhonoredLatexmkrcDirectives(projectURL: URL) -> Bool {
        !LatexmkrcParser.load(projectDir: projectURL).ignoredLines.isEmpty
    }

    public func save(_ profile: CompileProfile, projectURL: URL) {
        let url = profileURL(projectURL: projectURL)
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(profile)
            try data.write(to: url, options: .atomic)
        } catch {
            Logger.app.error("[CompileProfileService] save failed: \(error.localizedDescription)")
        }
    }
}
