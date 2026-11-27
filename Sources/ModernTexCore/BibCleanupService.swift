import Foundation

/// Bib hygiene operations: normalize author lists, fix title casing where the field
/// is fully lowercased, dedupe whitespace, and merge duplicate entries by combining
/// their richest field set.
public final class BibCleanupService {

    public struct Report: Identifiable {
        public let id = UUID()
        public let entriesChanged: Int
        public let fieldsChanged: Int
        /// Citekeys removed by a merge, so the caller can name them instead of reporting
        /// a bare count for an operation that deletes references.
        public let removedKeys: [String]

        public init(entriesChanged: Int, fieldsChanged: Int, removedKeys: [String] = []) {
            self.entriesChanged = entriesChanged
            self.fieldsChanged = fieldsChanged
            self.removedKeys = removedKeys
        }
    }

    /// One group `mergeDuplicates` would collapse, for review before anything is deleted.
    public struct MergeCandidate: Identifiable {
        public let id = UUID()
        public let reason: String
        public let keepKey: String
        public let removeKeys: [String]
        public let title: String

        public init(reason: String, keepKey: String, removeKeys: [String], title: String) {
            self.reason = reason
            self.keepKey = keepKey
            self.removeKeys = removeKeys
            self.title = title
        }
    }

    private let parser = BibTeXParser()

    public init() {}

    /// Normalize and de-junk fields. Mutates in place.
    public func cleanup(entries: inout [BibEntry]) -> Report {
        var changedEntries = 0
        var fieldChanges = 0
        for index in entries.indices {
            var entry = entries[index]
            // Clean the *source* value — braces and escape sequences intact — not the
            // brace-stripped `fields` value. Normalizing through `fields` would write
            // `title = {Deep {DNA} Sequencing}` back as `{Deep DNA Sequencing}` (BibTeX
            // then lowercases the acronym in every reference list) and `Erd{\H{o}}s` back
            // as `Erd\Hos`, which is an undefined control sequence and stops the compile.
            let rawValues = entry.rawSource.map { parser.rawFieldValues(inEntrySource: $0) } ?? [:]
            var pending: [String: String] = [:]
            var changedFields = 0

            for (key, displayValue) in entry.fields {
                // A bare `@string` macro reference (`journal = jacm`) parses to the macro NAME,
                // not to prose. Recasing it to `Jacm` breaks the macro lookup silently, and the
                // bibliography then renders with an empty journal. Never normalize these.
                if entry.macroFields.contains(key) { continue }
                let source = rawValues[key] ?? displayValue
                let cleaned = clean(value: source, field: key)
                if cleaned != source {
                    pending[key] = cleaned
                    changedFields += 1
                }
            }
            let authorSource = pending["author"] ?? rawValues["author"] ?? entry.fields["author"] ?? ""
            if !authorSource.isEmpty {
                let normalized = normalizeAuthorList(authorSource)
                if normalized != authorSource {
                    if pending["author"] == nil { changedFields += 1 }
                    pending["author"] = normalized
                }
            }
            guard changedFields > 0 else { continue }

            // Splice the cleaned values into the entry's verbatim block so every field we
            // did *not* touch keeps its exact bytes. If any field resists splicing we skip
            // the entry rather than let it fall back to a lossy full regeneration.
            var splicedSource = entry.rawSource
            if let original = entry.rawSource {
                var working = original
                var ok = true
                for (key, value) in pending.sorted(by: { $0.key < $1.key }) {
                    guard let next = parser.replacingFieldValue(inEntrySource: working,
                                                                field: key, with: value) else {
                        ok = false
                        break
                    }
                    working = next
                }
                guard ok else { continue }
                splicedSource = working
            }

            for (key, value) in pending { entry.fields[key] = displayValue(of: value) }
            // `fields` didSet cleared rawSource; restore the spliced block (nil for entries
            // that never had one, e.g. added in-session).
            entry.rawSource = splicedSource
            entries[index] = entry
            changedEntries += 1
            fieldChanges += changedFields
        }
        return Report(entriesChanged: changedEntries, fieldsChanged: fieldChanges)
    }

