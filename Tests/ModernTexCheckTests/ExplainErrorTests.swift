import Testing
import Foundation
import ModernTexCore
@testable import ModernTexCheckKit

/// explain_error must give real fix steps for every known error class, in wording that names no
/// editor button, menu or ModernTex-only feature (the one note about ModernTex is allowed).
@Suite struct ExplainErrorTests {
    static func bodyWithoutNote(_ text: String) -> String {
        text.replacingOccurrences(of: EditorNote.packageInstall, with: "")
            .replacingOccurrences(of: EditorNote.bibCleanup, with: "")
    }

    static func assertNeutral(_ text: String, _ context: String) {
        let body = bodyWithoutNote(text)
        for term in Neutralizer.bannedTerms {
            #expect(!body.contains(term), "\"\(term)\" left in output for \(context):\n\(body)")
        }
    }

    @Test(arguments: KnownErrorAdvice.entries.map(\.sampleMessage))
    func everyKnownErrorExplainsNeutrally(message: String) {
        let r = ExplainError.run(Arguments(["log": message, "line": 42, "file": "main.tex"]))
        #expect(!r.isError)
        #expect(r.text.contains("Fix:"), "no fix steps for \(message):\n\(r.text)")
        #expect(!r.text.contains("does not match a known error class"), "\(message)")
        Self.assertNeutral(r.text, message)
    }

    @Test(arguments: [
        "! LaTeX Error: File `missing.sty' not found.",
        "! LaTeX Error: File `figs/plot' not found.",
        "! Undefined control sequence.",
        "! Missing $ inserted.",
        "! Paragraph ended before \\textbf was complete.",
        "! LaTeX Error: Environment theorem undefined.",
        "! LaTeX Error: Option clash for package hyperref.",
        "! Package inputenc Error: Unicode character é (U+00E9)",
        "Package biblatex Warning: Please (re)run Biber on the file:",
        "LaTeX Warning: Citation `smith2020' on page 1 undefined on input line 12.",
        "LaTeX Warning: Reference `fig:a' on page 2 undefined on input line 30.",
        "Overfull \\hbox (12.3pt too wide) in paragraph at lines 10--12",
        "! TeX capacity exceeded, sorry [main memory size=5000000].",
        "I found no \\bibdata command---while reading file main.aux",
    ])
    func commonErrorsGetSteps(message: String) {
        let r = ExplainError.run(Arguments(["log": message, "line": 12, "file": "main.tex"]))
        #expect(!r.isError)
        #expect(r.text.contains("- "), "no steps for \(message):\n\(r.text)")
        Self.assertNeutral(r.text, message)
    }

    @Test func unknownMessageAsksForTheLog() {
        let r = ExplainError.run(Arguments(["log": "Something odd happened in a package nobody knows."]))
        #expect(!r.isError)
        #expect(r.text.contains("log_path"))
    }

    @Test func missingArgumentsIsAnError() {
        #expect(ExplainError.run(Arguments([:])).isError)
    }

    @Test func logFixtureGivesFileLineAndLogLine() throws {
        let dir = try Fixture.folder()
        try Fixture.write("""
        \\documentclass{article}
        \\usepackage{graphicsx}
        \\begin{document}
        Hello \\foo{x}.
        \\end{document}
        """, to: dir.appendingPathComponent("main.tex"))
        try Fixture.write("""
        This is pdfTeX, Version 3.141592653-2.6-1.40.26 (TeX Live 2024)
        (./main.tex
        LaTeX2e <2023-11-01>
        ! LaTeX Error: File `graphicsx.sty' not found.

        Type X to quit or <RETURN> to proceed,
        or enter new name. (Default extension: sty)

        Enter file name:
        ! Emergency stop.
        <read *>

        l.2 \\usepackage
                       {graphicsx}^^M
        )
        """, to: dir.appendingPathComponent("main.log"))
        let r = ExplainError.run(Arguments([
            "log_path": dir.appendingPathComponent("main.log").path,
            "source_path": dir.appendingPathComponent("main.tex").path,
        ]))
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("graphicsx.sty"))
        #expect(r.text.contains("main.tex:2"))
        #expect(r.text.contains("log line 4"))
        #expect(r.text.contains("Source: \\usepackage{graphicsx}"))
        #expect(r.text.contains("tlmgr"))
        #expect(r.text.contains(EditorNote.packageInstall))
        #expect(r.text.components(separatedBy: EditorNote.packageInstall).count == 2, "note must appear once")
        Self.assertNeutral(r.text, "log fixture")
    }

    @Test func warningWithoutFileSaysLine() {
        let log = "LaTeX Warning: Reference `sec:x' on page 1 undefined on input line 6.\n"
        let r = ExplainError.run(Arguments(["log": log]))
        #expect(!r.text.contains("the document:"), "\(r.text)")
    }

    @Test func refusesRelativePathAndWrongKind() throws {
        #expect(ExplainError.run(Arguments(["log_path": "main.log"])).isError)
        let dir = try Fixture.folder()
        let bib = dir.appendingPathComponent("refs.bib")
        try Fixture.write("@misc{a, title={x}}", to: bib)
        #expect(ExplainError.run(Arguments(["log_path": bib.path])).isError)
        #expect(ExplainError.run(Arguments(["log_path": dir.path + "/"])).isError)
    }
}

enum Fixture {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("moderntex-check-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
