import Foundation

/// Shared, compiled-once NSRegularExpression constants for LaTeX source analysis.
/// All patterns are static lets — compiled exactly once at first use.
/// The `try!` is appropriate here: these are string literals that cannot fail at runtime.
public enum LaTeXPatterns {

    // MARK: - Citations

    /// \cite{...}, \citep{...}, \citet{...}, etc. — captures the key(s) inside braces.
    /// Includes optional * and optional [...] optional argument.
    public static let cite = try! NSRegularExpression(
        pattern: #"\\(?:cite[a-zA-Z]*|parencite|textcite|autocite|footcite|fullcite|footfullcite|citetitle|smartcite|supercite|notecite|volcite|Parencite|Textcite|Autocite|Footcite|Smartcite|Notecite)\*?(?:\[[^\]]*\]){0,2}\{([^}]+)\}"#
    )

    /// \cite{...} without \* and natbib variants — a simpler subset used in checkers
    /// that need only the base \cite family with an optional [...] argument.
    public static let citeSimple = try! NSRegularExpression(
        pattern: #"\\cite(?:\[[^\]]*\])?\{([^}]+)\}"#
    )


    // MARK: - Cross-references

    /// \ref{...}, \eqref{...}, \cref{...}, etc.
    public static let ref = try! NSRegularExpression(
        pattern: #"\\(?:ref|eqref|cref|Cref|autoref|nameref|pageref|hyperref)\{([^}]+)\}"#
    )

    /// \ref{...} only (the simple, no-package form).
    public static let refSimple = try! NSRegularExpression(
        pattern: #"\\ref\{([^}]+)\}"#
    )

    // MARK: - Labels

    /// \label{...}
    public static let label = try! NSRegularExpression(
        pattern: #"\\label\{([^}]+)\}"#
    )

    // MARK: - Graphics

    /// \includegraphics[...]{...}
    public static let includegraphics = try! NSRegularExpression(
        pattern: #"\\includegraphics(?:\[[^\]]*\])?\{([^}]+)\}"#
    )

    // MARK: - File inclusion

    /// \input{...} or \include{...}
    public static let inputInclude = try! NSRegularExpression(
        pattern: #"\\(?:input|include)\{([^}]+)\}"#
    )

    // MARK: - Document structure

    /// \documentclass[...]{...}
    public static let documentclass = try! NSRegularExpression(
        pattern: #"\\documentclass(?:\[[^\]]*\])?\{([^}]+)\}"#
    )

    /// \section{title}, \subsection{title}, etc. — captures the heading text.
    public static let sectionWithTitle = try! NSRegularExpression(
        pattern: #"\\(?:section|subsection|subsubsection|chapter)\*?\{([^}]+)\}"#
    )

    // MARK: - Commands

    /// Any backslash command: \frac, \mathbb, etc. — captures the command name.
    public static let anyCommand = try! NSRegularExpression(
        pattern: #"\\([A-Za-z]+)"#
    )

    // MARK: - Autocomplete helpers (open-brace forms — match up to cursor)

    /// \begin{... (open — no closing brace) for autocomplete triggering.
    public static let beginOpen = try! NSRegularExpression(
        pattern: #"\\begin\{[^}]*$"#
    )

    /// \ref{... or \cref{... etc. (open) for autocomplete.
    public static let refOpen = try! NSRegularExpression(
        pattern: #"\\(?:ref|eqref|pageref|autoref|cref|Cref|nameref|hyperref)\{[^}]*$"#
    )

    /// \cite{... or \citep{... etc. (open) for autocomplete — no * to keep it simple.
    public static let citeOpen = try! NSRegularExpression(
        pattern: #"\\(?:cite[a-zA-Z]*|parencite|textcite|autocite|footcite|fullcite|footfullcite|citetitle|smartcite|supercite|notecite|volcite|Parencite|Textcite|Autocite|Footcite|Smartcite|Notecite)\*?(?:\[[^\]]*\]){0,2}\{[^}]*$"#
    )

    // MARK: - Foldable-line detection (used in line-number gutter)

    /// Lines starting a foldable \begin{...} block.
    public static let foldBegin = try! NSRegularExpression(
        pattern: #"^\s*\\begin\{[^}]+\}"#
    )

    /// Lines starting a foldable section heading.
    public static let foldSection = try! NSRegularExpression(
        pattern: #"^\s*\\(?:section|subsection|subsubsection|chapter|paragraph|part)\*?\{"#
    )

    /// Lines that are comment section headers (e.g. %% ======).
    public static let foldCommentBlock = try! NSRegularExpression(
        pattern: #"^\s*%%\s*=+"#
    )

    // MARK: - Macro definitions

    /// \newcommand, \providecommand, \renewcommand, \DeclareMathOperator — captures macro name.
    public static let macroDef = try! NSRegularExpression(
        pattern: #"\\(?:newcommand|providecommand|renewcommand|DeclareMathOperator\*?)\s*\{?\\([A-Za-z]+)\}?"#
    )

    // MARK: - Log parsing

    /// .tex file reference in a compile log: (path/to/file.tex
    public static let logTexFile = try! NSRegularExpression(
        pattern: #"\(([^)]+\.tex)"#
    )

    /// file.tex:line: error message  (the `-file-line-error` form). The file is any TeX input,
    /// not only a `.tex`: an error raised inside a package is reported against that package
    /// (`hyperref.sty:4072: Package hyperref Error: ...`), and matching `.tex` alone dropped
    /// every one of them, leaving only the generic "stopped outside the TeX engine" message.
    public static let logFileLine = try! NSRegularExpression(
        pattern: #"^(.+\.(?:tex|sty|cls|clo|def|cfg|fd|ldf|bbx|cbx|lbx|dbx|sbx|ltx|bst|lua)):(\d+): (.+)$"#
    )
}
