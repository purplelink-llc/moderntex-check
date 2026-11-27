import Foundation

// MARK: - BibEntry (Foundation-only subset of Models.swift)
// This file provides the BibEntry type and related types without any SwiftUI
// or AppKit dependencies, so they can be used from the test target.

/// `Sendable` because every stored property is a value type — this is what lets the library save
/// path hand a snapshot of the entries to a background task instead of re-serializing 2 MB of
/// BibTeX on the main thread.
public struct BibEntry: Identifiable, Sendable {
    public let id = UUID()
    public var citeKey: String {
        didSet { if citeKey != oldValue { rawSource = nil } }
    }
    public var entryType: String {
        didSet { if entryType != oldValue { rawSource = nil } }
    }
    public var fields: [String: String] {
        didSet { if fields != oldValue { rawSource = nil } }
    }
    /// Exact source text of this entry as it appeared in the .bib file it was parsed
    /// from (including brace-protected capitalization like `{DNA}`). Cleared automatically
    /// whenever the entry is mutated, so `rawBibTeX` only regenerates blocks for entries
    /// that were actually edited in-session — unmodified entries round-trip losslessly.
    public var rawSource: String? = nil

    /// Names of fields whose on-disk value was an unquoted, unbraced token — i.e. a BibTeX
    /// `@string` macro reference such as `journal = jacm`, not the literal text "jacm".
    ///
    /// The parsed value of such a field is the macro NAME. Treating it as prose corrupts the
    /// bibliography: title-casing `jacm` to `Jacm` silently breaks the macro lookup, and braces
    /// around it turn the reference into a literal. Cleanup skips these fields and regeneration
    /// re-emits them bare.
    public var macroFields: Set<String> = []

    public var author: String { fields["author"] ?? fields["editor"] ?? "" }
    public var title: String { fields["title"] ?? "" }
    public var year: String { fields["year"] ?? "" }
    public var journal: String { fields["journal"] ?? fields["booktitle"] ?? fields["publisher"] ?? "" }

    public init(citeKey: String, entryType: String, fields: [String: String]) {
        self.citeKey = citeKey
        self.entryType = entryType
        self.fields = fields
    }

    public var rawBibTeX: String {
        // Prefer the verbatim source block when the entry is unmodified — regenerating
        // from parsed fields is lossy (brace protection, field order, comments).
        if let raw = rawSource { return raw }
        var result = "@\(entryType){\(citeKey),\n"
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            // A macro reference must stay bare — braces would make it a literal string.
            if macroFields.contains(key) {
                result += "  \(key) = \(value),\n"
            } else {
                result += "  \(key) = {\(value)},\n"
            }
        }
        result += "}"
        return result
    }

    public var shortDisplay: String {
        var parts: [String] = []
        if !author.isEmpty {
            let names = author.components(separatedBy: " and ")
            if names.count == 1 {
                parts.append(Self.lastName(names[0]))
            } else if names.count == 2 {
                parts.append("\(Self.lastName(names[0])) & \(Self.lastName(names[1]))")
            } else {
                parts.append("\(Self.lastName(names[0])) et al.")
            }
        }
        if !year.isEmpty { parts.append("(\(year))") }
        return parts.joined(separator: " ")
    }

    private static func lastName(_ name: String) -> String {
        if name.contains(",") {
            return name.components(separatedBy: ",")[0].trimmingCharacters(in: .whitespaces)
        }
        return name.components(separatedBy: " ").last ?? name
    }

    public var titleDisplay: String {
        title.isEmpty ? String(localized: "(no title)") : String(title.prefix(80))
    }
}

// MARK: - DiagnosticSeverity

public enum DiagnosticSeverity: Int, Comparable {
    case error = 0
    case warning = 1
    case info = 2

    public static func < (lhs: DiagnosticSeverity, rhs: DiagnosticSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var icon: String {
        switch self {
        case .error: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .error: return String(localized: "Error")
        case .warning: return String(localized: "Warning")
        case .info: return String(localized: "Info")
        }
    }
}

// MARK: - DiagnosticItem

/// Where a diagnostic came from. Compile messages are the default; style findings (ChkTeX) are
/// shown in their own group and never counted as build errors.
public enum DiagnosticSource: Sendable {
    case compile
    case style
}

public struct DiagnosticItem: Identifiable {
    public let id = UUID()
    public let severity: DiagnosticSeverity
    public let message: String
    public let plainMessage: String
    public let file: String?
    public let line: Int?
    public let rawLog: String?
    public let column: Int?

    /// When non-nil, a TeX package name (e.g. "caption") that can be installed
    /// via tlmgr to resolve this diagnostic. Populated from "File `xxx.sty' not found."
    public var missingPackage: String? = nil

    /// True when the TeX binary itself is missing — triggers the "Install TinyTeX" chip.
    public var needsTexInstall: Bool = false

    /// `.style` for ChkTeX findings; every existing call site keeps `.compile`.
    public var source: DiagnosticSource = .compile

    /// ChkTeX warning number for `.style` items, so "Ignore warning N" knows what to mute.
    public var styleNumber: Int? = nil

    public init(severity: DiagnosticSeverity, message: String, plainMessage: String,
                file: String?, line: Int?, rawLog: String?, column: Int?,
                missingPackage: String? = nil, needsTexInstall: Bool = false,
                source: DiagnosticSource = .compile, styleNumber: Int? = nil) {
        self.severity = severity
        self.message = message
        self.plainMessage = plainMessage
        self.file = file
        self.line = line
        self.rawLog = rawLog
        self.column = column
        self.missingPackage = missingPackage
        self.needsTexInstall = needsTexInstall
        self.source = source
        self.styleNumber = styleNumber
    }

