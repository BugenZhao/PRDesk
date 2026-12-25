import Foundation

/// What the timeline shows about people beside their logins.
@MainActor
protocol TimelinePeople {
    var viewer: String? { get }
    func badges(for login: String) -> [Badge]
    func contribution(for login: String?) -> Contribution?
}

extension AppModel: TimelinePeople {}

/// Where a conversation is scrolled to when its item is selected.
enum ConversationStart {
    /// The first entry that is new since the item was last open, or else where it was left.
    case firstNew
    /// Where it was left; its top the first time.
    case lastPlace
    /// Its top, whatever is new and wherever it was left.
    case top
}

/// The conversation as the timeline page shows it: the description, comment and review cards,
/// and one-line events, as HTML blocks keyed by id (see `detail.js`).
@MainActor
struct TimelineDocument {
    /// JSON for `PRDesk.renderTimeline`.
    let payload: String
    let cardCount: Int
    /// The conversation as a tree, whose nodes the page finds by the payload's `outline`.
    let outline: ConversationOutline
    /// Where the place asked for (`linked`) is, if it is here.
    let linkedPlace: Place?

    /// A block of the page, and a comment or reply in it.
    struct Place: Equatable, Sendable {
        var block: String
        var part: String?
    }

    /// The newest this many cards start expanded; older ones show a one-line preview.
    private static let expandedTail = 5
    private static let descriptionID = "description"

