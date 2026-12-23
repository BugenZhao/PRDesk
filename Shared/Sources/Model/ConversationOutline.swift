import Foundation

/// A conversation as a tree, in the page's own order so it can follow the page down: each push with
/// what was said after it, a comment or review with its inline threads, the description with its
/// headings. Labels, mentions, review requests and commands aren't in it (of the 239 lines of the
/// longest one stored, 164 were mentions).
///
/// Built with the page's blocks (`TimelineDocument`), which its nodes lead to (`Anchor`).
struct ConversationOutline: Equatable, Sendable {
    struct Node: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// A push, or the PR opened, merged, …: what came after it is in it.
            case section(symbol: String)
            /// The description, a comment or a review.
            case entry(login: String?, verdict: Verdict?)
            /// A review that is one inline comment and nothing else, named by its place.
            case lone(login: String?, isResolved: Bool)
            /// Several of those by one person.
            case reviews(login: String?)
            case heading
            case thread(isResolved: Bool)
        }

        enum Verdict: Equatable, Sendable { case approved, changesRequested }

        let id: String
        var kind: Kind
        var title: String
        /// The commit a push ended at, after the title.
        var sha: String?
        /// The whole of what the title cuts short.
        var tooltip: String?
        var at: Date?
        /// A thread's lines have changed since: more often than not there is still an answer due.
        var isOutdated = false
        /// When the newest of it was said, if that is since the item was last open.
        var newAt: Date?
        var children: [Node] = []

        var isSection: Bool { if case .section = kind { true } else { false } }

        /// It and all that is in it.
        var count: Int { children.reduce(1) { $0 + $1.count } }
    }

    /// Where a node is on the page (`detail.js`).
    struct Anchor: Encodable, Equatable, Sendable {
        let id: String
        /// The timeline's block it is or is in.
        let block: String
        /// The inline comment in the block, by node id.
        var comment: String?
        /// The heading in the block, counting every one.
        var heading: Int?
        /// Not gone to by going from one to the next: it only heads what follows.
        var isSection: Bool?
        /// The node's: the page says once it has been on screen.
        var newAt: Date?
    }

    private(set) var nodes: [Node] = []

    /// The row that stands for a node: itself, or the outermost folded one it is in.
    static func row(for id: String, in nodes: [Node], isOpen: (Node) -> Bool) -> String? {
        for node in nodes {
            if node.id == id { return id }
            if let row = row(for: id, in: node.children, isOpen: isOpen) { return isOpen(node) ? row : node.id }
        }
        return nil
    }
}

// MARK: Building

extension ConversationOutline {
    /// Takes the conversation's parts in order, and says where each is.
    struct Builder {
        /// A description shorter than this is about a screen: its headings are in sight anyway.
        private static let lengthWithHeadings = 1500
        static let descriptionID = "description"

        private struct Section {
            var node: Node
            var anchor: Anchor
            var isPush: Bool
            var anchors: [Anchor] = []
        }

        private var sections: [Section] = []
        private var hasPush = false

        mutating func description(login: String?, at: Date, bodyHTML: String, bodyText: String) {
            var node = Node(id: Self.descriptionID, kind: .entry(login: login, verdict: nil), title: "Description", at: at)
            var anchors = [Anchor(id: node.id, block: node.id)]
            if bodyText.count >= Self.lengthWithHeadings {
                for heading in OutlineText.headings(of: bodyHTML) {
                    let id = "\(node.id)#\(heading.index)"
                    node.children.append(Node(id: id, kind: .heading, title: heading.title))
                    anchors.append(Anchor(id: id, block: node.id, heading: heading.index))
                }
            }
            // With the PR opened begins its first stretch, up to the first push after it.
            sections.append(Section(
                node: Node(id: "opened", kind: .section(symbol: "arrow.triangle.pull"), title: "opened", at: at, children: [node]),
                anchor: Anchor(id: "opened", block: node.id, isSection: true), isPush: false, anchors: anchors
            ))
        }

