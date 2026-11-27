import Foundation

/// Finds where a diagnostic came from in the full build log, so the panel's "Show full log" link
/// can open the raw log at that line instead of at the top.
///
/// Pure and line-based: the caller splits the log once (`log.components(separatedBy: "\n")`)
/// and gets back a 0-based index into that array.
public enum BuildLogLocator {

    /// An excerpt longer than this is not a per-error excerpt: `CompileService.failureDiagnostics`
    /// attaches the whole log to its fallback diagnostics, and matching on that log's first line
    /// would point every such diagnostic at line 0.
    static let maxExcerptLines = 4

    /// How far below a `!` error line TeX puts its `l.N` context line (the LaTeX Error family
    /// prints a manual pointer, a help line and a blank line first). Mirrors the parser's window.
    static let contextWindow = 6

    /// The 0-based index of the log line where this diagnostic appears, or nil when it cannot be
    /// placed. Tried in order, most specific first:
    /// 1. the first line of the diagnostic's own log excerpt, verbatim;
    /// 2. a `! <message>` error line;
    /// 3. a `file:line: message` line (file-line-error mode);
    /// 4. any line containing the message;
    /// 5. a `l.<sourceLine>` context line, reported at the `!` line above it when there is one.
    ///
    /// When a candidate occurs more than once (the same error on several source lines), the one
    /// followed by `l.<sourceLine>` wins; otherwise the first.
    public static func lineIndex(message: String, excerpt: String?, sourceLine: Int?,
                                 file: String?, in lines: [String]) -> Int? {
        guard !lines.isEmpty else { return nil }
        let trimmedMessage = message.trimmingCharacters(in: .whitespaces)

        // 1. The excerpt's first line is copied straight from the log by the parser.
        if let excerpt {
            let excerptLines = excerpt.components(separatedBy: "\n")
            if excerptLines.count <= maxExcerptLines,
               let first = excerptLines.first?.trimmingCharacters(in: .whitespaces), !first.isEmpty,
               let hit = pick(matching(lines, { $0.trimmingCharacters(in: .whitespaces) == first }),
                              sourceLine: sourceLine, lines: lines) {
                return hit
            }
        }

        guard !trimmedMessage.isEmpty || sourceLine != nil else { return nil }

        if !trimmedMessage.isEmpty {
            // 2. "! Undefined control sequence." and friends.
            if let hit = pick(matching(lines, {
                $0.hasPrefix("!") && $0.dropFirst().trimmingCharacters(in: .whitespaces) == trimmedMessage
            }), sourceLine: sourceLine, lines: lines) {
                return hit
            }

            // 3. "./main.tex:12: Undefined control sequence."
            if let file, let sourceLine {
                let needle = "\((file as NSString).lastPathComponent):\(sourceLine):"
                if let hit = lines.firstIndex(where: { $0.contains(needle) }) {
                    return hit
                }
            }

            // 4. The message anywhere on a line. Short messages ("Error") would match noise.
            if trimmedMessage.count >= 8,
               let hit = pick(matching(lines, { $0.contains(trimmedMessage) }),
                              sourceLine: sourceLine, lines: lines) {
                return hit
            }
        }

        // 5. TeX's own context line for the source line.
        if let sourceLine, let context = lines.firstIndex(where: { isContextLine($0, for: sourceLine) }) {
            let floor = max(0, context - contextWindow)
            for index in stride(from: context - 1, through: floor, by: -1) where lines[index].hasPrefix("!") {
                return index
            }
            return context
        }
        return nil
    }

    private static func matching(_ lines: [String], _ predicate: (String) -> Bool) -> [Int] {
        lines.indices.filter { predicate(lines[$0]) }
    }

    /// The first candidate, or, when there are several and a source line is known, the one whose
    /// following lines carry that source line's `l.N` context.
    private static func pick(_ candidates: [Int], sourceLine: Int?, lines: [String]) -> Int? {
        guard let first = candidates.first else { return nil }
        guard candidates.count > 1, let sourceLine else { return first }
        for candidate in candidates {
            let end = min(lines.count - 1, candidate + contextWindow)
            guard candidate < end else { continue }
            for index in (candidate + 1)...end {
                if lines[index].hasPrefix("!") { break }
                if isContextLine(lines[index], for: sourceLine) { return candidate }
            }
        }
        return first
    }

