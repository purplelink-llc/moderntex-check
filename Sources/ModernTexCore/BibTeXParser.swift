import Foundation

/// Parses and rewrites BibTeX files. Stateless, so it is safe to use from any thread — which the
/// library save path depends on: rewriting a real 1,800-entry bibliography takes ~600 ms and must
/// not happen on the main thread.
public final class BibTeXParser: Sendable {

    public init() {}

    /// Reads and parses the `.bib` at `url`.
    ///
    /// Decoding goes through `TextFileIO` rather than a bare `String(contentsOf:encoding:.utf8)`
    /// so this reader cannot disagree with the editor about the same file. It used to: the app
    /// deliberately supports Latin-1 source, so a `refs.bib` the user could open, edit and save
    /// perfectly well returned zero entries here — and the reference checker then reported every
    /// `\\cite` in the manuscript as undefined.
    public func parse(url: URL) -> [BibEntry] {
        guard let decoded = TextFileIO.read(url) else { return [] }
        return parse(string: decoded.text)
    }

    public func parse(string: String) -> [BibEntry] {
        var entries: [BibEntry] = []
        var pos = string.startIndex

        while pos < string.endIndex {
            skipWhitespaceAndComments(&pos, in: string)
            guard pos < string.endIndex else { break }

            if string[pos] == "@" {
                if let entry = parseEntry(from: &pos, in: string) {
                    entries.append(entry)
                }
            } else {
                pos = string.index(after: pos)
            }
        }
        return entries
    }

    private func parseEntry(from pos: inout String.Index, in s: String) -> BibEntry? {
        guard pos < s.endIndex, s[pos] == "@" else { return nil }
        let entryStart = pos
        pos = s.index(after: pos)

        let typeStart = pos
        while pos < s.endIndex && s[pos] != "{" && s[pos] != "(" { pos = s.index(after: pos) }
        let entryType = String(s[typeStart..<pos]).trimmingCharacters(in: .whitespaces).lowercased()

        guard pos < s.endIndex else { return nil }
        let openBrace = s[pos]
        let closeBrace: Character = openBrace == "{" ? "}" : ")"
        pos = s.index(after: pos)

        skipWhitespace(&pos, in: s)

        let keyStart = pos
        while pos < s.endIndex && s[pos] != "," && s[pos] != closeBrace {
            pos = s.index(after: pos)
        }
        let citeKey = String(s[keyStart..<pos]).trimmingCharacters(in: .whitespaces)
        guard !citeKey.isEmpty else { return nil }

        if pos < s.endIndex && s[pos] == "," { pos = s.index(after: pos) }

        var fields: [String: String] = [:]
        var macroFields: Set<String> = []

        while pos < s.endIndex {
            skipWhitespaceAndComments(&pos, in: s)
            guard pos < s.endIndex else { break }
            if s[pos] == closeBrace { pos = s.index(after: pos); break }

            let fieldStart = pos
            while pos < s.endIndex && s[pos] != "=" && s[pos] != closeBrace {
                pos = s.index(after: pos)
            }
            let fieldName = String(s[fieldStart..<pos]).trimmingCharacters(in: .whitespaces).lowercased()
            guard pos < s.endIndex, s[pos] == "=" else { continue }
            pos = s.index(after: pos)
            skipWhitespace(&pos, in: s)

            // Record the delimiter before parsing: a value that starts with neither `{` nor `"`
            // is a bare token — a number, or an `@string` macro reference whose parsed value is
            // the macro name rather than prose.
            let valueIsBareToken = pos < s.endIndex && s[pos] != "{" && s[pos] != "\""
            let value = parseFieldValue(from: &pos, in: s)

            if !fieldName.isEmpty {
                fields[fieldName] = cleanBraces(value)
                if valueIsBareToken, !value.allSatisfy(\.isNumber) {
                    macroFields.insert(fieldName)
                }
            }

            skipWhitespace(&pos, in: s)
            if pos < s.endIndex && s[pos] == "," { pos = s.index(after: pos) }
        }

        guard entryType != "string" && entryType != "preamble" && entryType != "comment" else { return nil }
        var entry = BibEntry(citeKey: citeKey, entryType: entryType, fields: fields)
        entry.macroFields = macroFields
        // Keep the exact source text so unmodified entries round-trip to disk losslessly
        // (the parsed `fields` above are brace-stripped for display and must never be
        // re-serialized for entries the user didn't edit).
        entry.rawSource = String(s[entryStart..<pos]).trimmingCharacters(in: .whitespacesAndNewlines)
        return entry
    }

