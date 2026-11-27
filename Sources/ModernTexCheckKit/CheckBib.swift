import Foundation
import ModernTexCore

/// `check_bib`: duplicate keys and likely duplicate entries, missing required fields, implausible
/// years, and what ModernTex's bibliography Clean Up would change, as a report. The cleanup runs on
/// a copy in memory; the .bib on disk is never touched.
enum CheckBib {
    static let definition = Tools.Definition(
        name: "check_bib",
        title: "Check a BibTeX file",
        description: """
        Check a BibTeX bibliography: duplicate cite keys, entries that look like the same work \
        (same DOI, or same authors, year and title), fields each entry type requires (an article \
        without a journal, a thesis without a school), implausible years, and the field clean-ups \
        that would normalize it (author lists, page ranges, stray whitespace and casing). Pass the \
        absolute path to a .bib file or the BibTeX text. With tex_path or tex, it also lists \
        citations with no entry and entries nobody cites. Report only: nothing is changed.
        """,
        inputSchema: Tools.schema([
            "path": Tools.prop("string", "Absolute path to the .bib file."),
            "bib": Tools.prop("string", "BibTeX text, when there is no file."),
            "tex_path": Tools.prop("string", "Absolute path to the root .tex file that cites from this bibliography."),
            "tex": Tools.prop("string", "TeX source text that cites from this bibliography."),
            "max_items": Tools.prop("integer", "Most lines per section (default 40, at most 500)."),
        ]),
        handler: run)

    static func run(_ args: Arguments) -> ToolResult {
        Tools.guarded {
            let text: String
            let display: String
            if let path = args.string("path") {
                let read = try FileInput.read(path, as: .bib)
                text = read.text
                display = read.url.path
            } else if let bib = args.string("bib") {
                text = bib
                display = "(inline)"
            } else {
                return ToolResult("Pass path (an absolute path to a .bib file) or bib (the BibTeX text).", isError: true)
            }
            let project = try CheckReferences.loadProject(args, pathKey: "tex_path", texKey: "tex")
            let limit = min(max(args.int("max_items") ?? 40, 1), 500)
            return report(text: text, display: display, project: project, limit: limit)
        }
    }

    /// BibTeX's own required fields per entry type, with the biblatex names that stand in for them.
    /// Each inner array is one requirement; any field in it satisfies it.
    static let required: [String: [[String]]] = [
        "article": [["author"], ["title"], ["journal", "journaltitle"], ["year", "date"]],
        "book": [["author", "editor"], ["title"], ["publisher"], ["year", "date"]],
        "inbook": [["author", "editor"], ["title"], ["chapter", "pages"], ["publisher"], ["year", "date"]],
        "incollection": [["author"], ["title"], ["booktitle"], ["publisher"], ["year", "date"]],
        "inproceedings": [["author"], ["title"], ["booktitle"], ["year", "date"]],
        "conference": [["author"], ["title"], ["booktitle"], ["year", "date"]],
        "phdthesis": [["author"], ["title"], ["school", "institution"], ["year", "date"]],
        "mastersthesis": [["author"], ["title"], ["school", "institution"], ["year", "date"]],
        "thesis": [["author"], ["title"], ["type"], ["institution", "school"], ["year", "date"]],
        "techreport": [["author"], ["title"], ["institution"], ["year", "date"]],
        "manual": [["title"]],
        "booklet": [["title"]],
        "unpublished": [["author"], ["title"], ["note"]],
        "online": [["author", "editor"], ["title"], ["url", "doi", "eprint"], ["year", "date", "urldate"]],
    ]

    private static let entryStart = try! NSRegularExpression(pattern: #"@\s*([A-Za-z]+)\s*[{(]\s*([^,\s{}()]+)\s*,"#)

    /// Every entry's key with its 1-based line, in file order, read from the raw text so a key that
    /// appears twice is counted twice however the parser treats the second one.
    static func keyLines(in text: String) -> [(key: String, line: Int)] {
        let ns = text as NSString
        return entryStart.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let type = ns.substring(with: m.range(at: 1)).lowercased()
            guard !["string", "comment", "preamble"].contains(type) else { return nil }
            return (ns.substring(with: m.range(at: 2)), TexProject.line(at: m.range.location, in: ns))
        }
    }

