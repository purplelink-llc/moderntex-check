import Foundation

public enum RTLLanguage: String, CaseIterable, Sendable, Identifiable {
    case arabic, hebrew, persian, urdu
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .arabic: return String(localized: "Arabic")
        case .hebrew: return String(localized: "Hebrew")
        case .persian: return String(localized: "Persian")
        case .urdu: return String(localized: "Urdu")
        }
    }
}

/// Pure helpers for right-to-left scripts: detection and paragraph direction. These feed
/// suggestions and the status indicator only; the real bidirectional layout is AppKit's.
public enum RTLScript {

    public enum Direction: Equatable, Sendable { case ltr, rtl }

    /// Scalars from RTL blocks that are not strong right-to-left characters: combining marks,
    /// digits, and neutral punctuation.
    private static let weakRanges: [ClosedRange<UInt32>] = [
        0x0591...0x05BD, 0x05BF...0x05BF, 0x05C1...0x05C2, 0x05C4...0x05C5, 0x05C7...0x05C7,
        0x0600...0x0607, 0x0609...0x060A, 0x060C...0x060C, 0x060E...0x060F, 0x0610...0x061A,
        0x064B...0x065F, 0x0660...0x0669, 0x066A...0x066C, 0x06D6...0x06E4, 0x06E7...0x06ED,
        0x06F0...0x06F9,
        0x070F...0x070F, 0x0711...0x0711, 0x0730...0x074A,
        0x07A6...0x07B0, 0x07EB...0x07F3, 0x07F6...0x07F9, 0x07FD...0x07FF,
        0x0816...0x0819, 0x081B...0x0823, 0x0825...0x0827, 0x0829...0x082D, 0x0859...0x085B,
        0x0890...0x089F, 0x08CA...0x08E1, 0x08E2...0x08E2, 0x08E3...0x08FF,
        0xFB29...0xFB29, 0xFD3E...0xFD3F, 0xFDD0...0xFDEF, 0xFDFD...0xFDFF,
    ]

    /// Blocks that contain strong RTL characters (before the weak exclusions above).
    private static let strongBlocks: [ClosedRange<UInt32>] = [
        0x0590...0x05FF,   // Hebrew
        0x0600...0x06FF,   // Arabic
        0x0700...0x074F,   // Syriac
        0x0750...0x077F,   // Arabic Supplement
        0x0780...0x07BF,   // Thaana
        0x07C0...0x07FF,   // N'Ko
        0x0800...0x085F,   // Samaritan, Mandaic
        0x0870...0x08FF,   // Arabic Extended-B and -A
        0xFB1D...0xFDFF,   // Hebrew and Arabic presentation forms A
        0xFE71...0xFEFE,   // Arabic presentation forms B
        0x200F...0x200F,   // right-to-left mark
        0x202B...0x202B,   // right-to-left embedding
        0x202E...0x202E,   // right-to-left override
    ]

    public static func isStrongRTL(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x0590 { return false }
        guard strongBlocks.contains(where: { $0.contains(v) }) else { return false }
        return !weakRanges.contains(where: { $0.contains(v) })
    }

    /// Strong RTL characters that are letters: `isStrongRTL` minus the invisible direction
    /// controls (RLM, RLE, RLO), which paste in from web pages and must not make a file "RTL text".
    public static func isRTLLetter(_ scalar: Unicode.Scalar) -> Bool {
        isStrongRTL(scalar) && scalar.value != 0x200F && scalar.value != 0x202B && scalar.value != 0x202E
    }

    /// `containsRTL` for letters only; a lone direction mark does not count.
    public static func containsRTLLetters(_ text: String, sampleLimit: Int = 200_000) -> Bool {
        var seen = 0
        for s in text.unicodeScalars {
            if seen >= sampleLimit { return false }
            seen += 1
            if isRTLLetter(s) { return true }
        }
        return false
    }

    /// True if any scalar within the first `sampleLimit` scalars is strong RTL. Bounded, so it is
    /// safe on large files; callers still debounce.
    public static func containsRTL(_ text: String, sampleLimit: Int = 200_000) -> Bool {
        var seen = 0
        for s in text.unicodeScalars {
            if seen >= sampleLimit { return false }
            seen += 1
            if isStrongRTL(s) { return true }
        }
        return false
    }

    /// Same as `containsRTL` but ignores LaTeX comments (an unescaped `%` to the end of the line).
    public static func containsRTLOutsideComments(_ text: String, sampleLimit: Int = 200_000) -> Bool {
        containsRTLOutsideComments(text, sampleLimit: sampleLimit, lettersOnly: false)
    }

    /// Comment-aware, letters only: what build advice and the automatic direction use.
    public static func containsRTLLettersOutsideComments(_ text: String, sampleLimit: Int = 200_000) -> Bool {
        containsRTLOutsideComments(text, sampleLimit: sampleLimit, lettersOnly: true)
    }

