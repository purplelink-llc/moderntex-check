import Foundation

/// Deterministic statistics consistency checker (statcheck-style) + GRIM test. Extracts reported
/// NHST results (t, F, r, χ², z, Q) from text, recomputes the p-value from the test statistic and
/// degrees of freedom, and flags reporting inconsistencies — reproducibly, without an LLM.
public final class StatCheckService {

    public init() {}

    public enum TestType: String, Sendable { case t, F, r, chi2, z, Q }

    public struct Result: Sendable, Identifiable {
        public let id = UUID()
        public let raw: String
        public let type: TestType
        public let reportedP: Double
        public let reportedOperator: String   // "=", "<", ">"
        public let computedP: Double
        public let consistent: Bool
        /// A "gross"/decision error: reported vs computed significance at α = .05 disagree.
        public let decisionError: Bool
        /// The report is only coherent read as a one-tailed test (the surrounding text says so, or
        /// the reported p matches half the two-tailed value). Recomputing against the two-tailed
        /// assumption alone must never be allowed to accuse a directional test of an error.
        public let oneTailed: Bool
    }

    // Matches APA-style reports: t(18) = 2.10, p = .05  ·  F(1, 18) = 4.41, p < .05  ·  z = 1.96, p = .05
    // χ²(1, N = 100) = 3.84, p = .05 is tolerated (extra in-paren content is skipped).
    private static let pattern = try! NSRegularExpression(pattern:
        #"(χ2|χ²|chi2|chi-square|X2|[tFrzQ])\s*(?:\(\s*(\d+(?:\.\d+)?)\s*(?:,\s*(\d+(?:\.\d+)?))?[^)]*\))?\s*[=<>]\s*(-?\d*\.?\d+)\s*,?\s*p\s*([=<>])\s*(\d*\.?\d+)"#,
        options: [.caseInsensitive])

