import Foundation
import ModernTexCore

/// A root `.tex` file plus every file it pulls in with `\input` / `\include`, read once. The
/// expanded text feeds the whole-document checks; the per-file texts give findings a file and line.
///
/// Inclusion follows the editor's own rules (`ManuscriptSourceExpander`): names resolve against the
/// root file's folder, as LaTeX does; `name` and `name.tex` are tried; absolute names, `~` and `..`
/// are refused, and a resolved file must stay inside the root's folder.
public struct TexProject: Sendable {
    public struct File: Sendable {
        /// Path shown in results: the absolute path, or "(inline)" for text passed directly.
        public let displayPath: String
        public let text: String
    }

    public let rootFolder: URL?
    /// The root first, then each included file in the order it was first reached.
    public let files: [File]
    public let expanded: String
    /// Include names that did not resolve to a readable file inside the project.
    public let unresolved: [String]

    /// Text passed inline: no folder, so includes cannot be followed.
    public init(inline text: String) {
        rootFolder = nil
        files = [File(displayPath: "(inline)", text: text)]
        expanded = text
        unresolved = Self.includeNames(in: text)
    }

    public init(rootPath: String) throws {
        let (url, text) = try FileInput.read(rootPath, as: .tex)
        let folder = url.deletingLastPathComponent()
        var seen: [String: File] = [url.path: File(displayPath: url.path, text: text)]
        var order = [url.path]
        var missing: [String] = []

        let expanded = LatexInputResolver.expand(text, resolve: { name in
            guard let target = Self.resolve(name, in: folder) else {
                if !missing.contains(name) { missing.append(name) }
                return nil
            }
            if let known = seen[target.path] { return known.text }
            guard let body = try? FileInput.text(at: target) else {
                if !missing.contains(name) { missing.append(name) }
                return nil
            }
            seen[target.path] = File(displayPath: target.path, text: body)
            order.append(target.path)
            return body
        })
        rootFolder = folder
        files = order.compactMap { seen[$0] }
        self.expanded = expanded
        unresolved = missing
    }

    static func resolve(_ name: String, in folder: URL) -> URL? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.hasPrefix("/"), !n.hasPrefix("~"),
              !n.components(separatedBy: "/").contains("..") else { return nil }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        for candidate in [n, n + ".tex"] {
            let url = folder.appendingPathComponent(candidate).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root + "/") else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                return url
            }
        }
        return nil
    }

    private static let includePattern = try! NSRegularExpression(pattern: #"\\(?:input|include)\s*\{([^}]+)\}"#)

    static func includeNames(in text: String) -> [String] {
        let ns = text as NSString
        return includePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            guard !ReferenceCheck.isCommented(ns, at: $0.range.location) else { return nil }
            return ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
    }

    /// The first file and 1-based line holding `snippet`, searching the root first.
    public func locate(_ snippet: String) -> (path: String, line: Int)? {
        let needle = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        // A key such as "sec:intr" also sits inside "sec:intro"; prefer a hit that stands alone.
        var loose: (path: String, line: Int)?
        let keyChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ":-_./"))
        func isKeyChar(_ ns: NSString, _ i: Int) -> Bool {
            guard i >= 0, i < ns.length, let u = Unicode.Scalar(ns.character(at: i)) else { return false }
            return keyChars.contains(u)
        }
        for file in files {
            let ns = file.text as NSString
            var start = 0
            while start < ns.length {
                let r = ns.range(of: needle, options: .literal, range: NSRange(location: start, length: ns.length - start))
                guard r.location != NSNotFound else { break }
                let hit = (file.displayPath, Self.line(at: r.location, in: ns))
                if !isKeyChar(ns, r.location - 1), !isKeyChar(ns, NSMaxRange(r)) { return hit }
                if loose == nil { loose = hit }
                start = r.location + max(r.length, 1)
            }
        }
        return loose
    }

    /// 1-based line number of a UTF-16 offset.
    public static func line(at location: Int, in ns: NSString) -> Int {
        var line = 1
        var i = 0
        let end = min(location, ns.length)
        while i < end {
            let r = ns.range(of: "\n", options: .literal, range: NSRange(location: i, length: end - i))
            guard r.location != NSNotFound else { break }
            line += 1
            i = r.location + 1
        }
        return line
    }

    /// The text of 1-based line `n`, trimmed, or nil past the end.
    public static func lineText(_ n: Int, in text: String) -> String? {
        guard n >= 1 else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard n <= lines.count else { return nil }
        return lines[n - 1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Bibliography files named in the source

    private static let bibliographyPattern = try! NSRegularExpression(pattern: #"\\bibliography\s*\{([^}]*)\}"#)
    private static let addBibResourcePattern = try! NSRegularExpression(
        pattern: #"\\addbibresource\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#)

    /// `.bib` names from `\bibliography{a,b}` and `\addbibresource{x.bib}`, with `.bib` added where
    /// LaTeX would add it. Commented lines are skipped.
    public static func bibliographyNames(in text: String) -> [String] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var names: [String] = []
        for m in bibliographyPattern.matches(in: text, range: full) where !ReferenceCheck.isCommented(ns, at: m.range.location) {
            for part in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                let n = part.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { continue }
                names.append(n.lowercased().hasSuffix(".bib") ? n : n + ".bib")
            }
        }
        for m in addBibResourcePattern.matches(in: text, range: full) where !ReferenceCheck.isCommented(ns, at: m.range.location) {
            let n = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !n.isEmpty { names.append(n) }
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    /// A bibliography name resolved inside the project folder, by the same containment rules.
    public func bibURL(named name: String) -> URL? {
        guard let folder = rootFolder else { return nil }
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.hasPrefix("/"), !n.hasPrefix("~"),
              !n.components(separatedBy: "/").contains("..") else { return nil }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let url = folder.appendingPathComponent(n).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root + "/"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}