        /// A push, a force push, or a change of the item's state, shown as `block`. Pushes with
        /// nothing said between them are one, by the last.
        mutating func event(_ title: String, sha: String? = nil, symbol: String, isPush: Bool, at: Date, block: String) {
            hasPush = hasPush || isPush
            if isPush, let last = sections.last, last.isPush, last.node.children.isEmpty {
                sections[sections.count - 1].node.kind = .section(symbol: symbol)
                sections[sections.count - 1].node.title = title
                sections[sections.count - 1].node.sha = sha
                sections[sections.count - 1].node.at = at
                return
            }
            let id = "section-\(block)"
            sections.append(Section(
                node: Node(id: id, kind: .section(symbol: symbol), title: title, sha: sha, at: at),
                anchor: Anchor(id: id, block: block, isSection: true), isPush: isPush
            ))
        }

        mutating func card(_ entry: TimelineEntry, isNew: Bool, isNewReply: (ReviewReply) -> Bool) {
            let verdict: Node.Verdict? = switch entry.kind {
            case .approved: .approved
            case .changesRequested: .changesRequested
            default: nil
            }
            let who = entry.actor ?? "ghost"
            let text = OutlineText.opening(html: entry.bodyHTML ?? "", text: entry.bodyText ?? "")
            let newAt = isNew ? entry.at : nil
            let threads = entry.reviewComments.map { comment in
                let replies = (comment.replies ?? []).filter(isNewReply).map(\.at)
                return Node(
                    id: comment.id, kind: .thread(isResolved: comment.isResolved == true),
                    title: Self.place(comment), tooltip: comment.line.map { "\(comment.path):\($0)" } ?? comment.path,
                    at: entry.at, isOutdated: comment.outdated, newAt: ([newAt].compactMap(\.self) + replies).max()
                )
            }
            guard !sections.isEmpty else { return }
            let section = sections.count - 1

            // A review with nothing but one inline comment is that comment. The card is what it
            // leads to, which says whose it is.
            if text == nil, verdict == nil, threads.count == 1 {
                add(threads[0], by: entry.actor, to: &sections[section].node.children)
                sections[section].anchors.append(Anchor(id: threads[0].id, block: entry.id))
                return
            }
            sections[section].node.children.append(Node(
                id: entry.id, kind: .entry(login: entry.actor, verdict: verdict), title: text ?? who, tooltip: text,
                at: entry.at, newAt: newAt, children: threads
            ))
            sections[section].anchors.append(Anchor(id: entry.id, block: entry.id))
            sections[section].anchors += threads.map { Anchor(id: $0.id, block: entry.id, comment: $0.id) }
        }

        /// A review that is one inline comment. Several one after another by the same person
        /// (GitHub makes one of each comment not begun as a review) are one review of them all,
        /// which has no place of its own on the page: its first comment's is its.
        private func add(_ thread: Node, by login: String?, to nodes: inout [Node]) {
            guard let last = nodes.last else { return nodes.append(alone(thread, by: login)) }
            switch last.kind {
            case let .reviews(lastLogin) where sameLogin(lastLogin, login):
                nodes[nodes.count - 1].children.append(thread)
            case let .lone(lastLogin, isResolved) where sameLogin(lastLogin, login):
                var first = last
                first.kind = .thread(isResolved: isResolved)
                nodes[nodes.count - 1] = Node(
                    id: "reviews-\(last.id)", kind: .reviews(login: login), title: login ?? "ghost", at: last.at, children: [first, thread]
                )
            default:
                nodes.append(alone(thread, by: login))
            }
        }

        private func alone(_ thread: Node, by login: String?) -> Node {
            var node = thread
            if case let .thread(isResolved) = thread.kind { node.kind = .lone(login: login, isResolved: isResolved) }
            return node
        }