    static func report(text: String, display: String, project: TexProject?, limit: Int) -> ToolResult {
        let entries = BibTeXParser().parse(string: text)
        let keyLines = keyLines(in: text)
        var firstLine: [String: Int] = [:]
        for kl in keyLines where firstLine[kl.key] == nil { firstLine[kl.key] = kl.line }
        func at(_ key: String) -> String { place(display, firstLine[key]) }

        var out = ["\(display): \(plural(entries.count, "entry", "entries")).", ""]
        var problems = 0

        func section(_ title: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            problems += lines.count
            out.append("\(title) (\(lines.count)):")
            out += lines.prefix(limit)
            if lines.count > limit { out.append("- ... and \(lines.count - limit) more") }
            out.append("")
        }

        // Duplicate keys.
        var byKey: [String: [Int]] = [:]
        for kl in keyLines { byKey[kl.key, default: []].append(kl.line) }
        section("Duplicate keys", byKey.filter { $0.value.count > 1 }.sorted { $0.value[0] < $1.value[0] }.map {
            "- \"\($0.key)\" at lines \($0.value.map(String.init).joined(separator: ", ")). Cite keys must be unique; BibTeX keeps the first."
        })

        // Likely duplicate entries under different keys.
        let candidates = BibCleanupService().duplicateCandidates(in: entries)
        section("Possible duplicate entries", candidates.map { c in
            let keys = ([c.keepKey] + c.removeKeys).map { "\"\($0)\" (\(at($0)))" }.joined(separator: ", ")
            let title = c.title.isEmpty ? "" : ": \(c.title)"
            return "- \(keys) look like the same work (\(c.reason))\(title)"
        })

        // Required fields.
        var missingLines: [String] = []
        for e in entries {
            guard let reqs = required[e.entryType.lowercased()] else { continue }
            let present = Set(e.fields.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .keys.map { $0.lowercased() })
            let missing = reqs.filter { group in !group.contains(where: present.contains) }.map { $0.joined(separator: " or ") }
            if !missing.isEmpty {
                missingLines.append("- \"\(e.citeKey)\" (@\(e.entryType.lowercased()), \(at(e.citeKey))) has no \(missing.joined(separator: ", ")).")
            }
        }
        section("Missing required fields", missingLines)

        // Citation checks: years always; undefined and uncited only when there is a manuscript.
        let refs = entries.map {
            ReferenceIntegrityChecker.BibRef(key: $0.citeKey, type: $0.entryType.lowercased(),
                                             hasAuthor: !$0.author.isEmpty, hasTitle: !$0.title.isEmpty,
                                             year: $0.fields["year"] ?? $0.fields["date"], doi: $0.fields["doi"])
        }
        let integrity = ReferenceIntegrityChecker.check(manuscript: project?.expanded ?? "", bib: refs).filter { f in
            if f.summary.hasPrefix("Duplicate") || f.summary.hasPrefix("Incomplete") { return false }
            if project == nil, !f.summary.hasPrefix("Implausible") { return false }
            return true
        }
        section("Citations and years", integrity.map { f in
            let detail = f.detail.isEmpty ? "" : " \(f.detail)"
            return "- \(f.summary).\(detail)".replacingOccurrences(of: "..", with: ".")
        })

        // What a cleanup would change, computed on a copy.
        var cleaned = entries
        _ = BibCleanupService().cleanup(entries: &cleaned)
        var changes: [String] = []
        for (before, after) in zip(entries, cleaned) where before.fields != after.fields {
            for key in after.fields.keys.sorted() where before.fields[key] != after.fields[key] {
                let old = before.fields[key] ?? ""
                let new = after.fields[key] ?? ""
                changes.append("- \"\(before.citeKey)\" \(key): \(clip(old)) -> \(clip(new))")
            }
        }
        if !changes.isEmpty {
            out.append("Clean-ups (\(changes.count), not applied):")
            out += changes.prefix(limit)
            if changes.count > limit { out.append("- ... and \(changes.count - limit) more") }
            out.append("Nothing was changed; the file is as it was.")
            out.append(EditorNote.bibCleanup)
            out.append("")
        }

        if problems == 0 && changes.isEmpty { out.append("No problems found.") }
        if let project, !project.unresolved.isEmpty {
            out.append("Included but not found in the manuscript: \(project.unresolved.joined(separator: ", ")). Citations there are not counted.")
        }
        while out.last == "" { out.removeLast() }
        return ToolResult(out.joined(separator: "\n"))
    }

    static func clip(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ")
        return one.count > 80 ? "\"" + one.prefix(77) + "...\"" : "\"\(one)\""
    }
}