    init(
        item: Item, detail: ItemDetail, previousSeenAt: Date?, start: ConversationStart = .firstNew,
        showAutomated: Bool, linked: ItemLink.Place? = nil, people: some TimelinePeople
    ) {
        // A pushed commit's line names it by its short sha, which the Changes tab's list has too.
        let commits = Dictionary((detail.commits ?? []).map { ($0.shortOid, $0) }) { first, _ in first }
        let builder = Builder(people: people, previousSeenAt: previousSeenAt, commits: commits)
        // On a staging PR the parity agent is who the viewer is talking to.
        func shows(_ actor: String?, automated: Bool) -> Bool {
            showAutomated || !automated || item.isParityStaging && Parity.isBot(actor)
        }
        // What a link leads to shows, automated or not.
        let groups = Self.group(detail.entries.filter { shows($0.actor, automated: $0.isHiddenAutomation) || $0.contains(linked) }.map { entry in
            var entry = entry
            for index in entry.reviewComments.indices {
                entry.reviewComments[index].replies?.removeAll { !shows($0.actor, automated: $0.isAutomated) && !$0.isAt(linked) }
            }
            return entry
        })
        let cards = groups.compactMap { if case let .card(entry) = $0 { entry } else { nil } }
        // Cards without a body (most approvals) have nothing to expand, so don't use up the tail.
        let expandedIDs = Set(cards.filter(\.hasBody).map(\.id).suffix(Self.expandedTail))

        var blocks: [Block] = []
        if !detail.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.author != nil {
            blocks.append(builder.card(
                id: Self.descriptionID, subjectID: detail.id, login: item.author, verb: "opened", verbClass: "c-secondary",
                at: item.createdAt, url: item.url,
                bodyHTML: detail.bodyHTML.isEmpty ? "<p><em>No description.</em></p>" : detail.bodyHTML,
                bodyText: detail.bodyText, reviewComments: [], reactions: detail.reactions, isNew: false, expanded: true
            ))
        }
        var outline = ConversationOutline.Builder()
        outline.description(login: item.author, at: item.createdAt, bodyHTML: detail.bodyHTML, bodyText: detail.bodyText)
        var firstNew: String?
        var wasNew = false
        for (index, group) in groups.enumerated() {
            let newAt = group.entries.compactMap(builder.newAt).max()
            let isNew = newAt != nil
            // What is new says whose it is, whatever is above it.
            let follows = index > 0 && group.isRow && groups[index - 1].isRow && isNew == wasNew
                && sameLogin(groups[index - 1].entries[0].actor, group.entries[0].actor)
            wasNew = isNew
            if isNew, firstNew == nil { firstNew = group.id }
            switch group {
            case let .card(entry):
                outline.card(entry, isNew: builder.isNew(entry), isNewReply: builder.isNew)
                blocks.append(builder.card(
                    id: entry.id, subjectID: entry.id, login: entry.actor, verb: entry.verb, verbClass: entry.verbClass,
                    at: entry.at, url: entry.url, bodyHTML: entry.bodyHTML ?? "", bodyText: entry.bodyText ?? "",
                    reviewComments: entry.reviewComments, reactions: entry.reactions, isNew: isNew,
                    expanded: isNew || expandedIDs.contains(entry.id), fixed: !entry.hasBody
                ))
            case let .event(entry):
                // Merging closes it too, which GitHub lists right after.
                let isMergesClose = entry.kind == .closed && index > 0 && groups[index - 1].entries.last?.kind == .merged
                if let title = entry.outlineTitle, !isMergesClose {
                    outline.event(title, sha: entry.kind == .forcePush ? entry.detail : nil, symbol: entry.symbol, isPush: entry.kind == .forcePush, at: entry.at, block: entry.id)
                }
                blocks.append(builder.event(entry, follows: follows, isNew: isNew))
            case let .commits(entries):
                let push = Push(entries)
                outline.event(push.verb, sha: push.sha, symbol: push.symbol, isPush: true, at: push.at, block: group.id)
                blocks.append(builder.push(push, id: group.id, follows: follows, isNew: isNew))
            case let .reviewRequests(entries):
                blocks.append(builder.reviewRequests(entries, id: group.id, follows: follows, isNew: isNew))
            case let .labels(entries):
                blocks.append(builder.labels(entries, follows: follows, isNew: isNew))
            case let .commands(entries):
                blocks.append(builder.commands(entries, follows: follows, isNew: isNew))
            }
            blocks[blocks.count - 1].newAt = newAt
        }

        cardCount = cards.count
        linkedPlace = if linked == .description {
            blocks.first?.id == Self.descriptionID ? Place(block: Self.descriptionID) : nil
        } else {
            groups.lazy.compactMap { group in
                group.entries.first { $0.contains(linked) }.map { Place(block: group.id, part: $0.part(at: linked)) }
            }.first
        }
        let anchors: [ConversationOutline.Anchor]
        (self.outline, anchors) = outline.build()
        let document = Document(
            key: item.id, url: item.url, blocks: blocks,
            outline: anchors, firstNew: start == .firstNew ? firstNew : nil, fromTop: start == .top
        )
        payload = (try? String(decoding: JSONEncoder().encode(document), as: UTF8.self)) ?? "{}"
    }

    private struct Document: Encodable {
        var key: String
        /// The item's own link, which tells links to it from links elsewhere.
        var url: String
        var blocks: [Block]
        /// What the tree beside the page lists, in the page's order.
        var outline: [ConversationOutline.Anchor]
        /// The entry to scroll to.
        var firstNew: String?
        /// Not back where the item was left, either.
        var fromTop: Bool
    }

    /// A card (`head`, `preview`, lazily built `body`, `foot` of reactions) or a one-line row
    /// (`html`). A `fixed` card has no body to expand or collapse.
    struct Block: Encodable {
        var id: String
        var type: String
        var cls: String
        var head: String?
        var preview: String?
        var body: String?
        var foot: String?
        var expanded: Bool?
        var fixed: Bool?
        var html: String?
        /// When the newest of it was said, if that is since the item was last open: the page drops its
        /// marks once it is read.
        var newAt: Date?

        func with(id: String) -> Block {
            var block = self
            block.id = id
            return block
        }
    }

    // MARK: Grouping

    private enum Group {
        case card(TimelineEntry)
        case event(TimelineEntry)
        /// Commits pushed together, and the force push that brought them (`Push`).
        case commits([TimelineEntry])
        case reviewRequests([TimelineEntry])
        /// Labels added and removed in one go.
        case labels([TimelineEntry])
        /// One command said again and again ("/ci retry" four times) is one line.
        case commands([TimelineEntry])

