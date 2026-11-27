import Foundation

// MARK: - File stamp (external-modification detection)

/// An identity stamp for a file's on-disk state, captured every time the app reads a file and
/// every time it writes one.
///
/// The invariant this exists to protect: **ModernTeX must never write an in-memory buffer over a
/// version of the file it has not seen.** A coauthor's `git pull`, a Dropbox/iCloud sync, an
/// Overleaf pull, or a `latexdiff` script can rewrite a `.tex` file while the author has unsaved
/// edits in the buffer. Without a stamp there is nothing to compare against, so the autosave that
/// runs before every compile (and every ~1.5 s in Live mode) silently destroys the other version.
///
/// `mtime + size` is deliberately cheap: it costs one `stat` and can be taken on the save path
/// without reading the file. It can theoretically miss a same-second, same-length rewrite, so
/// callers treat a *mismatch* as "must verify by content", not as "conflict" — see
/// `AppState.saveFile`.
public struct FileStamp: Equatable, Sendable {
    public let modificationDate: Date
    public let size: Int

    public init(modificationDate: Date, size: Int) {
        self.modificationDate = modificationDate
        self.size = size
    }

    /// Stats `url`. Returns nil when the file does not exist or cannot be stat'd — callers must
    /// treat nil as "unknown", never as "unchanged".
    public static func of(_ url: URL) -> FileStamp? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate else { return nil }
        return FileStamp(modificationDate: date, size: values.fileSize ?? 0)
    }
}

// MARK: - Text file I/O (encoding preservation + binary refusal)

/// Reading and writing of the user's source files, with the two guarantees the naive
/// `String(contentsOf:)` / `write(to:encoding:.utf8)` pair does not give:
///
/// 1. **The detected encoding travels with the text.** A Latin-1 `.tex` with
///    `\usepackage[latin1]{inputenc}` re-encoded to UTF-8 on save is irreversible byte loss: the
///    preamble still declares latin1, so every accented character renders as mojibake and the
///    coauthor's editor shows garbage.
/// 2. **Binary files are refused before decoding.** ISO Latin-1 maps all 256 byte values, so a
///    Latin-1 fallback *never* fails — which meant a click on `figure1.pdf` in the sidebar loaded
///    megabytes of binary into the text view and the next save destroyed the figure. Sniffing has
///    to happen before the fallback, not after.
public enum TextFileIO {

    public struct DecodedText: Sendable {
        public let text: String
        public let encoding: String.Encoding
        public init(text: String, encoding: String.Encoding) {
            self.text = text
            self.encoding = encoding
        }
    }

    /// Leading bytes that identify a container we must never open as text. Extension checks are
    /// not enough: the sidebar shows `.pdf`/`.png`/`.tiff` as clickable leaves, and users rename
    /// files.
    private static let binaryMagic: [[UInt8]] = [
        Array("%PDF".utf8),
        [0x89, 0x50, 0x4E, 0x47],              // PNG
        Array("GIF8".utf8),
        [0xFF, 0xD8, 0xFF],                    // JPEG
        [0x49, 0x49, 0x2A, 0x00],              // TIFF little-endian
        [0x4D, 0x4D, 0x00, 0x2A],              // TIFF big-endian
        [0x50, 0x4B, 0x03, 0x04],              // ZIP family (docx, xlsx, …)
        [0x7F, 0x45, 0x4C, 0x46],              // ELF
        [0xCF, 0xFA, 0xED, 0xFE],              // Mach-O 64
        Array("OggS".utf8),
        Array("RIFF".utf8),
        [0x1F, 0x8B],                          // gzip
    ]

    /// How much of the file to sniff. A binary file betrays itself in its first few KB, and this
    /// runs on the main actor from the file-open path.
    private static let sniffLimit = 8192