        private static func place(_ comment: ReviewComment) -> String {
            let name = comment.path.split(separator: "/").last.map(String.init) ?? comment.path
            return comment.line.map { "\(name):\($0)" } ?? name
        }

        /// The tree, and where its nodes are, in the page's order. Without a push (an issue has
        /// none) there is one stretch, whose level would say nothing.
        func build() -> (outline: ConversationOutline, anchors: [Anchor]) {
            var outline = ConversationOutline()
            var anchors: [Anchor] = []
            for (index, section) in sections.enumerated() {
                if hasPush {
                    outline.nodes.append(section.node)
                    anchors.append(section.anchor)
                } else {
                    if index > 0 {
                        var node = section.node
                        node.children = []
                        outline.nodes.append(node)
                        anchors.append(section.anchor)
                    }
                    outline.nodes += section.node.children
                }
                anchors += section.anchors
            }
            let newAt = Self.newDates(in: outline.nodes)
            for index in anchors.indices { anchors[index].newAt = newAt[anchors[index].id] }
            return (outline, anchors)
        }

        private static func newDates(in nodes: [Node]) -> [String: Date] {
            nodes.reduce(into: [:]) { dates, node in
                dates[node.id] = node.newAt
                dates.merge(newDates(in: node.children)) { first, _ in first }
            }
        }
    }
}

/// What the outline takes from GitHub's HTML.
enum OutlineText {
    /// More than a row holds.
    private static let limit = 160

    /// How a comment begins, past what it quotes first; nil without text. A comment that is only a
    /// quote begins with that.
    static func opening(html: String, text: String) -> String? {
        let own = pastQuotes(html[...])
        let opening = own.startIndex == html.startIndex ? nil : plain(own)
        let line = opening ?? joined(text.prefix(limit * 2))
        return line.isEmpty ? nil : String(line.prefix(limit))
    }

    private static func pastQuotes(_ html: Substring) -> Substring {
        var rest = html.drop(while: \.isWhitespace)
        var start = html
        while rest.hasPrefix("<blockquote") {
            var depth = 0
            var end: Substring.Index?
            var search = rest
            while let tag = search.range(of: #"</?blockquote"#, options: .regularExpression) {
                depth += search[tag].hasPrefix("</") ? -1 : 1
                search = search[tag.upperBound...]
                if depth == 0 {
                    end = search.firstIndex(of: ">").map(search.index(after:))
                    break
                }
            }
            guard let end else { break }
            rest = rest[end...].drop(while: \.isWhitespace)
            start = rest
        }
        return start
    }

    /// The first of the text in some HTML; nil if there is none.
    static func plain(_ html: Substring) -> String? {
        var text = ""
        var isTag = false
        for character in html {
            switch character {
            case "<": isTag = true
            case ">" where isTag: isTag = false
            case _ where !isTag: text.append(character)
            default: break
            }
            if text.count > limit * 2 { break }
        }
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        let line = joined(text[...])
        return line.isEmpty ? nil : line
    }

    private static func joined(_ text: Substring) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The headings a text is divided by: of its highest level with more than one, and those above
    /// it. `index` counts every heading.
    static func headings(of html: String) -> [(index: Int, title: String)] {
        guard let pattern = try? NSRegularExpression(pattern: "<h([1-6])[^>]*>(.*?)</h\\1>", options: .dotMatchesLineSeparators) else { return [] }
        let all = pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)).enumerated().compactMap { index, match -> (index: Int, level: Int, title: String)? in
            guard let level = Range(match.range(at: 1), in: html).flatMap({ Int(html[$0]) }),
                  let title = Range(match.range(at: 2), in: html).flatMap({ plain(html[$0]) }) else { return nil }
            return (index, level, title)
        }
        guard let level = (1 ... 6).first(where: { level in all.count { $0.level == level } > 1 }) else { return [] }
        return all.filter { $0.level <= level }.map { ($0.index, $0.title) }
    }
}