    // MARK: - Raw block parsing & lossless rewrites

    /// A contiguous chunk of a .bib file: either a parsed entry (with its exact source
    /// text) or verbatim non-entry content (@string/@preamble/@comment blocks,
    /// inter-entry comments, whitespace).
    struct RawBlock {
        var raw: String
        var entry: BibEntry?    // nil for non-entry content — preserved verbatim
    }

    /// Split a .bib file into a sequence of raw blocks. Concatenating `raw` of every
    /// block reproduces the input exactly.
    func parseBlocks(string: String) -> [RawBlock] {
        var blocks: [RawBlock] = []
        var pos = string.startIndex
        var segmentStart = pos

        func flushNonEntry(upTo end: String.Index) {
            if segmentStart < end {
                blocks.append(RawBlock(raw: String(string[segmentStart..<end]), entry: nil))
            }
        }

        while pos < string.endIndex {
            // Skip `%` comments exactly as `parse(string:)` does via skipWhitespaceAndComments.
            //
            // Without this the two disagree about where entries begin: a `%` line containing an
            // `@` — a commented-out entry, or prose like "% maintained by jane@dept.edu" — starts
            // a phantom block here but not there. `rewrite` then treats the text that phantom
            // block swallowed as belonging to an entry nobody claims, and DELETES IT. Observed:
            // one commented-out entry silently removed the live `@article` that followed it, and
            // the milder prose case removed user text with `droppedKeys` empty, so nothing was
            // even reported. The raw-block concatenation invariant is unaffected — skipped
            // comment text simply stays in the surrounding non-entry segment.
            if string[pos] == "%" {
                while pos < string.endIndex && !string[pos].isNewline { pos = string.index(after: pos) }
                continue
            }
            if string[pos] == "@" {
                let blockStart = pos
                var probe = pos
                let entry = parseEntry(from: &probe, in: string)
                if probe > blockStart {
                    flushNonEntry(upTo: blockStart)
                    blocks.append(RawBlock(raw: String(string[blockStart..<probe]), entry: entry))
                    pos = probe
                    segmentStart = pos
                } else {
                    pos = string.index(after: pos)
                }
            } else {
                pos = string.index(after: pos)
            }
        }
        flushNonEntry(upTo: string.endIndex)
        return blocks
    }

    /// What a `rewrite` pass did to the blocks it walked, so callers can tell the user
    /// about anything that disappeared instead of shrinking their file in silence.
    public struct RewriteResult: Sendable {
        public let content: String
        /// Citekeys whose block was kept verbatim because the key had already been written
        /// from an earlier block or an earlier file (two .bib files defining the same key).
        public let preservedDuplicateKeys: [String]
        /// Citekeys whose block was removed because no in-memory entry claims them
        /// (a genuine delete/merge — or an entry that fell out of memory unexpectedly).
        public let droppedKeys: [String]
    }

    /// Rewrite a .bib file's content against the current in-memory `entries`,
    /// preserving raw blocks:
    ///  - Non-entry blocks (@string/@preamble/@comment, comments, whitespace) are kept verbatim.
    ///  - Entry blocks whose entry is unmodified in-session are kept verbatim.
    ///  - Entry blocks whose entry was edited keep every byte of their original source
    ///    except the individual field values that actually changed.
    ///  - Entry blocks with no surviving in-memory entry are dropped (deleted/merged).
    /// Entries in `entries` that appear in no block are NOT appended — callers decide
    /// where new entries belong (this keeps inline-parsed entries out of .bib files).
    /// `consumed` accumulates citekeys already written, so multi-file rewrites never
    /// serialize the same entry twice.
    public func rewrite(fileContent: String, entries: [BibEntry], consumed: inout Set<String>) -> String {
        rewriteReportingChanges(fileContent: fileContent, entries: entries, consumed: &consumed).content
    }

