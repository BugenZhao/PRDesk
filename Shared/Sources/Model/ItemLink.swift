import Foundation

/// An issue or PR of a repository the app shows, as a browser tab, a pasted link or the filter
/// field names it, with the place in it the link leads to: `https://github.com/<owner>/<repo>/(pull|issues)/<n>`
/// with any of GitHub's tails (`/files/<a>..<b>`, `/commits/<sha>`, …) and fragments
/// (`#issuecomment-…`, `#event-…`, `#diff-…R12`, …), `<owner>/<repo>#<n>`, or `#<n>` for the main
/// repository; also the item open beside a project's board, and the PR of a run of Actions.
struct ItemLink: Equatable, Sendable {
    enum Page: Equatable, Sendable {
        case conversation, commits, checks, files
    }

    /// Something in the conversation, by GitHub's number for it.
    enum Place: Equatable, Sendable {
        case description
        case comment(Int)
        case review(Int)
        /// A review's comment on a line, or a reply to one.
        case reviewComment(Int)
        case event(Int)
        /// Pushed commits, by the sha of one.
        case push(String)
        /// Where another issue or PR mentioned this one, by that one's number among all of
        /// GitHub's issues, which only GitHub can tell the item of; and once it has, by its URL.
        case mention(id: Int)
        case mentionBy(url: String)
    }

    /// The changes a link to a PR's files shows.
    enum Changes: Equatable, Sendable {
        case all
        case commit(String)
        /// Everything up to a commit.
        case upTo(String)
        case between(base: String, head: String)
    }

    /// A file of a diff, and lines of it.
    struct File: Equatable, Sendable {
        struct Line: Equatable, Sendable {
            /// Numbered as in the file before the change.
            var isOld: Bool
            var number: Int
        }

        /// The SHA-256 of its path.
        var hash: String
        var from: Line?
        var to: Line?
    }

    /// `owner/name`, lowercased.
    var repo: String
    var number: Int
    /// The part of the PR the link shows.
    var page: Page = .conversation
    var place: Place?
    var changes: Changes = .all
    var file: File?
    /// It leads to a place that the app doesn't know, which only the browser has.
    var hasUnknownPlace = false

    /// The item's `Item.repoNumber`.
    var key: String { "\(repo)#\(number)" }

    /// The repositories whose items open in the app: vllm and the parity agent's fork.
    static let repos = [SyncEngine.repo.lowercased(), Parity.repo.lowercased()]

