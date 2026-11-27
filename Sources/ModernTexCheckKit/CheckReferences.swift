import Foundation
import ModernTexCore

/// `check_references`: every `\ref`-family and `\cite`-family key that has no matching `\label`,
/// `\bibitem` or `.bib` entry, with its file and line and the defined key it was most likely meant
/// to be. Uses the same scanner as ModernTex's red underline for undefined references.
enum CheckReferences {
    static let definition = Tools.Definition(
        name: "check_references",
        title: "Check LaTeX references and citations",
        description: """
        Find \\ref, \\eqref, \\cref, \\autoref and similar references with no matching \\label, and \
        \\cite-family citations with no matching .bib entry or \\bibitem, before compiling. Pass the \
        absolute path to the root .tex file (files it \\input or \\include are followed) or the TeX \
        text itself. Bibliographies named by \\bibliography or \\addbibresource are found next to the \
        root file; bib_paths or bib add more. Each undefined key comes with its file, line and the \
        closest defined key when one is near enough to be a typo. Reads files only.
        """,
        inputSchema: Tools.schema([
            "path": Tools.prop("string", "Absolute path to the root .tex file."),
            "tex": Tools.prop("string", "TeX source text, when there is no file. \\input files are not followed."),
            "bib_paths": Tools.stringArray("Absolute paths to .bib files, in addition to the ones the source names."),
            "bib": Tools.prop("string", "BibTeX text to check citations against, in addition to any files."),
        ]),
        handler: run)

    static func run(_ args: Arguments) -> ToolResult {
        Tools.guarded {
            guard let project = try loadProject(args) else {
                return ToolResult("Pass path (an absolute path to the root .tex file) or tex (the source text).", isError: true)
            }
            guard project.expanded.utf16.count <= ReferenceCheck.maxLength else {
                return ToolResult("The document is over \(ReferenceCheck.maxLength / 1_000_000) million characters, past what this check reads.", isError: true)
            }
            let bibs = try loadBibliographies(args, project: project)
            return report(project: project, bibs: bibs)
        }
    }

    static func loadProject(_ args: Arguments, pathKey: String = "path", texKey: String = "tex") throws -> TexProject? {
        if let path = args.string(pathKey) { return try TexProject(rootPath: path) }
        if let tex = args.string(texKey) { return TexProject(inline: tex) }
        return nil
    }

    struct Bibliographies {
        var entries: [BibEntry] = []
        var read: [String] = []
        var missing: [String] = []
        /// True when at least one bibliography source was given or found, so citations can be checked.
        var any: Bool { !read.isEmpty }
    }

    static func loadBibliographies(_ args: Arguments, project: TexProject) throws -> Bibliographies {
        var result = Bibliographies()
        let parser = BibTeXParser()
        var urls: [URL] = []
        for path in args.strings("bib_paths") {
            let (url, text) = try FileInput.read(path, as: .bib)
            guard !urls.contains(url) else { continue }
            urls.append(url)
            result.entries += parser.parse(string: text)
            result.read.append(url.path)
        }
        for name in TexProject.bibliographyNames(in: project.expanded) {
            guard let url = project.bibURL(named: name) else {
                if project.rootFolder != nil { result.missing.append(name) }
                continue
            }
            guard !urls.contains(url), let text = try? FileInput.read(url.path, as: .bib).text else { continue }
            urls.append(url)
            result.entries += parser.parse(string: text)
            result.read.append(url.path)
        }
        if let bib = args.string("bib") {
            result.entries += parser.parse(string: bib)
            result.read.append("(inline bib)")
        }
        return result
    }

    static func report(project: TexProject, bibs: Bibliographies) -> ToolResult {
        let defs = ReferenceCheck.definitions(in: project.expanded)
        let labelsUncheckable = ReferenceCheck.referencesUncheckable(in: project.expanded)
        let labels: Set<String>? = labelsUncheckable ? nil : defs.labels
        let bibKeys = Set(bibs.entries.map(\.citeKey))
        let citeKeys: Set<String>? = (bibs.any || !defs.bibitems.isEmpty) ? bibKeys.union(defs.bibitems) : nil

        var lines: [String] = []
        var refCount = 0, citeCount = 0, missingCount = 0
        for file in project.files {
            let ns = file.text as NSString
            let uses = ReferenceCheck.uses(in: file.text)
            refCount += uses.filter { $0.kind == .reference }.count
            citeCount += uses.filter { $0.kind == .citation }.count
            for use in ReferenceCheck.missing(uses, labels: labels, bibKeys: citeKeys) {
                missingCount += 1
                let line = TexProject.line(at: use.range.location, in: ns)
                let what = use.kind == .reference ? "reference to undefined label" : "citation of undefined key"
                var entry = "- \(place(file.displayPath, line)): \(what) \"\(use.key)\""
                let pool = use.kind == .reference ? (labels ?? []) : (citeKeys ?? [])
                if let s = ReferenceCheck.suggestion(for: use.key, in: pool) { entry += "; did you mean \"\(s)\"?" }
                lines.append(entry)
            }
        }

        var out: [String] = []
        let scanned = project.files.count == 1 ? "1 file" : "\(project.files.count) files"
        out.append("Checked \(plural(refCount, "reference")) and \(plural(citeCount, "citation")) in \(scanned) against \(plural(defs.labels.count, "label")) and \(plural(citeKeys?.count ?? 0, "bibliography key")).")
        if missingCount == 0 {
            out.append("Every checked key is defined.")
        } else {
            out.append("\(plural(missingCount, "undefined key")):")
            out += lines
        }
        if labelsUncheckable {
            out.append("References were not checked: a \\label is built by a macro (such as \\label{sec:\\thesection}), so the full set of labels is only known after compiling.")
        }
        if citeKeys == nil, citeCount > 0 {
            out.append("Citations were not checked: no bibliography was found. Pass bib_paths, or name the .bib with \\bibliography or \\addbibresource.")
        }
        if !bibs.missing.isEmpty {
            out.append("Named in the source but not found next to the root file: \(bibs.missing.joined(separator: ", ")).")
        }
        if !project.unresolved.isEmpty {
            let what = project.rootFolder == nil ? "Not followed (inline text has no folder)" : "Included but not found"
            out.append("\(what): \(project.unresolved.joined(separator: ", ")). Keys defined there are not counted.")
        }
        return ToolResult(out.joined(separator: "\n"))
    }
}