    /// `rewrite`, plus the list of blocks it preserved as duplicates or dropped.
    public func rewriteReportingChanges(fileContent: String, entries: [BibEntry],
                                        consumed: inout Set<String>) -> RewriteResult {
        var output = ""
        var duplicates: [String] = []
        var dropped: [String] = []
        for block in parseBlocks(string: fileContent) {
            guard let blockEntry = block.entry else {
                output += block.raw
                continue
            }
            if consumed.contains(blockEntry.citeKey) {
                // Two files (or two blocks) legitimately define the same key — a shared group
                // library copied next to a local one is the common case. Dropping the second
                // copy would silently shrink the user's .bib, so keep it byte-for-byte and
                // report the collision instead.
                output += block.raw
                duplicates.append(blockEntry.citeKey)
                continue
            }
            // Prefer an exact raw-source match (survives in-memory citekey collisions),
            // then fall back to citekey matching.
            let match = entries.first(where: { $0.rawSource != nil && $0.rawSource == block.entry?.rawSource })
                ?? entries.first(where: { $0.citeKey == blockEntry.citeKey })
            guard let current = match, !consumed.contains(current.citeKey) else {
                dropped.append(blockEntry.citeKey)
                continue
            }
            if current.rawSource != nil {
                output += current.rawBibTeX
            } else {
                // The entry was edited in-session, so `rawBibTeX` would re-serialize it from
                // brace-stripped parsed fields — turning `{DNA}` into `DNA` and `Erd{\H{o}}s`
                // into `Erd\Hos`, which stops compiling. Splice only the values that actually
                // differ from what is on disk into the original block instead.
                output += mergedEntrySource(originalBlock: block.raw, disk: blockEntry, current: current)
            }
            consumed.insert(current.citeKey)
        }
        return RewriteResult(content: output, preservedDuplicateKeys: duplicates, droppedKeys: dropped)
    }

    /// Rebuild an edited entry's block from its on-disk source, replacing only the fields
    /// whose value differs from the parsed on-disk value. Every untouched field keeps its
    /// exact bytes — brace protection, accent macros, `@string` macro references, field
    /// order, delimiter style and intra-entry comments all survive. Falls back to full
    /// regeneration only when the block cannot be spliced.
    private func mergedEntrySource(originalBlock: String, disk: BibEntry, current: BibEntry) -> String {
        var out = originalBlock
        guard !fieldSpans(inEntrySource: out).isEmpty else { return current.rawBibTeX }

        for (name, value) in current.fields.sorted(by: { $0.key < $1.key }) {
            if disk.fields[name] == value { continue }
            if let replaced = replacingFieldValue(inEntrySource: out, field: name, with: value) {
                out = replaced
            } else if let inserted = insertingField(inEntrySource: out, field: name, value: value) {
                out = inserted
            } else {
                return current.rawBibTeX
            }
        }
        for name in disk.fields.keys where current.fields[name] == nil {
            if let removed = removingField(inEntrySource: out, field: name) { out = removed }
        }
        if disk.citeKey != current.citeKey || disk.entryType != current.entryType,
           let rekeyed = replacingHeader(inEntrySource: out, type: current.entryType, key: current.citeKey) {
            out = rekeyed
        }
        return out
    }

