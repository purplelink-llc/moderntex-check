import Testing
import Foundation
@testable import ModernTexCheckKit

@Suite(.serialized) struct ToolTests {
    static func project() throws -> URL {
        let dir = try Fixture.folder()
        try Fixture.write("""
        \\documentclass{article}
        \\usepackage{graphicsx}
        \\usepackage{amsmath}
        \\begin{document}
        \\section{Intro}\\label{sec:intro}
        See Section~\\ref{sec:intr} and \\cite{smith2020,doe2019}.
        \\input{chapters/one}
        \\bibliography{refs}
        \\end{document}
        """, to: dir.appendingPathComponent("main.tex"))
        try Fixture.write("""
        Text in chapter one.
        \\ref{fig:missing} and \\cite{smth2020}.
        """, to: dir.appendingPathComponent("chapters/one.tex"))
        try Fixture.write("""
        @article{smith2020,
          author = {Smith, John and Doe, Jane},
          title = {A Study},
          year = {2020}
        }
        @article{smith2020,
          author = {Smith, John},
          title = {Another},
          journal = {J},
          year = {2020}
        }
        @book{doe2019,
          author = {Doe, Jane},
          title = {A Book},
          publisher = {P},
          year = {2019},
          pages = {1-10}
        }
        """, to: dir.appendingPathComponent("refs.bib"))
        return dir
    }

    // MARK: check_references