    /// True when `data` must not be decoded as text.
    ///
    /// Two independent signals, because neither alone is sufficient: magic numbers catch the
    /// common figure formats exactly, and the NUL / control-character density check catches
    /// everything else (`.eps` previews, `.synctex.gz`, compiled fonts, a renamed `.mp4`).
    /// C0 control characters other than tab/newline/vertical-tab/form-feed/carriage-return never
    /// occur in real LaTeX source in *any* 8-bit encoding.
    public static func looksBinary(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let bytes = [UInt8](data.prefix(sniffLimit))

        for magic in binaryMagic where bytes.count >= magic.count {
            if Array(bytes[0..<magic.count]) == magic { return true }
        }

        var controlCount = 0
        for byte in bytes {
            // A NUL byte is decisive on its own — no text encoding this app supports produces one.
            if byte == 0x00 { return true }
            let isAllowedControl = (byte == 0x09 || byte == 0x0A || byte == 0x0B || byte == 0x0C || byte == 0x0D)
            if (byte < 0x20 && !isAllowedControl) || byte == 0x7F { controlCount += 1 }
        }
        // Absolute floor as well as a ratio: a 12-byte file with one escape character is not
        // evidence of anything, but 2% of a real document being control bytes is.
        return controlCount >= 4 && Double(controlCount) / Double(bytes.count) > 0.02
    }

    /// Reads `url` as text, refusing binary content and reporting the encoding actually used.
    /// Returns nil when the file is binary or cannot be decoded at all — callers must never
    /// substitute `""`, because the empty buffer would later be saved back over the user's file.
    public static func read(_ url: URL) -> DecodedText? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        guard !looksBinary(data) else { return nil }
        // UTF-8 first: it is the only encoding whose validation is a real test, so a successful
        // strict decode is strong evidence rather than a guess.
        if let s = String(data: data, encoding: .utf8) { return DecodedText(text: s, encoding: .utf8) }
        var used: String.Encoding = .utf8
        if let s = try? String(contentsOf: url, usedEncoding: &used) { return DecodedText(text: s, encoding: used) }
        // Latin-1 last, as before — but now only for content that already passed the binary sniff.
        if let s = String(data: data, encoding: .isoLatin1) { return DecodedText(text: s, encoding: .isoLatin1) }
        return nil
    }

    /// True when every character in `text` survives a round trip through `encoding`.
    ///
    /// `String.write(to:atomically:encoding:)` throws rather than substituting, but the user
    /// deserves the choice *before* the save fails: a single em-dash pasted into a Latin-1
    /// chapter should offer "save as UTF-8", not just an error.
    public static func canEncode(_ text: String, as encoding: String.Encoding) -> Bool {
        text.canBeConverted(to: encoding)
    }

    /// The first character of `text` that `encoding` cannot represent, for the alert body.
    public static func firstUnrepresentableCharacter(in text: String, encoding: String.Encoding) -> Character? {
        text.first { !String($0).canBeConverted(to: encoding) }
    }

    /// Human-readable encoding name for alerts ("ISO Latin 1", "Unicode (UTF-8)").
    public static func displayName(for encoding: String.Encoding) -> String {
        let cf = CFStringConvertNSStringEncodingToEncoding(encoding.rawValue)
        if let name = CFStringGetNameOfEncoding(cf) as String? { return name }
        return "encoding \(encoding.rawValue)"
    }
}

// MARK: - LaTeX line context (auto-fix suppression)

/// Answers "what kind of LaTeX region is line N in?" so a line-rewriting auto-fix can decline to
/// run there.
///
/// This exists because the auto-fixes rewrite a whole line of the user's manuscript based on a
/// line number scraped from a TeX log — and TeX logs routinely point at the line *after* the real
/// problem, or at a line inside the table that follows it. Escaping `&` as `\&` on a `tabular` row
/// collapses the row into a single cell **and still compiles**, so the only signal the user gets
/// is a wrong table in the submitted PDF.
public enum LaTeXLineContext {

