import Foundation

/// The accounts and names that act for tools rather than people: one list for what "Show automated"
/// hides, what the list's Turn leaves out, and who isn't shown as a commit's co-author.
enum Automation {
    /// Besides GitHub's `[bot]` logins.
    private static let accounts: Set = [
        "mergify", "github-actions", "dependabot", "copilot-pull-request-reviewer", "vllm-agent",
        "claude", "codex", "copilot", "cursoragent", "opencode",
    ]

    /// Agents that sign commits by a name no account stands behind. Whole names: people have some of
    /// them in theirs.
    private static let names: Set = [
        "claude", "claude code", "codex", "openai codex", "copilot", "github copilot", "cursor", "gemini", "gemini cli",
        "antigravity", "opencode", "grok", "grok build", "kimi", "kimi code", "qoder", "devin", "devin ai", "aider",
    ]

    static func isAccount(_ login: String) -> Bool {
        login.hasSuffix("[bot]") || accounts.contains(login.lowercased())
    }

    /// Whether an author of a commit is a tool. An address nobody reads mail at is one whatever its
    /// name (`noreply@anthropic.com`), but for those GitHub gives people who hide theirs.
    static func isAuthor(login: String?, name: String?, email: String?) -> Bool {
        if let login, isAccount(login) { return true }
        let address = (email ?? "").lowercased().split(separator: "@", maxSplits: 1)
        if address.count == 2, ["noreply", "no-reply"].contains(address[0]), address[1] != "github.com" { return true }
        guard login == nil, let name = name?.lowercased() else { return false }
        return names.contains(name) || name.hasSuffix("[bot]") || name.hasSuffix(" agent")
    }
}