    /// `l.40 The \textbg` (or a bare `l.40`) for source line 40, but not `l.400`.
    static func isContextLine(_ line: String, for sourceLine: Int) -> Bool {
        let prefix = "l.\(sourceLine)"
        guard line.hasPrefix(prefix) else { return false }
        let rest = line.dropFirst(prefix.count)
        return rest.first.map { !$0.isNumber } ?? true
    }
}

/// How the raw log panel lays out a (possibly huge) log: which lines are shown, where the
/// "more lines not shown" markers go, and how the shown lines are grouped into text blocks.
///
/// A focused line (from "Show full log") gets a block of its own so the panel can scroll to it
/// and highlight exactly that line. A focused line that falls in the elided middle of a long log
/// is kept visible with a window of context around it.
public struct BuildLogLayout: Equatable {
    public struct Chunk: Identifiable, Equatable {
        /// Index of the chunk's first displayed line. Unique and stable for a given layout.
        public let id: Int
        public let text: String
        public let isFocus: Bool
    }

    public let chunks: [Chunk]
    /// Log lines not shown at all (0 when the whole log fits).
    public let hiddenLineCount: Int
    /// The chunk holding the focused line, when one was requested and is in range.
    public let focusChunkID: Int?

    /// Lines of context kept on each side of a focused line that would otherwise be elided.
    public static let focusContext = 50

    public static func make(lines: [String], linesPerChunk: Int, maxDisplayedLines: Int,
                            focusLine: Int?) -> BuildLogLayout {
        let count = lines.count
        let focus = focusLine.flatMap { (0..<count).contains($0) ? $0 : nil }
        let perChunk = max(1, linesPerChunk)

        // Which ranges of the log are shown.
        var segments: [Range<Int>]
        if count <= maxDisplayedLines {
            segments = [0..<count]
        } else {
            let half = maxDisplayedLines / 2
            let head = 0..<half
            let tail = (count - half)..<count
            segments = [head]
            if let focus, focus >= head.upperBound, focus < tail.lowerBound {
                let lower = max(head.upperBound, focus - focusContext)
                let upper = min(tail.lowerBound, focus + focusContext + 1)
                segments.append(lower..<upper)
            }
            segments.append(tail)
        }

        // Displayed entries: a log line (with its original index) or an elision marker.
        enum Entry { case line(Int), marker(String) }
        var entries: [Entry] = []
        var shown = 0
        var previousEnd = 0
        for segment in segments {
            let gap = segment.lowerBound - previousEnd
            if gap > 0 {
                entries.append(.marker(""))
                entries.append(.marker("*** \(gap) more lines not shown ***"))
                entries.append(.marker(""))
            }
            entries.append(contentsOf: segment.map(Entry.line))
            shown += segment.count
            previousEnd = segment.upperBound
        }

        var chunks: [Chunk] = []
        var focusChunkID: Int?
        var pending: [String] = []
        var pendingStart = 0
        func flush() {
            guard !pending.isEmpty else { return }
            chunks.append(Chunk(id: pendingStart, text: pending.joined(separator: "\n"), isFocus: false))
            pending = []
        }
        for (displayIndex, entry) in entries.enumerated() {
            switch entry {
            case .line(let index) where index == focus:
                flush()
                chunks.append(Chunk(id: displayIndex, text: lines[index], isFocus: true))
                focusChunkID = displayIndex
            case .line(let index):
                if pending.isEmpty { pendingStart = displayIndex }
                pending.append(lines[index])
            case .marker(let text):
                if pending.isEmpty { pendingStart = displayIndex }
                pending.append(text)
            }
            if pending.count == perChunk { flush() }
        }
        flush()

        return BuildLogLayout(chunks: chunks, hiddenLineCount: count - shown, focusChunkID: focusChunkID)
    }
}
