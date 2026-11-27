import OSLog

public extension Logger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.moderntex"

    static let app     = Logger(subsystem: subsystem, category: "app")
    static let compile = Logger(subsystem: subsystem, category: "compile")
    static let bib     = Logger(subsystem: subsystem, category: "bib")
    static let git     = Logger(subsystem: subsystem, category: "git")
    static let editor  = Logger(subsystem: subsystem, category: "editor")
    static let collab  = Logger(subsystem: subsystem, category: "collab")
    static let search  = Logger(subsystem: subsystem, category: "search")
}