    /// Remove LaTeX math delimiters so "$t(118) = 2.10$, $p = .51$" parses as a single result.
    static func stripMathDelimiters(_ s: String) -> String {
        s.replacingOccurrences(of: #"\\[()\[\]]"#, with: " ", options: .regularExpression)  // \( \) \[ \]
            .replacingOccurrences(of: "$", with: " ")
    }

    public func check(_ rawText: String) -> [Result] {
        // Commented-out and verbatim text is not a claim the author is making: an abandoned analysis
        // parked in a `%` comment, or R output pasted into a listing, must never be reported as a
        // reporting error. Every other engine in this file sanitizes; these two used not to.
        let text = Self.stripMathDelimiters(ManuscriptChecks.sanitize(rawText))
        let ns = text as NSString
        let documentSaysOneTailed = Self.oneTailedPattern
            .firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
        var out: [Result] = []
        for m in Self.pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func grp(_ i: Int) -> String? {
                let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            guard let typeRaw = grp(1), let statStr = grp(4),
                  let pOp = grp(5), let pStr = grp(6),
                  let stat = Double(statStr), let reportedP = normalizedDouble(pStr) else { continue }
            let df1 = grp(2).flatMap(Double.init)
            let df2 = grp(3).flatMap(Double.init)
            let type = normalizeType(typeRaw)

            guard let computedP = computeP(type: type, stat: stat, df1: df1, df2: df2),
                  computedP.isFinite else { continue }

            // The author's own statistic is rounded too: "t = 2.00" means t ∈ [1.995, 2.005), which
            // at df = 100 spans p ∈ [.0477, .0487]. Comparing against the single point estimate
            // manufactures an inconsistency for every paper that reports 2 dp statistics and 3 dp p.
            let (pLo, pHi) = pInterval(type: type, stat: stat, statStr: statStr,
                                       df1: df1, df2: df2, point: computedP)
            let decimals = decimalPlaces(pStr)
            var consistent = isConsistent(op: pOp, reportedP: reportedP, pLo: pLo, pHi: pHi, decimals: decimals)

            // One-tailed reporting. t/r/z are computed two-tailed here, so a correctly reported
            // directional test looks "wrong" by exactly a factor of two. Detect it from the
            // surrounding prose or from a reported p that IS the one-tailed value.
            let halvable = (type == .t || type == .r || type == .z)
            let oneTailedMatches = halvable && isConsistent(op: pOp, reportedP: reportedP,
                                                           pLo: pLo / 2, pHi: pHi / 2, decimals: decimals)
            let saysOneTailed = halvable && (oneTailedMatches || nearbyOneTailed(text: text, range: m.range))
            if saysOneTailed && oneTailedMatches { consistent = true }

            // Only assert that significance flips when the WHOLE plausible p-interval sits on the
            // other side of α — a p that straddles .05 is a rounding disagreement, not a gross error.
            var decisionError = false
            if !consistent {
                let claimsSignificant = significant(op: pOp, p: reportedP)
                if pHi < 0.05, !claimsSignificant { decisionError = true }
                else if pLo >= 0.05, claimsSignificant { decisionError = true }
                // Never let the two-tailed assumption be the only thing producing the accusation.
                if decisionError, halvable, saysOneTailed || documentSaysOneTailed,
                   ((computedP / 2) < 0.05) == claimsSignificant {
                    decisionError = false
                }
            }

            out.append(Result(raw: ns.substring(with: m.range).trimmingCharacters(in: .whitespaces),
                              type: type, reportedP: reportedP, reportedOperator: pOp,
                              computedP: computedP, consistent: consistent,
                              decisionError: decisionError, oneTailed: saysOneTailed))
        }
        return out
    }

    // MARK: - Helpers

    private func normalizeType(_ s: String) -> TestType {
        switch s.lowercased() {
        case "t": return .t
        case "f": return .F
        case "r": return .r
        case "z": return .z
        case "q": return .Q
        default: return .chi2   // χ2 / χ² / chi2 / chi-square / x2
        }
    }

    private func computeP(type: TestType, stat: Double, df1: Double?, df2: Double?) -> Double? {
        switch type {
        case .t: guard let df = df1 else { return nil }; return StatMath.tTwoTailedP(t: stat, df: df)
        case .F: guard let a = df1, let b = df2 else { return nil }; return StatMath.fUpperP(f: stat, df1: a, df2: b)
        case .r: guard let df = df1 else { return nil }; return StatMath.correlationTwoTailedP(r: stat, df: df)
        case .chi2, .Q: guard let df = df1 else { return nil }; return StatMath.chiSquareUpperP(chi2: stat, df: df)
        case .z: return StatMath.normalTwoTailedP(z: stat)
        }
    }

    /// Parse ".05" or "0.05" → 0.05.
    private func normalizedDouble(_ s: String) -> Double? { Double(s.hasPrefix(".") ? "0" + s : s) }

    private func decimalPlaces(_ s: String) -> Int {
        guard let dot = s.firstIndex(of: ".") else { return 0 }
        return s.distance(from: s.index(after: dot), to: s.endIndex)
    }

    private func round(_ x: Double, _ d: Int) -> Double {
        let f = pow(10.0, Double(d)); return (x * f).rounded() / f
    }

    /// The p-values implied by the two ends of the reported statistic's own rounding interval
    /// (`t = 2.10` → t ∈ [2.095, 2.105]). Returned lo/hi ordered; falls back to the point estimate
    /// when either endpoint is not computable.
    private func pInterval(type: TestType, stat: Double, statStr: String,
                           df1: Double?, df2: Double?, point: Double) -> (Double, Double) {
        let half = 0.5 * pow(10.0, Double(-decimalPlaces(statStr)))
        guard half > 0, half.isFinite,
              let a = computeP(type: type, stat: stat - half, df1: df1, df2: df2),
              let b = computeP(type: type, stat: stat + half, df1: df1, df2: df2),
              a.isFinite, b.isFinite else { return (point, point) }
        // p is not monotone in `stat` for two-tailed tests around 0, so bracket the point estimate.
        return (Swift.min(a, b, point), Swift.max(a, b, point))
    }

    private func isConsistent(op: String, reportedP: Double, pLo: Double, pHi: Double, decimals: Int) -> Bool {
        switch op {
        case "<": return pLo < reportedP || round(pLo, max(decimals, 2)) <= reportedP
        case ">": return pHi > reportedP || round(pHi, max(decimals, 2)) >= reportedP
        default:                                                                       // "="
            let r = round(reportedP, decimals)
            return r >= round(pLo, decimals) && r <= round(pHi, decimals)
        }
    }

    /// `one-tailed` / `one-sided` / directional-hypothesis language within a window of the match.
    private static let oneTailedPattern = try! NSRegularExpression(
        pattern: #"one[\s-]?(?:tailed|sided)|directional (?:hypothesis|hypotheses|prediction|test|alternative)"#,
        options: [.caseInsensitive])

    private func nearbyOneTailed(text: String, range: NSRange) -> Bool {
        let ns = text as NSString
        let window = 400
        let lo = max(0, range.location - window)
        let hi = min(ns.length, range.location + range.length + window)
        return Self.oneTailedPattern.firstMatch(in: text, range: NSRange(location: lo, length: hi - lo)) != nil
    }

    /// Whether the reported result claims significance at α = .05.
    private func significant(op: String, p: Double) -> Bool {
        switch op {
        case "<": return p <= 0.05
        case ">": return false
        default:  return p < 0.05
        }
    }

    // MARK: - GRIM extraction

    public struct Check: Sendable {
        public let raw: String
        public let mean: Double
        public let n: Int
        public let consistent: Bool
        /// The nearby wording that established the mean is of integer-valued items (a Likert scale,
        /// an N-point scale, a count). GRIM says nothing about continuous measures, so a Check is
        /// only ever reported inconsistent when this is non-nil.
        public let scaleEvidence: String?
        /// Items per observation (a 7-item composite has 7× the granularity of a single item).
        public let items: Int
    }

    // Wording that establishes integer-valued items. GRIM's precondition — without one of these the
    // mean may be of reaction times, ages, incomes or BMIs, where "arithmetically impossible" is
    // simply false.
    private static let integerScaleEvidence = try! NSRegularExpression(
        pattern: #"\b(?:likert|\d+\s*-?\s*point(?:\s+scale)?|point scale|rating scale|scale|subscale|items?|questionnaire|checklist|counts?|number correct|correct responses|number of (?:errors|items|correct|responses|trials|words))\b"#,
        options: [.caseInsensitive])

    // Measures that are continuous by construction. Vetoes the evidence above: a "7-point scale"
    // sentence that also reports a mean latency must not license GRIM on the latency.
    private static let continuousMeasure = try! NSRegularExpression(
        pattern: #"\b(?:ms|msec|milliseconds?|seconds?|sec|minutes?|hours?|reaction times?|response times?|latency|latencies|age[ds]?|years? old|income|salary|bmi|weight|height|kg|cm|mm|dollars?|usd|eur|percent(?:age)?|proportion)\b"#,
        options: [.caseInsensitive])

    private static let itemCount = try! NSRegularExpression(pattern: #"\b(\d{1,2})\s*-?\s*items?\b"#,
                                                            options: [.caseInsensitive])

    // "M = 3.45 ... n = 28" or "n = 28 ... M = 3.45" within a short window.
    private static let meanThenN = try! NSRegularExpression(
        pattern: #"\bM\s*=\s*(\d+\.\d+)[^;\n]{0,50}?\b[nN]\s*=\s*(\d+)\b"#)
    private static let nThenMean = try! NSRegularExpression(
        pattern: #"\b[nN]\s*=\s*(\d+)[^;\n]{0,50}?\bM\s*=\s*(\d+\.\d+)"#)

    /// Find reported means with a nearby sample size and run the GRIM test on each — but only where
    /// the surrounding text establishes that the underlying items are integer-valued (see
    /// `GRIM`). Everything else is reported consistent, i.e. silent.
    public func grimChecks(_ rawText: String) -> [Check] {
        let text = Self.stripMathDelimiters(ManuscriptChecks.sanitize(rawText))
        let ns = text as NSString
        var out: [Check] = []
        func scan(_ re: NSRegularExpression, meanGroup: Int, nGroup: Int) {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let meanStr = ns.substring(with: m.range(at: meanGroup))
                guard let mean = Double(meanStr),
                      let n = Int(ns.substring(with: m.range(at: nGroup))) else { continue }
                let (evidence, items) = integerScale(text: text, range: m.range)
                // The reported string carries the true precision — Double("4.40") prints as "4.4",
                // which inflates the tolerance tenfold and hides real GRIM violations.
                let consistent = evidence == nil
                    || GRIM.consistent(mean: mean, n: n, items: items, decimals: decimalPlaces(meanStr))
                out.append(Check(raw: ns.substring(with: m.range).trimmingCharacters(in: .whitespaces),
                                 mean: mean, n: n, consistent: consistent,
                                 scaleEvidence: evidence, items: items))
            }
        }
        scan(Self.meanThenN, meanGroup: 1, nGroup: 2)
        scan(Self.nThenMean, meanGroup: 2, nGroup: 1)
        return out
    }

    /// Look around a reported mean for evidence that its items are integer-valued, and for an
    /// explicit item count. A continuous-measure word anywhere in the window vetoes the evidence.
    private func integerScale(text: String, range: NSRange) -> (String?, Int) {
        let ns = text as NSString
        let window = 160
        let lo = max(0, range.location - window)
        let hi = min(ns.length, range.location + range.length + window)
        let r = NSRange(location: lo, length: hi - lo)
        guard Self.continuousMeasure.firstMatch(in: text, range: r) == nil,
              let m = Self.integerScaleEvidence.firstMatch(in: text, range: r) else { return (nil, 1) }
        let items = Self.itemCount.firstMatch(in: text, range: r)
            .flatMap { Int(ns.substring(with: $0.range(at: 1))) }
            .map { Swift.max(1, Swift.min($0, 100)) } ?? 1
        return (ns.substring(with: m.range), items)
    }
}

// MARK: - GRIM test

/// GRIM (Granularity-Related Inconsistency of Means): a reported mean of integer-valued items
/// must be achievable as (integer total) / N. Flags means that are arithmetically impossible.
public enum GRIM {

    /// Returns true if `mean` (reported to `decimals` places) is GRIM-consistent for `n`
    /// observations of `items` integer items each. False = impossible mean.
    public static func consistent(mean: Double, n: Int, items: Int = 1, decimals: Int? = nil) -> Bool {
        guard n > 0, items > 0, mean.isFinite else { return true }
        let totalN = Double(n) * Double(items)
        guard totalN > 0, totalN.isFinite else { return true }
        // The smallest representable step in the reported mean.
        let dec = decimals ?? max(0, fractionalDigits(of: mean))
        let tol = 0.5 * pow(10.0, Double(-dec)) + 1e-9
        // Some integer total T must give T/totalN within rounding tolerance of the reported mean.
        let target = mean * totalN
        let lo = (target - tol * totalN).rounded(.down)
        let hi = (target + tol * totalN).rounded(.up)
        // `Int(_: Double)` traps outside Int's range, and the scan is O(2·tol·totalN) — a mean parsed
        // from an unconstrained `\d+\.\d+` (a population or financial figure) crashed the app, and a
        // large-N study span millions of iterations on the main thread. Stay silent instead: GRIM
        // has nothing to say once the tolerance covers a whole integer step anyway.
        guard target.isFinite, abs(target) < 1e15, hi - lo < 10_000 else { return true }
        var t = lo
        while t <= hi {
            if abs(t / totalN - mean) <= tol { return true }
            t += 1
        }
        return false
    }

    private static func fractionalDigits(of x: Double) -> Int {
        let s = String(x)
        guard let dot = s.firstIndex(of: ".") else { return 0 }
        return s.distance(from: s.index(after: dot), to: s.endIndex)
    }
}