    public struct Classification: Equatable, Sendable {
        /// Inside `verbatim`/`lstlisting`/`minted`/… — the listing shows characters literally, so
        /// any rewrite changes what the reader sees.
        public let isVerbatim: Bool
        /// Inside a column-separated environment, where `&` and `\\` are structural.
        public let isTabular: Bool
        /// The line is a `%` comment — rewriting it changes nothing in the PDF and can corrupt a
        /// commented-out draft the author is keeping.
        public let isComment: Bool

        public init(isVerbatim: Bool, isTabular: Bool, isComment: Bool) {
            self.isVerbatim = isVerbatim
            self.isTabular = isTabular
            self.isComment = isComment
        }

        /// Any line-rewriting fix must be suppressed here.
        public var suppressesLineRewrite: Bool { isVerbatim || isComment }
    }

    public static let verbatimEnvironments: Set<String> = [
        "verbatim", "verbatim*", "Verbatim", "Verbatim*", "lstlisting", "minted", "alltt",
        "listing", "semiverbatim", "comment", "filecontents", "filecontents*", "pycode", "sagesilent",
    ]

    public static let tabularEnvironments: Set<String> = [
        "tabular", "tabular*", "tabularx", "tabulary", "longtable", "supertabular", "xtabular",
        "tblr", "longtblr", "talltblr", "array", "align", "align*", "aligned", "alignat",
        "alignat*", "alignedat", "eqnarray", "eqnarray*", "split", "gather", "gather*", "gathered",
        "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "smallmatrix", "cases",
        "dcases", "subarray", "multline", "multline*",
    ]

    private static let beginPattern = try! NSRegularExpression(pattern: #"\\begin\s*\{([A-Za-z@*]+)\}"#)
    private static let endPattern = try! NSRegularExpression(pattern: #"\\end\s*\{([A-Za-z@*]+)\}"#)

    /// Classify the 1-based `line` of `content`.
    public static func classify(line: Int, in content: String) -> Classification {
        // Split on any line break, not on the literal "\n". Swift models a CR-LF pair as a single
        // `Character`, so `components(separatedBy: "\n")` finds no separator at all in a file a
        // Windows coauthor wrote: the whole manuscript collapsed to one line, every real line
        // number fell outside it, and this guard returned "not verbatim, not tabular, not a
        // comment" — failing *open* on exactly the files whose rewrites nobody would review.
        let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map(String.init)
        guard line >= 1, line <= lines.count else {
            return Classification(isVerbatim: false, isTabular: false, isComment: false)
        }

        var stack: [String] = []
        for raw in lines[0..<(line - 1)] {
            // Inside a verbatim environment everything is literal *except* the matching \end,
            // so a `\begin{tabular}` printed in a listing must not push onto the stack.
            if let open = stack.last, verbatimEnvironments.contains(open) {
                if let closed = firstEnvironment(in: raw, using: endPattern), closed == open {
                    stack.removeLast()
                }
                continue
            }
            let scannable = strippingComment(raw)
            for env in environments(in: scannable, using: beginPattern) { stack.append(env) }
            for env in environments(in: scannable, using: endPattern) {
                if let idx = stack.lastIndex(of: env) { stack.removeSubrange(idx...) }
            }
        }

        let target = lines[line - 1]
        return Classification(
            isVerbatim: stack.contains { verbatimEnvironments.contains($0) },
            isTabular: stack.contains { tabularEnvironments.contains($0) },
            isComment: target.trimmingCharacters(in: .whitespaces).hasPrefix("%")
        )
    }

    /// Everything before the first unescaped `%`. `\%` is a literal percent sign, not a comment.
    private static func strippingComment(_ line: String) -> String {
        var out = ""
        var escaped = false
        for ch in line {
            if escaped { out.append(ch); escaped = false; continue }
            if ch == "\\" { out.append(ch); escaped = true; continue }
            if ch == "%" { break }
            out.append(ch)
        }
        return out
    }

    private static func environments(in line: String, using regex: NSRegularExpression) -> [String] {
        let ns = line as NSString
        return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }

    private static func firstEnvironment(in line: String, using regex: NSRegularExpression) -> String? {
        environments(in: line, using: regex).first
    }
}
