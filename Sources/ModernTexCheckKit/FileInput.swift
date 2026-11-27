import Foundation
import ModernTexCore

/// Reads the files a tool is pointed at. Read-only by construction: nothing in this module opens a
/// file for writing. Paths must be absolute (or start with `~`), so a client cannot lean on the
/// server's working directory, and each tool accepts only the extensions it can use.
public enum FileInput {

    public enum Kind: Sendable {
        case log, tex, bib

        var extensions: Set<String> {
            switch self {
            case .log: return ["log", "blg", "txt"]
            case .tex: return ["tex", "ltx", "sty", "cls"]
            case .bib: return ["bib"]
            }
        }
    }

    /// 10 MB is well above any real manuscript, .bib or build log, and keeps one bad path from
    /// filling memory.
    public static let maxBytes = 10 * 1024 * 1024

    public struct Failure: Error, Sendable, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// An absolute, `~`-expanded, symlink-resolved file URL for `path`.
    public static func url(for path: String) throws -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure("The path is empty.") }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            throw Failure("\(trimmed) is not an absolute path. Give the full path, starting with / or ~.")
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
    }

    /// The text of the file at `path`, after checking its extension, that it is a regular file and
    /// its size. UTF-8 first, then the encodings the editor itself accepts (Latin-1 and friends).
    public static func read(_ path: String, as kind: Kind) throws -> (url: URL, text: String) {
        let url = try url(for: path)
        try check(url, as: kind)
        return (url, try text(at: url))
    }

    static func check(_ url: URL, as kind: Kind) throws {
        let ext = url.pathExtension.lowercased()
        guard kind.extensions.contains(ext) else {
            let allowed = kind.extensions.sorted().map { "." + $0 }.joined(separator: ", ")
            throw Failure("\(url.lastPathComponent) is not a file this tool reads. It takes \(allowed).")
        }
    }

    static func text(at url: URL) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw Failure("There is no file at \(url.path).")
        }
        guard !isDir.boolValue else { throw Failure("\(url.path) is a folder, not a file.") }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size <= maxBytes else {
            throw Failure("\(url.lastPathComponent) is \(size / 1_048_576) MB; this tool reads files up to 10 MB.")
        }
        guard let decoded = TextFileIO.read(url) else {
            throw Failure("\(url.lastPathComponent) could not be read as text.")
        }
        return decoded.text
    }
}
