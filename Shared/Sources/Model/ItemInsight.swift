import Foundation

/// Whose move it is on an open item.
enum Turn: String, Sendable {
    case me, them
}

/// The one review mark a PR shows, in the order they rank: what concerns the viewer is colored,
/// what only others think is gray. Reviews GitHub counts come first; a colleague's that it doesn't
/// (`ColleagueReview`) shows only where there is none of those, and a review the viewer handed to
/// someone (`AppModel.reviewers`) and not yet given only where there is no review at all.
enum ReviewMark: Int, Comparable, Sendable {
    case none
    /// Someone the viewer hands PRs to is asked to review, and hasn't yet.
    case awaited
    /// A colleague who can't push approved.
    case colleagueApproved
    /// A colleague who can't push asked for changes on someone else's PR.
    case colleagueRequestedChanges
    /// A colleague who can't push asked for changes on the viewer's own PR.
    case colleagueRequestedChangesOfMine
    /// Others approved; not (yet) enough to merge the viewer's own PR.
    case approvedByOthers
    /// The viewer approved, or their own PR has the approvals it needs.
    case approved
    /// Someone else requested changes on someone else's PR.
    case changesRequestedByOthers
    /// The viewer requested changes, or someone did on the viewer's own PR.
    case changesRequested

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init(item: Item, viewer: String?) {
        guard item.kind == .pullRequest else { self = .none; return }
        let mine = viewer.flatMap(item.review(by:))?.state
        let isMine = sameLogin(item.author, viewer)
        if mine == "CHANGES_REQUESTED" {
            self = .changesRequested
        } else if item.reviews.contains(where: { $0.state == "CHANGES_REQUESTED" }) {
            self = isMine ? .changesRequested : .changesRequestedByOthers
        } else if item.approvalCount > 0 {
            self = (isMine ? item.reviewDecision == "APPROVED" : mine == "APPROVED") ? .approved : .approvedByOthers
        } else {
            self = .none
        }
    }

    /// The mark of colleagues' reviews alone: a change request outweighs approvals.
    init(colleagueReviews: [ColleagueReview], isMine: Bool) {
        if colleagueReviews.contains(where: { !$0.approves }) {
            self = isMine ? .colleagueRequestedChangesOfMine : .colleagueRequestedChanges
        } else {
            self = colleagueReviews.isEmpty ? .none : .colleagueApproved
        }
    }
}

/// An approval or change request GitHub doesn't count, by someone who can't push to the
/// repository with Inferact's full badge (an Inferact engineer who isn't a committer). Thumbs in
/// the Review column, where no review that counts is (`ReviewMark`).
struct ColleagueReview: Hashable, Sendable {
    var login: String
    var approves: Bool
}

/// Someone turning to the viewer directly: what wakes a Shelf item (SPEC §3.1).
struct DirectAsk: Hashable, Sendable {
    var at: Date
    /// E.g. "mentioned you", "@x requested your review", "@x replied".
    var reason: String
}

/// Facts derived from an item, its local state and the viewer.
struct ItemInsight: Hashable, Sendable {
    var turn: Turn?
    var isUnread: Bool
    /// Latest activity by someone other than the viewer (bots excluded).
    var othersActivityAt: Date?
    /// Short description of the latest human event, e.g. "@njhill approved".
    var summary: String?
    var summaryAt: Date?
    /// The same without its subject ("pushed", "merged"), when the item's author did it: for
    /// where the event follows the author's name. Nil when someone else did.
    var summaryByAuthor: String?
    var isReviewRequestedFromMe: Bool
    /// The latest time someone turned to the viewer directly, as far as the recent events tell.
    var directAsk: DirectAsk?
    /// The viewer opened the item.
    var isMine: Bool
    /// The viewer's latest opinionated review approves the PR.
    var isApprovedByMe: Bool
    var reviewMark: ReviewMark
    /// Someone else's PR the parity agent adopted and promoted by pushing its fixes: the viewer's
    /// commits are on it, so Turn is the author's (SPEC §3.2), and a review request is no longer the
    /// point.
    var isCoAuthor: Bool
    /// On a PR the parity agent adopted and promoted, the viewer has yet to post the comment the
    /// agent drafted.
    var awaitsDraftedComment: Bool

    /// An upstream PR the parity agent adopted and promoted (`Parity.Adoption`).
    struct Adopted: Equatable, Sendable {
        /// From when the viewer's comments count as posting the drafted one (`Parity.Adoption.since`).
        var since: Date
        /// The promote pushed the viewer's commits onto it; otherwise it had nothing to push and
        /// left the PR for the viewer to approve (`Parity.Adoption.isHandedOver`).
        var isPushed: Bool
    }