        var id: String {
            switch self {
            case let .card(entry), let .event(entry): entry.id
            case let .commits(entries): "commits-\(entries[0].id)"
            case let .reviewRequests(entries): "requests-\(entries[0].id)"
            case let .labels(entries), let .commands(entries): entries[0].id
            }
        }

        var entries: [TimelineEntry] {
            switch self {
            case let .card(entry), let .event(entry): [entry]
            case let .commits(entries), let .reviewRequests(entries), let .labels(entries), let .commands(entries): entries
            }
        }

        var isRow: Bool {
            if case .card = self { false } else { true }
        }
    }

    /// Commits pushed together. GitHub lists a force push after the commits it brought, as an event
    /// of its own to the head that the last of them is: the two are one.
    private struct Push {
        var commits: [TimelineEntry]
        var isForced: Bool
        var at: Date

        init(_ entries: [TimelineEntry]) {
            commits = entries.filter { $0.kind == .commit }
            isForced = commits.count < entries.count
            at = entries[entries.count - 1].at
        }

        var verb: String { isForced ? "force-pushed" : "pushed" }
        var symbol: String { isForced ? "arrow.triangle.2.circlepath" : "arrow.up.circle" }
        var sha: String { commits[commits.count - 1].commitSha }
    }

    /// Labels changed further apart than this are lines of their own, each with its time.
    private static let labelsApart: TimeInterval = 60 * 60

    /// Groups consecutive commits (with the force push to them), consecutive review requests, consecutive changes of labels, and
    /// consecutive alike commands, by the same person.
    private static func group(_ entries: [TimelineEntry]) -> [Group] {
        var groups: [Group] = []
        for entry in entries {
            if entry.kind == .commit {
                if case var .commits(group) = groups.last, sameLogin(group[0].actor, entry.actor), group.last?.kind == .commit {
                    group.append(entry)
                    groups[groups.count - 1] = .commits(group)
                } else {
                    groups.append(.commits([entry]))
                }
            } else if entry.kind == .forcePush, case var .commits(group) = groups.last, sameLogin(group[0].actor, entry.actor),
                      let last = group.last, last.kind == .commit, last.commitSha == entry.detail
            {
                group.append(entry)
                groups[groups.count - 1] = .commits(group)
            } else if entry.kind == .reviewRequested {
                if case var .reviewRequests(group) = groups.last, sameLogin(group[0].actor, entry.actor) {
                    group.append(entry)
                    groups[groups.count - 1] = .reviewRequests(group)
                } else {
                    groups.append(.reviewRequests([entry]))
                }
            } else if entry.kind == .labeled || entry.kind == .unlabeled {
                if case var .labels(group) = groups.last, sameLogin(group[0].actor, entry.actor),
                   entry.at.timeIntervalSince(group[group.count - 1].at) < labelsApart
                {
                    group.append(entry)
                    groups[groups.count - 1] = .labels(group)
                } else {
                    groups.append(.labels([entry]))
                }
            } else if let command = entry.command {
                if case var .commands(group) = groups.last, sameLogin(group[0].actor, entry.actor), group[0].command == command {
                    group.append(entry)
                    groups[groups.count - 1] = .commands(group)
                } else {
                    groups.append(.commands([entry]))
                }
            } else if entry.isCard {
                groups.append(.card(entry))
            } else {
                groups.append(.event(entry))
            }
        }
        return groups
    }

    // MARK: HTML

    @MainActor
    private struct Builder<People: TimelinePeople> {
        let people: People
        let previousSeenAt: Date?
        /// The PR's commits by short sha, for each pushed commit's whole message.
        let commits: [String: PRCommit]

        func isNew(_ entry: TimelineEntry) -> Bool {
            guard let previousSeenAt else { return false }
            return entry.at > previousSeenAt && !sameLogin(entry.actor, people.viewer)
        }

