import Foundation

/// "Did you mean …?" for a mistyped label or citation key: the closest defined name, when one is
/// close enough to be a plausible slip and not just another name.
public enum NameSuggestion {
    /// The nearest of `candidates` to `name`, or nil. Close means a few single-character edits,
    /// scaled to the length: one edit for a short key, up to three for a long one. Ties go to the
    /// alphabetically first, so the answer does not depend on set ordering.
    public static func closest(to name: String, in candidates: some Collection<String>) -> String? {
        let limit = max(1, min(3, name.count / 4))
        var best: (name: String, distance: Int)?
        for candidate in candidates.sorted() where candidate != name {
            // Cheap length filter before the quadratic comparison.
            guard abs(candidate.count - name.count) <= limit else { continue }
            let d = distance(name, candidate)
            if d <= limit, best == nil || d < best!.distance { best = (candidate, d) }
        }
        return best?.name
    }

    /// Levenshtein distance, comparing case-insensitively so `Fig:Setup` and `fig:setup` are one
    /// edit apart at most.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1,
                                 previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[y.count]
    }
}
