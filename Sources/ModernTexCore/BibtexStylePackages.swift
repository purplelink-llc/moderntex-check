import Foundation

/// The TeX Live package that ships a common BibTeX style file, for when tlmgr cannot be asked.
///
/// bibtex reports a style that is not installed as "I couldn't open style file agsm.bst", and the
/// old advice ("check the \bibliographystyle line and the .bib file name") sent the author to the
/// wrong place: the line was right, TinyTeX just lacked the `harvard` package. `tlmgr search
/// --global --file /agsm.bst` is the authority; this table only answers offline. Every entry was
/// checked against `tlmgr search` on TeX Live 2026.
public enum BibtexStylePackages {
    static let table: [String: String] = [
        // harvard
        "agsm": "harvard", "dcu": "harvard", "apsr": "harvard", "jmr": "harvard",
        "kluwer": "harvard", "nederlands": "harvard", "jphysicsB": "harvard",
        // natbib
        "plainnat": "natbib", "abbrvnat": "natbib", "unsrtnat": "natbib",
        // others
        "apacite": "apacite", "chicago": "chicago", "achemso": "achemso",
        "IEEEtran": "ieeetran", "IEEEtranN": "ieeetran", "IEEEtranS": "ieeetran",
        "elsarticle-num": "elsarticle", "elsarticle-harv": "elsarticle",
        "elsarticle-num-names": "elsarticle",
        "ACM-Reference-Format": "acmart", "splncs04": "llncs",
        "aer": "economic", "dinat": "dinat", "naturemag": "nature",
        "chicago-annote": "chicago-annote",
        // in every TeX Live, but a minimal install may still miss the bibtex package
        "plain": "bibtex", "alpha": "bibtex", "abbrv": "bibtex", "unsrt": "bibtex",
        "apalike": "bibtex",
    ]

    /// `agsm.bst` -> `harvard`; nil for anything that is not a `.bst` the table knows.
    public static func package(forFile filename: String) -> String? {
        let ns = filename as NSString
        guard ns.pathExtension.lowercased() == "bst" else { return nil }
        return table[ns.deletingPathExtension]
    }

    /// The style file named in bibtex's "I couldn't open style file X.bst", or nil.
    public static func missingStyleFile(inBibtexLine line: String) -> String? {
        guard let r = line.range(of: #"I couldn't open style file [A-Za-z0-9_.\-]+\.bst"#,
                                 options: .regularExpression) else { return nil }
        return line[r].components(separatedBy: " ").last
    }
}