    /// `adopted`: for an upstream PR the parity agent adopted and promoted, how. `isPromoted`: for a
    /// staging PR, whether its work is on an upstream PR by now.
    init(item: Item, state: ItemState?, viewer: String?, baseline: Date?, adopted: Adopted? = nil, isPromoted: Bool = false) {
        let isMe = { (login: String?) in sameLogin(login, viewer) }
        // On a staging PR the parity agent is the other side of the conversation, not noise.
        let people = item.events.filter { event in
            event.actor != nil && (!event.isAutomated || item.isParityStaging && Parity.isBot(event.actor))
        }
        // A command ("/ci run") is named in the summary, but isn't conversation: it makes nothing
        // unread and changes no Turn, the viewer's own included.
        let human = people.filter { $0.kind != .command }
        isMine = isMe(item.author)
        isApprovedByMe = viewer.flatMap(item.review(by:))?.state == "APPROVED"
        reviewMark = ReviewMark(item: item, viewer: viewer)

        let othersActivity = human.filter { event in
            guard !isMe(event.actor) else { return false }
            // A request to someone else is not news for the viewer.
            return event.kind != .reviewRequested || isMe(event.target)
        }
        othersActivityAt = othersActivity.map(\.at).max()

        // The baseline only stands in until the item is first seen, so marking an older item
        // unread (seenAt before the baseline) works. Reading its notification elsewhere sees it too.
        let seen = max(state?.seenAt ?? baseline ?? .distantPast, state?.notificationReadAt ?? .distantPast)
        // Or marked unread (`n`), until seen again.
        isUnread = (othersActivityAt ?? .distantPast) > seen || (state?.markedUnreadAt).map { $0 > seen } ?? false

        isReviewRequestedFromMe = viewer.map(item.isReviewRequested(from:)) ?? false
        // Opinionated reviews are known for the whole PR; other activity only from recent events.
        let myReview = viewer.flatMap(item.review(by:))
        let myLast = ([myReview?.submittedAt] + human.filter { isMe($0.actor) }.map(\.at)).compactMap(\.self).max()

        let talk: Set<Item.Event.Kind> = [.comment, .approved, .changesRequested, .reviewed]
        let myTalkLast = ([myReview?.submittedAt] + human.filter { isMe($0.actor) && talk.contains($0.kind) }.map(\.at))
            .compactMap(\.self).max()
        directAsk = Self.directAsk(item: item, human: human, myLast: myLast, myTalkLast: myTalkLast, isMe: isMe)

        // Merging also closes; on a merged PR the merge is the event worth naming.
        let latest = people.last { event in
            if event.kind == .reviewRequested { return isMe(event.target) }
            return !(item.state == .merged && event.kind == .closed)
        }
        // The agent's commits carry its `[bot]` login, its PRs the bare one.
        let isAuthor = { (login: String?) in sameLogin(login, item.author) || item.isParityStaging && Parity.isBot(login) }
        summary = latest.map { event in
            Self.describe(event, who: isMe(event.actor) ? "you" : isAuthor(event.actor) ? "author" : "@\(event.actor ?? "ghost")")
        }
        summaryAt = latest?.at
        summaryByAuthor = latest.flatMap { event in
            !isMe(event.actor) && isAuthor(event.actor) && event.kind != .mentioned ? Self.describe(event, who: nil) : nil
        }

        isCoAuthor = adopted?.isPushed == true
        awaitsDraftedComment = adopted.map(\.since).map { since in
            let talk: Set<Item.Event.Kind> = [.comment, .approved, .changesRequested, .reviewed]
            let posted = human.contains { isMe($0.actor) && talk.contains($0.kind) && $0.at > since }
                || (myReview?.submittedAt).map { $0 > since } == true
                // The events no longer reach back that far: whatever was posted then is out of sight.
                || item.events.count >= ItemQuery.eventLimit && (item.events.first?.at ?? .distantPast) > since
            return !posted
        } ?? false

        turn = if !item.isOpen {
            nil
        } else if item.isParityStaging {
            Self.parityTurn(item: item, human: human, myLast: myLast, isMe: isMe, approved: isApprovedByMe, isPromoted: isPromoted)
        } else if awaitsDraftedComment {
            .me
        } else if let adopted, !adopted.isPushed, (myReview?.submittedAt).map({ $0 > adopted.since }) != true {
            // Handed over for the viewer to approve: theirs until they review it.
            .me
        } else {
            Self.turn(item: item, human: human, myLast: myLast, isMe: isMe, requested: isReviewRequestedFromMe, isCoAuthor: isCoAuthor)
        }
    }

    /// Requests made by the author right when the PR was opened, marked ready or pushed to are
    /// almost always CODEOWNERS; anything else (another person, or a later request) is deliberate.
    private static let automaticWindow: TimeInterval = 120
    private static let pushWindow: TimeInterval = 300

    private static func isManual(_ request: Item.Event, item: Item, isMe: (String?) -> Bool) -> Bool {
        if isMe(request.actor) { return false }
        if !sameLogin(request.actor, item.author) { return true }
        if abs(request.at.timeIntervalSince(item.createdAt)) < automaticWindow { return false }
        let nearPush = item.events.contains { event in
            [.readyForReview, .forcePush, .commit].contains(event.kind) && abs(event.at.timeIntervalSince(request.at)) < pushWindow
        }
        return !nearPush
    }

