import Foundation

/// Hidden speed switches for the app's own interactive builds (Live, Fast, Compile). Each one is
/// off unless chosen (except `fullDriver`, which measured a CPU win beyond spread and is on unless set to NO), read in one place (`current`), and passed explicitly to `CompileService.compile`.
/// Export, Submit, custom builds, tagged and changes builds never pass one, so their command line
/// is the one they always had. See `scripts/compile-bench/README.md` for the measurements.
///
/// The keys are plain `UserDefaults` booleans (`defaults write <bundle id> mtxTuneFastFormat -bool YES`).
public struct CompileTuning: Equatable, Sendable {
    /// Fast passes use the dumped preamble format, as Live passes do (no figure cache).
    public var fastFormat = false
    /// Live and Fast previews write the PDF with compression level 0.
    public var previewCompression0 = false
    /// `-synctex=-1`: write `.synctex` and skip the gzip step.
    public var uncompressedSynctex = false
    /// Full builds run the engine and the bibliography tool directly, with `-draftmode` on passes
    /// whose PDF is thrown away, and fall back to latexmk whenever the project needs anything else.
    public var fullDriver = false

    public init(fastFormat: Bool = false, previewCompression0: Bool = false,
                uncompressedSynctex: Bool = false, fullDriver: Bool = false) {
        self.fastFormat = fastFormat
        self.previewCompression0 = previewCompression0
        self.uncompressedSynctex = uncompressedSynctex
        self.fullDriver = fullDriver
    }

    public static let off = CompileTuning()

    public enum Key {
        public static let fastFormat = "mtxTuneFastFormat"
        public static let previewCompression0 = "mtxTunePreviewCompression0"
        public static let uncompressedSynctex = "mtxTuneUncompressedSynctex"
        public static let fullDriver = "mtxTuneFullDriver"
    }

    /// The only place the switches are read.
    public static func current(defaults: UserDefaults = .standard) -> CompileTuning {
        CompileTuning(fastFormat: defaults.bool(forKey: Key.fastFormat),
                      previewCompression0: defaults.bool(forKey: Key.previewCompression0),
                      uncompressedSynctex: defaults.bool(forKey: Key.uncompressedSynctex),
                      fullDriver: defaults.object(forKey: Key.fullDriver) == nil ? true : defaults.bool(forKey: Key.fullDriver))
    }
}