        func isNew(_ reply: ReviewReply) -> Bool {
            guard let previousSeenAt else { return false }
            return reply.at > previousSeenAt && !sameLogin(reply.actor, people.viewer)
        }

        /// When the newest of an entry and its replies was said; nil with nothing new.
        func newAt(_ entry: TimelineEntry) -> Date? {
            let replies = entry.reviewComments.flatMap { $0.replies ?? [] }.filter(isNew).map(\.at)
            return ((isNew(entry) ? [entry.at] : []) + replies).max()
        }

        func card(
            id: String, subjectID: String, login: String?, verb: String, verbClass: String, at: Date, url: String?,
            bodyHTML: String, bodyText: String, reviewComments: [ReviewComment], reactions: [Reaction],
            isNew: Bool, expanded: Bool, fixed: Bool = false
        ) -> Block {
            var head = avatar(login) + person(login)
            head += #"<span class="verb \#(verbClass)">\#(verb.htmlEscaped)</span>"#
            head += age(at, cls: "c-secondary")
            if isNew { head += #"<span class="chip accent">New</span>"# }
            head += #"<span class="spacer"></span>"#
            head += reactButton(subjectID) + openLink(url)
            // Kept in place (hidden) on fixed cards, so the buttons line up with other cards'.
            head += symbol("chevron.right", cls: "chev")

            let foot = footBar(reactions, subjectID: subjectID, url: url)
            if fixed {
                return Block(
                    id: id, type: "card", cls: isNew ? "new" : "", head: head, preview: "", body: "", foot: foot,
                    expanded: true, fixed: true
                )
            }

            var body = ""
            if !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reviewComments.isEmpty {
                body += #"<div class="md">\#(bodyHTML)</div>"#
            }
            for comment in reviewComments {
                body += reviewComment(comment)
            }

            let preview = bodyText.split(whereSeparator: \.isNewline).first.map(String.init)
                ?? reviewComments.first.map { "\($0.path): …" }
            return Block(
                id: id, type: "card", cls: isNew ? "new" : "", head: head, preview: preview ?? "",
                body: body, foot: foot, expanded: expanded
            )
        }

        private func reviewComment(_ comment: ReviewComment) -> String {
            let location = comment.line.map { "\(comment.path):\($0)" } ?? comment.path
            var html = #"<div class="rc" data-id="\#(comment.id.htmlEscaped)"><div class="rc-head">\#(symbol("doc.text"))"#
            html += #"<span class="rc-path" title="\#(location.htmlEscaped)"><bdi>\#(location.htmlEscaped)</bdi></span>"#
            if comment.isResolved == true { html += #"<span class="chip">Resolved</span>"# }
            if comment.outdated { html += #"<span class="chip">Outdated</span>"# }
            html += #"<span class="spacer"></span>"# + reactButton(comment.id) + openLink(comment.url) + "</div>"
            // The last few lines of the hunk, for where the comment sits.
            html += #"<div class="rc-hunk">"#
            for line in comment.diffHunk.split(separator: "\n", omittingEmptySubsequences: false).suffix(4) {
                let cls = line.hasPrefix("+") ? "a" : line.hasPrefix("-") ? "d" : ""
                html += #"<div class="\#(cls)">\#(String(line).htmlEscaped)</div>"#
            }
            html += #"</div><div class="md">\#(comment.bodyHTML)</div>"#
            html += footBar(comment.reactions, subjectID: comment.id, url: comment.url)
            for reply in comment.replies ?? [] {
                html += self.reply(reply)
            }
            return html + "</div>"
        }

        private func reply(_ reply: ReviewReply) -> String {
            var html = #"<div class="rc-reply\#(isNew(reply) ? " new" : "")" data-id="\#(reply.id.htmlEscaped)"><div class="rc-reply-head">"#
            html += avatar(reply.actor, small: true) + person(reply.actor) + age(reply.at, cls: "c-secondary")
            if isNew(reply) { html += #"<span class="chip accent">New</span>"# }
            html += #"<span class="spacer"></span>"# + reactButton(reply.id) + openLink(reply.url) + "</div>"
            html += #"<div class="md">\#(reply.bodyHTML)</div>"#
            return html + footBar(reply.reactions, subjectID: reply.id, url: reply.url) + "</div>"
        }

        /// How a row begins: what was done, and who did it, unless the row above says so already
        /// (`follows`): then what they did is below the name.
        private func lead(_ name: String, cls: String = "c-secondary", actor: String?, follows: Bool) -> String {
            symbol(name, cls: cls) + (follows ? "" : avatar(actor, small: true) + person(actor))
        }

        private func row(id: String, cls: String = "row", html: String, follows: Bool, isNew: Bool) -> Block {
            Block(id: id, type: "row", cls: cls + (follows ? " follows" : "") + (isNew ? " new-bar" : ""), html: html)
        }

        func event(_ entry: TimelineEntry, follows: Bool, isNew: Bool) -> Block {
            var html = lead(entry.symbol, cls: entry.verbClass, actor: entry.actor, follows: follows)
            switch entry.kind {
            case .crossReferenced:
                let title = (entry.detail ?? "").htmlEscaped
                let link = entry.url.map { #"<a href="\#($0.htmlEscaped)">\#(title)</a>"# } ?? title
                html += #"<span class="text">mentioned this in \#(link)</span>"#
            case .forcePush:
                let sha = entry.detail.map { #" to <span class="sha">\#($0.htmlEscaped)</span>"# } ?? ""
                html += #"<span class="text">force-pushed\#(sha)</span>"#
            case .assigned:
                html += #"<span class="text">assigned</span>"# + named(entry.detail)
            default:
                html += #"<span class="text">\#(entry.eventText.htmlEscaped)</span>"#
            }
            html += age(entry.at, cls: "age")
            return row(id: entry.id, html: html, follows: follows, isNew: isNew)
        }

        /// "added a b and removed c", in the order it was done; on as many lines as it takes.
        func labels(_ entries: [TimelineEntry], follows: Bool, isNew: Bool) -> Block {
            let first = entries[0]
            var html = lead(first.symbol, cls: first.verbClass, actor: first.actor, follows: follows)
            var kind: TimelineEntry.Kind?
            for entry in entries {
                if entry.kind != kind {
                    html += #"<span class="text">\#(kind == nil ? "" : "and ")\#(entry.kind == .labeled ? "added" : "removed")</span>"#
                    kind = entry.kind
                }
                html += labelChip(name: entry.detail ?? "", hex: entry.color ?? "")
            }
            html += age(entries[entries.count - 1].at, cls: "age")
            return row(id: first.id, cls: "row wraps", html: html, follows: follows, isNew: isNew)
        }

        /// "ran CI", "retried CI 4 times"; the commands as written on hover.
        func commands(_ entries: [TimelineEntry], follows: Bool, isNew: Bool) -> Block {
            let first = entries[0]
            let command = first.command
            let times = entries.count > 1 ? " \(entries.count) times" : ""
            var seen = Set<String>()
            let written = entries.compactMap { $0.bodyText?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { seen.insert($0).inserted }.joined(separator: "\n")
            var html = lead(command?.symbol ?? "circle", actor: first.actor, follows: follows)
            html += #"<span class="text" title="\#(written.htmlEscaped)">\#(((command?.phrase ?? "commented") + times).htmlEscaped)</span>"#
            html += age(entries[entries.count - 1].at, cls: "age")
            return row(id: first.id, html: html, follows: follows, isNew: isNew)
        }

        /// "pushed 1a2b3c4 Its title", or "pushed 3 commits" with a line for each below.
        func push(_ push: Push, id: String, follows: Bool, isNew: Bool) -> Block {
            let count = push.commits.count
            var html = lead(push.symbol, actor: push.commits[0].actor, follows: follows)
            if count == 1 {
                let (title, line, coAuthors) = commit(push.commits[0])
                html += #"<span class="text" title="\#(title)">\#(push.verb) \#(line)</span>"# + coAuthors + age(push.at, cls: "age")
                return row(id: id, html: html, follows: follows, isNew: isNew)
            }
            html += #"<span class="text">\#(push.verb) \#(count) commits</span>"# + age(push.at, cls: "age")
            html = #"<div class="row\#(follows ? " follows" : "")">\#(html)</div>"#
            for entry in push.commits.suffix(6) {
                let (title, line, coAuthors) = commit(entry)
                html += #"<div class="commit"><span class="text" title="\#(title)">\#(line)</span>\#(coAuthors)</div>"#
            }
            if count > 6 {
                html += #"<div class="more">and \#(count - 6) earlier</div>"#
            }
            return Block(id: id, type: "row", cls: isNew ? "commits new-bar" : "commits", html: html)
        }

        /// A commit's sha and title, for the tooltip its whole message, and who it was made with.
        private func commit(_ entry: TimelineEntry) -> (title: String, line: String, coAuthors: String) {
            let sha = entry.commitSha
            let known = commits[sha]
            let message = known?.messageTitle ?? (entry.detail ?? "").dropFirst(sha.count).trimmingCharacters(in: .whitespaces)
            return (
                "\(sha) \(known?.tooltipMessage() ?? message)".htmlEscaped,
                #"<span class="sha">\#(sha.htmlEscaped)</span> \#(message.htmlEscaped)"#,
                known.map(coAuthors) ?? ""
            )
        }

        /// As `CoAuthorStack`.
        private func coAuthors(_ commit: PRCommit) -> String {
            guard let people = commit.coAuthors, !people.isEmpty else { return "" }
            let (logins, more) = people.line
            var html = #"<span class="coauthors" title="\#(people.names.htmlEscaped)">"#
            html += logins.map { avatar($0, small: true) }.joined()
            if more > 0 { html += #"<span class="count">+\#(more)</span>"# }
            return html + "</span>"
        }

        /// "requested review from a b c and 5 others", every name in the tooltip; on as many lines as
        /// it takes.
        func reviewRequests(_ entries: [TimelineEntry], id: String, follows: Bool, isNew: Bool) -> Block {
            let names = entries.map(\.detail)
            let shown = names.count > 4 ? 3 : names.count
            var html = lead(entries[0].symbol, actor: entries[0].actor, follows: follows)
            html += #"<span class="text">requested review from</span>"#
            html += names.prefix(shown).map(named).joined()
            if names.count > shown {
                let all = names.map { ($0 ?? "someone").replacing("team:", with: "") }.joined(separator: ", ")
                html += #"<span class="text" title="\#(all.htmlEscaped)">and \#(names.count - shown) others</span>"#
            }
            html += age(entries[entries.count - 1].at, cls: "age")
            return row(id: id, cls: "row wraps", html: html, follows: follows, isNew: isNew)
        }

        /// Someone an event names: lighter than its actor, whose badges are enough for a line, with
        /// theirs in the tooltip. A team is its name alone.
        private func named(_ login: String?) -> String {
            guard let login, !login.hasPrefix("team:") else {
                return #"<span class="text">\#((login?.dropFirst(5)).map(String.init)?.htmlEscaped ?? "someone")</span>"#
            }
            let escaped = login.htmlEscaped
            let facts = personFacts(contribution: people.contribution(for: login), badges: people.badges(for: login))
            let title = facts.isEmpty ? "" : #" title="\#(facts.joined(separator: "\n").htmlEscaped)""#
            return #"<span class="named"\#(title)>\#(avatar(login, small: true))<span data-login="\#(escaped)">\#(escaped)</span></span>"#
        }

        // MARK: Parts

        /// Opens the menu of reactions to add or take back on `subjectID`. In a head (`head-act`)
        /// where a pointer can hover; at the foot (`foot-act`) where a finger reads to the end first.
        private func reactButton(_ subjectID: String, place: String = "head-act") -> String {
            #"<button class="icon-link react-add \#(place)" data-subject="\#(subjectID.htmlEscaped)" title="Add Reaction">\#(symbol("face.smiling"))</button>"#
        }

        /// Opens the comment on GitHub, in a head where a pointer can hover. Under a finger, one tap
        /// beside the head's fold left the app: there it is in the foot's menu (`more-link`).
        private func openLink(_ url: String?) -> String {
            guard let url else { return "" }
            return #"<a class="icon-link head-act" href="\#(url.htmlEscaped)" title="Open on GitHub">\#(symbol("arrow.up.right"))</a>"#
        }

        /// The reactions so far, each a button that adds or takes back the viewer's own, and, for a
        /// finger (`foot-act`, the stylesheet shows them on iOS alone), the button to add one and a
        /// menu with the link. On the Mac a bar with no reactions isn't shown (`empty`).
        private func footBar(_ reactions: [Reaction], subjectID: String, url: String?) -> String {
            var html = #"<div class="reactions\#(reactions.isEmpty ? " empty" : "")">"#
            html += reactionChips(reactions, subjectID: subjectID)
            html += reactButton(subjectID, place: "foot-act")
            if let url {
                html += #"<span class="spacer foot-act"></span>"#
                html += #"<button class="icon-link more-link foot-act" data-url="\#(url.htmlEscaped)" title="More">\#(symbol("ellipsis"))</button>"#
            }
            return html + "</div>"
        }

        private func reactionChips(_ reactions: [Reaction], subjectID: String) -> String {
            var html = ""
            for reaction in reactions {
                let cls = reaction.viewerHasReacted ? "reaction mine" : "reaction"
                let title = "\(Self.names(reaction.logins, count: reaction.count)) reacted with \(reaction.content.name)"
                html += #"<button class="\#(cls)" data-subject="\#(subjectID.htmlEscaped)" data-content="\#(reaction.content.rawValue)" title="\#(title.htmlEscaped)">"#
                html += #"<span class="emoji">\#(reaction.content.emoji)</span><span class="count">\#(reaction.count)</span></button>"#
            }
            return html
        }

        /// "a, b and 3 others", from the first few of `count` people.
        private static func names(_ logins: [String], count: Int) -> String {
            let shown = Array(logins.prefix(count))
            guard !shown.isEmpty else { return count == 1 ? "1 person" : "\(count) people" }
            let others = count - shown.count
            if others > 0 { return shown.joined(separator: ", ") + " and \(others) other\(others == 1 ? "" : "s")" }
            if shown.count == 1 { return shown[0] }
            return shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }

        private func avatar(_ login: String?, small: Bool = false) -> String {
            let cls = small ? "avatar small" : "avatar"
            guard let login else { return #"<span class="\#(cls)"></span>"# }
            return #"<img class="\#(cls)" src="\#(AvatarSchemeHandler.url(for: login).htmlEscaped)" data-login="\#(login.htmlEscaped)" alt="">"#
        }

        /// The login with affiliation badges, as `LoginText` and `BadgeIcons`.
        private func person(_ login: String?) -> String {
            guard let login else { return #"<span class="person"><span class="login">ghost</span></span>"# }
            let escaped = login.htmlEscaped
            let badges = people.badges(for: login)
            let contribution = people.contribution(for: login)
            // A first-timer nothing vouches for is set in italics, as in the list.
            let unvouched = contribution.map { $0.isUnvouched(badges: badges) } ?? false
            let cls = unvouched ? "login unvouched" : "login"
            let facts = personFacts(contribution: contribution, badges: badges)
            let title = facts.isEmpty ? "" : #" title="\#(facts.joined(separator: "\n").htmlEscaped)""#
            var html = #"<span class="person"><span class="\#(cls)"\#(title) data-login="\#(escaped)">\#(escaped)</span>"#
            // An org badge already says the author is established.
            if let contribution, contribution.isRegular, badges.isEmpty {
                html += symbol("checkmark.seal", cls: "c-green", title: contribution.summary)
            }
            for badge in badges {
                let title = "\(badge.name) — \(badge.source)".htmlEscaped
                html += #"<img class="badge" src="\#(AvatarSchemeHandler.url(for: badge).htmlEscaped)" title="\#(title)" alt="\#(badge.org.shortLabel.htmlEscaped)">"#
            }
            return html + "</span>"
        }

        private func age(_ date: Date, cls: String) -> String {
            let full = date.formatted(date: .abbreviated, time: .shortened)
            let milliseconds = Int64(date.timeIntervalSince1970 * 1000)
            return #"<span class="\#(cls)" data-at="\#(milliseconds)" title="\#(full.htmlEscaped)">\#(date.compactAge()) ago</span>"#
        }

        private func labelChip(name: String, hex: String) -> String {
            let valid = hex.count == 6 && hex.allSatisfy(\.isHexDigit)
            let style = valid ? #" style="background: #\#(hex)38; border-color: #\#(hex)99""# : ""
            return #"<span class="label-chip"\#(style)>\#(name.htmlEscaped)</span>"#
        }

        private func symbol(_ name: String, cls: String = "", title: String? = nil) -> String {
            let classes = ["sym", WebSymbols.className(name), cls].filter { !$0.isEmpty }.joined(separator: " ")
            let title = title.map { #" title="\#($0.htmlEscaped)""# } ?? ""
            return #"<i class="\#(classes)"\#(title)></i>"#
        }
    }
}

private extension TimelineEntry {
    /// The short sha a pushed commit's line begins with.
    var commitSha: String { String((detail ?? "").prefix { $0 != " " }) }

    var verb: String {
        switch kind {
        case .comment: "commented"
        case .approved: "approved"
        case .changesRequested: "requested changes"
        default: "reviewed"
        }
    }

    var verbClass: String {
        switch kind {
        case .approved, .reopened: "c-green"
        case .changesRequested, .closed: "c-red"
        case .merged: "c-purple"
        default: "c-secondary"
        }
    }

    var symbol: String {
        switch kind {
        case .forcePush: "arrow.triangle.2.circlepath"
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark.circle"
        case .reopened: "arrow.uturn.left.circle"
        case .readyForReview: "eye"
        case .convertToDraft: "pencil.circle"
        case .reviewRequested: "person.badge.plus"
        case .reviewDismissed: "xmark.seal"
        case .labeled, .unlabeled: "tag"
        case .crossReferenced: "link"
        case .assigned: "person.crop.circle.badge.checkmark"
        case .renamed: "pencil"
        case .addedToStack, .removedFromStack: "square.stack.3d.up"
        case .reviewed, .approved, .changesRequested: "eye.circle"
        case .comment, .commit: "circle"
        }
    }

    /// What the outline calls what came after it; nil for what it leaves out.
    var outlineTitle: String? {
        switch kind {
        case .forcePush: "force-pushed"
        case .merged: "merged"
        case .closed: "closed"
        case .reopened: "reopened"
        default: nil
        }
    }

    var eventText: String {
        switch kind {
        case .merged: "merged this"
        case .closed: "closed this"
        case .reopened: "reopened this"
        case .readyForReview: "marked this ready for review"
        case .convertToDraft: "converted this to draft"
        case .reviewRequested: "requested review from \(detail ?? "someone")"
        case .reviewDismissed: "dismissed a review"
        case .assigned: "assigned \(detail ?? "someone")"
        case .renamed: "changed the title to “\(detail ?? "")”"
        case .addedToStack: "added this to stack \(detail ?? "")"
        case .removedFromStack: "removed this from stack \(detail ?? "")"
        case .reviewed: "reviewed"
        default: ""
        }
    }
}

private extension ToolCommand {
    var symbol: String {
        switch self {
        case .runCI: "play.circle"
        case .retryCI: "arrow.clockwise.circle"
        case .ask: "sparkles"
        case .slash: "terminal"
        }
    }
}