    public var locationDescription: String {
        var parts: [String] = []
        if let f = file { parts.append(f) }
        if let l = line { parts.append(String(localized: "line \(l)")) }
        return parts.isEmpty ? "" : parts.joined(separator: ":")
    }
}

// MARK: - CompileMode

public enum CompileMode: String, CaseIterable {
    case fast = "Fast"
    case live = "Live"
    case full = "Full"

    public var description: String {
        switch self {
        case .fast: return String(localized: "Single pdflatex pass")
        case .live: return String(localized: "Auto-compile on edit")
        case .full: return String(localized: "Full latexmk build")
        }
    }

    /// Localized name for display; `rawValue` stays the English identifier.
    public var displayName: String {
        switch self {
        case .fast: return String(localized: "Fast", comment: "Compile mode name: one quick engine pass")
        case .live: return String(localized: "Live", comment: "Compile mode name: compiles automatically while typing")
        case .full: return String(localized: "Full", comment: "Compile mode name: complete latexmk build")
        }
    }

    public var icon: String {
        switch self {
        case .fast: return "bolt"
        case .live: return "waveform"
        case .full: return "checkmark.seal"
        }
    }
}

// MARK: - CompileStage

public struct CompileStage: Identifiable {
    public let id = UUID()
    public let name: String
    public let duration: TimeInterval
    public let success: Bool

    public init(name: String, duration: TimeInterval, success: Bool) {
        self.name = name
        self.duration = duration
        self.success = success
    }
}

// MARK: - CompileResult

public struct CompileResult {
    public let success: Bool
    public let diagnostics: [DiagnosticItem]
    public let pdfURL: URL?
    public let duration: TimeInterval
    public let rawLog: String
    public var stages: [CompileStage]

    public let errorCount: Int
    public let warningCount: Int
    public let infoCount: Int

    /// True when this compile never ran because a newer one superseded it while it was queued.
    /// Callers must not treat it as a failure — nothing was attempted and nothing is wrong.
    public var wasSuperseded: Bool = false

    /// A compile that was dropped in favour of a newer request. Live mode enqueues one on every
    /// typing pause, so without latest-wins coalescing a backlog builds that can never drain.
    public static func superseded() -> CompileResult {
        var r = CompileResult(success: false, diagnostics: [], pdfURL: nil, duration: 0, rawLog: "")
        r.wasSuperseded = true
        return r
    }

    public init(success: Bool, diagnostics: [DiagnosticItem], pdfURL: URL?,
                duration: TimeInterval, rawLog: String, stages: [CompileStage] = []) {
        self.success = success
        self.diagnostics = diagnostics
        self.pdfURL = pdfURL
        self.duration = duration
        self.rawLog = rawLog
        self.stages = stages
        self.errorCount   = diagnostics.filter { $0.severity == .error }.count
        self.warningCount = diagnostics.filter { $0.severity == .warning }.count
        self.infoCount    = diagnostics.filter { $0.severity == .info }.count
    }
}

// MARK: - NotationKind

public enum NotationKind: String {
    case macroVariant = "Macro variant"
    case theoremNumbering = "Theorem"
    case symbolInconsistency = "Symbol"
    case missingMacro = "Missing macro"

    /// Localized name for display; `rawValue` stays the English identifier.
    public var displayName: String {
        switch self {
        case .macroVariant: return String(localized: "Macro variant")
        case .theoremNumbering: return String(localized: "Theorem", comment: "Notation check category: theorem numbering")
        case .symbolInconsistency: return String(localized: "Symbol", comment: "Notation check category: inconsistent symbol")
        case .missingMacro: return String(localized: "Missing macro")
        }
    }

    public var icon: String {
        switch self {
        case .macroVariant:        return "function"
        case .theoremNumbering:    return "number.square"
        case .symbolInconsistency: return "scribble"
        case .missingMacro:        return "questionmark.square"
        }
    }
}

// MARK: - NotationOccurrence / NotationIssue

public struct NotationOccurrence: Identifiable {
    public let id = UUID()
    public let file: URL
    public let line: Int
    public let snippet: String

    public init(file: URL, line: Int, snippet: String) {
        self.file = file
        self.line = line
        self.snippet = snippet
    }
}

public struct NotationIssue: Identifiable {
    public let id = UUID()
    public let kind: NotationKind
    public let message: String
    public let occurrences: [NotationOccurrence]

    public init(kind: NotationKind, message: String, occurrences: [NotationOccurrence]) {
        self.kind = kind
        self.message = message
        self.occurrences = occurrences
    }
}

// MARK: - CustomSymbol

/// A user-defined symbol palette entry (§2d), persisted app-side to
/// `.moderntex/customSymbols.json`. Defined here (not app target) so its JSON round-trip is
/// unit-testable without AppKit — the file I/O and sidecar-path convention live in the app
/// target's `CustomSymbolService`, matching `ProjectDictionaryService`.
public struct CustomSymbol: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var label: String
    public var latex: String

    public init(id: UUID = UUID(), label: String, latex: String) {
        self.id = id
        self.label = label
        self.latex = latex
    }
}

// MARK: - CustomSnippet

/// A user-defined typing-shortcut entry, persisted app-side to `.moderntex/customSnippets.json`
/// — the same sidecar convention as `CustomSymbol`. `body` uses `SnippetEngine.expand`'s
/// `$1`…`$9`/`${N:placeholder}` tab-stop syntax, so a custom trigger gets the same tab-stop
/// session as a built-in one (e.g. `\sqrt{$1}$0`).
public struct CustomSnippet: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var trigger: String
    public var body: String

    public init(id: UUID = UUID(), trigger: String, body: String) {
        self.id = id
        self.trigger = trigger
        self.body = body
    }
}