    /// The groups `mergeDuplicates` would collapse. Callers must show these before
    /// merging — a merge deletes references, and there is no undo.
    public func duplicateCandidates(in entries: [BibEntry]) -> [MergeCandidate] {
        duplicateGroups(in: entries).map { group in
            MergeCandidate(reason: group.reason,
                           keepKey: entries[group.indices[0]].citeKey,
                           removeKeys: group.indices.dropFirst().map { entries[$0].citeKey },
                           title: entries[group.indices[0]].title)
        }
    }

    /// Merge entries that look like duplicates (same DOI, or same author+year+title) by
    /// keeping the richest field set and dropping the redundant entry.
    public func mergeDuplicates(entries: inout [BibEntry]) -> Report {
        var indicesToRemove = Set<Int>()
        var removedKeys: [String] = []
        var merged = 0
        for group in duplicateGroups(in: entries) {
            let primary = group.indices[0]
            for j in group.indices.dropFirst() {
                let donor = entries[j]
                for (k, v) in donor.fields where (entries[primary].fields[k]?.isEmpty ?? true) {
                    entries[primary].fields[k] = v
                }
                indicesToRemove.insert(j)
                removedKeys.append(donor.citeKey)
            }
            merged += group.indices.count - 1
        }
        // Remove from highest index first so earlier indices stay valid.
        for i in indicesToRemove.sorted(by: >) {
            entries.remove(at: i)
        }
        return Report(entriesChanged: merged, fieldsChanged: 0, removedKeys: removedKeys)
    }

    // MARK: - Duplicate detection

    private struct DuplicateGroup {
        let reason: String
        let indices: [Int]
    }

    /// Minimum length of a normalized title before it may stand in for identity. Short
    /// titles ("Editorial", "Introduction") repeat across unrelated works.
    private static let minimumTitleKeyLength = 8