    /// A mention, a deliberate review request, or others talking after the viewer took part:
    /// each stands until the viewer answers. A mention or a request is answered by a comment or
    /// a review after it (`myTalkLast`); a reply, by anything of the viewer's after it.
    private static func directAsk(
        item: Item, human: [Item.Event], myLast: Date?, myTalkLast: Date?, isMe: (String?) -> Bool
    ) -> DirectAsk? {
        var asks: [DirectAsk] = []
        for event in item.events where event.at > myTalkLast ?? .distantPast {
            switch event.kind {
            case .mentioned where isMe(event.target):
                asks.append(DirectAsk(at: event.at, reason: "mentioned you"))
            case .reviewRequested where isMe(event.target) && !event.isAutomated && isManual(event, item: item, isMe: isMe):
                asks.append(DirectAsk(at: event.at, reason: "@\(event.actor ?? "ghost") requested your review"))
            default:
                break
            }
        }
        if let myLast {
            let talk: Set<Item.Event.Kind> = [.comment, .approved, .changesRequested, .reviewed]
            if let reply = human.last(where: { !isMe($0.actor) && talk.contains($0.kind) && $0.at > myLast }) {
                asks.append(DirectAsk(at: reply.at, reason: "@\(reply.actor ?? "ghost") replied"))
            }
        }
        return asks.max { $0.at < $1.at }
    }

    private static func turn(
        item: Item, human: [Item.Event], myLast: Date?, isMe: (String?) -> Bool,
        requested: Bool, isCoAuthor: Bool
    ) -> Turn? {
        let mine = human.filter { isMe($0.actor) }
        /// Conversation by others (comments and reviews), ignoring pushes and bookkeeping.
        let othersTalk = human.filter { !isMe($0.actor) && [.comment, .approved, .changesRequested, .reviewed].contains($0.kind) }
        let othersTalkLast = othersTalk.map(\.at).max()

        let isAuthor = isMe(item.author) || isCoAuthor
        switch item.kind {
        case .pullRequest where isAuthor:
            if item.isDraft { return .me }
            if item.reviewDecision == "CHANGES_REQUESTED" {
                let lastChangesRequest = human.filter { $0.kind == .changesRequested }.map(\.at).max() ?? .distantPast
                let myLastPush = mine.filter { [.commit, .forcePush].contains($0.kind) }.map(\.at).max() ?? .distantPast
                if myLastPush < lastChangesRequest { return .me }
            }
            if (item.ci?.failed ?? 0) > 0 || item.mergeable == "CONFLICTING" { return .me }
            if let othersTalkLast, othersTalkLast > (myLast ?? .distantPast) { return .me }
            return .them

        case .pullRequest:
            if requested, !item.isDraft { return .me }
            guard let myLast else { return .them }
            // After my review or comment, the ball is back with me once the author or others respond.
            let responses = human.filter { !isMe($0.actor) && $0.kind != .reviewRequested }
            return responses.contains { $0.at > myLast } ? .me : .them

        case .issue:
            let assigned = item.assignees.contains { isMe($0) }
            guard isAuthor || assigned || myLast != nil else { return .them }
            if let othersTalkLast, othersTalkLast > (myLast ?? .distantPast) { return .me }
            return assigned && myLast == nil ? .me : .them
        }
    }

    /// A staging PR waits on the viewer when never reviewed, and when the agent pushed or replied
    /// after the viewer's last comment or review. Approved, it is the agent's to promote, unless the
    /// agent has commented since: it stopped, and says what it waits for. Once promoted, that comment
    /// is only the upstream PR's link.
    private static func parityTurn(
        item: Item, human: [Item.Event], myLast: Date?, isMe: (String?) -> Bool, approved: Bool, isPromoted: Bool
    ) -> Turn {
        if item.isDraft { return .them }
        if approved {
            let hasStopped = human.contains { Parity.isBot($0.actor) && $0.kind == .comment && $0.at > myLast ?? .distantPast }
            return hasStopped && !isPromoted ? .me : .them
        }
        guard let myLast else { return .me }
        let answers: Set<Item.Event.Kind> = [.comment, .commit, .forcePush, .readyForReview, .reviewed]
        return human.contains { !isMe($0.actor) && answers.contains($0.kind) && $0.at > myLast } ? .me : .them
    }

    /// "you" for the viewer, "author" for the item's author, "@login" for anyone else.
    /// `who`: the event's subject, or nil to leave it out.
    private static func describe(_ event: Item.Event, who: String?) -> String {
        let subject = who.map { "\($0) " } ?? ""
        let agent = who.map { " by \($0)" } ?? ""
        return switch event.kind {
        case .comment: "\(subject)commented"
        case .approved: "\(subject)approved"
        case .changesRequested: "\(subject)rejected"
        case .reviewed: "\(subject)reviewed"
        case .commit, .forcePush: "\(subject)pushed"
        case .merged: "merged\(agent)"
        case .closed: "closed\(agent)"
        case .reopened: "reopened\(agent)"
        case .readyForReview: "\(subject)marked ready"
        // Only requests to the viewer are named, and Turn already says `review`.
        case .reviewRequested: "\(subject)requested"
        case .mentioned: "you were mentioned"
        case .command: "\(subject)\(event.command?.phrase ?? "ran a command")"
        }
    }
}