    /// Surgically replace a single entry's block inside `fileContent`, leaving every
    /// other byte untouched. Locates the block by the entry's original raw source text
    /// first, then by `@type{citeKey,` header + balanced-brace scan. Returns nil when
    /// the entry cannot be found in this file (e.g. it came from another .bib file or
    /// was heuristically parsed from an inline `thebibliography` block).
    public func replacingEntryBlock(in fileContent: String, originalEntry: BibEntry,
                             with newBlock: String) -> String? {
        // 1. Exact raw source match.
        if let raw = originalEntry.rawSource, let range = fileContent.range(of: raw) {
            return fileContent.replacingCharacters(in: range, with: newBlock)
        }
        // 2. Header match + balanced-brace scan.
        let escapedKey = NSRegularExpression.escapedPattern(for: originalEntry.citeKey)
        let pattern = "@[A-Za-z]+\\s*[{(]\\s*\(escapedKey)\\s*,"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: fileContent,
                                       range: NSRange(fileContent.startIndex..., in: fileContent)),
              let headerRange = Range(m.range, in: fileContent) else { return nil }
        // Walk from the entry's opening `@` to its balanced close.
        var probe = headerRange.lowerBound
        guard parseEntry(from: &probe, in: fileContent) != nil,
              probe > headerRange.lowerBound else { return nil }
        return fileContent.replacingCharacters(in: headerRange.lowerBound..<probe, with: newBlock)
    }

    // MARK: - Field-level surgery inside a single entry's raw source

    /// One field of an entry, located inside that entry's verbatim source block.
    /// `value` covers the value text *including* its `{}`/`""` delimiters; `whole`
    /// covers `name = value` plus its trailing comma.
    struct RawFieldSpan {
        let name: String
        let value: Range<String.Index>
        let whole: Range<String.Index>
    }

    /// Locate every field of a single entry inside its verbatim source block.
    /// Returns [] when `source` is not a single well-formed entry.
    func fieldSpans(inEntrySource s: String) -> [RawFieldSpan] {
        var pos = s.startIndex
        guard pos < s.endIndex, s[pos] == "@" else { return [] }
        pos = s.index(after: pos)
        while pos < s.endIndex && s[pos] != "{" && s[pos] != "(" { pos = s.index(after: pos) }
        guard pos < s.endIndex else { return [] }
        let closeBrace: Character = s[pos] == "{" ? "}" : ")"
        pos = s.index(after: pos)
        while pos < s.endIndex && s[pos] != "," && s[pos] != closeBrace { pos = s.index(after: pos) }
        guard pos < s.endIndex, s[pos] == "," else { return [] }
        pos = s.index(after: pos)

        var spans: [RawFieldSpan] = []
        while pos < s.endIndex {
            skipWhitespaceAndComments(&pos, in: s)
            guard pos < s.endIndex, s[pos] != closeBrace else { break }
            let nameStart = pos
            while pos < s.endIndex && s[pos] != "=" && s[pos] != closeBrace { pos = s.index(after: pos) }
            let name = String(s[nameStart..<pos])
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard pos < s.endIndex, s[pos] == "=" else { break }
            pos = s.index(after: pos)
            skipWhitespace(&pos, in: s)
            let valueStart = pos
            _ = parseFieldValue(from: &pos, in: s)
            let valueEnd = pos
            var wholeEnd = pos
            skipWhitespace(&pos, in: s)
            if pos < s.endIndex && s[pos] == "," { pos = s.index(after: pos); wholeEnd = pos }
            guard !name.isEmpty, valueStart <= valueEnd else { continue }
            spans.append(RawFieldSpan(name: name,
                                      value: valueStart..<valueEnd,
                                      whole: nameStart..<wholeEnd))
        }
        return spans
    }

    /// Each field's value exactly as the user wrote it, with one level of surrounding
    /// `{}`/`""` removed but every inner brace group and escape sequence intact. This is
    /// the form a cleanup pass must operate on — the `fields` dictionary is brace-stripped
    /// for display and is lossy.
    public func rawFieldValues(inEntrySource s: String) -> [String: String] {
        var out: [String: String] = [:]
        for span in fieldSpans(inEntrySource: s) {
            out[span.name] = unwrapDelimiters(String(s[span.value]))
        }
        return out
    }

    /// Strip the outermost `{…}` / `"…"` pair, but only when it really wraps the whole
    /// value — `{A} and {B}` must not lose its braces.
    private func unwrapDelimiters(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, let last = t.last, t.count >= 2 else { return t }
        if first == "\"" && last == "\"" { return String(t.dropFirst().dropLast()) }
        guard first == "{" && last == "}" else { return t }
        var depth = 0
        for (offset, ch) in t.enumerated() {
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { return offset == t.count - 1 ? String(t.dropFirst().dropLast()) : t }
            }
        }
        return t
    }

    /// Replace one field's value inside an entry's raw source block, keeping the author's
    /// original delimiter style and leaving every other byte alone. Returns nil when the
    /// entry has no such field.
    public func replacingFieldValue(inEntrySource s: String, field: String, with newValue: String) -> String? {
        let name = field.lowercased()
        guard let span = fieldSpans(inEntrySource: s).last(where: { $0.name == name }) else { return nil }
        let old = String(s[span.value]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rebuilt: String
        if old.hasPrefix("\"") {
            rebuilt = "\"\(newValue)\""
        } else if old.hasPrefix("{") {
            rebuilt = "{\(newValue)}"
        } else {
            // A bare value is a number or an `@string` macro reference. Only re-emit it bare
            // while it still looks like one; anything else has to be braced to stay parseable.
            let isBareToken = !newValue.isEmpty
                && newValue.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
            rebuilt = isBareToken ? newValue : "{\(newValue)}"
        }
        return s.replacingCharacters(in: span.value, with: rebuilt)
    }

    /// Append a field the block does not yet have, matching the indentation and comma
    /// style of the block's last field.
    private func insertingField(inEntrySource s: String, field: String, value: String) -> String? {
        guard let last = fieldSpans(inEntrySource: s).last else { return nil }
        let lastBreak = s[..<last.whole.lowerBound].lastIndex(where: \.isNewline)
        let lineStart = lastBreak.map { s.index(after: $0) } ?? s.startIndex
        let leading = String(s[lineStart..<last.whole.lowerBound])
        let indent = leading.allSatisfy { $0 == " " || $0 == "\t" } ? leading : "  "
        let needsComma = !String(s[last.whole]).hasSuffix(",")
        // Match the block's own line ending. A lone LF spliced into a CRLF file makes the
        // coauthor's diff show a mixed-ending file for a one-field edit.
        let newline = lastBreak.map { String(s[$0]) } ?? "\n"
        let insertion = (needsComma ? "," : "") + newline + "\(indent)\(field) = {\(value)},"
        return s.replacingCharacters(in: last.whole.upperBound..<last.whole.upperBound, with: insertion)
    }

    /// Remove a field from a block, taking its leading newline+indent with it so the
    /// block is not left with a blank line.
    private func removingField(inEntrySource s: String, field: String) -> String? {
        let name = field.lowercased()
        guard let span = fieldSpans(inEntrySource: s).last(where: { $0.name == name }) else { return nil }
        var start = span.whole.lowerBound
        if let newline = s[..<start].lastIndex(where: \.isNewline),
           s[s.index(after: newline)..<start].allSatisfy({ $0 == " " || $0 == "\t" }) {
            start = newline
        }
        return s.replacingCharacters(in: start..<span.whole.upperBound, with: "")
    }

    /// Rewrite just the `@type{key,` header of a block.
    private func replacingHeader(inEntrySource s: String, type: String, key: String) -> String? {
        guard let open = s.firstIndex(where: { $0 == "{" || $0 == "(" }),
              let comma = s[s.index(after: open)...].firstIndex(of: ",") else { return nil }
        return s.replacingCharacters(in: s.startIndex..<comma, with: "@\(type)\(s[open])\(key)")
    }

    private func parseFieldValue(from pos: inout String.Index, in s: String) -> String {
        guard pos < s.endIndex else { return "" }

        if s[pos] == "{" {
            return parseBraceValue(from: &pos, in: s)
        } else if s[pos] == "\"" {
            return parseQuotedValue(from: &pos, in: s)
        } else {
            let start = pos
            while pos < s.endIndex && s[pos] != "," && s[pos] != "}" && !s[pos].isNewline {
                pos = s.index(after: pos)
            }
            return String(s[start..<pos]).trimmingCharacters(in: .whitespaces)
        }
    }

    private func parseBraceValue(from pos: inout String.Index, in s: String) -> String {
        guard pos < s.endIndex, s[pos] == "{" else { return "" }
        pos = s.index(after: pos)
        var result = ""
        var depth = 1
        while pos < s.endIndex && depth > 0 {
            let ch = s[pos]
            if ch == "{" { depth += 1; result.append(ch) }
            else if ch == "}" { depth -= 1; if depth > 0 { result.append(ch) } }
            else { result.append(ch) }
            pos = s.index(after: pos)
        }
        return result
    }

    private func parseQuotedValue(from pos: inout String.Index, in s: String) -> String {
        guard pos < s.endIndex, s[pos] == "\"" else { return "" }
        pos = s.index(after: pos)
        var result = ""
        var depth = 0
        while pos < s.endIndex {
            let ch = s[pos]
            if ch == "{" { depth += 1; result.append(ch) }
            else if ch == "}" { depth -= 1; result.append(ch) }
            else if ch == "\"" && depth == 0 { pos = s.index(after: pos); break }
            else { result.append(ch) }
            pos = s.index(after: pos)
        }
        return result
    }

    private func cleanBraces(_ s: String) -> String {
        var result = s
        result = result.replacingOccurrences(of: "{", with: "")
        result = result.replacingOccurrences(of: "}", with: "")
        return result.trimmingCharacters(in: .whitespaces)
    }

    private func skipWhitespace(_ pos: inout String.Index, in s: String) {
        while pos < s.endIndex && s[pos].isWhitespace { pos = s.index(after: pos) }
    }

    private func skipWhitespaceAndComments(_ pos: inout String.Index, in s: String) {
        while pos < s.endIndex {
            if s[pos].isWhitespace { pos = s.index(after: pos) }
            else if s[pos] == "%" {
                while pos < s.endIndex && !s[pos].isNewline { pos = s.index(after: pos) }
            } else { break }
        }
    }

    // MARK: - Generate BibTeX from DOI / arXiv / URL

    /// Decide which lookup service to use based on the format of the input.
    /// Supports raw DOI, arXiv IDs (e.g. `2310.12345` or `arXiv:cs.AI/0501001`), and full URLs.
    public func generateEntry(fromDOI input: String) async -> BibEntry? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)

        // arXiv detection (arxiv.org URL, "arXiv:..." prefix, or NN.NNNN/NNN.NNNNN ID)
        if let arxivId = extractArxivID(from: trimmed) {
            return await generateEntry(fromArxiv: arxivId)
        }

        let cleanDOI = trimmed
            .replacingOccurrences(of: "https://doi.org/", with: "")
            .replacingOccurrences(of: "http://doi.org/", with: "")
            .replacingOccurrences(of: "doi:", with: "")

        guard let encodedDOI = cleanDOI.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.crossref.org/works/\(encodedDOI)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = json["message"] as? [String: Any] else {
            return nil
        }

        var fields: [String: String] = [:]

        if let titles = msg["title"] as? [String], let t = titles.first { fields["title"] = t }
        if let year = ((msg["published"] as? [String: Any] ?? msg["issued"] as? [String: Any]))?["date-parts"] as? [[Int]],
           let y = year.first?.first { fields["year"] = String(y) }

        if let authors = msg["author"] as? [[String: Any]] {
            let authorStr = authors.map { a in
                let family = a["family"] as? String ?? ""
                let given = a["given"] as? String ?? ""
                return given.isEmpty ? family : "\(family), \(given)"
            }.joined(separator: " and ")
            fields["author"] = authorStr
        }

        if let journal = (msg["container-title"] as? [String])?.first { fields["journal"] = journal }
        if let publisher = msg["publisher"] as? String { fields["publisher"] = publisher }
        if let vol = msg["volume"] as? String { fields["volume"] = vol }
        if let num = msg["issue"] as? String { fields["number"] = num }
        if let pages = msg["page"] as? String { fields["pages"] = pages }

        // Richer metadata that journals often want
        if let issn = msg["ISSN"] as? [String], let s = issn.first { fields["issn"] = s }
        if let isbn = msg["ISBN"] as? [String], let s = isbn.first { fields["isbn"] = s }
        if let abs = msg["abstract"] as? String {
            // CrossRef often returns JATS-wrapped abstracts; strip tags.
            fields["abstract"] = stripHTMLTags(abs)
        }
        if let subjects = msg["subject"] as? [String], !subjects.isEmpty {
            fields["keywords"] = subjects.joined(separator: ", ")
        }
        if let urlString = msg["URL"] as? String { fields["url"] = urlString }
        if let editors = msg["editor"] as? [[String: Any]] {
            let editorStr = editors.map { e in
                let family = e["family"] as? String ?? ""
                let given = e["given"] as? String ?? ""
                return given.isEmpty ? family : "\(family), \(given)"
            }.joined(separator: " and ")
            if !editorStr.isEmpty { fields["editor"] = editorStr }
        }
        fields["doi"] = cleanDOI

        let entryType: String
        let typeArr = msg["type"] as? String ?? "article"
        switch typeArr {
        case "proceedings-article": entryType = "inproceedings"
        case "book": entryType = "book"
        case "book-chapter": entryType = "incollection"
        case "monograph", "edited-book": entryType = "book"
        case "report": entryType = "techreport"
        case "dissertation": entryType = "phdthesis"
        default: entryType = "article"
        }

        let keyBase = (fields["author"]?.components(separatedBy: ",").first ?? "unknown")
            .trimmingCharacters(in: .whitespaces)
            .components(separatedBy: " ").last ?? "unknown"
        let year = fields["year"] ?? "xxxx"
        let citeKey = "\(keyBase.lowercased())\(year)"

        return BibEntry(citeKey: citeKey, entryType: entryType, fields: fields)
    }

    /// Pull metadata for an arXiv preprint via the public arXiv Atom API.
    public func generateEntry(fromArxiv arxivId: String) async -> BibEntry? {
        let id = arxivId.replacingOccurrences(of: "arXiv:", with: "")
        let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id
        guard let url = URL(string: "https://export.arxiv.org/api/query?id_list=\(encodedID)") else {
            return nil
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let xml = String(data: data, encoding: .utf8) else {
            return nil
        }
        var fields: [String: String] = [:]
        fields["title"] = firstAtomElement(xml, tag: "title", afterTag: "</author>") ??
            firstAtomElement(xml, tag: "title", afterTag: "<entry>")
        fields["abstract"] = firstAtomElement(xml, tag: "summary")
        if let published = firstAtomElement(xml, tag: "published") {
            fields["year"] = String(published.prefix(4))
        }
        // Collect <author><name>...</name></author>
        let authors = collectAuthorsFromAtom(xml)
        if !authors.isEmpty {
            fields["author"] = authors.joined(separator: " and ")
        }
        fields["eprint"] = id
        fields["archivePrefix"] = "arXiv"
        fields["url"] = "https://arxiv.org/abs/\(id)"

        // Categorize the journal slot as the arXiv class if available
        if let category = firstAtomAttribute(xml, tag: "category", attribute: "term") {
            fields["primaryClass"] = category
        }

        let keyBase = (authors.first?.components(separatedBy: ",").first ?? "arxiv")
            .lowercased().filter { $0.isLetter }
        let year = fields["year"] ?? ""
        let citeKey = "\(keyBase)\(year)_\(id.replacingOccurrences(of: ".", with: ""))"
        return BibEntry(citeKey: citeKey, entryType: "misc", fields: fields)
    }

    // MARK: - arXiv helpers

    private func extractArxivID(from input: String) -> String? {
        if input.lowercased().hasPrefix("arxiv:") {
            return String(input.dropFirst(6))
        }
        if let range = input.range(of: #"arxiv\.org/(?:abs|pdf)/([^\s/?]+)"#, options: .regularExpression) {
            let match = String(input[range])
            return match.components(separatedBy: "/").last?.replacingOccurrences(of: ".pdf", with: "")
        }
        // Bare modern arXiv ID: 2310.12345 (with optional vN suffix)
        if input.range(of: #"^\d{4}\.\d{4,5}(v\d+)?$"#, options: .regularExpression) != nil {
            return input
        }
        return nil
    }

    private func firstAtomElement(_ xml: String, tag: String, afterTag: String? = nil) -> String? {
        var search = xml
        if let after = afterTag, let r = search.range(of: after) {
            search = String(search[r.upperBound...])
        }
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: search, range: NSRange(search.startIndex..., in: search)),
              let r = Range(match.range(at: 1), in: search) else { return nil }
        return String(search[r])
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private func collectAuthorsFromAtom(_ xml: String) -> [String] {
        let pattern = "<author>\\s*<name>([^<]+)</name>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsXml = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: nsXml.length))
        return matches.compactMap { m -> String? in
            guard m.numberOfRanges > 1 else { return nil }
            let raw = nsXml.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            // Try to convert "First Last" to "Last, First"
            let parts = raw.components(separatedBy: " ")
            if parts.count >= 2 {
                return "\(parts.last!), \(parts.dropLast().joined(separator: " "))"
            }
            return raw
        }
    }

    private func firstAtomAttribute(_ xml: String, tag: String, attribute: String) -> String? {
        let pattern = "<\(tag)[^>]*\\b\(attribute)=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let r = Range(match.range(at: 1), in: xml) else { return nil }
        return String(xml[r])
    }

    private func stripHTMLTags(_ s: String) -> String {
        let pattern = "<[^>]+>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let nsRange = NSRange(s.startIndex..., in: s)
        return regex.stringByReplacingMatches(in: s, range: nsRange, withTemplate: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