    private func duplicateGroups(in entries: [BibEntry]) -> [DuplicateGroup] {
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (i, entry) in entries.enumerated() {
            guard let key = duplicateKey(for: entry) else { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(i)
        }
        return order.compactMap { key in
            guard let indices = groups[key], indices.count > 1 else { return nil }
            return DuplicateGroup(reason: key.hasPrefix("doi:") ? String(localized: "same DOI") : String(localized: "same author, year and title"),
                                  indices: indices)
        }
    }

    /// A key two entries must share to be considered the same work, or nil when this
    /// entry carries too little identity to be matched safely. Matching on a partial key
    /// deletes references: `"|2019|"` (no author, no title) and `"smith||"` used to group,
    /// and truncating the title to 40 characters collapsed "… Volume 1" with "… Volume 2".
    private func duplicateKey(for entry: BibEntry) -> String? {
        if let doi = entry.fields["doi"]?.lowercased().trimmingCharacters(in: .whitespaces),
           !doi.isEmpty {
            return "doi:\(doi)"
        }
        let surname = entry.author.components(separatedBy: ",").first?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let titleKey = entry.title.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !surname.isEmpty, !entry.year.isEmpty,
              titleKey.count >= Self.minimumTitleKeyLength else { return nil }
        return "\(surname)|\(entry.year)|\(titleKey)"
    }

    // MARK: - Field-level cleaning

    /// The brace-stripped form the parser would produce for a value — what the rest of the
    /// app displays and searches on.
    private func displayValue(of source: String) -> String {
        source.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private func clean(value: String, field: String) -> String {
        var v = value.replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")

        if field == "title" || field == "booktitle" || field == "journal" {
            // Recase only fully-lowercase values. Fully-uppercase titles are left
            // alone — acronym-heavy titles like "DNA SEQUENCING" would otherwise
            // be mangled into "Dna Sequencing". Values containing a LaTeX macro are
            // left alone too: control sequences are case-sensitive, so recasing
            // `\LaTeX` or `{\'e}` would break the compile.
            if v == v.lowercased() && v != v.uppercased() && !v.contains("\\") {
                v = titleCase(v)
            }
        }
        if field == "pages" {
            // Normalize a simple numeric range to the BibTeX convention "10--20".
            // Only touch values of the exact form "N-M"; anything else (single pages,
            // "10--20", roman numerals, article IDs) is left as-is.
            if let match = v.range(of: #"^(\d+)\s*-\s*(\d+)$"#, options: .regularExpression),
               !v.contains("--") {
                let digits = v[match].components(separatedBy: "-")
                if digits.count == 2 {
                    let lo = digits[0].trimmingCharacters(in: .whitespaces)
                    let hi = digits[1].trimmingCharacters(in: .whitespaces)
                    v = "\(lo)--\(hi)"
                }
            }
        }
        return v
    }

    private static let titleStopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "for", "to", "in", "on", "at", "of", "with", "by", "from", "as",
    ]

    private func titleCase(_ s: String) -> String {
        let words = s.lowercased().split(whereSeparator: { $0.isWhitespace })
        let recased = words.enumerated().map { i, w -> String in
            let str = String(w)
            if i == 0 || !Self.titleStopWords.contains(str) {
                return str.prefix(1).uppercased() + str.dropFirst()
            }
            return str
        }
        return recased.joined(separator: " ")
    }

    // MARK: - Author names

    /// Suffixes that are not surnames. Without the `Last, Jr., First` comma form BibTeX
    /// would print the suffix as the family name, so these lists are left for the user.
    private static let nameSuffixes: Set<String> = [
        "jr", "jr.", "sr", "sr.", "ii", "iii", "iv", "phd", "ph.d.", "md", "m.d.",
    ]

    /// Lowercase "von" particles that belong with the surname, not the given names.
    private static let nameParticles: Set<String> = [
        "van", "von", "de", "del", "della", "der", "den", "di", "da", "dal", "du",
        "la", "le", "los", "ten", "ter", "bin", "ibn", "af", "av",
    ]

    private func normalizeAuthorList(_ author: String) -> String {
        let names = splitTopLevelAnd(author)
        let normalized = names.map { name -> String in
            let n = name.trimmingCharacters(in: .whitespaces)
            if n.contains(",") { return n }
            // A brace-protected name is one literal unit — a corporate author
            // ({World Health Organization}) or a pre-formatted name. BibTeX already reads
            // it as a single surname, and reordering it would unbalance the braces.
            if n.hasPrefix("{") || n.contains("{") || n.contains("}") { return n }
            // BibTeX's "and others" is the et-al. marker, not a person.
            if n.lowercased() == "others" { return n }
            let parts = n.components(separatedBy: " ").filter { !$0.isEmpty }
            guard parts.count >= 2 else { return n }
            if Self.nameSuffixes.contains(parts[parts.count - 1].lowercased()) { return n }
            // Keep a particle run with the surname: "Vincent van Gogh" → "van Gogh, Vincent".
            var surnameStart = parts.count - 1
            while surnameStart > 1, Self.nameParticles.contains(parts[surnameStart - 1].lowercased()) {
                surnameStart -= 1
            }
            let last = parts[surnameStart...].joined(separator: " ")
            let firsts = parts[..<surnameStart].joined(separator: " ")
            return "\(last), \(firsts)"
        }
        return normalized.joined(separator: " and ")
    }

    /// Split an author list on ` and ` at brace depth 0 — BibTeX's actual rule. A braced
    /// corporate name (`{Ernst and Young}`) is one author, not two.
    private func splitTopLevelAnd(_ s: String) -> [String] {
        let chars = Array(s)
        let separator = Array(" and ")
        var parts: [String] = []
        var current = ""
        var depth = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "{" { depth += 1 }
            else if c == "}" { depth = max(0, depth - 1) }
            if depth == 0, i + separator.count <= chars.count,
               Array(chars[i..<(i + separator.count)]) == separator {
                parts.append(current)
                current = ""
                i += separator.count
                continue
            }
            current.append(c)
            i += 1
        }
        parts.append(current)
        return parts
    }
}