    private static func containsRTLOutsideComments(_ text: String, sampleLimit: Int, lettersOnly: Bool) -> Bool {
        let test: (Unicode.Scalar) -> Bool = lettersOnly ? isRTLLetter : isStrongRTL
        var seen = 0
        var inComment = false
        var escaped = false
        for s in text.unicodeScalars {
            if seen >= sampleLimit { return false }
            seen += 1
            if s == "\n" || s == "\r" { inComment = false; escaped = false; continue }
            if inComment { continue }
            if escaped { escaped = false; if test(s) { return true }; continue }
            if s == "\\" { escaped = true; continue }
            if s == "%" { inComment = true; continue }
            if test(s) { return true }
        }
        return false
    }

    /// Commands whose first braced argument is a key, path or name rather than prose.
    private static let keyCommands: Set<String> = [
        "begin", "end", "label", "ref", "eqref", "pageref", "autoref", "cref", "Cref", "cite", "citep",
        "citet", "citeauthor", "citeyear", "nocite", "input", "include", "usepackage", "RequirePackage",
        "documentclass", "includegraphics", "bibliography", "bibliographystyle", "addbibresource",
        "url", "href",
    ]

    /// Direction of one paragraph by its first strong character, skipping comments and LaTeX
    /// commands (and the key-like arguments of `\begin`, `\label`, `\cite` and similar), so
    /// `\section{שלום}` is judged on the argument. Neutral text resolves to left-to-right.
    public static func resolvedDirection(ofParagraph text: String) -> Direction {
        let scalars = Array(text.unicodeScalars.prefix(4_000))
        var i = 0
        func skipGroup(open: Unicode.Scalar, close: Unicode.Scalar) {
            guard i < scalars.count, scalars[i] == open else { return }
            var depth = 0
            while i < scalars.count {
                if scalars[i] == open { depth += 1 }
                else if scalars[i] == close { depth -= 1; if depth == 0 { i += 1; return } }
                i += 1
            }
        }
        while i < scalars.count {
            let s = scalars[i]
            if s == "%" {
                while i < scalars.count, scalars[i] != "\n" { i += 1 }
                continue
            }
            if s == "\\" {
                i += 1
                var name = ""
                while i < scalars.count, (scalars[i].properties.isAlphabetic && scalars[i].isASCII) || scalars[i] == "@" {
                    name.unicodeScalars.append(scalars[i]); i += 1
                }
                if name.isEmpty { i += 1; continue }          // control symbol such as \% or \\
                while i < scalars.count, scalars[i] == " " { i += 1 }
                skipGroup(open: "[", close: "]")
                if keyCommands.contains(name) { skipGroup(open: "{", close: "}") }
                continue
            }
            if isRTLLetter(s) { return .rtl }
            if s.properties.isAlphabetic { return .ltr }
            i += 1
        }
        return .ltr
    }

    /// The direction AppKit's `.natural` gives a paragraph: the first strong character decides, and
    /// LaTeX commands are not skipped, so `\item שלום` comes out left to right.
    public static func naturalDirection(ofParagraph text: String) -> Direction {
        for s in text.unicodeScalars.prefix(4_000) {
            if isStrongRTL(s) { return .rtl }
            if s.properties.isAlphabetic { return .ltr }
        }
        return .ltr
    }

    /// For Automatic mode: the direction to force on this paragraph, or nil where AppKit's natural
    /// choice already matches `resolvedDirection` (the common case, so few paragraphs are touched).
    public static func automaticOverride(ofParagraph text: String) -> Direction? {
        let wanted = resolvedDirection(ofParagraph: text)
        return wanted == naturalDirection(ofParagraph: text) ? nil : wanted
    }

    /// Heuristic language for pre-selecting the RTL setup sheet.
    public static func dominantLanguage(_ text: String, sampleLimit: Int = 200_000) -> RTLLanguage? {
        var hebrew = 0, arabic = 0, persian = 0, urdu = 0
        var seen = 0
        let persianOnly: Set<UInt32> = [0x067E, 0x0686, 0x0698, 0x06AF, 0x06A9, 0x06CC]
        let urduOnly: Set<UInt32> = [0x0679, 0x0688, 0x0691, 0x06BA, 0x06BE, 0x06C1, 0x06D2]
        for s in text.unicodeScalars {
            if seen >= sampleLimit { break }
            seen += 1
            guard isStrongRTL(s) else { continue }
            let v = s.value
            if (0x0590...0x05FF).contains(v) || (0xFB1D...0xFB4F).contains(v) { hebrew += 1 }
            else if (0x0600...0x06FF).contains(v) || (0x0750...0x077F).contains(v)
                        || (0xFB50...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v) || (0x08A0...0x08FF).contains(v) {
                arabic += 1
                if urduOnly.contains(v) { urdu += 1 } else if persianOnly.contains(v) { persian += 1 }
            }
        }
        if hebrew == 0 && arabic == 0 { return nil }
        if hebrew > arabic { return .hebrew }
        if urdu > 0 { return .urdu }
        if persian > 0 { return .persian }
        return .arabic
    }
}