    nonisolated(unsafe) private static let urlPattern = /^(?:https?:\/\/)?(?:www\.)?github\.com\/([^\/\s]+\/[^\/\s]+)\/(?:pull|issues)\/(\d+)(\/[^?#\s]*)?(?:\?[^#\s]*)?(?:#(\S*))?$/.ignoresCase()
    nonisolated(unsafe) private static let shaPattern = /[0-9a-f]{7,40}/
    nonisolated(unsafe) private static let rangePattern = /([0-9a-f]{7,40})\.{2,3}([0-9a-f]{7,40})/
    nonisolated(unsafe) private static let shortPattern = /^(?:([^\/\s#]+\/[^\/\s#]+))?#(\d+)$/
    /// The tail of GitHub's page titles: `… · Pull Request #123 · owner/repo`.
    nonisolated(unsafe) private static let titlePattern = /·\s+(?:Pull Request|Issue)\s+#(\d+)\s+·\s+([^\/\s]+\/[^\/\s]+)\s*$/

    /// Reads a link or reference, or nil if it isn't one to an item of `repos`.
    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = try? Self.urlPattern.wholeMatch(in: text) {
            self.init(repo: String(match.1), number: String(match.2))
            if let tail = match.3 { readTail(tail.lowercased()) }
            if let fragment = match.4, !fragment.isEmpty { readFragment(String(fragment)) }
        } else if let match = try? Self.shortPattern.wholeMatch(in: text) {
            self.init(repo: match.1.map(String.init) ?? SyncEngine.repo, number: String(match.2))
        } else {
            self.init(pageBeside: text)
        }
    }

    /// Reads the item from a GitHub page's title, for a tab whose address isn't known.
    init?(pageTitle: String) {
        guard let match = try? Self.titlePattern.firstMatch(in: pageTitle) else { return nil }
        self.init(repo: String(match.2), number: String(match.1))
    }

    /// Pages that name an item in their query: a project's board with the item open beside it
    /// (`…/projects/56?pane=issue&issue=owner|repo|123`), and a run or job of Actions come to from
    /// a PR (`…/actions/runs/1/job/2?pr=123`).
    private init?(pageBeside text: String) {
        guard let url = URLComponents(string: text), ["github.com", "www.github.com"].contains(url.host?.lowercased()) else { return nil }
        let path = url.path.split(separator: "/").map(String.init)
        func value(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
        if path.contains("projects"), let parts = value("issue")?.split(separator: "|"), parts.count == 3 {
            self.init(repo: "\(parts[0])/\(parts[1])", number: String(parts[2]))
        } else if path.count > 3, path[2] == "actions", let number = value("pr") {
            self.init(repo: "\(path[0])/\(path[1])", number: number)
            page = .checks
        } else {
            return nil
        }
    }

    private init?(repo: String, number: String) {
        let repo = repo.lowercased()
        guard Self.repos.contains(repo), let number = Int(number) else { return nil }
        self.repo = repo
        self.number = number
    }

    /// What follows the number in the path: the PR's page, and the commits it is about.
    private mutating func readTail(_ tail: String) {
        let parts = tail.split(separator: "/")
        guard let first = parts.first else { return }
        switch first {
        case "checks": page = .checks
        case "commits": page = .commits
        case "files", "changes": page = .files
        default: return
        }
        guard page != .checks, parts.count > 1 else { return }
        if let range = parts[1].wholeMatch(of: Self.rangePattern) {
            changes = .between(base: String(range.1), head: String(range.2))
        } else if parts[1].wholeMatch(of: Self.shaPattern) != nil {
            // `/files/<sha>` is everything up to the commit, as GitHub links a review's files;
            // `/changes/<sha>`, like `/commits/<sha>`, the commit's own.
            changes = first == "files" ? .upTo(String(parts[1])) : .commit(String(parts[1]))
        }
    }

    private mutating func readFragment(_ fragment: String) {
        func number(_ text: Substring) -> Int { Int(text) ?? 0 }
        if let match = fragment.wholeMatch(of: /diff-([0-9a-f]{64})(?:([LR])(\d+)(?:-([LR])(\d+))?)?/) {
            let from = match.3.map { File.Line(isOld: match.2 == "L", number: number($0)) }
            let to = match.5.map { File.Line(isOld: match.4 == "L", number: number($0)) }
            file = File(hash: String(match.1), from: from, to: to ?? from)
            if page != .commits { page = .files }
            return
        }
        // GitHub ends some with this, in the links it sends by mail.
        let name = fragment.hasSuffix("-permalink") ? String(fragment.dropLast("-permalink".count)) : fragment
        if let match = name.wholeMatch(of: /issuecomment-(\d+)/) {
            place = .comment(number(match.1))
        } else if let match = name.wholeMatch(of: /(?:discussion_)?r(\d+)/) {
            place = .reviewComment(number(match.1))
        } else if let match = name.wholeMatch(of: /pullrequestreview-(\d+)/) {
            place = .review(number(match.1))
        } else if let match = name.wholeMatch(of: /event-(\d+)/) {
            place = .event(number(match.1))
        } else if let match = name.wholeMatch(of: /ref-(?:issue|pullrequest)-(\d+)/) {
            place = .mention(id: number(match.1))
        } else if let match = name.wholeMatch(of: /commits-pushed-([0-9a-f]{7,40})/) {
            place = .push(String(match.1))
        } else if name.wholeMatch(of: /(?:issue|pullrequest)-\d+/) != nil {
            place = .description
        } else {
            hasUnknownPlace = true
        }
        // The conversation has the comments on lines too, wherever GitHub shows them.
        if place != nil { page = .conversation }
    }
}

/// A link followed. Each time is another, so the same link followed again goes there again.
struct OpenedLink: Equatable, Identifiable, Sendable {
    let id = UUID()
    var link: ItemLink
    var at = Date()
}

/// GitHub's GraphQL ids hold the numbers its links and REST use, which GraphQL itself doesn't
/// give for most events: after the type's prefix, a list in MessagePack, in Base64, that ends in it.
enum NodeID {
    static func number(_ id: String) -> Int? {
        guard let start = id.firstIndex(of: "_") else { return nil }
        var text = id[id.index(after: start)...].replacing("-", with: "+").replacing("_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: String(text)) else { return nil }
        let bytes = [UInt8](data)
        // Past the list's own byte.
        var index = 1
        var last: Int?
        while index < bytes.count {
            let kind = bytes[index]
            index += 1
            if kind < 0x80 {
                last = Int(kind)
            } else if (0xCC ... 0xCF).contains(kind) {
                let length = 1 << Int(kind - 0xCC)
                guard index + length <= bytes.count else { return nil }
                last = bytes[index ..< index + length].reduce(0) { $0 << 8 | Int($1) }
                index += length
            } else {
                // A commit's ends in its sha.
                return nil
            }
        }
        return last
    }
}
