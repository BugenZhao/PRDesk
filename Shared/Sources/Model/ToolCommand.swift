import Foundation

/// What a comment that is nothing but commands to tooling does ("/ci run", "@claude review"), named
/// by its first command. The list's summary and the timeline say it in a few words ("ran CI") rather
/// than as a comment, and it isn't conversation: it makes nothing unread and changes no Turn.
enum ToolCommand: Codable, Hashable, Sendable {
    /// "/ci run", "/intel-ci run --allow-stale".
    case runCI
    /// "/ci retry".
    case retryCI
    /// An agent or bot summoned by name: "@claude review", "/gemini review", "@mergify rebase".
    case ask(agent: String)
    /// Any other slash command: its name ("/assign"), a CI one's with its subcommand ("/ci cancel").
    case slash(String)

    /// "ran CI", "asked Claude", "ran /assign".
    var phrase: String {
        switch self {
        case .runCI: "ran CI"
        case .retryCI: "retried CI"
        case let .ask(agent): "asked \(agent)"
        case let .slash(command): "ran \(command)"
        }
    }

    /// Agents and bots people summon with a mention, by login, and the names they go by.
    private static let mentionedAgents = [
        "codex": "Codex", "claude": "Claude", "gemini-code-assist": "Gemini", "copilot": "Copilot",
        "cursor": "Cursor", "coderabbitai": "CodeRabbit", "mergify": "Mergify",
    ]

    /// Agents summoned by a slash command of their own.
    private static let slashAgents = ["gemini": "Gemini"]

    /// The comment's commands, one per line and a few lines at most; nil for anything else.
    init?(body: String) {
        // A comment of three commands is short; don't split a long one into lines to find out.
        guard body.utf8.count <= 400 else { return nil }
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty, lines.count <= 3 else { return nil }
        let commands = lines.map(Self.parse(line:))
        guard let first = commands[0], !commands.contains(nil) else { return nil }
        self = first
    }

    private static func parse(line: String) -> ToolCommand? {
        let words = line.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let head = words.first else { return nil }
        if head.hasPrefix("@") {
            return mentionedAgents[String(head.dropFirst())].map { .ask(agent: $0) }
        }
        // "/ci run", but not a path like "/path/to/file".
        guard head.wholeMatch(of: /\/[a-z][\w-]*/) != nil else { return nil }
        let name = String(head.dropFirst())
        if let agent = slashAgents[name] { return .ask(agent: agent) }
        guard name == "ci" || name.hasSuffix("-ci") else { return .slash(head) }
        return switch words.dropFirst().first {
        case "run": .runCI
        case "retry": .retryCI
        case let sub?: .slash("\(head) \(sub)")
        case nil: .slash(head)
        }
    }
}
