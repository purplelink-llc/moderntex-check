import Foundation

/// The R function that turns an Rnw file into TeX.
public enum WeaveEngine: String, Codable, Sendable {
    case knitr
    case sweave

    public var displayName: String { self == .knitr ? "knitr" : "Sweave" }
}

/// The per-project setting. `automatic` is resolved by `WeaveEngineDetector`.
public enum WeaveEngineChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case knitr
    case sweave

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return String(localized: "Automatic")
        case .knitr: return "knitr"
        case .sweave: return "Sweave"
        }
    }
}

public enum WeaveEngineDetector {

    public struct Decision: Equatable, Sendable {
        public let engine: WeaveEngine
        /// Shown in the Build Results header, for example "Weaved with knitr (default)".
        public let reason: String
        public var summary: String { String(localized: "Weaved with \(engine.displayName) (\(reason))") }
    }

    /// A chosen engine wins. Automatic reads the `% !Rnw weave = ...` magic comment in the first
    /// 20 lines (RStudio's convention), then `\usepackage{Sweave}` or `\SweaveOpts`, else knitr.
    public static func decide(text: String, choice: WeaveEngineChoice) -> Decision {
        switch choice {
        case .knitr: return Decision(engine: .knitr, reason: String(localized: "chosen in Compile Settings"))
        case .sweave: return Decision(engine: .sweave, reason: String(localized: "chosen in Compile Settings"))
        case .automatic: break
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let head = lines.prefix(20).joined(separator: "\n")
        if let r = head.range(of: #"(?im)^\s*%\s*!\s*Rnw\s+weave\s*=\s*(\w+)"#, options: .regularExpression) {
            let value = head[r].split(separator: "=").last
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
            if value == "knitr" { return Decision(engine: .knitr, reason: String(localized: "magic comment")) }
            if value == "sweave" { return Decision(engine: .sweave, reason: String(localized: "magic comment")) }
        }
        if text.contains("\\usepackage{Sweave}") || text.contains("\\SweaveOpts") {
            return Decision(engine: .sweave, reason: String(localized: "Sweave markup found"))
        }
        return Decision(engine: .knitr, reason: String(localized: "default", comment: "Reason shown for using the default R weave engine"))
    }
}
