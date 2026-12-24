import Foundation

/// Someone who made a commit with its author; without an account on GitHub, only a name.
struct CoAuthor: Codable, Equatable, Hashable, Sendable {
    var login: String?
    var name: String?

    var label: String { login ?? name ?? "Unknown" }

    /// Each person once, those with an account first, without those named by `others` (logins or
    /// names): someone may be there by their account and by a name only (from a second address).
    static func unique(_ people: [CoAuthor], besides others: [String?]) -> [CoAuthor] {
        var seen = Set(others.compactMap { $0?.lowercased() })
        var unique: [CoAuthor] = []
        for person in people.filter({ $0.login != nil }) + people.filter({ $0.login == nil }) {
            guard let key = (person.login ?? person.name)?.lowercased(), seen.insert(key).inserted else { continue }
            if let name = person.name?.lowercased() { seen.insert(name) }
            unique.append(person)
        }
        return unique
    }
}

extension [CoAuthor] {
    /// Those a line has room for, by avatar, and how many more there are: some commits have a dozen,
    /// and those without an account have no avatar.
    var line: (logins: [String], more: Int) {
        let logins = compactMap(\.login).prefix(3)
        return ([String](logins), count - logins.count)
    }

    /// "2 co-authors".
    var title: String { count == 1 ? "1 co-author" : "\(count) co-authors" }

    /// All of them, for a tooltip.
    var names: String { "\(title): \(map(\.label).joined(separator: ", "))" }
}

/// Who a PR's one commit on the base branch is by besides its author: what squashing it will say, or
/// once it is merged, what it said. Agents are left out, though GitHub names them there too.
struct SquashAuthors: Equatable {
    var people: [CoAuthor] = []
    /// Those in it for merge commits alone (GitHub's "Update branch"), at the end of `people`.
    var mergers: Set<CoAuthor> = []
    var isMerged = false

    /// nil while it isn't known: in details cached before the authors were fetched.
    init?(item: Item, detail: ItemDetail) {
        guard let commits = detail.commits, commits.allSatisfy({ $0.coAuthors != nil }) else { return nil }
        // The author's name as well: a second address of theirs may have no account.
        let author = [item.author] + commits.filter { sameLogin($0.author, item.author) }.map(\.authorName)
        isMerged = item.state == .merged
        if isMerged {
            guard let merged = detail.mergeAuthors else { return nil }
            people = CoAuthor.unique(merged, besides: author)
            return
        }
        func everyone(in commits: [PRCommit], besides others: [String?]) -> [CoAuthor] {
            CoAuthor.unique(commits.flatMap { commit in
                (Automation.isAuthor(login: commit.author, name: commit.authorName, email: nil)
                    ? [] : [CoAuthor(login: commit.author, name: commit.authorName)]) + (commit.coAuthors ?? [])
            }, besides: others)
        }
        // GitHub's own rule, checked against 100 merged PRs: everyone in any of the commits.
        let makers = everyone(in: commits.filter { !$0.isMerge }, besides: author)
        let mergers = everyone(in: commits.filter(\.isMerge), besides: author + makers.flatMap { [$0.login, $0.name] })
        self.people = makers + mergers
        self.mergers = Set(mergers)
    }
}