    @Test func referencesAcrossInputFiles() throws {
        let dir = try Self.project()
        let r = CheckReferences.run(Arguments(["path": dir.appendingPathComponent("main.tex").path]))
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("main.tex:6: reference to undefined label \"sec:intr\"; did you mean \"sec:intro\"?"))
        #expect(r.text.contains("one.tex:2: reference to undefined label \"fig:missing\""))
        #expect(r.text.contains("one.tex:2: citation of undefined key \"smth2020\"; did you mean \"smith2020\"?"))
        #expect(!r.text.contains("\"doe2019\""))
    }

    @Test func citationsUncheckedWithoutBibliography() {
        let r = CheckReferences.run(Arguments(["tex": "\\label{a} \\ref{a} \\cite{x}"]))
        #expect(r.text.contains("Every checked key is defined."))
        #expect(r.text.contains("Citations were not checked"))
    }

    @Test func macroBuiltLabelsAreNotChecked() {
        let r = CheckReferences.run(Arguments(["tex": "\\label{sec:\\thesection} \\ref{sec:1}"]))
        #expect(r.text.contains("References were not checked"))
        #expect(!r.text.contains("undefined label"))
    }

    @Test func inlineBibCounts() {
        let r = CheckReferences.run(Arguments(["tex": "\\cite{a,b}", "bib": "@misc{a, title={x}}"]))
        #expect(r.text.contains("citation of undefined key \"b\""))
        #expect(!r.text.contains("undefined key \"a\""))
    }

    @Test func includeCannotEscapeTheFolder() throws {
        let dir = try Fixture.folder()
        try Fixture.write("\\input{../secret}\n\\input{/etc/hosts}", to: dir.appendingPathComponent("main.tex"))
        let r = CheckReferences.run(Arguments(["path": dir.appendingPathComponent("main.tex").path]))
        #expect(r.text.contains("Included but not found"))
        #expect(!r.text.contains("localhost"))
    }

    // MARK: check_manuscript

    @Test func packageTypoFlaggedAndLocated() throws {
        let dir = try Self.project()
        let project = try TexProject(rootPath: dir.appendingPathComponent("main.tex").path)
        let r = CheckManuscript.report(project: project, installed: [], includePassed: false)
        #expect(r.text.contains("Package \"graphicsx\" is possibly a typo for \"graphicx\"."))
        #expect(r.text.contains("main.tex:2"))
        #expect(!r.text.contains("\"amsmath\""))
    }

    @Test func packageTypoWithInstalledTree() throws {
        let project = TexProject(inline: "\\usepackage{graphicsx}\n\\usepackage{mypkgz}")
        let r = CheckManuscript.report(project: project, installed: ["graphicx", "mypkgz"], includePassed: false)
        #expect(r.text.contains("not installed; did you mean \"graphicx\"?"))
        #expect(!r.text.contains("\"mypkgz\" is"))
    }

    @Test func commentedAndLocalPackagesAreNotTypos() throws {
        let dir = try Fixture.folder()
        try Fixture.write("% \\usepackage{graphicsx}\n\\usepackage{graphicz}", to: dir.appendingPathComponent("main.tex"))
        try Fixture.write("% local", to: dir.appendingPathComponent("graphicz.sty"))
        let project = try TexProject(rootPath: dir.appendingPathComponent("main.tex").path)
        let r = CheckManuscript.report(project: project, installed: [], includePassed: false)
        #expect(!r.text.contains("graphicsx"))
        #expect(!r.text.contains("graphicz"))
    }

    @Test func undefinedLabelLocatedOnItsOwnLine() throws {
        let dir = try Self.project()
        let project = try TexProject(rootPath: dir.appendingPathComponent("main.tex").path)
        let r = CheckManuscript.report(project: project, installed: [], includePassed: false)
        let lines = r.text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.contains("\\ref{sec:intr}") }) else {
            Issue.record("no finding for sec:intr:\n\(r.text)"); return
        }
        #expect(lines[i + 1].hasSuffix("main.tex:6"), "\(lines[i + 1])")
    }

    @Test func manuscriptOutputIsNeutral() throws {
        let dir = try Self.project()
        let r = CheckManuscript.run(Arguments(["path": dir.appendingPathComponent("main.tex").path, "include_passed": true]))
        for term in Neutralizer.bannedTerms { #expect(!r.text.contains(term), "\(term)") }
    }

    // MARK: check_bib

    @Test func bibReportsAndLeavesFileUnchanged() throws {
        let dir = try Self.project()
        let bib = dir.appendingPathComponent("refs.bib")
        let before = try Data(contentsOf: bib)
        let attrsBefore = try FileManager.default.attributesOfItem(atPath: bib.path)[.modificationDate] as? Date
        let r = CheckBib.run(Arguments(["path": bib.path, "tex_path": dir.appendingPathComponent("main.tex").path]))
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("\"smith2020\" at lines 1, 6"))
        #expect(r.text.contains("has no journal or journaltitle"))
        #expect(r.text.contains("\"doe2019\" pages: \"1-10\" -> \"1--10\""))
        #expect(r.text.contains("Undefined citation: \\cite{smth2020}"))
        #expect(r.text.contains("Nothing was changed"))
        #expect(try Data(contentsOf: bib) == before)
        let attrsAfter = try FileManager.default.attributesOfItem(atPath: bib.path)[.modificationDate] as? Date
        #expect(attrsBefore == attrsAfter)
    }

    @Test func cleanBibSaysSo() {
        let r = CheckBib.run(Arguments(["bib": """
        @article{a, author={Smith, John}, title={T}, journal={J}, year={2020}}
        """]))
        #expect(r.text.contains("No problems found."), "\(r.text)")
    }

    @Test func bibRefusesTexFile() throws {
        let dir = try Self.project()
        #expect(CheckBib.run(Arguments(["path": dir.appendingPathComponent("main.tex").path])).isError)
    }

    // MARK: inputs

    @Test func fileInputRejections() throws {
        let dir = try Fixture.folder()
        #expect(throws: FileInput.Failure.self) { try FileInput.read("main.tex", as: .tex) }
        #expect(throws: FileInput.Failure.self) { try FileInput.read(dir.appendingPathComponent("nope.tex").path, as: .tex) }
        let folder = dir.appendingPathComponent("d.tex", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: FileInput.Failure.self) { try FileInput.read(folder.path, as: .tex) }
        let png = dir.appendingPathComponent("x.png")
        try Fixture.write("x", to: png)
        #expect(throws: FileInput.Failure.self) { try FileInput.read(png.path, as: .tex) }
    }
}
