import Foundation
import ModernTexCore

/// `check_manuscript`: ModernTex's deterministic manuscript checks (structure, numbers and
/// statistics, open-science statements, repeated words and similar text slips), plus misspelled
/// package names. No model is involved, so the same file always gives the same findings.
enum CheckManuscript {
    static let definition = Tools.Definition(
        name: "check_manuscript",
        title: "Check a LaTeX manuscript",
        description: """
        Run rule-based checks over a LaTeX manuscript: document structure (sections, floats, \
        captions, labels), reported numbers and statistics that do not add up, missing data or code \
        availability statements, repeated words and similar slips, and \\usepackage names that look \
        misspelled. Pass the absolute path to the root .tex file (files it \\input or \\include are \
        read too) or the TeX text. Findings carry the file and line where the text was found. Reads \
        files only; the same input always gives the same findings.
        """,
        inputSchema: Tools.schema([
            "path": Tools.prop("string", "Absolute path to the root .tex file."),
            "tex": Tools.prop("string", "TeX source text, when there is no file."),
            "include_passed": Tools.prop("boolean", "Also list the checks that passed (default false)."),
        ]),
        handler: run)

    /// The installed package names, read once from the TeX tree's ls-R index when one exists.
    /// Replaceable so tests never depend on the machine's TeX install.
    nonisolated(unsafe) static var installedPackages: () -> Set<String> = {
        let bin = "/Library/TeX/texbin"
        guard FileManager.default.fileExists(atPath: bin) else { return [] }
        return PackageNameCheck.installedStyleNames(texmfRoots: PackageNameCheck.texmfRoots(forTexBin: bin))
    }

    static func run(_ args: Arguments) -> ToolResult {
        Tools.guarded {
            guard let project = try CheckReferences.loadProject(args) else {
                return ToolResult("Pass path (an absolute path to the root .tex file) or tex (the source text).", isError: true)
            }
            let includePassed = (args.raw["include_passed"] as? Bool) ?? false
            return report(project: project, installed: installedPackages(), includePassed: includePassed)
        }
    }

    struct Item {
        let severity: String
        let summary: String
        let detail: String
        let place: String?
    }

    static func report(project: TexProject, installed: Set<String>, includePassed: Bool) -> ToolResult {
        var items: [Item] = []
        var passed: [String] = []
        for f in ManuscriptChecks.all(project.expanded) {
            if f.severity == "ok" { passed.append(f.summary); continue }
            let loc = f.sourceSnippet.flatMap { project.locate($0) }.map { place($0.path, $0.line) }
            items.append(Item(severity: f.severity, summary: f.summary, detail: f.detail, place: loc))
        }
        items += packageTypos(in: project, installed: installed)

        let rank = ["error": 0, "warning": 1, "info": 2]
        items = items.enumerated().sorted {
            (rank[$0.element.severity] ?? 3, $0.offset) < (rank[$1.element.severity] ?? 3, $1.offset)
        }.map(\.element)

        var out: [String] = []
        if items.isEmpty {
            out.append("No problems found in \(plural(project.files.count, "file")).")
        } else {
            out.append("\(plural(items.count, "finding")) in \(plural(project.files.count, "file")):")
            for (i, item) in items.enumerated() {
                out.append("")
                let label = item.severity == "error" ? "Error" : item.severity == "warning" ? "Warning" : "Note"
                out.append("\(i + 1). \(label): \(Neutralizer.rewrite(item.summary).text)")
                if let p = item.place { out.append("   Where: \(p)") }
                let detail = Neutralizer.rewrite(item.detail).text
                if !detail.isEmpty, detail != item.summary { out.append("   \(detail)") }
            }
        }
        if includePassed, !passed.isEmpty {
            out.append("")
            out.append("Passed:")
            out += passed.map { "- \(Neutralizer.rewrite($0).text)" }
        }
        if !project.unresolved.isEmpty {
            out.append("")
            let what = project.rootFolder == nil ? "Not followed (inline text has no folder)" : "Included but not found"
            out.append("\(what): \(project.unresolved.joined(separator: ", ")).")
        }
        return ToolResult(out.joined(separator: "\n"))
    }

    private static let usePackage = try! NSRegularExpression(
        pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\]\s*)?\{([^}]*)\}"#)

    /// `\usepackage` names that are not a known package but sit one or two edits from one. With a
    /// TeX tree on this Mac the known set is every installed package; without one it is a list of
    /// widely used packages, so a hit is only a possible typo.
    static func packageTypos(in project: TexProject, installed: Set<String>) -> [Item] {
        let known = Set(PackageNameCheck.commonStyleNames).union(installed)
        var items: [Item] = []
        var seen = Set<String>()
        for file in project.files {
            let ns = file.text as NSString
            for m in usePackage.matches(in: file.text, range: NSRange(location: 0, length: ns.length))
            where !ReferenceCheck.isCommented(ns, at: m.range.location) {
                for part in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                    let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    // A package of the project's own (mystyle.sty next to the root) is not a typo.
                    let local = project.rootFolder.map {
                        FileManager.default.fileExists(atPath: $0.appendingPathComponent(name + ".sty").path)
                    } ?? false
                    guard !name.isEmpty, !local, !known.contains(name), seen.insert(name).inserted,
                          let suggestion = PackageNameCheck.suggestion(for: name, among: known) else { continue }
                    let line = PackageNameCheck.usePackageLine(naming: name, in: file.text)
                    let summary = installed.isEmpty
                        ? "Package \"\(name)\" is possibly a typo for \"\(suggestion)\"."
                        : "Package \"\(name)\" is not installed; did you mean \"\(suggestion)\"?"
                    let detail = installed.isEmpty
                        ? "No TeX installation was found to confirm it, so check the name against the package's documentation."
                        : "No package by that name is in the TeX tree on this Mac, and \"\(suggestion)\" is."
                    items.append(Item(severity: "warning", summary: summary, detail: detail,
                                      place: place(file.displayPath, line)))
                }
            }
        }
        return items
    }
}
